import Foundation

enum TagWriteError: LocalizedError {
    case unsupported
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: return "Bu dosyanın biçimi etiket yazmayı desteklemiyor."
        case .failed(let reason): return reason
        }
    }
}

/// Ses dosyasının içine yazılan / içinden okunan bilgiler. Yazarken boş metin = o alanı sil.
struct TagValues: Sendable, Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var genre = ""
    var year = ""
    /// "3" veya "3/12"
    var trackNumber = ""
    /// Yeni kapak (JPEG). nil ise kapağa dokunulmaz.
    var artwork: Data?
    var removeArtwork = false
    /// Düz şarkı sözü. nil ise sözlere dokunulmaz, boş metin sözü siler.
    var lyrics: String?
    /// Yalnızca söz yazılır; diğer bütün etiketler olduğu gibi kalır.
    var onlyLyrics = false
}

/// Dosyanın gerçek biçimi. Uzantıya değil içeriğe bakılır: ".mp3" adlı birçok dosyanın içi aslında M4A'dır.
enum AudioContainer: Equatable {
    case id3
    case mp4
    case flac
    case wav
    case aiff
    case unsupported

    static func detect(_ url: URL) -> AudioContainer {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unsupported }
        defer { try? handle.close() }
        let start = (try? ID3Tag.leadingTagLength(handle)) ?? 0
        guard (try? handle.seek(toOffset: UInt64(start))) != nil,
              let data = try? handle.read(upToCount: 16) else { return .unsupported }
        let b = [UInt8](data)
        guard b.count >= 12 else { return .unsupported }
        let head = String(decoding: b[0..<4], as: UTF8.self)
        let kind = String(decoding: b[8..<12], as: UTF8.self)
        if String(decoding: b[4..<8], as: UTF8.self) == "ftyp" { return start == 0 ? .mp4 : .unsupported }
        if head == "fLaC" { return .flac }
        if head == "RIFF", kind == "WAVE" { return .wav }
        if head == "FORM", kind == "AIFF" || kind == "AIFC" { return .aiff }
        if head == "OggS" || head == "caff" || head.hasPrefix("#!AM") { return .unsupported }
        if b[0] == 0x1A, b[1] == 0x45, b[2] == 0xDF, b[3] == 0xA3 { return .unsupported }
        if b[0] == 0x0B, b[1] == 0x77 { return .unsupported }
        if b[0] == 0xFF, b[1] & 0xE0 == 0xE0 { return .id3 }
        let ext = url.pathExtension.lowercased()
        return ["mp3", "mp2", "aac", "adts"].contains(ext) ? .id3 : .unsupported
    }
}

/// Sistem çözücüleri dosyayı uzantısına göre açar. İçeriği uzantısıyla tutmayan dosyalar için
/// doğru uzantılı, yer kaplamayan bir bağlantı (hard link) üretir.
enum AudioAlias {
    static func url(for url: URL) -> URL {
        let wanted: String
        let ext = url.pathExtension.lowercased()
        switch AudioContainer.detect(url) {
        case .mp4: if ["m4a", "m4b", "mp4", "m4r", "3gp", "3g2", "alac"].contains(ext) { return url }; wanted = "m4a"
        case .flac: if ext == "flac" { return url }; wanted = "flac"
        case .wav: if ["wav", "wave"].contains(ext) { return url }; wanted = "wav"
        case .aiff: if ["aif", "aiff", "aifc"].contains(ext) { return url }; wanted = "aiff"
        case .id3: if ["mp3", "mp2", "aac", "adts"].contains(ext) { return url }; wanted = "mp3"
        case .unsupported: return url
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("alias", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent(UUID().uuidString + "." + wanted)
        do { try FileManager.default.linkItem(at: url, to: link) } catch { return url }
        return link
    }

    /// Açılışta önceki çalıştırmadan kalan bağlantıları temizler.
    static func cleanUp() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("alias"))
    }
}

enum TagIO {
    static func canWrite(_ url: URL) -> Bool {
        AudioContainer.detect(url) != .unsupported
    }

    static func read(_ url: URL) -> TagValues? {
        switch AudioContainer.detect(url) {
        case .id3: return try? ID3File.read(url)
        case .mp4: return try? MP4File.read(url)
        case .flac: return try? FlacFile.read(url)
        case .wav: return try? ChunkFile.read(url, bigEndian: false)
        case .aiff: return try? ChunkFile.read(url, bigEndian: true)
        case .unsupported: return nil
        }
    }

    /// Etiketli yeni kopyayı `destination` konumuna yazar; kaynak dosyaya dokunmaz.
    static func rewrite(source: URL, destination: URL, values: TagValues) throws {
        switch AudioContainer.detect(source) {
        case .id3: try ID3File.rewrite(source: source, destination: destination, values: values)
        case .mp4: try MP4File.rewrite(source: source, destination: destination, values: values)
        case .flac: try FlacFile.rewrite(source: source, destination: destination, values: values)
        case .wav: try ChunkFile.rewrite(source: source, destination: destination, values: values, bigEndian: false)
        case .aiff: try ChunkFile.rewrite(source: source, destination: destination, values: values, bigEndian: true)
        case .unsupported: throw TagWriteError.unsupported
        }
    }
}

// MARK: - Ortak yardımcılar

enum FileCopy {
    static func size(_ handle: FileHandle) throws -> UInt64 {
        let here = try handle.offset()
        let end = try handle.seekToEnd()
        try handle.seek(toOffset: here)
        return end
    }

    static func create(_ url: URL) throws -> FileHandle {
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw TagWriteError.failed("Geçici dosya oluşturulamadı.")
        }
        return try FileHandle(forWritingTo: url)
    }

    static func exact(_ handle: FileHandle, _ count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw TagWriteError.failed("Dosya beklenenden kısa.") }
        return [UInt8](data)
    }

    static func copy(from input: FileHandle, offset: UInt64, length: UInt64, to output: FileHandle) throws {
        try input.seek(toOffset: offset)
        var left = length
        while left > 0 {
            let step = Int(min(left, 1 << 20))
            let got: Int = try autoreleasepool {
                guard let chunk = try input.read(upToCount: step), !chunk.isEmpty else { return 0 }
                try output.write(contentsOf: chunk)
                return chunk.count
            }
            if got == 0 { throw TagWriteError.failed("Dosya beklenenden kısa.") }
            left -= UInt64(got)
        }
    }
}

enum Bytes {
    static func be32(_ b: [UInt8], _ at: Int) -> Int {
        (Int(b[at]) << 24) | (Int(b[at + 1]) << 16) | (Int(b[at + 2]) << 8) | Int(b[at + 3])
    }

    static func be64(_ b: [UInt8], _ at: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(b[at + i]) }
        return v
    }

    static func le32(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at]) | (Int(b[at + 1]) << 8) | (Int(b[at + 2]) << 16) | (Int(b[at + 3]) << 24)
    }

    static func be32(_ n: Int) -> [UInt8] {
        [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
    }

    static func le32(_ n: Int) -> [UInt8] {
        [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)]
    }

    static func be64(_ n: UInt64) -> [UInt8] {
        (0..<8).map { UInt8((n >> UInt64(56 - 8 * $0)) & 0xFF) }
    }

    static func fourCC(_ b: [UInt8], _ at: Int) -> String {
        String(b[at..<(at + 4)].map { Character(UnicodeScalar($0)) })
    }

    static func fourCC(_ s: String) -> [UInt8] {
        s.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
    }

    /// Eski Türkçe etiketler çoğunlukla Windows-1254 ile yazılmıştır.
    static func latin(_ b: ArraySlice<UInt8>) -> String {
        String(data: Data(b), encoding: .windowsCP1254) ?? String(decoding: b, as: UTF8.self)
    }
}

/// "2014-05-02" → "2014"
func yearOnly(_ text: String) -> String {
    if let range = text.range(of: "[0-9]{4}", options: .regularExpression) { return String(text[range]) }
    return ""
}

enum GenreNames {
    static let list = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal",
        "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial",
        "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk",
        "Fusion", "Trance", "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise",
        "Alternative Rock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic",
        "Darkwave", "Techno-Industrial", "Electronic", "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta",
        "Top 40", "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave", "Psychedelic", "Rave", "Showtunes",
        "Trailer", "Lo-Fi", "Tribal", "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock"
    ]

    /// "(17)", "17" ve "(17)Rock" biçimlerini ada çevirir.
    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
            let number = Int(text[text.index(after: text.startIndex)..<close])
            let rest = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if let n = number {
                if !rest.isEmpty { return rest }
                return list.indices.contains(n) ? list[n] : ""
            }
        }
        if let n = Int(text) { text = list.indices.contains(n) ? list[n] : "" }
        return text
    }
}
