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

/// Müzik zaten çalarken kullanılan widget düğmeleri. Uygulamanın sürecinde çalışan komutlardan sonra iOS widget'ı
/// yaklaşık üç saniye yenilemiyor (ölçüldü). Bu komut widget'ın kendi sürecinde çalışır, açık olan uygulamaya
/// sinyal gönderir ve yanıtı gelir gelmez biter. Müzik dururken uygulama uykuda olabileceğinden kullanılmaz.
struct QuickCommandIntent: AppIntent {
    static var title: LocalizedStringResource = "Widget Düğmesi"
    static var isDiscoverable = false

    @Parameter(title: "Komut") var command: String

    init() {}
    init(_ kind: QuickCommand) { command = kind.rawValue }

    func perform() async throws -> some IntentResult {
        guard let kind = QuickCommand(rawValue: command) else { return .result() }
        let before = QuickSignal.answer
        QuickSignal.send(kind)
        for _ in 0..<80 {
            try? await Task.sleep(nanoseconds: 15_000_000)
            if QuickSignal.answer != before { return .result() }
        }
        // Yanıt yoksa uygulama kapanmıştır; widget bundan sonra uygulamayı uyandıran düğmeleri göstersin.
        var state = SharedStore.load()
        state.isPlaying = false
        state.ends = nil
        SharedStore.save(state)
        return .result()
    }
}
