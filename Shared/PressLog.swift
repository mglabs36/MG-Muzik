import Foundation

/// Widget'tan şarkı değiştirirken geçen gerçek süreler (Ayarlar → Güncelleme'de görünür).
enum PressLog {
    enum Step: String, CaseIterable {
        case received, written, sound, drawn

        var title: String {
            switch self {
            case .received: return "Uygulama duydu"
            case .written: return "Bilgi yazıldı"
            case .sound: return "Ses başladı"
            case .drawn: return "Widget yenilendi"
            }
        }
    }

    private static func read(_ name: String) -> String? { SharedStore.file("sure-" + name).flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
    private static func write(_ text: String, _ name: String) {
        if let url = SharedStore.file("sure-" + name) { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }

    private static var pressed: (time: Double, route: String)? {
        guard let parts = read("basis")?.split(separator: " "), parts.count == 2, let time = Double(parts[0]) else { return nil }
        return (time, String(parts[1]))
    }

    static func press(_ route: String) {
        write("\(Date().timeIntervalSince1970) \(route)", "basis")
        note("bas " + route)
    }

    /// Son olaylar, saatleriyle (en çok 60 satır). Widget ve uygulama ayrı dosyaya yazar ki birbirini ezmesin.
    static func note(_ text: String) {
        let place = Bundle.main.bundlePath.hasSuffix(".appex") ? "widget" : "uygulama"
        let old = (read("olay-" + place) ?? "").split(separator: "\n").suffix(59).joined(separator: "\n")
        write(old + "\n" + String(format: "%.3f ", Date().timeIntervalSince1970) + text, "olay-" + place)
    }

    static func events(_ count: Int) -> [String] {
        let lines = ["widget", "uygulama"].flatMap { (read("olay-" + $0) ?? "").split(separator: "\n").map(String.init) }.sorted().suffix(count)
        let format = DateFormatter()
        format.dateFormat = "HH:mm:ss.SSS"
        return lines.reversed().compactMap { line in
            guard let gap = line.firstIndex(of: " "), let time = Double(line[..<gap]) else { return nil }
            return format.string(from: Date(timeIntervalSince1970: time)) + line[gap...]
        }
    }

    /// Son basıştan sonraki ilk olay kaydedilir.
    static func mark(_ step: Step) {
        let now = Date().timeIntervalSince1970
        guard let press = pressed, now - press.time < 15, (read(step.rawValue).flatMap(Double.init) ?? 0) < press.time else { return }
        write("\(now)", step.rawValue)
    }

    struct Report {
        let date: Date
        let route: String
        let steps: [(step: Step, ms: Int?)]
    }

    static func report() -> Report? {
        guard let press = pressed else { return nil }
        return Report(date: Date(timeIntervalSince1970: press.time), route: press.route, steps: Step.allCases.map { step in
            let time = read(step.rawValue).flatMap(Double.init) ?? 0
            return (step, time >= press.time ? Int((time - press.time) * 1000) : nil)
        })
    }
}
