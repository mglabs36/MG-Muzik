import Foundation
import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor
final class LibraryStore: ObservableObject {
    @Published var tracks: [Track] = [] {
        didSet { indexByID = [:]; cache = Cache() }
    }
    @Published var playlists: [Playlist] = []
    @Published private(set) var isImporting = false
    @Published var errorMessage: String?
    /// Bir şarkının bilgileri değiştiğinde yayınlanır.
    let trackChanged = PassthroughSubject<Track, Never>()
    let artworkChanged = PassthroughSubject<UUID, Never>()
    let trash = TrashStore()
    /// Açılışta yerinde bulunamayan şarkılar; başka klasöre taşınmış olabilir, tarama karar verir.
    private var missing: [Track] = []
    private var isScanning = false
    private var rescanRequested = false
    private var saveScheduled = false
    private var indexByID: [UUID: Int] = [:]
    private let writer = DispatchQueue(label: "mg.library.save", qos: .utility)

    private struct LibraryData: Codable {
        var tracks: [Track]
        var playlists: [Playlist]
    }

    init() {
        Storage.prepare()
        load()
    }

    // MARK: - Türetilmiş listeler

    /// Ekranlar bu listeleri her çizimde ister. Sonuç, şarkılar değişene dek saklanır.
    private struct Cache {
        var albums: [Album]?
        var artists: [Artist]?
        var added: [Track]?
        var played: [Track]?
        var most: [Track]?
    }
    private var cache = Cache()

    /// Dinleme sayısı gibi değişikliklerde sıra aynı kalır: yavaş sıralama yinelenmez, yalnızca içerik tazelenir.
    private var layoutKey = 0
    private var albumLayout: [(name: String, artist: String, ids: [UUID])] = []
    private var artistLayout: [(name: String, ids: [UUID])] = []

    private func prepareLayout() {
        var hash = Hasher()
        for t in tracks { hash.combine(t.id); hash.combine(t.title); hash.combine(t.artist); hash.combine(t.album); hash.combine(t.trackIndex) }
        let key = hash.finalize()
        guard key != layoutKey else { return }
        layoutKey = key
        albumLayout = sortedAlbums().map { ($0.name, $0.artist, $0.tracks.map(\.id)) }
        artistLayout = sortedArtists().map { ($0.name, $0.tracks.map(\.id)) }
    }

    var albums: [Album] {
        if let ready = cache.albums { return ready }
        prepareLayout()
        let fresh = albumLayout.map { Album(id: $0.name, name: $0.name, artist: $0.artist, tracks: $0.ids.compactMap { track($0) }) }
        cache.albums = fresh
        return fresh
    }

    var artists: [Artist] {
        if let ready = cache.artists { return ready }
        prepareLayout()
        let fresh = artistLayout.map { Artist(id: $0.name, name: $0.name, tracks: $0.ids.compactMap { track($0) }) }
        cache.artists = fresh
        return fresh
    }

    private func sortedAlbums() -> [Album] {
        let groups = Dictionary(grouping: tracks, by: { $0.album })
        return groups.map { entry -> Album in
            let sorted = entry.value.sorted {
                let a = $0.trackIndex, b = $1.trackIndex
                if a != b, a > 0, b > 0 { return a < b }
                if (a > 0) != (b > 0) { return a > 0 }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            let artists = Set(entry.value.map { $0.artist })
            let artist = artists.count == 1 ? (artists.first ?? "") : "Çeşitli Sanatçılar"
            return Album(id: entry.key, name: entry.key, artist: artist, tracks: sorted)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func sortedArtists() -> [Artist] {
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
        if let ready = cache.added { return ready }
        let fresh = Array(tracks.sorted { $0.addedAt > $1.addedAt }.prefix(15))
        cache.added = fresh
        return fresh
    }

    var recentlyPlayed: [Track] {
        if let ready = cache.played { return ready }
        let played = tracks.filter { $0.lastPlayedAt != nil }
        let sorted = played.sorted {
            ($0.lastPlayedAt ?? Date.distantPast) > ($1.lastPlayedAt ?? Date.distantPast)
        }
        let fresh = Array(sorted.prefix(15))
        cache.played = fresh
        return fresh
    }

    var mostPlayed: [Track] {
        if let ready = cache.most { return ready }
        let played = tracks.filter { $0.playCount > 0 }
        let fresh = Array(played.sorted { $0.playCount > $1.playCount }.prefix(15))
        cache.most = fresh
        return fresh
    }

    func track(_ id: UUID) -> Track? {
        if indexByID.count != tracks.count {
            indexByID = Dictionary(tracks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        guard let i = indexByID[id], i < tracks.count else { return nil }
        return tracks[i]
    }

    func tracks(in playlist: Playlist) -> [Track] {
        playlist.trackIDs.compactMap { track($0) }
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

    private static var backupFile: URL { Storage.appSupport.appendingPathComponent("library.backup.json") }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Storage.libraryFile.path) || fm.fileExists(atPath: Self.backupFile.path) else { return }
        func read(_ url: URL) -> LibraryData? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(LibraryData.self, from: data)
        }
        var decoded = read(Storage.libraryFile)
        if decoded != nil {
            // Sağlam açılan kitaplığın yedeği tutulur.
            try? fm.removeItem(at: Self.backupFile)
            try? fm.copyItem(at: Storage.libraryFile, to: Self.backupFile)
        } else {
            // Okunamayan dosya silinmez, kenara alınır; son sağlam yedekten dönülür.
            let stamp = Int(Date().timeIntervalSince1970)
            try? fm.moveItem(at: Storage.libraryFile, to: Storage.appSupport.appendingPathComponent("library-okunamadi-\(stamp).json"))
            decoded = read(Self.backupFile)
            errorMessage = decoded == nil
                ? "Kitaplık dosyası okunamadı. Şarkıların duruyor ve yeniden taranacak; eski dosya da saklandı."
                : "Kitaplık dosyası okunamadı, son yedekten geri yüklendi."
        }
        guard let decoded else { return }
        var seen = Set<String>()
        // Eski sürümdeki çift tarama hatasından kalan, aynı dosyayı gösteren kayıtlar teke indirilir.
        let unique = decoded.tracks.filter { seen.insert($0.fileName).inserted }
        tracks = unique.filter { fm.fileExists(atPath: $0.fileURL.path) }
        missing = unique.filter { !fm.fileExists(atPath: $0.fileURL.path) }
        playlists = decoded.playlists
    }

    /// Art arda gelen değişiklikleri tek yazmada toplar; yazma arka planda yapılır.
    func save() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.flush() }
    }

    /// Bekleyen değişiklikleri hemen yazar (uygulama arka plana geçerken).
    func flush() {
        guard saveScheduled else { return }
        saveScheduled = false
        let data = LibraryData(tracks: tracks + missing, playlists: playlists)
        writer.async { [weak self] in
            do {
                try JSONEncoder().encode(data).write(to: Storage.libraryFile, options: .atomic)
            } catch {
                DispatchQueue.main.async { self?.errorMessage = "Kitaplık kaydedilemedi." }
            }
        }
    }

    // MARK: - İçe aktarma

    func importFiles(_ urls: [URL]) async {
        isImporting = true
        defer { isImporting = false }
        var failed = 0
        var skipped = 0

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            var dest = Storage.musicDirectory.appendingPathComponent(url.lastPathComponent)

            // Söz dosyaları (.lrc) şarkıyla aynı adla Music klasörüne kopyalanır.
            if url.pathExtension.lowercased() == "lrc" {
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.copyItem(at: url, to: dest)) == nil { failed += 1 }
                continue
            }

            if FileManager.default.fileExists(atPath: dest.path) {
                // Birebir aynı dosyaysa atla, yalnızca adı aynıysa yeni adla ekle.
                if FileManager.default.contentsEqual(atPath: url.path, andPath: dest.path) { skipped += 1; continue }
                dest = Self.freeName(for: dest)
            }

            do {
                let target = dest
                importingNames.insert(target.lastPathComponent)
                defer { importingNames.remove(target.lastPathComponent) }
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: url, to: target)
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
        var notes: [String] = []
        if failed > 0 { notes.append("\(failed) dosya eklenemedi. Desteklenen bir ses dosyası olduğundan emin ol.") }
        if skipped > 0 { notes.append("\(skipped) dosya zaten kitaplıkta olduğu için atlandı.") }
        if !notes.isEmpty { errorMessage = notes.joined(separator: "\n") }
    }

    private var importingNames = Set<String>()

    private static func freeName(for url: URL) -> URL {
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var n = 2
        while true {
            let candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) (\(n)).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    /// Music klasörünü tarar: yeni dosyaları ekler, silinenleri kaldırır. Aynı anda tek tarama çalışır.
    func scanMusicFolder() async {
        if isScanning {
            rescanRequested = true
            while isScanning { try? await Task.sleep(nanoseconds: 200_000_000) }
            return
        }
        isScanning = true
        repeat {
            rescanRequested = false
            await scanOnce()
        } while rescanRequested
        isScanning = false
        await readMissingTags()
    }

    private func scanOnce() async {
        let fm = FileManager.default
        var changed = false

        let gone = tracks.filter { !fm.fileExists(atPath: $0.fileURL.path) }
        if !gone.isEmpty {
            let ids = Set(gone.map(\.id))
            missing += gone
            tracks.removeAll { ids.contains($0.id) }
        }
        if !missing.isEmpty { changed = true }

        for file in Self.musicFiles() {
            let ext = (file as NSString).pathExtension.lowercased()
            guard Storage.audioExtensions.contains(ext), !importingNames.contains(file),
                  !tracks.contains(where: { $0.fileName == file }) else { continue }
            if let index = await movedTrack(to: file) {
                // Dosya yalnızca taşınmış: favori, liste ve dinleme bilgileri korunur.
                var track = missing.remove(at: index)
                track.fileName = file
                tracks.append(track)
                trackChanged.send(track)
                continue
            }
            if let track = await makeTrack(fileName: file) {
                // Beklerken içe aktarma aynı dosyayı eklemiş olabilir.
                guard !tracks.contains(where: { $0.fileName == file }) else { continue }
                tracks.append(track)
                changed = true
            }
        }
        missing = []
        if changed {
            let valid = Set(tracks.map { $0.id })
            for index in playlists.indices {
                playlists[index].trackIDs.removeAll { !valid.contains($0) }
            }
            save()
        }
    }

    /// Music klasörü ve alt klasörlerindeki dosyalar (göreli yollar).
    private static func musicFiles() -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: Storage.musicDirectory.path) else { return [] }
        return walker.compactMap { $0 as? String }
            .filter { path in !path.split(separator: "/").contains { $0.hasPrefix(".") } }
            .sorted()
    }

    /// Yeni görülen dosya, yerinden kaybolan bir şarkının taşınmış hâli mi? Adı ve süresi tutmalı.
    private func movedTrack(to file: String) async -> Int? {
        let name = (file as NSString).lastPathComponent
        guard missing.contains(where: { ($0.fileName as NSString).lastPathComponent == name }) else { return nil }
        let asset = AVURLAsset(url: AudioAlias.url(for: Storage.musicDirectory.appendingPathComponent(file)))
        guard let seconds = try? await asset.load(.duration).seconds else { return nil }
        let matches = missing.indices.filter {
            (missing[$0].fileName as NSString).lastPathComponent == name && abs(missing[$0].duration - seconds) < 1.5
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Önceki sürümlerde eklenmiş şarkıların tür, yıl ve parça numarasını dosyadan okur.
    private func readMissingTags() async {
        let pending = tracks.filter { $0.tagVersion < Track.currentTagVersion }.map { ($0.id, $0.fileURL) }
        guard !pending.isEmpty else { return }
        let found = await Task.detached(priority: .utility) {
            pending.map { ($0.0, TagIO.read($0.1)) }
        }.value
        var updated = tracks
        let lookup = Dictionary(found.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
        for i in updated.indices {
            guard let entry = lookup[updated[i].id] else { continue }
            updated[i].tagVersion = Track.currentTagVersion
            guard let tag = entry else { continue }
            if updated[i].genre.isEmpty { updated[i].genre = tag.genre }
            if updated[i].year.isEmpty { updated[i].year = tag.year }
            if updated[i].trackNumber.isEmpty { updated[i].trackNumber = tag.trackNumber }
        }
        tracks = updated
        save()
    }

    // MARK: - Şarkı işlemleri

    /// Şarkıyı "Son Silinenler"e taşır.
    func delete(_ track: Track) {
        let lists = playlists.filter { $0.trackIDs.contains(track.id) }.map(\.id)
        let item = TrashItem(track: self.track(track.id) ?? track, deletedAt: Date(), playlistIDs: lists, lyrics: LyricsStore.raw(for: track))
        tracks.removeAll { $0.id == track.id }
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == track.id }
        }
        // Dosyayı gösteren başka bir kayıt varsa dosyaya dokunulmaz.
        if !tracks.contains(where: { $0.fileName == track.fileName }) {
            if !trash.add(item) { try? FileManager.default.removeItem(at: track.fileURL) }
        }
        LyricsStore.store("", trackID: track.id)
        LyricOffsets.set(0, for: track.id)
        try? FileManager.default.removeItem(at: track.artworkURL)
        ArtworkCache.remove(track)
        save()
    }

    /// Silinen şarkıyı dosyası, kapağı, sözleri ve listeleriyle geri getirir.
    func restore(_ item: TrashItem) {
        let fm = FileManager.default
        var track = item.track, target = track.fileURL
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) {
            target = Self.freeName(for: target)
            let folder = (track.fileName as NSString).deletingLastPathComponent
            track.fileName = (folder as NSString).appendingPathComponent(target.lastPathComponent)
        }
        guard (try? fm.moveItem(at: item.fileURL, to: target)) != nil else {
            errorMessage = "“\(track.title)” geri yüklenemedi."
            return
        }
        if track.hasArtwork { track.hasArtwork = (try? fm.moveItem(at: item.artworkURL, to: track.artworkURL)) != nil }
        if !item.lyrics.isEmpty { LyricsStore.store(item.lyrics, trackID: track.id) }
        tracks.append(track)
        for i in playlists.indices where item.playlistIDs.contains(playlists[i].id) && !playlists[i].trackIDs.contains(track.id) {
            playlists[i].trackIDs.append(track.id)
        }
        trash.forget(item)
        save()
    }

    func toggleFavorite(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index].isFavorite.toggle()
        save()
        trackChanged.send(tracks[index])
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

    func updateTrack(_ id: UUID, with values: TagValues) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        func clean(_ s: String, _ fallback: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? fallback : t
        }
        var track = tracks[index]
        track.title = clean(values.title, track.title)
        track.artist = clean(values.artist, Track.unknownArtist)
        track.album = clean(values.album, Track.unknownAlbum)
        track.genre = clean(values.genre, "")
        track.year = clean(values.year, "")
        track.trackNumber = clean(values.trackNumber, "")
        track.tagVersion = Track.currentTagVersion
        tracks[index] = track
        if let art = values.artwork { setArtwork(for: track, imageData: art) } else if values.removeArtwork { removeArtwork(for: track) }
        save()
        LyricsService.forgetAttempt(id)
        if let updated = self.track(id) { trackChanged.send(updated) }
    }

    func setArtwork(for track: Track, imageData: Data) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }),
              let jpeg = Self.downsizedJPEG(from: imageData) else { return }
        if (try? jpeg.write(to: track.artworkURL)) != nil {
            tracks[index].hasArtwork = true
            ArtworkCache.remove(track)
            artworkChanged.send(track.id)
            save()
        }
    }

    func removeArtwork(for track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        try? FileManager.default.removeItem(at: track.artworkURL)
        tracks[index].hasArtwork = false
        ArtworkCache.remove(track)
        artworkChanged.send(track.id)
        save()
    }

    // MARK: - Çift kopya bulma

    private nonisolated static func normalizedKey(_ text: String) -> String {
        var t = text.searchKey
        if let range = t.range(of: "\\s*\\(\\d+\\)\\s*$", options: .regularExpression) {
            t.removeSubrange(range)
        }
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
        for (_, all) in byName where all.count > 1 {
            var files = Set<String>()
            let list = all.filter { files.insert($0.fileName).inserted }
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
        for extra in extras where extra.id != keeper.id && extra.fileName != keeper.fileName {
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

    // MARK: - Çalma listeleri

    @discardableResult
    func createPlaylist(named name: String, trackIDs: [UUID] = []) -> Playlist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let playlist = Playlist(id: UUID(), name: trimmed, trackIDs: trackIDs, createdAt: Date())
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
        try? FileManager.default.removeItem(at: playlist.coverURL)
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
        let asset = AVURLAsset(url: AudioAlias.url(for: url))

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

        // Kendi okuyucumuz dosyanın içeriğine bakar; sistemin göremediği etiketleri de yakalar.
        let own = await Task.detached(priority: .userInitiated) { TagIO.read(url) }.value
        if let own {
            title = clean(own.title) ?? title
            artist = clean(own.artist) ?? artist
            album = clean(own.album) ?? album
            artworkData = own.artwork ?? artworkData
        }

        let id = UUID()
        var hasArtwork = false
        if let data = artworkData, let jpeg = Self.downsizedJPEG(from: data) {
            let artURL = Storage.artworkDirectory.appendingPathComponent("\(id.uuidString).jpg")
            if (try? jpeg.write(to: artURL)) != nil { hasArtwork = true }
        }

        if let text = lyricsText ?? own?.lyrics, !LyricsStore.hasSidecar(fileName: fileName) {
            LyricsStore.store(text, trackID: id)
        }

        return Track(
            id: id,
            title: clean(title) ?? ((fileName as NSString).lastPathComponent as NSString).deletingPathExtension,
            artist: clean(artist) ?? "Bilinmeyen Sanatçı",
            album: clean(album) ?? "Bilinmeyen Albüm",
            fileName: fileName,
            duration: seconds,
            hasArtwork: hasArtwork,
            isFavorite: false,
            addedAt: Date(),
            playCount: 0,
            lastPlayedAt: nil,
            listenedSeconds: 0,
            genre: own?.genre ?? "",
            year: own?.year ?? "",
            trackNumber: own?.trackNumber ?? "",
            tagVersion: Track.currentTagVersion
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
