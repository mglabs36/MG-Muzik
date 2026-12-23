import Foundation
import ActivityKit

/// Widget'ta gösterilen tek şarkı.
struct SharedTrack: Codable, Equatable {
    var id: String
    var title: String
    var artist: String
    var isFavorite: Bool
    /// Vurgu rengi (0xRRGGBB)
    var color: Int
    var duration: Double
}

struct SharedList: Codable, Equatable {
    var id: String
    var name: String
}

/// Uygulama ile widget arasında paylaşılan "şimdi çalıyor" bilgisi.
struct NowPlayingSnapshot: Codable, Equatable {
    var track: SharedTrack?
    var isPlaying = false
    /// Çalan şarkının biteceği an; widget o anda sıradakine kendiliğinden geçer.
    var ends: Date?
    /// Müzik dururken uygulamanın bu ana dek uyanık kalacağı bilinir; o süre içinde hızlı düğmeler kullanılır.
    var awakeUntil: Date?
    var next: [SharedTrack] = []
    var lists: [SharedList] = []

    static let empty = NowPlayingSnapshot()
    static let defaultColor = 0x7D4DFA

    /// Uygulama şu an sinyal duyabilir mi
    var isAwake: Bool { isPlaying || awakeUntil != nil }

    var title: String { track?.title ?? "Çalan şarkı yok" }
    var artist: String { track?.artist ?? "Oynat'a dokun, karışık çalsın" }
    var color: Int { track?.color ?? Self.defaultColor }

    /// Sonraki düğmesine basılınca görünecek hâl.
    var advanced: NowPlayingSnapshot? {
        guard let following = next.first else { return nil }
        var state = self
        state.track = following
        state.next.removeFirst()
        state.isPlaying = true
        return state
    }

    /// Şu andan başlayarak, sıradaki şarkılara geçiş anlarıyla birlikte görünümler.
    func timeline(from now: Date) -> [(date: Date, state: NowPlayingSnapshot)] {
        var out = [(date: now, state: self)]
        if !isPlaying, let awakeUntil {
            var asleep = self
            asleep.awakeUntil = nil
            if awakeUntil <= now { out[0].state = asleep } else { out.append((awakeUntil, asleep)) }
            return out
        }
        guard isPlaying, let ends else { return out }
        var state = self, moment = ends
        while let following = state.next.first {
            state.track = following
            state.next.removeFirst()
            let at = moment
            moment = moment.addingTimeInterval(max(1, following.duration))
            state.ends = moment
            if at <= now { out[0].state = state } else { out.append((at, state)) }
        }
        return out
    }
}

enum SharedStore {
    static let widgetKind = "NowPlaying"

    /// SideStore/AltStore yeniden imzalarken grup adını değiştirir ve gerçeğini Info.plist'e yazar.
    static var groupID: String {
        (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first ?? "group.com.mgmuzik.app"
    }

    private static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) }

    static func file(_ name: String) -> URL? { folder?.appendingPathComponent(name) }
    static func artworkURL(_ id: String) -> URL? { folder?.appendingPathComponent("kapak-\(id).jpg") }

    static func save(_ snapshot: NowPlayingSnapshot) {
        guard let folder, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: folder.appendingPathComponent("now.json"), options: .atomic)
    }

    /// Artık gösterilmeyen şarkıların kapaklarını siler.
    static func keepArtwork(of ids: Set<String>) {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for file in files where file.hasPrefix("kapak-") && !ids.contains(String(file.dropFirst(6).dropLast(4))) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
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
        var trackID: String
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
