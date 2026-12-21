import Foundation
import Combine

/// Şarkı analizlerini arka planda çıkarır ve saklar.
@MainActor
final class AnalysisStore: ObservableObject {
    @Published private(set) var results: [UUID: TrackAnalysis] = [:]
    @Published private(set) var isRunning = false
    let updated = PassthroughSubject<UUID, Never>()

    private var failed = Set<UUID>()
    private var priority: UUID?
    nonisolated private static var file: URL { Storage.appSupport.appendingPathComponent("analysis.json") }

    init() {
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode([String: TrackAnalysis].self, from: data) else { return }
        for (key, value) in saved where value.version == TrackAnalysis.currentVersion {
            if let id = UUID(uuidString: key) { results[id] = value }
        }
    }

    func pendingCount(_ tracks: [Track]) -> Int {
        tracks.filter { needs($0) }.count
    }

    private func needs(_ track: Track) -> Bool {
        results[track.id] == nil && !track.isLongForm && !failed.contains(track.id)
    }

    /// Çalan ve sıradaki şarkı öne alınır ki geçişe hazır olsun.
    func prioritize(_ ids: [UUID]) {
        priority = ids.first { results[$0] == nil && !failed.contains($0) }
    }

    func run(_ source: @escaping () -> [Track]) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        var unsaved = 0
        while true {
            let tracks = source()
            let urgent = priority.flatMap { id in tracks.first { $0.id == id && needs($0) } }
            guard let next = urgent ?? tracks.first(where: { needs($0) }) else { break }
            let url = next.fileURL
            let result = await Task.detached(priority: .utility) { await TrackAnalyzer.analyze(url) }.value
            if let result {
                results[next.id] = result
                updated.send(next.id)
                unsaved += 1
            } else {
                failed.insert(next.id)
            }
            if unsaved >= 10 { save(); unsaved = 0 }
        }
        if unsaved > 0 { save() }
    }

    func save() {
        let copy = Dictionary(uniqueKeysWithValues: results.map { ($0.key.uuidString, $0.value) })
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: Self.file, options: .atomic) }
        }
    }

    /// Albümün ortalama ses yüksekliği (güç ortalaması).
    func albumLoudness(_ tracks: [Track]) -> Double? {
        let values = tracks.compactMap { results[$0.id] }
        guard !values.isEmpty else { return nil }
        let power = values.reduce(0.0) { $0 + pow(10, $1.loudness / 10) * $1.duration }
        let time = values.reduce(0.0) { $0 + $1.duration }
        return time > 0 ? 10 * log10(power / time) : nil
    }
}
