import Foundation
import CoreGraphics
import ImageIO

enum FlacFile {
    private struct Parsed {
        var blocks: [(type: UInt8, data: [UInt8])] = []
        var vendor = "MG Muzik"
        var comments: [String] = []
        var picture: Data?
        var audioStart: UInt64 = 0
    }

    private static func parse(_ input: FileHandle) throws -> Parsed {
        var out = Parsed()
        try input.seek(toOffset: UInt64(try ID3Tag.leadingTagLength(input)))
        guard try FileCopy.exact(input, 4) == [0x66, 0x4C, 0x61, 0x43] else { throw TagWriteError.unsupported }
        var last = false
        while !last {
            let h = try FileCopy.exact(input, 4)
            last = h[0] & 0x80 != 0
            let type = h[0] & 0x7F
            let data = try FileCopy.exact(input, (Int(h[1]) << 16) | (Int(h[2]) << 8) | Int(h[3]))
            switch type {
            case 1: break
            case 4: parseVorbis(data, &out)
            default:
                if type == 6, out.picture == nil { out.picture = pictureData(data) }
                out.blocks.append((type, data))
            }
        }
        out.audioStart = try input.offset()
        return out
    }

    private static func parseVorbis(_ b: [UInt8], _ out: inout Parsed) {
        guard b.count >= 8 else { return }
        let vendorLength = Bytes.le32(b, 0)
        var pos = 4 + vendorLength
        guard pos + 4 <= b.count else { return }
        out.vendor = String(decoding: b[4..<pos], as: UTF8.self)
        let count = Bytes.le32(b, pos)
        pos += 4
        for _ in 0..<count {
            guard pos + 4 <= b.count else { return }
            let length = Bytes.le32(b, pos)
            pos += 4
            guard pos + length <= b.count else { return }
            out.comments.append(String(decoding: b[pos..<(pos + length)], as: UTF8.self))
            pos += length
        }
    }

    private static func pictureData(_ b: [UInt8]) -> Data? {
        guard b.count > 32 else { return nil }
        var pos = 8 + Bytes.be32(b, 4)
        guard pos + 4 <= b.count else { return nil }
        pos += 4 + Bytes.be32(b, pos) + 16
        guard pos + 4 <= b.count else { return nil }
        let length = Bytes.be32(b, pos)
        guard pos + 4 + length <= b.count else { return nil }
        return Data(b[(pos + 4)..<(pos + 4 + length)])
    }

    private static func key(_ comment: String) -> String {
        String(comment.prefix { $0 != "=" }).uppercased()
    }

    static func read(_ url: URL) throws -> TagValues {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let parsed = try parse(input)
        func value(_ names: String...) -> String {
            for name in names {
                if let c = parsed.comments.first(where: { key($0) == name }), let eq = c.firstIndex(of: "=") {
                    return String(c[c.index(after: eq)...])
                }
            }
            return ""
        }
        return TagValues(title: value("TITLE"), artist: value("ARTIST"), album: value("ALBUM"), genre: value("GENRE"),
                         year: yearOnly(value("DATE", "YEAR")), trackNumber: value("TRACKNUMBER"), artwork: parsed.picture,
                         lyrics: value("LYRICS", "UNSYNCEDLYRICS").isEmpty ? nil : value("LYRICS", "UNSYNCEDLYRICS"))
    }

    static func rewrite(source: URL, destination: URL, values: TagValues) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var parsed = try parse(input)
        var managed: Set<String> = values.onlyLyrics ? [] : ["TITLE", "ARTIST", "ALBUM", "GENRE", "DATE", "YEAR", "TRACKNUMBER"]
        if values.lyrics != nil { managed.formUnion(["LYRICS", "UNSYNCEDLYRICS"]) }
        parsed.comments.removeAll { managed.contains(key($0)) }
        for (name, text) in [("TITLE", values.title), ("ARTIST", values.artist), ("ALBUM", values.album),
                             ("GENRE", values.genre), ("DATE", values.year), ("TRACKNUMBER", values.trackNumber)] where !text.isEmpty && !values.onlyLyrics {
            parsed.comments.append("\(name)=\(text)")
        }
        if let text = values.lyrics, !text.isEmpty { parsed.comments.append("LYRICS=\(text)") }
        if values.artwork != nil || values.removeArtwork { parsed.blocks.removeAll { $0.type == 6 } }

        var vorbis = Bytes.le32(parsed.vendor.utf8.count) + Array(parsed.vendor.utf8) + Bytes.le32(parsed.comments.count)
        for comment in parsed.comments { vorbis += Bytes.le32(comment.utf8.count) + Array(comment.utf8) }
        parsed.blocks.append((4, vorbis))
        if let art = values.artwork { parsed.blocks.append((6, picture(art))) }

        let output = try FileCopy.create(destination)
        defer { try? output.close() }
        try output.write(contentsOf: Data([0x66, 0x4C, 0x61, 0x43]))
        for (index, block) in parsed.blocks.enumerated() {
            let n = block.data.count
            guard n < 1 << 24 else { throw TagWriteError.failed("Etiket bloğu çok büyük.") }
            let first: UInt8 = (index == parsed.blocks.count - 1 ? 0x80 : 0) | block.type
            try output.write(contentsOf: Data([first, UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]))
            try output.write(contentsOf: Data(block.data))
        }
        let end = try FileCopy.size(input)
        try FileCopy.copy(from: input, offset: parsed.audioStart, length: end - parsed.audioStart, to: output)
    }

    private static func picture(_ jpeg: Data) -> [UInt8] {
        var width = 0, height = 0
        if let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
           let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = info[kCGImagePropertyPixelWidth] as? Int ?? 0
            height = info[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        let mime = Array("image/jpeg".utf8)
        let head = Bytes.be32(3) + Bytes.be32(mime.count) + mime + Bytes.be32(0)
        return head + Bytes.be32(width) + Bytes.be32(height) + Bytes.be32(24) + Bytes.be32(0) + Bytes.be32(jpeg.count) + [UInt8](jpeg)
    }
}
