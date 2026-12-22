import Foundation

struct Playlist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var createdAt: Date
    /// Özel kapağın eklendiği an; kapak yoksa nil.
    var coverStamp: Double?

    var coverURL: URL { Storage.artworkDirectory.appendingPathComponent("liste-\(id.uuidString).jpg") }
}

struct Album: Identifiable, Hashable {
    let id: String
    let name: String
    let artist: String
    let tracks: [Track]

    var artworkTrack: Track? {
        tracks.first(where: { $0.hasArtwork }) ?? tracks.first
    }
}

struct Artist: Identifiable, Hashable {
    let id: String
    let name: String
    let tracks: [Track]

    var artworkTrack: Track? {
        tracks.first(where: { $0.hasArtwork }) ?? tracks.first
    }
}
