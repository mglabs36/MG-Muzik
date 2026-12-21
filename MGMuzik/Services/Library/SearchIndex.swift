import Foundation

struct SearchResults {
    var songs: [Track] = []
    var lyricMatches: [(track: Track, line: String)] = []
    var albums: [Album] = []
    var artists: [Artist] = []
    var genres: [String] = []
    var moods: [Mood] = []

    var isEmpty: Bool {
        songs.isEmpty && lyricMatches.isEmpty && albums.isEmpty && artists.isEmpty && genres.isEmpty && moods.isEmpty
    }
}

/// Şarkı, sanatçı, albüm, tür, yıl, ruh hali ve söz içinde arama.
@MainActor
final class SearchIndex: ObservableObject {
    private var lyrics: [UUID: [(key: String, line: String)]] = [:]
    @Published private(set) var isReady = false

    /// Sözleri belleğe alır; arama her tuşta diskten okumaz.
    func loadLyrics(_ tracks: [Track]) async {
        let loaded = await Task.detached(priority: .utility) {
            var out: [UUID: [(key: String, line: String)]] = [:]
            for track in tracks {
                let lines = LyricsStore.load(for: track).lines.map(\.text).filter { !$0.isEmpty }
                if !lines.isEmpty { out[track.id] = lines.map { ($0.searchKey, $0) } }
            }
            return out
        }.value
        lyrics = loaded
        isReady = true
    }

    func search(_ text: String, library: LibraryStore, analysis: [UUID: TrackAnalysis]) -> SearchResults {
        let query = text.searchKey
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return SearchResults() }
        var out = SearchResults()

        out.moods = Mood.allCases.filter { mood in
            words.contains { word in word.count >= 3 && mood.keywords.contains { $0.hasPrefix(word) } }
        }
        let moodWords = Set(words.filter { word in word.count >= 3 && Mood.allCases.contains { $0.keywords.contains { $0.hasPrefix(word) } } })

        var ranked: [(Track, Int)] = []
        for track in library.tracks {
            let title = track.title.searchKey, artist = track.artist.searchKey
            let rest = [track.album.searchKey, track.genre.searchKey, track.year].joined(separator: " ")
            let mood = analysis[track.id]?.mood
            var score = 0
            let all = words.allSatisfy { word in
                if title.contains(word) { score += title.hasPrefix(word) ? 6 : 4; return true }
                if artist.contains(word) { score += 3; return true }
                if rest.contains(word) { score += 2; return true }
                if moodWords.contains(word), let mood, mood.keywords.contains(where: { $0.hasPrefix(word) }) { score += 1; return true }
                return false
            }
            if all { ranked.append((track, score + (title == query ? 10 : 0))) }
        }
        out.songs = ranked.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.playCount > $1.0.playCount }.map(\.0)

        if query.count >= 3 {
            for track in library.tracks {
                if let hit = lyrics[track.id]?.first(where: { $0.key.contains(query) }) { out.lyricMatches.append((track, hit.line)) }
                if out.lyricMatches.count >= 30 { break }
            }
        }
        out.albums = library.albums.filter { a in let k = a.name.searchKey + " " + a.artist.searchKey; return words.allSatisfy { k.contains($0) } }
        out.artists = library.artists.filter { a in let k = a.name.searchKey; return words.allSatisfy { k.contains($0) } }
        out.genres = library.genres.filter { g in let k = g.searchKey; return words.allSatisfy { k.contains($0) } }
        return out
    }
}

extension LibraryStore {
    /// Kitaplıktaki türler, en kalabalıktan başlayarak.
    var genres: [String] {
        Dictionary(grouping: tracks.filter { !$0.genre.isEmpty }, by: { $0.genre.searchKey })
            .values.sorted { $0.count > $1.count }.map { $0[0].genre }
    }

    func tracks(genre: String) -> [Track] {
        let key = genre.searchKey
        return tracks.filter { $0.genre.searchKey == key }
    }
}
