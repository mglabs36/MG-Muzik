import Foundation

struct TrashItem: Codable, Identifiable, Equatable {
    var track: Track
    var deletedAt: Date
    var playlistIDs: [UUID]
    var lyrics: String

    var id: UUID { track.id }
    fileprivate var ext: String { (track.fileName as NSString).pathExtension }
    var fileURL: URL { TrashStore.folder.appendingPathComponent(id.uuidString + "." + ext) }
    var artworkURL: URL { TrashStore.folder.appendingPathComponent(id.uuidString + ".kapak") }
    var daysLeft: Int { max(0, TrashStore.keepDays - Int(Date().timeIntervalSince(deletedAt) / 86400)) }
}

/// Son silinenler: şarkı dosyaları 30 gün saklanır.
@MainActor
final class TrashStore: ObservableObject {
    nonisolated static let keepDays = 30
    nonisolated static var folder: URL { Storage.appSupport.appendingPathComponent("Trash", isDirectory: true) }
    private static var file: URL { folder.appendingPathComponent("liste.json") }

    @Published private(set) var items: [TrashItem] = []

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode([TrashItem].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        }
    }

    /// Dosyayı çöpe taşır; taşıyamazsa false döner ve hiçbir şey değişmez.
    func add(_ item: TrashItem) -> Bool {
        let fm = FileManager.default
        try? fm.removeItem(at: item.fileURL)
        guard (try? fm.moveItem(at: item.track.fileURL, to: item.fileURL)) != nil else { return false }
        try? fm.removeItem(at: item.artworkURL)
        try? fm.moveItem(at: item.track.artworkURL, to: item.artworkURL)
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        write()
        return true
    }

    /// Geri yükleme bittikten sonra kaydı düşürür.
    func forget(_ item: TrashItem) {
        items.removeAll { $0.id == item.id }
        write()
    }

    func erase(_ list: [TrashItem]) {
        for item in list {
            try? FileManager.default.removeItem(at: item.fileURL)
            try? FileManager.default.removeItem(at: item.artworkURL)
        }
        let ids = Set(list.map(\.id))
        items.removeAll { ids.contains($0.id) }
        write()
    }

    func purgeOld(now: Date = Date()) {
        let old = items.filter { now.timeIntervalSince($0.deletedAt) > Double(Self.keepDays) * 86400 }
        if !old.isEmpty { erase(old) }
    }

    var size: Int64 {
        items.reduce(0) { $0 + Int64((try? $1.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func write() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: Self.file, options: .atomic) }
    }
}
