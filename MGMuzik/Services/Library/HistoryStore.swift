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
        if entries.count > 6000 { entries.removeFirst(entries.count - 5000) }
        let copy = entries
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: Self.file, options: .atomic) }
        }
    }
}
