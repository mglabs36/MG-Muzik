import AppIntents
import Foundation

enum PlaybackCommand {
    case toggle, next, previous, favorite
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
