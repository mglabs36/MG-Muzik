import Foundation
import AVFoundation
import UIKit

enum TagWriteError: LocalizedError {
    case unsupported
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: return "Bu dosyanın etiket biçimi desteklenmiyor."
        case .failed(let reason): return reason
        }
    }
}

/// Ses dosyasının içine yazılacak bilgiler. Boş metin = o alanı dosyadan sil.
struct TagValues: Sendable {
    var title: String
    var artist: String
    var album: String
    /// Yeni kapak (JPEG). nil ise kapağa dokunulmaz.
    var artwork: Data?
    var removeArtwork: Bool
}

/// Başlık / sanatçı / albüm / kapak bilgilerini ses dosyasının kendisine yazar.
/// Desteklenenler: MP3 (ID3v2), M4A / M4B / MP4 (iTunes etiketleri), FLAC (Vorbis yorumu).
enum TagWriter {
    static let supportedExtensions: Set<String> = ["mp3", "m4a", "m4b", "mp4", "flac"]

    static func canWrite(fileName: String) -> Bool {
        supportedExtensions.contains((fileName as NSString).pathExtension.lowercased())
    }

    static func write(_ values: TagValues, to url: URL) async throws {
        let ext = url.pathExtension.lowercased()
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mg-tag-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: temp) }

        switch ext {
        case "mp3":
            try await Task.detached(priority: .userInitiated) {
                try ID3Writer.rewrite(source: url, destination: temp, values: values)
            }.value
        case "flac":
            try await Task.detached(priority: .userInitiated) {
                try FlacWriter.rewrite(source: url, destination: temp, values: values)
            }.value
        case "m4a", "m4b", "mp4":
            try await MP4Writer.rewrite(source: url, destination: temp, ext: ext, values: values)
        default:
            throw TagWriteError.unsupported
        }

        try await validate(temp, against: url)
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            throw TagWriteError.failed("Dosya değiştirilemedi.")
        }
    }

    /// Yeni dosya çalınabilir ve süresi aynı olmalı; aksi halde orijinal korunur.
    private static func validate(_ newURL: URL, against original: URL) async throws {
        let fresh = AVURLAsset(url: newURL)
        let old = AVURLAsset(url: original)
        let playable = (try? await fresh.load(.isPlayable)) ?? false
        guard playable else { throw TagWriteError.failed("Yazılan dosya doğrulanamadı; orijinal korundu.") }
        let a = (try? await fresh.load(.duration))?.seconds ?? 0
        let b = (try? await old.load(.duration))?.seconds ?? 0
        if a.isFinite, b.isFinite, b > 0, abs(a - b) > 1.5 {
            throw TagWriteError.failed("Yazılan dosyanın süresi tutmadı; orijinal korundu.")
        }
    }
}

// MARK: - MP3 / ID3v2

enum ID3Writer {
    static func rewrite(source: URL, destination: URL, values: TagValues) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }

        let head = [UInt8](try input.read(upToCount: 10) ?? Data())
        var major: UInt8 = 3
        var frames: [(id: String, raw: Data)] = []
        var audioStart: UInt64 = 0

        if head.count == 10, head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 {
            major = head[3]
            guard major == 3 || major == 4 else { throw TagWriteError.unsupported }
            let flags = head[5]
            guard flags & 0x80 == 0, flags & 0x40 == 0 else { throw TagWriteError.unsupported }
            let size = syncsafe(head[6], head[7], head[8], head[9])
            let body = [UInt8](try input.read(upToCount: size) ?? Data())
            guard body.count == size else { throw TagWriteError.failed("Etiket okunamadı.") }
            audioStart = UInt64(10 + size) + (flags & 0x10 != 0 ? 10 : 0)

            var pos = 0
            while pos + 10 <= body.count {
                if body[pos] == 0 { break }
                let idBytes = Array(body[pos..<(pos + 4)])
                let fsize: Int
                if major == 4 {
                    fsize = syncsafe(body[pos + 4], body[pos + 5], body[pos + 6], body[pos + 7])
                } else {
                    var n = 0
                    for k in 4..<8 { n = (n << 8) | Int(body[pos + k]) }
                    fsize = n
                }
                let total = 10 + fsize
                if pos + total > body.count { break }
                let id = String(decoding: idBytes, as: UTF8.self)
                frames.append((id, Data(body[pos..<(pos + total)])))
                pos += total
            }
        }

        let replaceArt = values.artwork != nil || values.removeArtwork
        var payload = Data()
        for frame in frames {
            if frame.id == "TIT2" || frame.id == "TPE1" || frame.id == "TALB" { continue }
            if frame.id == "APIC" && replaceArt { continue }
            payload.append(frame.raw)
        }
        if !values.title.isEmpty { payload.append(textFrame("TIT2", values.title, major: major)) }
        if !values.artist.isEmpty { payload.append(textFrame("TPE1", values.artist, major: major)) }
        if !values.album.isEmpty { payload.append(textFrame("TALB", values.album, major: major)) }
        if let art = values.artwork { payload.append(pictureFrame(art, major: major)) }

        var header = Data([0x49, 0x44, 0x33, major, 0x00, 0x00])
        header.append(contentsOf: syncsafeBytes(payload.count))

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.write(contentsOf: header)
        try output.write(contentsOf: payload)

        try input.seek(toOffset: audioStart)
        while true {
            let finished: Bool = try autoreleasepool {
                guard let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty else { return true }
                try output.write(contentsOf: chunk)
                return false
            }
            if finished { break }
        }
    }

    private static func syncsafe(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int {
        let x = Int(a & 0x7F) << 21
        let y = Int(b & 0x7F) << 14
        let z = Int(c & 0x7F) << 7
        let w = Int(d & 0x7F)
        return x | y | z | w
    }

    private static func syncsafeBytes(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    private static func frame(_ id: String, _ body: Data, major: UInt8) -> Data {
        var data = Data(id.utf8)
        if major == 4 {
            data.append(contentsOf: syncsafeBytes(body.count))
        } else {
            let n = body.count
            data.append(contentsOf: [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        }
        data.append(contentsOf: [0x00, 0x00])
        data.append(body)
        return data
    }

    private static func textFrame(_ id: String, _ text: String, major: UInt8) -> Data {
        var body = Data()
        if major == 4 {
            body.append(0x03)
            body.append(contentsOf: Array(text.utf8))
        } else {
            body.append(0x01)
            body.append(contentsOf: [0xFF, 0xFE])
            for unit in text.utf16 {
                body.append(UInt8(unit & 0xFF))
                body.append(UInt8(unit >> 8))
            }
        }
        return frame(id, body, major: major)
    }

    private static func pictureFrame(_ jpeg: Data, major: UInt8) -> Data {
        var body = Data([0x00])
        body.append(contentsOf: Array("image/jpeg".utf8))
        body.append(contentsOf: [0x00, 0x03, 0x00])
        body.append(jpeg)
        return frame("APIC", body, major: major)
    }
}

// MARK: - FLAC / Vorbis yorumu

enum FlacWriter {
    static func rewrite(source: URL, destination: URL, values: TagValues) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }

        let magic = [UInt8](try input.read(upToCount: 4) ?? Data())
        guard magic == [0x66, 0x4C, 0x61, 0x43] else { throw TagWriteError.unsupported }

        var kept: [(type: UInt8, data: Data)] = []
        var comments: [String] = []
        var vendor = "MG Muzik"
        var last = false

        while !last {
            let h = [UInt8](try input.read(upToCount: 4) ?? Data())
            guard h.count == 4 else { throw TagWriteError.failed("FLAC başlığı okunamadı.") }
            last = (h[0] & 0x80) != 0
            let type = h[0] & 0x7F
            let length = (Int(h[1]) << 16) | (Int(h[2]) << 8) | Int(h[3])
            let data = try input.read(upToCount: length) ?? Data()
            guard data.count == length else { throw TagWriteError.failed("FLAC bloğu okunamadı.") }

            switch type {
            case 1:
                break
            case 4:
                parseVorbis(data, vendor: &vendor, comments: &comments)
            case 6:
                if values.artwork == nil && !values.removeArtwork { kept.append((type, data)) }
            default:
                kept.append((type, data))
            }
        }
        let audioStart = try input.offset()

        let managed: Set<String> = ["TITLE", "ARTIST", "ALBUM"]
        comments.removeAll { entry in
            guard let eq = entry.firstIndex(of: "=") else { return false }
            return managed.contains(entry[entry.startIndex..<eq].uppercased())
        }
        if !values.title.isEmpty { comments.append("TITLE=\(values.title)") }
        if !values.artist.isEmpty { comments.append("ARTIST=\(values.artist)") }
        if !values.album.isEmpty { comments.append("ALBUM=\(values.album)") }

        var blocks = kept
        blocks.append((4, buildVorbis(vendor: vendor, comments: comments)))
        if let art = values.artwork { blocks.append((6, buildPicture(art))) }

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.write(contentsOf: Data([0x66, 0x4C, 0x61, 0x43]))
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            let n = block.data.count
            guard n < (1 << 24) else { throw TagWriteError.failed("Etiket bloğu çok büyük.") }
            let first: UInt8 = (isLast ? 0x80 : 0x00) | block.type
            try output.write(contentsOf: Data([first, UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]))
            try output.write(contentsOf: block.data)
        }

        try input.seek(toOffset: audioStart)
        while true {
            let finished: Bool = try autoreleasepool {
                guard let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty else { return true }
                try output.write(contentsOf: chunk)
                return false
            }
            if finished { break }
        }
    }

    private static func le32(_ bytes: [UInt8], _ at: Int) -> Int {
        Int(bytes[at]) | (Int(bytes[at + 1]) << 8) | (Int(bytes[at + 2]) << 16) | (Int(bytes[at + 3]) << 24)
    }

    private static func parseVorbis(_ data: Data, vendor: inout String, comments: inout [String]) {
        let b = [UInt8](data)
        guard b.count >= 8 else { return }
        var pos = 0
        let vlen = le32(b, pos)
        pos += 4
        guard vlen >= 0, pos + vlen + 4 <= b.count else { return }
        vendor = String(decoding: b[pos..<(pos + vlen)], as: UTF8.self)
        pos += vlen
        let count = le32(b, pos)
        pos += 4
        for _ in 0..<max(0, count) {
            guard pos + 4 <= b.count else { return }
            let len = le32(b, pos)
            pos += 4
            guard len >= 0, pos + len <= b.count else { return }
            comments.append(String(decoding: b[pos..<(pos + len)], as: UTF8.self))
            pos += len
        }
    }

    private static func appendLE32(_ data: inout Data, _ n: Int) {
        data.append(contentsOf: [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)])
    }

    private static func appendBE32(_ data: inout Data, _ n: Int) {
        data.append(contentsOf: [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
    }

    private static func buildVorbis(vendor: String, comments: [String]) -> Data {
        var data = Data()
        let v = Data(vendor.utf8)
        appendLE32(&data, v.count)
        data.append(v)
        appendLE32(&data, comments.count)
        for comment in comments {
            let c = Data(comment.utf8)
            appendLE32(&data, c.count)
            data.append(c)
        }
        return data
    }

    private static func buildPicture(_ jpeg: Data) -> Data {
        let size = UIImage(data: jpeg)?.size ?? .zero
        var data = Data()
        appendBE32(&data, 3)
        let mime = Data("image/jpeg".utf8)
        appendBE32(&data, mime.count)
        data.append(mime)
        appendBE32(&data, 0)
        appendBE32(&data, Int(size.width))
        appendBE32(&data, Int(size.height))
        appendBE32(&data, 24)
        appendBE32(&data, 0)
        appendBE32(&data, jpeg.count)
        data.append(jpeg)
        return data
    }
}

// MARK: - M4A / M4B / MP4

enum MP4Writer {
    static func rewrite(source: URL, destination: URL, ext: String, values: TagValues) async throws {
        let asset = AVURLAsset(url: source)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw TagWriteError.failed("Dışa aktarma başlatılamadı.")
        }
        let fileType: AVFileType = (ext == "mp4") ? .mp4 : .m4a
        guard export.supportedFileTypes.contains(fileType) else { throw TagWriteError.unsupported }

        let existing = (try? await asset.load(.metadata)) ?? []
        var replaced: Set<AVMetadataIdentifier> = [
            .iTunesMetadataSongName, .iTunesMetadataArtist, .iTunesMetadataAlbum
        ]
        if values.artwork != nil || values.removeArtwork { replaced.insert(.iTunesMetadataCoverArt) }

        var items: [AVMetadataItem] = existing.filter { item in
            guard let id = item.identifier else { return true }
            return !replaced.contains(id)
        }

        func textItem(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = id
            item.value = text as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.extendedLanguageTag = "und"
            return item
        }
        if !values.title.isEmpty { items.append(textItem(.iTunesMetadataSongName, values.title)) }
        if !values.artist.isEmpty { items.append(textItem(.iTunesMetadataArtist, values.artist)) }
        if !values.album.isEmpty { items.append(textItem(.iTunesMetadataAlbum, values.album)) }
        if let art = values.artwork {
            let item = AVMutableMetadataItem()
            item.identifier = .iTunesMetadataCoverArt
            item.value = art as NSData
            item.dataType = kCMMetadataBaseDataType_JPEG as String
            item.extendedLanguageTag = "und"
            items.append(item)
        }

        export.outputURL = destination
        export.outputFileType = fileType
        export.metadata = items
        export.shouldOptimizeForNetworkUse = false

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { continuation.resume() }
        }
        guard export.status == .completed else {
            throw TagWriteError.failed("Dosya yazılamadı: \(export.error?.localizedDescription ?? "bilinmeyen hata")")
        }
    }
}
