import AppIntents
import Foundation

enum PlaybackCommand {
    case toggle, next, previous, favorite, shuffleAll
    case setPlaying(Bool)
    case playlist(String)
}

/// Widget ve Canlı Etkinlik düğmeleri uygulama sürecinde çalışır; uygulama açılırken bu kancayı kurar.
@MainActor
enum PlaybackBridge {
    static var handler: ((PlaybackCommand) async -> Void)?
}

struct TogglePlaybackIntent: AudioPlaybackIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Oynat / Duraklat"
    static var description = IntentDescription("Müziği oynatır veya duraklatır.")

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.toggle)
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Sonraki Şarkı"

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.next)
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Önceki Şarkı"

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.previous)
        return .result()
    }
}

struct FavoriteTrackIntent: AudioPlaybackIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Bu Şarkıyı Beğen"
    static var description = IntentDescription("Çalan şarkıyı favorilere ekler veya çıkarır.")

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.favorite)
        return .result()
    }
}

/// Denetim Merkezi'ndeki oynat düğmesi.
struct SetPlayingIntent: SetValueIntent, AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Oynatmayı Aç / Kapat"
    static var isDiscoverable = false

    @Parameter(title: "Çalıyor") var value: Bool

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.setPlaying(value))
        return .result()
    }
}

struct ShuffleAllIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Tümünü Karışık Çal"
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.shuffleAll)
        return .result()
    }
}

/// Büyük widget'taki liste düğmeleri.
struct PlayListButtonIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Widget Listesini Çal"
    static var isDiscoverable = false

    @Parameter(title: "Liste") var list: String

    init() {}
    init(list: String) { self.list = list }

    func perform() async throws -> some IntentResult {
        await PlaybackBridge.handler?(.playlist(list))
        return .result()
    }
}

/// Müzik zaten çalarken kullanılan widget düğmeleri. AudioPlaybackIntent'ten sonra iOS, sesin başlaması için
/// yaklaşık üç saniye bekliyor ve widget'ı o süre boyunca yenilemiyor; bu tür beklemeden biter.
/// Ses başlatmaya yetkisi olmadığından müzik dururken AudioPlaybackIntent'ler kullanılır.
struct QuickCommandIntent: LiveActivityIntent {
    enum Kind: String { case next, previous, pause, favorite }

    static var title: LocalizedStringResource = "Widget Düğmesi"
    static var isDiscoverable = false

    @Parameter(title: "Komut") var command: String

    init() {}
    init(_ kind: Kind) { command = kind.rawValue }

    func perform() async throws -> some IntentResult {
        switch Kind(rawValue: command) {
        case .next: await PlaybackBridge.handler?(.next)
        case .previous: await PlaybackBridge.handler?(.previous)
        case .pause: await PlaybackBridge.handler?(.setPlaying(false))
        case .favorite: await PlaybackBridge.handler?(.favorite)
        case nil: break
        }
        return .result()
    }
}
