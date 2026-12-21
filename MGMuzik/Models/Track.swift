import Foundation

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    /// Documents/Music klasöründeki dosya adı (yol değil, ad saklanır).
    var fileName: String
    var duration: Double
    var hasArtwork: Bool
    var isFavorite: Bool
    var addedAt: Date
    var playCount: Int
    var lastPlayedAt: Date?
    /// Bu şarkıyı toplam kaç saniye dinlediğin.
    var listenedSeconds: Double
    /// Ölçülen ortalama ses seviyesi (dBFS, RMS). Ses eşitleme için.
    var loudnessDB: Double?

    enum CodingKeys: String, CodingKey {
        case id, title, artist, album, fileName, duration, hasArtwork
        case isFavorite, addedAt, playCount, lastPlayedAt, listenedSeconds, loudnessDB
    }

    var fileURL: URL {
        Storage.musicDirectory.appendingPathComponent(fileName)
    }

    var artworkURL: URL {
        Storage.artworkDirectory.appendingPathComponent("\(id.uuidString).jpg")
    }

    /// 30 dakikadan uzun kayıtlar veya .m4b dosyaları (sesli kitap, podcast).
    var isLongForm: Bool {
        duration > 1800 || fileName.lowercased().hasSuffix(".m4b")
    }
}

extension Track {
    /// Eski sürümlerde kaydedilmiş kitaplıklarla uyumlu çözümleme.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decode(String.self, forKey: .artist)
        album = try c.decode(String.self, forKey: .album)
        fileName = try c.decode(String.self, forKey: .fileName)
        duration = try c.decode(Double.self, forKey: .duration)
        hasArtwork = try c.decodeIfPresent(Bool.self, forKey: .hasArtwork) ?? false
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        lastPlayedAt = try c.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        listenedSeconds = try c.decodeIfPresent(Double.self, forKey: .listenedSeconds) ?? 0
        loudnessDB = try c.decodeIfPresent(Double.self, forKey: .loudnessDB)
    }
}
