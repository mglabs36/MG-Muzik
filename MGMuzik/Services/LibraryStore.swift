import Foundation
import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var isImporting = false
    @Published var errorMessage: String?
    @Published private(set) var isAnalyzing = false
    /// Bir şarkının ses seviyesi ölçüldüğünde yayınlanır.
    let loudnessUpdated = PassthroughSubject<Track, Never>()

    private struct LibraryData: Codable {
        var tracks: [Track]
        var playlists: [Playlist]
    }

    init() {
        Storage.prepare()
        load()
    }

    // MARK: - Türetilmiş listeler

    var albums: [Album] {
        let groups = Dictionary(grouping: tracks, by: { $0.album })
        return groups.map { entry -> Album in
            let sorted = entry.value.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            let artists = Set(entry.value.map { $0.artist })
            let artist = artists.count == 1 ? (artists.first ?? "") : "Çeşitli Sanatçılar"
            return Album(id: entry.key, name: entry.key, artist: artist, tracks: sorted)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var artists: [Artist] {
        let groups = Dictionary(grouping: tracks, by: { $0.artist })
        return groups.map { entry -> Artist in
            let sorted = entry.value.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return Artist(id: entry.key, name: entry.key, tracks: sorted)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var favorites: [Track] {
        tracks.filter { $0.isFavorite }
    }

    var recentlyAdded: [Track] {
        Array(tracks.sorted { $0.addedAt > $1.addedAt }.prefix(15))
    }

    var recentlyPlayed: [Track] {
        let played = tracks.filter { $0.lastPlayedAt != nil }
        let sorted = played.sorted {
            ($0.lastPlayedAt ?? Date.distantPast) > ($1.lastPlayedAt ?? Date.distantPast)
        }
        return Array(sorted.prefix(15))
    }

    var mostPlayed: [Track] {
        let played = tracks.filter { $0.playCount > 0 }
        return Array(played.sorted { $0.playCount > $1.playCount }.prefix(15))
    }

    func tracks(in playlist: Playlist) -> [Track] {
        var lookup: [UUID: Track] = [:]
        for track in tracks { lookup[track.id] = track }
        return playlist.trackIDs.compactMap { lookup[$0] }
    }

    func storageUsed() -> Int64 {
        var total: Int64 = 0
        for track in tracks {
            let size = (try? track.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }

    // MARK: - Kalıcılık

    private func load() {
        guard let data = try? Data(contentsOf: Storage.libraryFile),
              let decoded = try? JSONDecoder().decode(LibraryData.self, from: data) else { return }
        tracks = decoded.tracks.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        playlists = decoded.playlists
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(LibraryData(tracks: tracks, playlists: playlists))
            try data.write(to: Storage.libraryFile, options: .atomic)
        } catch {
            errorMessage = "Kitaplık kaydedilemedi."
        }
    }

    // MARK: - İçe aktarma

    func importFiles(_ urls: [URL]) async {
        isImporting = true
        defer { isImporting = false }
        var failed = 0

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let dest = Storage.musicDirectory.appendingPathComponent(url.lastPathComponent)

            // Söz dosyaları (.lrc) şarkıyla aynı adla Music klasörüne kopyalanır.
            if url.pathExtension.lowercased() == "lrc" {
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.copyItem(at: url, to: dest)) == nil { failed += 1 }
                continue
            }

            if FileManager.default.fileExists(atPath: dest.path) { continue }

            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: url, to: dest)
                }.value
                if let track = await makeTrack(fileName: dest.lastPathComponent) {
                    tracks.append(track)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                    failed += 1
                }
            } catch {
                failed += 1
            }
        }

        save()
        if failed > 0 {
            errorMessage = "\(failed) dosya eklenemedi. Desteklenen bir ses dosyası olduğundan emin ol."
        }
    }

    /// Music klasörünü tarar: yeni dosyaları ekler, silinenleri kaldırır.
    func scanMusicFolder() async {
        let fm = FileManager.default
        var changed = false

        let before = tracks.count
        tracks.removeAll { !fm.fileExists(atPath: $0.fileURL.path) }
        if tracks.count != before { changed = true }

        let known = Set(tracks.map { $0.fileName })
        let files = (try? fm.contentsOfDirectory(atPath: Storage.musicDirectory.path)) ?? []
        for file in files.sorted() where !known.contains(file) {
            let ext = (file as NSString).pathExtension.lowercased()
            guard Storage.audioExtensions.contains(ext) else { continue }
            if let track = await makeTrack(fileName: file) {
                tracks.append(track)
                changed = true
            }
        }
        if changed {
            let valid = Set(tracks.map { $0.id })
            for index in playlists.indices {
                playlists[index].trackIDs.removeAll { !valid.contains($0) }
            }
            save()
        }
    }

    // MARK: - Şarkı işlemleri

    func delete(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == track.id }
        }
        try? FileManager.default.removeItem(at: track.fileURL)
        try? FileManager.default.removeItem(at: track.artworkURL)
        ArtworkCache.remove(track)
        save()
    }

    func toggleFavorite(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index].isFavorite.toggle()
        save()
    }

    func recordPlay(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].playCount += 1
        tracks[index].lastPlayedAt = Date()
        save()
    }

    func addListening(_ id: UUID, seconds: Double) {
        guard seconds > 0, let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].listenedSeconds += seconds
        save()
    }

    // MARK: - Şarkı bilgilerini düzenleme

    func updateTrack(_ track: Track, title: String, artist: String, album: String) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        func clean(_ s: String, fallback: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? fallback : t
        }
        tracks[index].title = clean(title, fallback: tracks[index].title)
        tracks[index].artist = clean(artist, fallback: "Bilinmeyen Sanatçı")
        tracks[index].album = clean(album, fallback: "Bilinmeyen Albüm")
        save()
    }

    func setArtwork(for track: Track, imageData: Data) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }),
              let jpeg = Self.downsizedJPEG(from: imageData) else { return }
        if (try? jpeg.write(to: track.artworkURL)) != nil {
            tracks[index].hasArtwork = true
            ArtworkCache.remove(track)
            save()
        }
    }

    func removeArtwork(for track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        try? FileManager.default.removeItem(at: track.artworkURL)
        tracks[index].hasArtwork = false
        ArtworkCache.remove(track)
        save()
    }

    // MARK: - Ses seviyesi ölçümü

    /// Ölçülmesi gereken (uzun kayıt olmayan) şarkı sayısı.
    var pendingLoudnessCount: Int {
        tracks.filter { $0.loudnessDB == nil && !$0.isLongForm }.count
    }

    /// Ölçülmemiş şarkıları arka planda tek tek ölçer.
    func analyzeLoudnessIfNeeded() async {
        guard !isAnalyzing else { return }
        isAnalyzing = true
        defer { isAnalyzing = false }

        var sinceSave = 0
        while let next = tracks.first(where: { $0.loudnessDB == nil && !$0.isLongForm }) {
            let id = next.id
            let url = next.fileURL
            let measured = await Task.detached(priority: .utility) {
                await LoudnessAnalyzer.rmsDB(url: url)
            }.value
            guard let index = tracks.firstIndex(where: { $0.id == id }) else { continue }
            // Ölçülemeyen dosyaya tekrar tekrar denememek için nötr bir değer yazılır.
            tracks[index].loudnessDB = measured ?? -18
            loudnessUpdated.send(tracks[index])
            sinceSave += 1
            if sinceSave >= 5 {
                save()
                sinceSave = 0
            }
        }
        if sinceSave > 0 { save() }
    }

    // MARK: - Çift kopya bulma

    private nonisolated static func normalizedKey(_ text: String) -> String {
        var t = text.lowercased()
        if let range = t.range(of: "\\s*\\(\\d+\\)\\s*$", options: .regularExpression) {
            t.removeSubrange(range)
        }
        t = t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private nonisolated func fileSize(_ track: Track) -> Int {
        (try? track.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// Aynı şarkı olma ihtimali yüksek grupları döndürür.
    func findDuplicates() -> [[Track]] {
        var groups: [[Track]] = []
        var used = Set<UUID>()

        func flush(_ cluster: [Track]) {
            guard cluster.count > 1 else { return }
            groups.append(cluster)
            for t in cluster { used.insert(t.id) }
        }

        // 1) Aynı başlık + sanatçı, süre farkı en fazla 3 sn
        let byName = Dictionary(grouping: tracks) {
            Self.normalizedKey($0.title) + "|" + Self.normalizedKey($0.artist)
        }
        for (_, list) in byName where list.count > 1 {
            var cluster: [Track] = []
            for t in list.sorted(by: { $0.duration < $1.duration }) {
                if let last = cluster.last, abs(t.duration - last.duration) > 3 {
                    flush(cluster)
                    cluster = []
                }
                cluster.append(t)
            }
            flush(cluster)
        }

        // 2) Dosya boyutu ve süresi aynı olanlar (adı farklı olsa bile)
        let rest = tracks.filter { !used.contains($0.id) }
        let bySize = Dictionary(grouping: rest) { "\(fileSize($0))|\(Int($0.duration.rounded()))" }
        for (key, list) in bySize where list.count > 1 && !key.hasPrefix("0|") {
            flush(list)
        }

        return groups.sorted {
            ($0.first?.title ?? "").localizedCaseInsensitiveCompare($1.first?.title ?? "") == .orderedAscending
        }
    }

    /// Korunması en uygun kopya: kapaklı, büyük dosyalı, eski olan.
    func suggestedKeeper(in group: [Track]) -> Track? {
        group.max { a, b in
            func score(_ t: Track) -> Double {
                var v = Double(fileSize(t)) / 1_000_000
                if t.hasArtwork { v += 5 }
                if t.isFavorite { v += 2 }
                v += Double(t.playCount) * 0.1
                return v
            }
            let sa = score(a), sb = score(b)
            if sa != sb { return sa < sb }
            return a.addedAt > b.addedAt
        }
    }

    /// Kopyaları siler; favori, dinleme sayısı, çalma listesi ve sözleri korunan şarkıya aktarır.
    func mergeDuplicates(keeper: Track, removing extras: [Track]) {
        for extra in extras where extra.id != keeper.id {
            guard let keepIndex = tracks.firstIndex(where: { $0.id == keeper.id }) else { break }
            guard let old = tracks.first(where: { $0.id == extra.id }) else { continue }
            tracks[keepIndex].playCount += old.playCount
            tracks[keepIndex].listenedSeconds += old.listenedSeconds
            if old.isFavorite { tracks[keepIndex].isFavorite = true }
            if let date = old.lastPlayedAt {
                if let current = tracks[keepIndex].lastPlayedAt {
                    tracks[keepIndex].lastPlayedAt = max(current, date)
                } else {
                    tracks[keepIndex].lastPlayedAt = date
                }
            }
            // Çalma listelerinde yerini al
            for pi in playlists.indices {
                guard let at = playlists[pi].trackIDs.firstIndex(of: old.id) else { continue }
                if playlists[pi].trackIDs.contains(keeper.id) {
                    playlists[pi].trackIDs.remove(at: at)
                } else {
                    playlists[pi].trackIDs[at] = keeper.id
                }
            }
            // Eksik olan söz / kapak varsa aktar
            if LyricsStore.raw(for: tracks[keepIndex]).isEmpty {
                let text = LyricsStore.raw(for: old)
                if !text.isEmpty { LyricsStore.store(text, trackID: keeper.id) }
            }
            if !tracks[keepIndex].hasArtwork, old.hasArtwork,
               (try? FileManager.default.copyItem(at: old.artworkURL, to: tracks[keepIndex].artworkURL)) != nil {
                tracks[keepIndex].hasArtwork = true
                ArtworkCache.remove(tracks[keepIndex])
            }
            delete(old)
        }
        save()
    }

    // MARK: - Yedekleme

    /// Kitaplık bilgilerini (favoriler, çalma listeleri, istatistikler) bir JSON dosyasına yazar.
    func makeBackupFile() -> URL? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(LibraryData(tracks: tracks, playlists: playlists)) else {
            errorMessage = "Yedek oluşturulamadı."
            return nil
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MG-Muzik-Yedek.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            errorMessage = "Yedek dosyası yazılamadı."
            return nil
        }
    }

    /// Yedekteki bilgileri, dosya adı eşleşen şarkılara uygular.
    func restoreBackup(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url),
              let backup = try? JSONDecoder().decode(LibraryData.self, from: data) else {
            errorMessage = "Yedek dosyası okunamadı."
            return
        }

        var idMap: [UUID: UUID] = [:]
        var matched = 0
        for old in backup.tracks {
            guard let index = tracks.firstIndex(where: { $0.fileName == old.fileName }) else { continue }
            idMap[old.id] = tracks[index].id
            tracks[index].title = old.title
            tracks[index].artist = old.artist
            tracks[index].album = old.album
            tracks[index].isFavorite = old.isFavorite
            tracks[index].playCount = old.playCount
            tracks[index].lastPlayedAt = old.lastPlayedAt
            tracks[index].listenedSeconds = old.listenedSeconds
            matched += 1
        }

        for old in backup.playlists {
            let mapped = old.trackIDs.compactMap { idMap[$0] }
            if let index = playlists.firstIndex(where: { $0.name == old.name }) {
                for id in mapped where !playlists[index].trackIDs.contains(id) {
                    playlists[index].trackIDs.append(id)
                }
            } else {
                playlists.append(Playlist(id: UUID(), name: old.name, trackIDs: mapped, createdAt: old.createdAt))
            }
        }

        save()
        errorMessage = "Yedek geri yüklendi. \(matched) şarkı eşleşti."
    }

    // MARK: - Çalma listeleri

    @discardableResult
    func createPlaylist(named name: String) -> Playlist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let playlist = Playlist(id: UUID(), name: trimmed, trackIDs: [], createdAt: Date())
        playlists.append(playlist)
        save()
        return playlist
    }

    func renamePlaylist(_ playlist: Playlist, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].name = trimmed
        save()
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        save()
    }

    func add(_ track: Track, to playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        if !playlists[index].trackIDs.contains(track.id) {
            playlists[index].trackIDs.append(track.id)
            save()
        }
    }

    func remove(_ track: Track, from playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].trackIDs.removeAll { $0 == track.id }
        save()
    }

    func moveTracks(in playlist: Playlist, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].trackIDs.move(fromOffsets: source, toOffset: destination)
        save()
    }

    // MARK: - Metadata

    private func makeTrack(fileName: String) async -> Track? {
        let url = Storage.musicDirectory.appendingPathComponent(fileName)
        let asset = AVURLAsset(url: url)

        if let playable = try? await asset.load(.isPlayable), !playable { return nil }

        var seconds = 0.0
        if let time = try? await asset.load(.duration) {
            let s = CMTimeGetSeconds(time)
            if s.isFinite { seconds = s }
        }

        var title: String?
        var artist: String?
        var album: String?
        var artworkData: Data?
        var lyricsText: String?

        if let allItems = try? await asset.load(.metadata) {
            for item in allItems {
                let identifier = item.identifier
                if identifier == AVMetadataIdentifier.id3MetadataUnsynchronizedLyric
                    || identifier == AVMetadataIdentifier.iTunesMetadataLyrics {
                    if let text = try? await item.load(.stringValue), !text.isEmpty {
                        lyricsText = text
                    }
                }
            }
        }

        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    title = try? await item.load(.stringValue)
                case .commonKeyArtist:
                    artist = try? await item.load(.stringValue)
                case .commonKeyAlbumName:
                    album = try? await item.load(.stringValue)
                case .commonKeyArtwork:
                    artworkData = try? await item.load(.dataValue)
                default:
                    break
                }
            }
        }

        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty ?? true) ? nil : t
        }

        let id = UUID()
        var hasArtwork = false
        if let data = artworkData, let jpeg = Self.downsizedJPEG(from: data) {
            let artURL = Storage.artworkDirectory.appendingPathComponent("\(id.uuidString).jpg")
            if (try? jpeg.write(to: artURL)) != nil { hasArtwork = true }
        }

        if let text = lyricsText, !LyricsStore.hasSidecar(fileName: fileName) {
            LyricsStore.store(text, trackID: id)
        }

        return Track(
            id: id,
            title: clean(title) ?? (fileName as NSString).deletingPathExtension,
            artist: clean(artist) ?? "Bilinmeyen Sanatçı",
            album: clean(album) ?? "Bilinmeyen Albüm",
            fileName: fileName,
            duration: seconds,
            hasArtwork: hasArtwork,
            isFavorite: false,
            addedAt: Date(),
            playCount: 0,
            lastPlayedAt: nil,
            listenedSeconds: 0
        )
    }

    nonisolated static func downsizedJPEG(from data: Data, maxSide: CGFloat = 800) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.jpegData(withCompressionQuality: 0.85) { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
