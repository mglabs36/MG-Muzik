import Foundation

/// M4A / M4B / MP4: yalnızca "moov > udta > meta > ilst" kutusunu değiştirir.
/// Ses verisi ve bölümler olduğu gibi kalır; veri konumları (stco/co64/tfhd/tfra) yeni düzene göre kaydırılır.
enum MP4File {
    private struct Box {
        let type: String
        let start: Int
        let header: Int
        let size: Int
        var body: Range<Int> { (start + header)..<(start + size) }
        var all: Range<Int> { start..<(start + size) }
    }

    private struct TopBox {
        let type: String
        let offset: UInt64
        let size: UInt64
    }

    // MARK: Kutular

    private static func boxes(_ b: [UInt8], in range: Range<Int>) -> [Box] {
        var out: [Box] = []
        var pos = range.lowerBound
        while pos + 8 <= range.upperBound {
            var size = Bytes.be32(b, pos)
            var header = 8
            if size == 1, pos + 16 <= range.upperBound {
                size = Int(clamping: Bytes.be64(b, pos + 8))
                header = 16
            }
            guard size >= header, pos + size <= range.upperBound else { break }
            out.append(Box(type: Bytes.fourCC(b, pos + 4), start: pos, header: header, size: size))
            pos += size
        }
        return out
    }

    private static func topLevel(_ handle: FileHandle) throws -> [TopBox] {
        let end = try FileCopy.size(handle)
        var out: [TopBox] = []
        var pos: UInt64 = 0
        while pos + 8 <= end {
            try handle.seek(toOffset: pos)
            let h = [UInt8](try handle.read(upToCount: 16) ?? Data())
            guard h.count >= 8 else { break }
            var size = UInt64(Bytes.be32(h, 0))
            if size == 1, h.count == 16 { size = Bytes.be64(h, 8) }
            if size == 0 { size = end - pos }
            guard size >= 8, size <= end - pos else {
                if out.contains(where: { $0.type == "mdat" }) { break }
                throw TagWriteError.failed("Dosya yapısı okunamadı.")
            }
            out.append(TopBox(type: Bytes.fourCC(h, 4), offset: pos, size: size))
            pos += size
        }
        return out
    }

    private static func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        Bytes.be32(body.count + 8) + Bytes.fourCC(type) + body
    }

    private static func loadMoov(_ handle: FileHandle, _ top: [TopBox]) throws -> (box: TopBox, body: [UInt8]) {
        guard let moov = top.first(where: { $0.type == "moov" }), moov.size < 1 << 28 else {
            throw TagWriteError.failed("Dosyanın bilgi bölümü bulunamadı.")
        }
        try handle.seek(toOffset: moov.offset)
        let raw = try FileCopy.exact(handle, Int(moov.size))
        return (moov, Array(raw[(Bytes.be32(raw, 0) == 1 ? 16 : 8)...]))
    }

    /// meta kutusu normalde 4 baytlık sürüm alanıyla başlar; QuickTime dosyalarında bu alan yoktur.
    private static func metaPrefix(_ b: [UInt8], _ body: Range<Int>) -> Int {
        if body.count >= 8, Bytes.fourCC(b, body.lowerBound + 4) == "hdlr" { return 0 }
        return min(4, body.count)
    }

    // MARK: Okuma

    static func read(_ url: URL) throws -> TagValues {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let b = try loadMoov(handle, topLevel(handle)).body
        var values = TagValues()
        guard let udta = boxes(b, in: 0..<b.count).first(where: { $0.type == "udta" }),
              let meta = boxes(b, in: udta.body).first(where: { $0.type == "meta" }) else { return values }
        let inner = (meta.body.lowerBound + metaPrefix(b, meta.body))..<meta.body.upperBound
        guard let ilst = boxes(b, in: inner).first(where: { $0.type == "ilst" }) else { return values }
        for item in boxes(b, in: ilst.body) {
            guard let data = boxes(b, in: item.body).first(where: { $0.type == "data" }), data.body.count >= 8 else { continue }
            let payload = b[(data.body.lowerBound + 8)..<data.body.upperBound]
            let text = String(decoding: payload, as: UTF8.self)
            let p = Array(payload)
            switch item.type {
            case "\u{A9}nam": values.title = text
            case "\u{A9}ART": values.artist = text
            case "\u{A9}alb": values.album = text
            case "\u{A9}gen": values.genre = text
            case "\u{A9}lyr": if !text.isEmpty { values.lyrics = text }
            case "gnre":
                if p.count >= 2, values.genre.isEmpty { values.genre = GenreNames.clean(String((Int(p[0]) << 8 | Int(p[1])) - 1)) }
            case "\u{A9}day": values.year = yearOnly(text)
            case "trkn":
                if p.count >= 4 {
                    let number = Int(p[2]) << 8 | Int(p[3])
                    let total = p.count >= 6 ? Int(p[4]) << 8 | Int(p[5]) : 0
                    if number > 0 { values.trackNumber = total > 0 ? "\(number)/\(total)" : "\(number)" }
                }
            case "covr": if values.artwork == nil { values.artwork = Data(payload) }
            default: break
            }
        }
        return values
    }

    // MARK: Yazma

    static func rewrite(source: URL, destination: URL, values: TagValues) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let top = try topLevel(input)
        let (moovBox, old) = try loadMoov(input, top)

        var body: [UInt8] = []
        var hasUdta = false
        for child in boxes(old, in: 0..<old.count) {
            if child.type == "udta", !hasUdta {
                hasUdta = true
                body += udta(old, child, values)
            } else {
                body += old[child.all]
            }
        }
        if !hasUdta { body += udta([], nil, values) }
        var moov = box("moov", body)

        let delta = moov.count - Int(moovBox.size)
        let threshold = moovBox.offset + moovBox.size
        try shiftChunkOffsets(&moov, in: 8..<moov.count, after: threshold, by: delta)

        let output = try FileCopy.create(destination)
        defer { try? output.close() }
        for item in top {
            switch item.type {
            case "moov" where item.offset == moovBox.offset:
                try output.write(contentsOf: Data(moov))
            case "moof", "mfra":
                try input.seek(toOffset: item.offset)
                var raw = try FileCopy.exact(input, Int(item.size))
                let parent = boxes(raw, in: 0..<raw.count)[0]
                try shiftFragment(&raw, in: parent.body, after: threshold, by: delta)
                try output.write(contentsOf: Data(raw))
            default:
                try FileCopy.copy(from: input, offset: item.offset, length: item.size, to: output)
            }
        }
    }

    private static func udta(_ b: [UInt8], _ old: Box?, _ values: TagValues) -> [UInt8] {
        var body: [UInt8] = []
        var hasMeta = false
        if let old {
            for child in boxes(b, in: old.body) {
                if child.type == "meta", !hasMeta {
                    hasMeta = true
                    body += meta(b, child, values)
                } else {
                    body += b[child.all]
                }
            }
        }
        if !hasMeta { body += meta([], nil, values) }
        return box("udta", body)
    }

    private static func meta(_ b: [UInt8], _ old: Box?, _ values: TagValues) -> [UInt8] {
        var body: [UInt8] = [0, 0, 0, 0]
        var hasHandler = false
        var items: [UInt8] = []
        var rest: [UInt8] = []
        if let old {
            let inner = (old.body.lowerBound + metaPrefix(b, old.body))..<old.body.upperBound
            for child in boxes(b, in: inner) {
                switch child.type {
                case "hdlr":
                    hasHandler = true
                    body += b[child.all]
                case "ilst": items = Array(b[child.body])
                case "free": break
                default: rest += b[child.all]
                }
            }
        }
        if !hasHandler {
            body += box("hdlr", [0, 0, 0, 0, 0, 0, 0, 0] + Bytes.fourCC("mdirappl") + [UInt8](repeating: 0, count: 9))
        }
        return box("meta", body + ilst(items, values) + rest)
    }

    private static func ilst(_ old: [UInt8], _ values: TagValues) -> [UInt8] {
        var managed: Set<String> = values.onlyLyrics ? [] : ["\u{A9}nam", "\u{A9}ART", "\u{A9}alb", "\u{A9}gen", "gnre", "\u{A9}day", "trkn"]
        if values.artwork != nil || values.removeArtwork { managed.insert("covr") }
        if values.lyrics != nil { managed.insert("\u{A9}lyr") }
        var body: [UInt8] = []
        for item in boxes(old, in: 0..<old.count) where !managed.contains(item.type) { body += old[item.all] }

        func add(_ type: String, _ kind: Int, _ payload: [UInt8]) {
            body += box(type, box("data", Bytes.be32(kind) + [0, 0, 0, 0] + payload))
        }
        if let text = values.lyrics, !text.isEmpty { add("\u{A9}lyr", 1, Array(text.utf8)) }
        if values.onlyLyrics { return box("ilst", body) }
        for (type, text) in [("\u{A9}nam", values.title), ("\u{A9}ART", values.artist), ("\u{A9}alb", values.album),
                             ("\u{A9}gen", values.genre), ("\u{A9}day", values.year)] where !text.isEmpty {
            add(type, 1, Array(text.utf8))
        }
        let parts = values.trackNumber.split(separator: "/").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        if let number = parts.first, number > 0, number < 65536 {
            let total = parts.count > 1 && parts[1] < 65536 ? max(0, parts[1]) : 0
            add("trkn", 0, [0, 0, UInt8(number >> 8), UInt8(number & 0xFF), UInt8(total >> 8), UInt8(total & 0xFF), 0, 0])
        }
        if let art = values.artwork { add("covr", 13, [UInt8](art)) }
        return box("ilst", body)
    }

    // MARK: Konum düzeltme

    private static func put(_ bytes: [UInt8], _ b: inout [UInt8], _ at: Int) {
        b.replaceSubrange(at..<(at + bytes.count), with: bytes)
    }

    private static func shiftChunkOffsets(_ b: inout [UInt8], in range: Range<Int>, after threshold: UInt64, by delta: Int) throws {
        guard delta != 0 else { return }
        for child in boxes(b, in: range) {
            let body = child.body
            switch child.type {
            case "trak", "mdia", "minf", "stbl":
                try shiftChunkOffsets(&b, in: body, after: threshold, by: delta)
            case "stco" where body.count >= 8:
                let count = min(Bytes.be32(b, body.lowerBound + 4), (body.count - 8) / 4)
                for i in 0..<count {
                    let at = body.lowerBound + 8 + i * 4
                    let value = Bytes.be32(b, at)
                    guard UInt64(value) >= threshold else { continue }
                    guard value + delta <= Int(UInt32.max) else { throw TagWriteError.failed("Dosya çok büyük.") }
                    put(Bytes.be32(value + delta), &b, at)
                }
            case "co64" where body.count >= 8:
                let count = min(Bytes.be32(b, body.lowerBound + 4), (body.count - 8) / 8)
                for i in 0..<count { shift64(&b, body.lowerBound + 8 + i * 8, threshold, delta) }
            default: break
            }
        }
    }

    private static func shift64(_ b: inout [UInt8], _ at: Int, _ threshold: UInt64, _ delta: Int) {
        let value = Bytes.be64(b, at)
        if value >= threshold { put(Bytes.be64(UInt64(Int64(value) + Int64(delta))), &b, at) }
    }

    private static func shiftFragment(_ b: inout [UInt8], in range: Range<Int>, after threshold: UInt64, by delta: Int) throws {
        guard delta != 0 else { return }
        for child in boxes(b, in: range) {
            let at = child.body.lowerBound
            switch child.type {
            case "traf":
                try shiftFragment(&b, in: child.body, after: threshold, by: delta)
            case "tfhd" where child.body.count >= 16 && b[at + 3] & 0x01 != 0:
                shift64(&b, at + 8, threshold, delta)
            case "tfra" where child.body.count >= 16:
                let wide = b[at] == 1
                let sizes = b[at + 11]
                let extra = Int((sizes >> 4) & 3) + Int((sizes >> 2) & 3) + Int(sizes & 3) + 3
                let count = Bytes.be32(b, at + 12)
                let step = (wide ? 16 : 8) + extra
                for i in 0..<count {
                    let entry = at + 16 + i * step
                    guard entry + step <= child.body.upperBound else { break }
                    if wide {
                        shift64(&b, entry + 8, threshold, delta)
                    } else {
                        let value = Bytes.be32(b, entry + 4)
                        if UInt64(value) >= threshold { put(Bytes.be32(value + delta), &b, entry + 4) }
                    }
                }
            default: break
            }
        }
    }
}
