import Foundation

enum QuickCommand: String, CaseIterable {
    /// `toggle`: widget yeniden çizilmeden gelen ikinci basış eski düğmeye denk gelir; sabit oynat/durdur emri o zaman boşa giderdi.
    case next, previous, toggle, favorite
}

/// Widget ile çalan uygulama arasında anlık haberleşme (sistem genelindeki Darwin bildirimleri).
enum QuickSignal {
    // Aynı telefonda iki kurulum varsa yalnızca kendi uygulaması duysun diye grup adı eklenir.
    private static func name(_ command: QuickCommand) -> String { SharedStore.groupID + ".komut." + command.rawValue }

    private static var answerFile: URL? { SharedStore.file("yanit") }

    /// Uygulamanın son yanıtı; her komuttan sonra değişir.
    static var answer: String { answerFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }

    static func send(_ command: QuickCommand) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name(command) as CFString), nil, nil, true)
    }

    /// `started`: ses istendiyse gerçekten başladı mı
    static func confirm(started: Bool = true) {
        if let answerFile { try? ((started ? "tamam " : "olmadi ") + UUID().uuidString).write(to: answerFile, atomically: true, encoding: .utf8) }
    }

    /// iOS bu telefonda sinyalle ses başlatmaya izin vermiyorsa bir daha denenmez, uygulamayı uyandıran düğme kullanılır.
    static var canStart: Bool {
        get { SharedStore.file("sinyalle-baslamaz").map { !FileManager.default.fileExists(atPath: $0.path) } ?? false }
        set {
            guard let url = SharedStore.file("sinyalle-baslamaz") else { return }
            if newValue { try? FileManager.default.removeItem(at: url) } else { try? Data().write(to: url) }
        }
    }

    @MainActor private static var handler: ((QuickCommand) -> Void)?

    @MainActor
    static func listen(_ handler: @escaping @MainActor (QuickCommand) -> Void) {
        self.handler = handler
        for command in QuickCommand.allCases {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
                guard let raw = (name?.rawValue as String?)?.split(separator: ".").last, let command = QuickCommand(rawValue: String(raw)) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { QuickSignal.handler?(command) } }
            }, name(command) as CFString, nil, .deliverImmediately)
        }
    }
}
