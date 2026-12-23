import AppIntents
import Foundation

/// Müzik zaten çalarken kullanılan widget düğmeleri. Uygulamanın sürecinde çalışan komutlardan sonra iOS widget'ı
/// yaklaşık üç saniye yenilemiyor (ölçüldü). Bu komut widget'ın kendi sürecinde çalışır, açık olan uygulamaya
/// (Bu dosya bilerek yalnızca widget hedefindedir; ortak klasörde olsa iOS komutu uygulamada çalıştırabilir.)
/// sinyal gönderir ve yanıtı gelir gelmez biter. Müzik dururken uygulama uykuda olabileceğinden kullanılmaz.
struct QuickCommandIntent: AppIntent {
    static var title: LocalizedStringResource = "Widget Düğmesi"
    static var isDiscoverable = false

    @Parameter(title: "Komut") var command: String

    init() {}
    init(_ kind: QuickCommand) { command = kind.rawValue }

    func perform() async throws -> some IntentResult {
        guard let kind = QuickCommand(rawValue: command) else { return .result() }
        PressLog.press("widget-" + command)
        let before = QuickSignal.answer
        QuickSignal.send(kind)
        for _ in 0..<110 {
            try? await Task.sleep(nanoseconds: 15_000_000)
            if QuickSignal.answer != before { PressLog.note("yanıt geldi"); return .result() }
        }
        PressLog.note("YANIT YOK")
        // Yanıt yoksa uygulama kapanmıştır; widget bundan sonra uygulamayı uyandıran düğmeleri göstersin.
        var state = SharedStore.load()
        state.isPlaying = false
        state.ends = nil
        state.awakeUntil = nil
        SharedStore.save(state)
        return .result()
    }
}
