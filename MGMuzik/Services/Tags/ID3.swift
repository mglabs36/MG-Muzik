import Foundation

/// ID3v2.2 / 2.3 / 2.4 etiketini çözer ve yeniden kurar.
struct ID3Tag {
    struct Frame {
        var id: String
        var flags: [UInt8]
        var body: [UInt8]
    }

    var major: UInt8 = 3
    var frames: [Frame] = []

    // MARK: Konum

    /// Dosya başındaki (varsa art arda gelen) ID3 etiketlerinin toplam uzunluğu.
    static func leadingTagLength(_ handle: FileHandle) throws -> Int {
        var offset = 0
        for _ in 0..<4 {
            try handle.seek(toOffset: UInt64(offset))
            let h = [UInt8](try handle.read(upToCount: 10) ?? Data())
            guard let length = tagLength(h) else { break }
            offset += length
        }
        return offset
    }

    static func tagLength(_ h: [UInt8]) -> Int? {
        guard h.count >= 10, h[0] == 0x49, h[1] == 0x44, h[2] == 0x33, h[3] < 5,
              h[6] < 0x80, h[7] < 0x80, h[8] < 0x80, h[9] < 0x80 else { return nil }
        return 10 + syncsafe(h, 6) + (h[5] & 0x10 != 0 ? 10 : 0)
    }

    static func syncsafe(_ b: [UInt8], _ at: Int) -> Int {
        (Int(b[at] & 0x7F) << 21) | (Int(b[at + 1] & 0x7F) << 14) | (Int(b[at + 2] & 0x7F) << 7) | Int(b[at + 3] & 0x7F)
    }

    static func syncsafe(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    // MARK: Çözme

    init() {}

    init(_ tag: [UInt8]) {
        guard Self.tagLength(tag) != nil else { return }
        let version = tag[3]
        let flags = tag[5]
        let end = min(tag.count, 10 + Self.syncsafe(tag, 6))
        var body = Array(tag[10..<end])
        if flags & 0x80 != 0, version < 4 { body = Self.removeUnsync(body) }

        major = version == 4 ? 4 : 3
        var pos = 0
        if flags & 0x40 != 0, version >= 3, body.count >= 4 {
            pos = version == 4 ? Self.syncsafe(body, 0) : 4 + Bytes.be32(body, 0)
        }

        if version == 2 {
            while pos + 6 <= body.count, body[pos] != 0 {
                let id = String(decoding: body[pos..<(pos + 3)], as: UTF8.self)
                let size = (Int(body[pos + 3]) << 16) | (Int(body[pos + 4]) << 8) | Int(body[pos + 5])
                guard pos + 6 + size <= body.count else { break }
                let data = Array(body[(pos + 6)..<(pos + 6 + size)])
                if let frame = Self.upgrade(id, data) { frames.append(frame) }
                pos += 6 + size
            }
            return
        }

        while pos + 10 <= body.count, Self.isFrameID(body, pos) {
            let id = String(decoding: body[pos..<(pos + 4)], as: UTF8.self)
            var size = Bytes.be32(body, pos + 4)
            if version == 4 {
                // Eski iTunes sürümleri v2.4 boyutunu yanlış biçimde yazar; hangisi tutuyorsa o kullanılır.
                let safe = Self.syncsafe(body, pos + 4)
                let safeOK = Self.landsOnFrame(body, pos + 10 + safe)
                if safeOK || !Self.landsOnFrame(body, pos + 10 + size) { size = safe }
            }
            guard size >= 0, pos + 10 + size <= body.count else { break }
            var frameFlags = [body[pos + 8], body[pos + 9]]
            var data = Array(body[(pos + 10)..<(pos + 10 + size)])
            if version == 4 {
                if frameFlags[1] & 0x02 != 0 { data = Self.removeUnsync(data) }
                if frameFlags[1] & 0x0D == 0x01, data.count >= 4 { data.removeFirst(4); frameFlags[1] &= ~0x01 }
                frameFlags[1] &= ~0x02
            }
            frames.append(Frame(id: id, flags: frameFlags, body: data))
            pos += 10 + size
        }
    }

    private static func isFrameID(_ b: [UInt8], _ at: Int) -> Bool {
        guard at + 4 <= b.count else { return false }
        return b[at..<(at + 4)].allSatisfy { ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x30 && $0 <= 0x39) }
    }

    private static func landsOnFrame(_ b: [UInt8], _ at: Int) -> Bool {
        if at == b.count { return true }
        guard at >= 0, at < b.count else { return false }
        return b[at] == 0 || isFrameID(b, at)
    }

    private static func removeUnsync(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            out.append(b[i])
            if b[i] == 0xFF, i + 1 < b.count, b[i + 1] == 0 { i += 1 }
            i += 1
        }
        return out
    }

    /// v2.2 çerçevesini v2.3 karşılığına çevirir.
    private static func upgrade(_ id: String, _ data: [UInt8]) -> Frame? {
        let map = ["TT2": "TIT2", "TP1": "TPE1", "TP2": "TPE2", "TAL": "TALB", "TCO": "TCON", "TYE": "TYER",
                   "TRK": "TRCK", "TPA": "TPOS", "TCM": "TCOM", "TT1": "TIT1", "TT3": "TIT3", "TEN": "TENC",
                   "COM": "COMM", "ULT": "USLT", "TXX": "TXXX", "TBP": "TBPM", "TCR": "TCOP", "TCP": "TCMP"]
        if id == "PIC" {
            guard data.count > 6 else { return nil }
            let format = String(decoding: data[1..<4], as: UTF8.self).uppercased()
            let mime = format == "PNG" ? "image/png" : "image/jpeg"
            return Frame(id: "APIC", flags: [0, 0], body: [data[0]] + Array(mime.utf8) + [0] + Array(data[4...]))
        }
        guard let new = map[id] else { return nil }
        return Frame(id: new, flags: [0, 0], body: data)
    }

    // MARK: Okuma

    static func text(_ body: [UInt8]) -> String {
        guard let encoding = body.first else { return "" }
        let raw = body.dropFirst()
        var result: String
        switch encoding {
        case 1:
            result = String(data: Data(raw), encoding: .utf16) ?? ""
        case 2:
            result = String(data: Data(raw), encoding: .utf16BigEndian) ?? ""
        case 3:
            result = String(decoding: raw, as: UTF8.self)
        default:
            // "Latin-1" işaretli ama aslında UTF-8 yazılmış etiketler de yaygındır.
            if raw.contains(where: { $0 >= 0x80 }), let utf = String(data: Data(raw), encoding: .utf8) {
                result = utf
            } else {
                result = Bytes.latin(raw)
            }
        }
        if let zero = result.firstIndex(of: "\0") { result = String(result[..<zero]) }
        return result.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func value(_ ids: String...) -> String {
        for id in ids {
            if let frame = frames.first(where: { $0.id == id }) {
                let t = Self.text(frame.body)
                if !t.isEmpty { return t }
            }
        }
        return ""
    }

    var values: TagValues {
        TagValues(
            title: value("TIT2"),
            artist: value("TPE1"),
            album: value("TALB"),
            genre: GenreNames.clean(value("TCON")),
            year: yearOnly(value("TDRC", "TYER", "TDRL", "TDOR")),
            trackNumber: value("TRCK"),
            artwork: picture,
            lyrics: lyrics
        )
    }

    /// USLT: kodlama, 3 harfli dil, açıklama, ardından söz metni.
    private var lyrics: String? {
        for frame in frames where frame.id == "USLT" && frame.body.count > 5 {
            let b = frame.body
            var pos = 4
            if b[0] == 1 || b[0] == 2 {
                while pos + 1 < b.count, !(b[pos] == 0 && b[pos + 1] == 0) { pos += 2 }
                pos += 2
            } else {
                while pos < b.count, b[pos] != 0 { pos += 1 }
                pos += 1
            }
            guard pos < b.count else { continue }
            let text = Self.text([b[0]] + Array(b[pos...]))
            if !text.isEmpty { return text }
        }
        return nil
    }

    private var picture: Data? {
        guard let body = frames.first(where: { $0.id == "APIC" })?.body, body.count > 4 else { return nil }
        guard let mimeEnd = body[1...].firstIndex(of: 0), mimeEnd + 2 < body.count else { return nil }
        var pos = mimeEnd + 2
        if body[0] == 1 || body[0] == 2 {
            while pos + 1 < body.count, !(body[pos] == 0 && body[pos + 1] == 0) { pos += 2 }
            pos += 2
        } else {
            while pos < body.count, body[pos] != 0 { pos += 1 }
            pos += 1
        }
        return pos < body.count ? Data(body[pos...]) : nil
    }

    // MARK: Yazma

    mutating func apply(_ values: TagValues) {
        if let text = values.lyrics {
            frames.removeAll { $0.id == "USLT" }
            if !text.isEmpty {
                var body: [UInt8]
                if major == 4 {
                    body = [3] + Array("tur".utf8) + [0] + Array(text.utf8)
                } else {
                    body = [1] + Array("tur".utf8) + [0xFF, 0xFE, 0, 0, 0xFF, 0xFE]
                    for unit in text.utf16 { body += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
                }
                frames.append(Frame(id: "USLT", flags: [0, 0], body: body))
            }
        }
        if values.onlyLyrics { return }
        var managed: Set<String> = ["TIT2", "TPE1", "TALB", "TCON", "TYER", "TDRC", "TRCK"]
        if values.artwork != nil || values.removeArtwork { managed.insert("APIC") }
        frames.removeAll { managed.contains($0.id) }
        add("TIT2", values.title)
        add("TPE1", values.artist)
        add("TALB", values.album)
        add("TCON", values.genre)
        add(major == 4 ? "TDRC" : "TYER", values.year)
        add("TRCK", values.trackNumber)
        if let art = values.artwork {
            let body: [UInt8] = [0] + Array("image/jpeg".utf8) + [0, 3, 0] + [UInt8](art)
            frames.append(Frame(id: "APIC", flags: [0, 0], body: body))
        }
    }

    private mutating func add(_ id: String, _ text: String) {
        guard !text.isEmpty else { return }
        var body: [UInt8]
        if major == 4 {
            body = [3] + Array(text.utf8)
        } else {
            body = [1, 0xFF, 0xFE]
            for unit in text.utf16 { body += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
        }
        frames.append(Frame(id: id, flags: [0, 0], body: body))
    }

    func serialized() throws -> Data {
        var payload = Data()
        for frame in frames {
            payload.append(contentsOf: Array(frame.id.utf8))
            payload.append(contentsOf: major == 4 ? Self.syncsafe(frame.body.count) : Bytes.be32(frame.body.count))
            payload.append(contentsOf: frame.flags)
            payload.append(contentsOf: frame.body)
        }
        payload.append(Data(count: 1024))
        guard payload.count < 1 << 28 else { throw TagWriteError.failed("Etiket çok büyük.") }
        var out = Data([0x49, 0x44, 0x33, major, 0, 0])
        out.append(contentsOf: Self.syncsafe(payload.count))
        out.append(payload)
        return out
    }
}

/// MP3 / MP2 / ADTS AAC dosyaları.
enum ID3File {
    static func readTag(_ handle: FileHandle) throws -> ID3Tag {
        try handle.seek(toOffset: 0)
        let head = [UInt8](try handle.read(upToCount: 10) ?? Data())
        guard let length = ID3Tag.tagLength(head) else { return ID3Tag() }
        try handle.seek(toOffset: 0)
        let raw = [UInt8](try handle.read(upToCount: length) ?? Data())
        return ID3Tag(raw)
    }

    static func read(_ url: URL) throws -> TagValues {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try readTag(handle).values
    }

    static func rewrite(source: URL, destination: URL, values: TagValues) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var tag = try readTag(input)
        tag.apply(values)

        let start = UInt64(try ID3Tag.leadingTagLength(input))
        var end = try FileCopy.size(input)
        guard end > start else { throw TagWriteError.failed("Dosyada ses verisi bulunamadı.") }
        // Sondaki eski ID3v1 etiketi yeni bilgilerle çelişmesin diye alınmaz.
        if !values.onlyLyrics, end - start > 128 {
            try input.seek(toOffset: end - 128)
            if [UInt8](try input.read(upToCount: 3) ?? Data()) == [0x54, 0x41, 0x47] { end -= 128 }
        }

        let output = try FileCopy.create(destination)
        defer { try? output.close() }
        try output.write(contentsOf: tag.serialized())
        try FileCopy.copy(from: input, offset: start, length: end - start, to: output)
    }
}

/// WAV (RIFF) ve AIFF (FORM): bilgiler dosya içindeki "id3 " parçasında tutulur.
enum ChunkFile {
    private struct Chunk {
        let id: String
        let offset: UInt64
        let size: Int
    }

    private static func chunks(_ handle: FileHandle, bigEndian: Bool) throws -> (header: [UInt8], list: [Chunk]) {
        let end = try FileCopy.size(handle)
        try handle.seek(toOffset: 0)
        let header = try FileCopy.exact(handle, 12)
        var list: [Chunk] = []
        var pos: UInt64 = 12
        while pos + 8 <= end {
            try handle.seek(toOffset: pos)
            let h = try FileCopy.exact(handle, 8)
            var size = bigEndian ? Bytes.be32(h, 4) : Bytes.le32(h, 4)
            size = min(size, Int(end - pos - 8))
            list.append(Chunk(id: Bytes.fourCC(h, 0), offset: pos + 8, size: size))
            pos += 8 + UInt64(size) + UInt64(size & 1)
        }
        return (header, list)
    }

    private static func tag(_ handle: FileHandle, _ list: [Chunk]) throws -> ID3Tag {
        guard let chunk = list.first(where: { $0.id.lowercased() == "id3 " }) else { return ID3Tag() }
        try handle.seek(toOffset: chunk.offset)
        return ID3Tag(try FileCopy.exact(handle, chunk.size))
    }

    static func read(_ url: URL, bigEndian: Bool) throws -> TagValues {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let list = try chunks(handle, bigEndian: bigEndian).list
        var values = try tag(handle, list).values
        guard !bigEndian, let info = list.first(where: { $0.id == "LIST" }) else { return values }
        try handle.seek(toOffset: info.offset)
        let b = try FileCopy.exact(handle, info.size)
        guard b.count > 4, Bytes.fourCC(b, 0) == "INFO" else { return values }
        var pos = 4
        while pos + 8 <= b.count {
            let size = Bytes.le32(b, pos + 4)
            guard pos + 8 + size <= b.count else { break }
            let text = ID3Tag.text([0] + Array(b[(pos + 8)..<(pos + 8 + size)]))
            switch Bytes.fourCC(b, pos) {
            case "INAM" where values.title.isEmpty: values.title = text
            case "IART" where values.artist.isEmpty: values.artist = text
            case "IPRD" where values.album.isEmpty: values.album = text
            case "IGNR" where values.genre.isEmpty: values.genre = text
            case "ICRD" where values.year.isEmpty: values.year = yearOnly(text)
            default: break
            }
            pos += 8 + size + (size & 1)
        }
        return values
    }

    static func rewrite(source: URL, destination: URL, values: TagValues, bigEndian: Bool) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let (header, list) = try chunks(input, bigEndian: bigEndian)
        guard list.contains(where: { $0.id == "data" || $0.id == "SSND" }) else {
            throw TagWriteError.failed("Dosyada ses verisi bulunamadı.")
        }
        var tag = try tag(input, list)
        tag.apply(values)

        let output = try FileCopy.create(destination)
        defer { try? output.close() }
        try output.write(contentsOf: Data(header))
        func number(_ n: Int) -> [UInt8] { bigEndian ? Bytes.be32(n) : Bytes.le32(n) }

        for chunk in list {
            if chunk.id.lowercased() == "id3 " { continue }
            if chunk.id == "LIST", !bigEndian, !values.onlyLyrics, chunk.size >= 4 {
                try input.seek(toOffset: chunk.offset)
                if Bytes.fourCC(try FileCopy.exact(input, 4), 0) == "INFO" { continue }
            }
            if ["NAME", "AUTH"].contains(chunk.id), bigEndian, !values.onlyLyrics { continue }
            try output.write(contentsOf: Data(Bytes.fourCC(chunk.id) + number(chunk.size)))
            try FileCopy.copy(from: input, offset: chunk.offset, length: UInt64(chunk.size), to: output)
            if chunk.size & 1 == 1 { try output.write(contentsOf: Data([0])) }
        }

        if !bigEndian, !values.onlyLyrics {
            var info = Bytes.fourCC("INFO")
            for (id, text) in [("INAM", values.title), ("IART", values.artist), ("IPRD", values.album),
                               ("IGNR", values.genre), ("ICRD", values.year)] where !text.isEmpty {
                var data = Array(text.utf8) + [0]
                let size = data.count
                if size & 1 == 1 { data.append(0) }
                info += Bytes.fourCC(id) + Bytes.le32(size) + data
            }
            if info.count > 4 { try output.write(contentsOf: Data(Bytes.fourCC("LIST") + Bytes.le32(info.count) + info)) }
        }
        var data = try tag.serialized()
        try output.write(contentsOf: Data(Bytes.fourCC(bigEndian ? "ID3 " : "id3 ") + number(data.count)))
        if data.count & 1 == 1 { data.append(0) }
        try output.write(contentsOf: data)

        let total = Int(try output.offset()) - 8
        guard total < Int(UInt32.max) else { throw TagWriteError.failed("Dosya çok büyük.") }
        try output.seek(toOffset: 4)
        try output.write(contentsOf: Data(number(total)))
    }
}
