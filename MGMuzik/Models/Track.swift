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

    var fileURL: URL {
        Storage.musicDirectory.appendingPathComponent(fileName)
    }

    var artworkURL: URL {
        Storage.artworkDirectory.appendingPathComponent("\(id.uuidString).jpg")
    }
}
