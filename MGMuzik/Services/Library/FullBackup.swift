import Foundation

/// Tam yedek. Eski yedeklerde yalnızca `tracks` ve `playlists` bulunur; diğer alanlar isteğe bağlıdır.
struct FullBackup: Codable, Sendable {
    var version: Int?
    var tracks: [Track]
    var playlists: [Playlist]
    var lyrics: [String: String]?
    var artwork: [String: Data]?
    var playlistCovers: [String: Data]?
    var history: [HistoryEntry]?
    var smartPlaylists: [SmartPlaylist]?
    var lyricOffsets: [String: Double]?
    var trackEqualizers: [String: TrackEqualizer]?
}

@MainActor
enum BackupService {
    /// Kitaplık, listeler, sözler, dosyada gömülü olmayan kapaklar, dinleme geçmişi ve şarkı ayarlarını tek dosyaya yazar.
    static func make(_ app: AppModel) async throws -> URL {
        let library = app.library
        var backup = FullBackup(version: 2, tracks: library.tracks, playlists: library.playlists)
        backup.history = app.history.entries
        backup.smartPlaylists = app.smartLists.lists
        backup.lyricOffsets = LyricOffsets.all
        backup.trackEqualizers = app.player.equalizer.overrides
        let start = backup
        return try await Task.detached(priority: .userInitiated) {
            var backup = start
            var lyrics: [String: String] = [:], covers: [String: Data] = [:], lists: [String: Data] = [:]
            for track in backup.tracks {
                autoreleasepool {
                    let text = LyricsStore.raw(for: track)
                    if !text.isEmpty { lyrics[track.id.uuidString] = text }
                    // Şarkının içindeki kapak zaten dosyayla gelir; yalnızca farklı olanlar yedeğe girer.
                    if track.hasArtwork, let stored = try? Data(contentsOf: track.artworkURL) {
                        let inside = TagIO.read(track.fileURL)?.artwork.flatMap { LibraryStore.downsizedJPEG(from: $0) }
                        if inside != stored { covers[track.id.uuidString] = stored }
                    }
                }
            }
            for list in backup.playlists where list.coverStamp != nil {
                if let data = try? Data(contentsOf: list.coverURL) { lists[list.id.uuidString] = data }
            }
            backup.lyrics = lyrics
            backup.artwork = covers
            backup.playlistCovers = lists
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("MG-Muzik-Yedek-\(formatter.string(from: Date())).json")
            try JSONEncoder().encode(backup).write(to: url, options: .atomic)
            return url
        }.value
    }

    static func restore(_ app: AppModel, from url: URL) async {
        let library = app.library
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let decoded = await Task.detached(priority: .userInitiated) { () -> FullBackup? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(FullBackup.self, from: data)
        }.value
        guard let backup = decoded else {
            library.errorMessage = "Yedek dosyası okunamadı."
            return
        }
        let ids = library.restore(backup)

        for (key, text) in backup.lyrics ?? [:] {
            if let id = UUID(uuidString: key).flatMap({ ids[$0] }) { LyricsStore.store(text, trackID: id) }
        }
        for (key, seconds) in backup.lyricOffsets ?? [:] {
            if let id = UUID(uuidString: key).flatMap({ ids[$0] }) { LyricOffsets.set(seconds, for: id) }
        }
        app.history.merge((backup.history ?? []).compactMap { entry in
            ids[entry.id].map { HistoryEntry(id: $0, date: entry.date, seconds: entry.seconds, completed: entry.completed) }
        })
        app.smartLists.merge(backup.smartPlaylists ?? [])
        var equalizers: [String: TrackEqualizer] = [:]
        for (key, value) in backup.trackEqualizers ?? [:] {
            if let id = UUID(uuidString: key).flatMap({ ids[$0] }) { equalizers[id.uuidString] = value }
        }
        app.player.equalizer.mergeOverrides(equalizers)
        NotificationCenter.default.post(name: .mgLyricsUpdated, object: nil)

        let missing = backup.tracks.count - ids.count
        library.errorMessage = "Yedek geri yüklendi. \(ids.count) şarkı eşleşti."
            + (missing > 0 ? " \(missing) şarkının dosyası bu cihazda yok; dosyaları ekleyip yedeği yeniden yükleyebilirsin." : "")
    }
}

extension LibraryStore {
    /// Yedekteki bilgileri eşleşen şarkılara uygular; eski → yeni kimlik eşlemesini döndürür.
    func restore(_ backup: FullBackup) -> [UUID: UUID] {
        var ids: [UUID: UUID] = [:]
        var used = Set<UUID>()
        var updated = tracks
        let byName = Dictionary(updated.indices.map { (updated[$0].fileName, $0) }, uniquingKeysWith: { a, _ in a })
        let byLast = Dictionary(grouping: updated.indices, by: { (updated[$0].fileName as NSString).lastPathComponent })

        for old in backup.tracks {
            var match = byName[old.fileName]
            if match == nil {
                // Dosya başka klasöre taşınmış olabilir: adı ve süresi tutmalı.
                let near = (byLast[(old.fileName as NSString).lastPathComponent] ?? []).filter { abs(updated[$0].duration - old.duration) < 2 }
                if near.count == 1 { match = near[0] }
            }
            guard let i = match, used.insert(updated[i].id).inserted else { continue }
            ids[old.id] = updated[i].id
            updated[i].title = old.title
            updated[i].artist = old.artist
            updated[i].album = old.album
            updated[i].isFavorite = old.isFavorite
            updated[i].playCount = max(old.playCount, updated[i].playCount)
            updated[i].listenedSeconds = max(old.listenedSeconds, updated[i].listenedSeconds)
            updated[i].lastPlayedAt = [old.lastPlayedAt, updated[i].lastPlayedAt].compactMap { $0 }.max()
            updated[i].addedAt = min(old.addedAt, updated[i].addedAt)
            if !old.genre.isEmpty { updated[i].genre = old.genre }
            if !old.year.isEmpty { updated[i].year = old.year }
            if !old.trackNumber.isEmpty { updated[i].trackNumber = old.trackNumber }
            if let art = backup.artwork?[old.id.uuidString], (try? art.write(to: updated[i].artworkURL, options: .atomic)) != nil {
                updated[i].hasArtwork = true
                ArtworkCache.remove(updated[i])
            }
        }
        tracks = updated

        for old in backup.playlists {
            let mapped = old.trackIDs.compactMap { ids[$0] }
            let index: Int
            if let found = playlists.firstIndex(where: { $0.name == old.name }) {
                index = found
                for id in mapped where !playlists[index].trackIDs.contains(id) { playlists[index].trackIDs.append(id) }
            } else {
                playlists.append(Playlist(id: UUID(), name: old.name, trackIDs: mapped, createdAt: old.createdAt))
                index = playlists.count - 1
            }
            if playlists[index].coverStamp == nil, let cover = backup.playlistCovers?[old.id.uuidString] {
                setCover(cover, for: playlists[index])
            }
        }
        save()
        return ids
    }

    // MARK: Liste kapağı

    func setCover(_ data: Data?, for playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        if let data, let jpeg = Self.downsizedJPEG(from: data) {
            guard (try? jpeg.write(to: playlist.coverURL, options: .atomic)) != nil else { return }
            playlists[index].coverStamp = Date().timeIntervalSince1970
        } else {
            try? FileManager.default.removeItem(at: playlist.coverURL)
            playlists[index].coverStamp = nil
        }
        save()
    }

    // MARK: M3U

    /// Listeyi diğer oynatıcıların okuduğu .m3u8 biçiminde yazar.
    func exportM3U(_ playlist: Playlist) -> URL? {
        var text = "#EXTM3U\n#PLAYLIST:\(playlist.name)\n"
        for track in tracks(in: playlist) {
            text += "#EXTINF:\(Int(track.duration.rounded())),\(track.artist) - \(track.title)\n\(track.fileName)\n"
        }
        let name = playlist.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".m3u8")
        return (try? text.write(to: url, atomically: true, encoding: .utf8)) == nil ? nil : url
    }

    /// Dosya adına, bulunamazsa sanatçı ve şarkı adına göre eşleştirir.
    func importM3U(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1254) else {
            errorMessage = "Liste dosyası okunamadı."
            return
        }
        let result = matchM3U(text)
        guard !result.ids.isEmpty else {
            errorMessage = "Listedeki \(result.total) şarkının hiçbiri kitaplığında bulunamadı. Önce şarkıları ekle."
            return
        }
        let name = result.name ?? url.deletingPathExtension().lastPathComponent
        createPlaylist(named: name, trackIDs: result.ids)
        errorMessage = "“\(name)” eklendi: \(result.total) şarkıdan \(result.ids.count) tanesi bulundu."
    }

    func matchM3U(_ text: String) -> (name: String?, ids: [UUID], total: Int) {
        func last(_ path: String) -> String {
            let clean = path.replacingOccurrences(of: "\\", with: "/")
            let name = clean.split(separator: "/").last.map(String.init) ?? clean
            return (name.removingPercentEncoding ?? name).searchKey
        }
        let byFile = Dictionary(tracks.map { (last($0.fileName), $0.id) }, uniquingKeysWith: { a, _ in a })
        let byTitle = Dictionary(tracks.map { (($0.artist + " - " + $0.title).searchKey, $0.id) }, uniquingKeysWith: { a, _ in a })
        var name: String?, info: String?, ids: [UUID] = [], total = 0
        for raw in text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#PLAYLIST:") { name = String(line.dropFirst(10)).trimmingCharacters(in: .whitespaces); continue }
            if line.hasPrefix("#EXTINF:") { info = line.firstIndex(of: ",").map { String(line[line.index(after: $0)...]) }; continue }
            if line.hasPrefix("#") { continue }
            total += 1
            if let id = byFile[last(line)] ?? info.flatMap({ byTitle[$0.searchKey] }) { ids.append(id) }
            info = nil
        }
        return (name?.isEmpty == true ? nil : name, ids, total)
    }

    // MARK: Toplu düzenleme

    struct BatchChange {
        var artist: String?
        var album: String?
        var genre: String?
        var year: String?
        var cover: Data?

        var isEmpty: Bool { artist == nil && album == nil && genre == nil && year == nil && cover == nil }

        func values(for track: Track) -> TagValues {
            TagValues(title: track.title, artist: artist ?? (track.hasKnownArtist ? track.artist : ""),
                      album: album ?? (track.hasKnownAlbum ? track.album : ""), genre: genre ?? track.genre,
                      year: year ?? track.year, trackNumber: track.trackNumber, artwork: cover)
        }
    }

    /// Seçili alanları tüm şarkılara ve dosyalarına yazar. Dosyasına yazılamayan şarkı sayısını döndürür.
    func batchEdit(_ ids: [UUID], _ change: BatchChange, progress: (Int) -> Void) async -> Int {
        var failed = 0
        for (n, id) in ids.enumerated() {
            if let track = track(id), await saveTags(track, change.values(for: track), toFile: true) != nil { failed += 1 }
            progress(n + 1)
        }
        return failed
    }

    // MARK: Klasörler

    /// Bir klasörün doğrudan içindeki alt klasörler ve şarkılar. `path` boşsa Music klasörünün kendisi.
    func folder(_ path: String) -> (folders: [String], tracks: [Track]) {
        let prefix = path.isEmpty ? "" : path + "/"
        var folders = Set<String>(), direct: [Track] = []
        for track in tracks where track.fileName.hasPrefix(prefix) {
            let rest = track.fileName.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") { folders.insert(String(rest[..<slash])) } else { direct.append(track) }
        }
        return (folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                direct.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending })
    }

    /// Klasörün ve alt klasörlerinin tüm şarkıları.
    func tracks(inFolder path: String) -> [Track] {
        tracks.filter { path.isEmpty || $0.fileName.hasPrefix(path + "/") }
            .sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }
}
