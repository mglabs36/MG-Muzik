import Foundation

/// Siri'ye söylenen isteğin kitaplıktaki karşılığı.
enum SiriPick: Equatable {
    case song(UUID), playlist(UUID), smartList(UUID)
    case artist(String), album(String), genre(String), mood(Mood)
    case favorites, library

    /// Siri, seçimi çalma adımına kadar bu metinle taşır.
    var id: String {
        switch self {
        case .song(let v): return "song:" + v.uuidString
        case .playlist(let v): return "playlist:" + v.uuidString
        case .smartList(let v): return "smart:" + v.uuidString
        case .artist(let v): return "artist:" + v
        case .album(let v): return "album:" + v
        case .genre(let v): return "genre:" + v
        case .mood(let v): return "mood:" + v.rawValue
        case .favorites: return "favorites:"
        case .library: return "library:"
        }
    }

    init?(id: String) {
        guard let colon = id.firstIndex(of: ":") else { return nil }
        let value = String(id[id.index(after: colon)...])
        switch id[..<colon] {
        case "song": guard let v = UUID(uuidString: value) else { return nil }; self = .song(v)
        case "playlist": guard let v = UUID(uuidString: value) else { return nil }; self = .playlist(v)
        case "smart": guard let v = UUID(uuidString: value) else { return nil }; self = .smartList(v)
        case "artist": self = .artist(value)
        case "album": self = .album(value)
        case "genre": self = .genre(value)
        case "mood": guard let v = Mood(rawValue: value) else { return nil }; self = .mood(v)
        case "favorites": self = .favorites
        case "library": self = .library
        default: return nil
        }
    }

    /// Belirli bir sırası olmayan seçimler karışık çalınır.
    var shuffledByDefault: Bool {
        switch self {
        case .artist, .genre, .mood, .library: return true
        default: return false
        }
    }
}

struct SiriRequest {
    enum Kind { case any, song, artist, album, playlist, genre }
    var kind = Kind.any
    var name = ""
    var artist = ""
    var album = ""
    var genres: [String] = []
    var moods: [String] = []
}

@MainActor
struct SiriPicker {
    let library: LibraryStore
    let smartLists: [SmartPlaylist]
    let search: SearchIndex
    let analysis: [UUID: TrackAnalysis]

    func pick(_ request: SiriRequest) -> SiriPick? {
        let name = Self.clean(request.name), artist = Self.clean(request.artist), album = Self.clean(request.album)
        let extras = (request.genres + request.moods).map(Self.clean).filter { !$0.isEmpty }

        if name.isEmpty {
            if !album.isEmpty { return findAlbum(album, by: artist) }
            if !artist.isEmpty { return findArtist(artist, exact: false) }
            if !extras.isEmpty { return extras.lazy.compactMap { genreOrMood($0) }.first }
            return library.tracks.isEmpty ? nil : .library
        }
        if name.hasPrefix("favori") || name.hasPrefix("begendi") { return .favorites }

        switch request.kind {
        case .playlist: return findList(name, exact: false)
        case .artist: return findArtist(name, exact: false)
        case .album: return findAlbum(name, by: artist)
        case .genre: return genreOrMood(name)
        case .song: return findSong(name, by: artist, exact: true) ?? findSong(name, by: artist, exact: false)
        case .any: break
        }
        if !artist.isEmpty {
            return findSong(name, by: artist, exact: true) ?? findAlbum(name, by: artist) ?? findSong(name, by: artist, exact: false)
        }
        // Tür belirtilmediyse önce adı birebir tutanlar, sonra benzeyenler.
        return findList(name, exact: true) ?? findArtist(name, exact: true) ?? findSong(name, by: "", exact: true)
            ?? library.albums.first { $0.name.searchKey == name }.map { .album($0.id) }
            ?? genreOrMood(name) ?? findArtist(name, exact: false) ?? findSong(name, by: "", exact: false)
            ?? findList(name, exact: false) ?? findAlbum(name, by: "")
    }

    func tracks(_ pick: SiriPick) -> [Track] {
        let music = library.tracks.filter { !$0.isLongForm }
        switch pick {
        case .song(let id): return library.track(id).map { [$0] } ?? []
        case .playlist(let id): return library.playlists.first { $0.id == id }.map { library.tracks(in: $0) } ?? []
        case .smartList(let id): return smartLists.first { $0.id == id }?.tracks(from: library.tracks, analysis: analysis) ?? []
        case .artist(let id): return library.artists.first { $0.id == id }?.tracks ?? []
        case .album(let id): return library.albums.first { $0.id == id }?.tracks ?? []
        case .genre(let genre): return library.tracks(genre: genre)
        case .mood(let mood): return music.filter { analysis[$0.id]?.mood == mood }
        case .favorites: return library.favorites
        case .library: return music.isEmpty ? library.tracks : music
        }
    }

    func title(_ pick: SiriPick) -> String {
        switch pick {
        case .song(let id): return library.track(id)?.title ?? ""
        case .playlist(let id): return library.playlists.first { $0.id == id }?.name ?? ""
        case .smartList(let id): return smartLists.first { $0.id == id }?.name ?? ""
        case .artist(let v), .album(let v), .genre(let v): return v
        case .mood(let mood): return mood.title
        case .favorites: return "Favoriler"
        case .library: return "Kitaplığın"
        }
    }

    /// Türkçe ek ve noktalama farkını yok sayar: “Tarkan'dan” → “tarkan”.
    static func clean(_ text: String) -> String {
        text.split(separator: " ").map { word in
            word.split(whereSeparator: { "'’‘`".contains($0) }).first.map(String.init) ?? ""
        }.filter { !$0.isEmpty }.joined(separator: " ").searchKey
    }

    // Kitaplıktaki adlar da aynı biçimde sadeleştirilir ki “Don't” gibi kesmeli adlar eşleşsin.
    private func same(_ value: String, _ query: String, exact: Bool) -> Bool {
        let key = Self.clean(value)
        return exact ? key == query : key.contains(query)
    }

    private func findList(_ name: String, exact: Bool) -> SiriPick? {
        if !exact, let hit = findList(name, exact: true) { return hit }
        if let hit = library.playlists.first(where: { same($0.name, name, exact: exact) }) { return .playlist(hit.id) }
        return smartLists.first { same($0.name, name, exact: exact) }.map { .smartList($0.id) }
    }

    private func findArtist(_ name: String, exact: Bool) -> SiriPick? {
        if !exact, let hit = findArtist(name, exact: true) { return hit }
        return library.artists.filter { same($0.name, name, exact: exact) }.max { $0.tracks.count < $1.tracks.count }.map { .artist($0.id) }
    }

    private func findAlbum(_ name: String, by artist: String) -> SiriPick? {
        let hits = library.albums.filter { a in
            same(a.name, name, exact: false) && (artist.isEmpty || a.tracks.contains { same($0.artist, artist, exact: false) })
        }
        return (hits.first { same($0.name, name, exact: true) } ?? hits.first).map { .album($0.id) }
    }

    private func findSong(_ name: String, by artist: String, exact: Bool) -> SiriPick? {
        let hits = library.tracks.filter { t in
            same(t.title, name, exact: exact) && (artist.isEmpty || same(t.artist, artist, exact: false))
        }
        if let best = hits.max(by: { $0.playCount < $1.playCount }) { return .song(best.id) }
        guard !exact else { return nil }
        let query = artist.isEmpty ? name : name + " " + artist
        return search.search(query, library: library, analysis: analysis).songs.first.map { .song($0.id) }
    }

    private func genreOrMood(_ name: String) -> SiriPick? {
        if let genre = library.genres.first(where: { same($0, name, exact: true) }) { return .genre(genre) }
        let words = name.split(separator: " ").map(String.init)
        return Mood.allCases.first { mood in words.contains { w in w.count >= 3 && mood.keywords.contains { $0.hasPrefix(w) } } }
            .map { .mood($0) }
    }
}
