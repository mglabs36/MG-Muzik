import Foundation
import ActivityKit

/// Uygulama ile widget arasında paylaşılan "şimdi çalıyor" bilgisi.
struct NowPlayingSnapshot: Codable, Equatable {
    var title: String
    var artist: String
    var isPlaying: Bool
    var isFavorite: Bool
    /// Vurgu rengi (0xRRGGBB)
    var color: Int
    var updated: Date

    static let empty = NowPlayingSnapshot(title: "MG Müzik", artist: "Çalan şarkı yok", isPlaying: false, isFavorite: false, color: 0x7D4DFA, updated: .distantPast)
}

enum SharedStore {
    /// SideStore/AltStore yeniden imzalarken grup adını değiştirir ve gerçeğini Info.plist'e yazar.
    static var groupID: String {
        (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first ?? "group.com.mgmuzik.app"
    }

    private static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) }
    static var artworkURL: URL? { folder?.appendingPathComponent("artwork.jpg") }

    static func save(_ snapshot: NowPlayingSnapshot, artwork: Data?) {
        guard let folder else { return }
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: folder.appendingPathComponent("now.json"), options: .atomic)
        }
        if let artworkURL {
            if let artwork { try? artwork.write(to: artworkURL, options: .atomic) } else { try? FileManager.default.removeItem(at: artworkURL) }
        }
    }

    static func load() -> NowPlayingSnapshot {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("now.json")),
              let value = try? JSONDecoder().decode(NowPlayingSnapshot.self, from: data) else { return .empty }
        return value
    }
}

struct MusicActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var isFavorite: Bool
        var color: Int
        /// Çalarken ilerleme çubuğu bu aralıkta kendiliğinden akar.
        var start: Date
        var end: Date
        /// Duraklatılmışken gösterilecek ilerleme (0...1)
        var fraction: Double
    }
}
