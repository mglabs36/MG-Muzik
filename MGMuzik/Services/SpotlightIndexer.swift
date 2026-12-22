import Combine
import CoreSpotlight
import CryptoKit
import Foundation

/// iPhone aramasında (ana ekranda aşağı çekince) şarkı, sanatçı ve listeleri gösterir.
@MainActor
final class SpotlightIndexer {
    private var cancellable: AnyCancellable?
    private let key = "mg.spotlight.signature"

    func start(_ app: AppModel) {
        guard cancellable == nil, CSSearchableIndex.isIndexingAvailable() else { return }
        cancellable = app.library.$tracks.map { _ in () }.merge(with: app.library.$playlists.map { _ in () })
            .debounce(for: .seconds(4), scheduler: DispatchQueue.main)
            // Dinleme sayacı gibi aramayı etkilemeyen değişiklikler atlanır.
            .compactMap { [weak app] _ in app.map { a in
                var hash = Hasher()
                for t in a.library.tracks { hash.combine(t.id); hash.combine(t.title); hash.combine(t.artist); hash.combine(t.album); hash.combine(t.hasArtwork) }
                for l in a.library.playlists { hash.combine(l.name); hash.combine(l.trackIDs.count) }
                return hash.finalize()
            } }
            .removeDuplicates()
            .sink { [weak self, weak app] _ in if let app { self?.update(app.library) } }
    }

    private func update(_ library: LibraryStore) {
        struct Row: Sendable { let id, title, detail: String; let art: URL?; let duration: Double? }
        var rows = library.tracks.map {
            Row(id: SiriPick.song($0.id).id, title: $0.title, detail: $0.hasKnownAlbum ? "\($0.artist) • \($0.album)" : $0.artist,
                art: $0.hasArtwork ? $0.artworkURL : nil, duration: $0.duration)
        }
        rows += library.artists.filter { $0.tracks[0].hasKnownArtist }.map {
            Row(id: SiriPick.artist($0.id).id, title: $0.name, detail: "Sanatçı • \($0.tracks.count) şarkı", art: $0.artworkTrack?.artworkURL, duration: nil)
        }
        rows += library.playlists.map {
            Row(id: SiriPick.playlist($0.id).id, title: $0.name, detail: "Çalma listesi • \($0.trackIDs.count) şarkı", art: nil, duration: nil)
        }
        let all = rows, key = key
        Task.detached(priority: .utility) {
            let text = all.map { "\($0.id)|\($0.title)|\($0.detail)|\($0.art != nil)" }.joined(separator: "\n")
            let signature = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            guard UserDefaults.standard.string(forKey: key) != signature else { return }
            let index = CSSearchableIndex.default()
            try? await index.deleteAllSearchableItems()
            for start in stride(from: 0, to: all.count, by: 200) {
                let items = all[start..<min(all.count, start + 200)].map { row in
                    let info = CSSearchableItemAttributeSet(contentType: .audio)
                    info.title = row.title
                    info.contentDescription = row.detail
                    info.thumbnailURL = row.art
                    if let seconds = row.duration { info.duration = NSNumber(value: seconds) }
                    let item = CSSearchableItem(uniqueIdentifier: row.id, domainIdentifier: "muzik", attributeSet: info)
                    item.expirationDate = .distantFuture
                    return item
                }
                do { try await index.indexSearchableItems(items) } catch { return }
            }
            UserDefaults.standard.set(signature, forKey: key)
        }
    }
}
