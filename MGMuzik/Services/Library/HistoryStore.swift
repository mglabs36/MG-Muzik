import Foundation

struct HistoryEntry: Codable, Equatable {
    let id: UUID
    let date: Date
    let seconds: Double
    let completed: Bool
}

/// Dinleme geçmişi (yalnızca cihazda tutulur).
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    nonisolated private static var file: URL { Storage.appSupport.appendingPathComponent("history.json") }

    init(entries: [HistoryEntry]? = nil) {
        if let entries { self.entries = entries; return }
        if let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            self.entries = saved
        }
    }

    func record(_ event: PlayEvent) {
        entries.append(HistoryEntry(id: event.id, date: Date(), seconds: event.seconds, completed: event.completed))
        write()
    }

    /// Yedekten gelen kayıtları, tekrarları atarak ekler.
    func merge(_ other: [HistoryEntry]) {
        guard !other.isEmpty else { return }
        var seen = Set<String>()
        entries = (entries + other).filter { seen.insert("\($0.id)\(Int($0.date.timeIntervalSince1970))").inserted }.sorted { $0.date < $1.date }
        write()
    }

    private func write() {
        // Yıl özeti için bütün yıl saklanabilsin.
        if entries.count > 45000 { entries.removeFirst(entries.count - 40000) }
        let copy = entries
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: Self.file, options: .atomic) }
        }
    }
}
