import Foundation

/// Çevrimiçi kaynaktan gelen etiket önerisi.
struct TagSuggestion: Identifiable, Hashable, Sendable {
    let id = UUID()
    var title: String
    var artist: String
    var album: String
    var genre: String
    var year: String
    var trackNumber: String
    var coverURL: URL?
    var source: String
    /// 0...1
    var confidence: Double

    /// Bulunan alanları yazar, kaynakta olmayan alanlarda şarkının kendi bilgisini korur.
    func values(for track: Track, cover: Data?) -> TagValues {
        TagValues(title: title, artist: artist,
                  album: album.isEmpty ? (track.hasKnownAlbum ? track.album : "") : album,
                  genre: genre.isEmpty ? track.genre : genre, year: year.isEmpty ? track.year : year,
                  trackNumber: trackNumber.isEmpty ? track.trackNumber : trackNumber, artwork: cover)
    }

    func differs(from track: Track) -> Bool {
        title != track.title || artist != track.artist
            || (!album.isEmpty && album != track.album) || (!genre.isEmpty && genre != track.genre)
            || (!year.isEmpty && year != track.year) || (!track.hasArtwork && coverURL != nil)
    }
}

/// Ücretsiz ve anahtarsız kaynaklar: iTunes Arama ve MusicBrainz.
enum MetadataLookup {
    static func suggestions(for track: Track) async throws -> [TagSuggestion] {
        let queries = TitleCleaner.queries(title: track.title, artist: track.hasKnownArtist ? track.artist : nil)
        guard let query = queries.first else { return [] }
        var all: [TagSuggestion] = []
        var lastError: Error?
        do { all += try await iTunes(query, duration: track.duration) } catch { lastError = error }
        if (all.map(\.confidence).max() ?? 0) < 0.8 {
            do { all += try await musicBrainz(query, duration: track.duration) } catch { lastError = lastError ?? error }
        }
        if all.isEmpty, let lastError { throw lastError }
        var seen = Set<String>()
        return all.filter { $0.confidence >= 0.45 }
            .sorted { $0.confidence > $1.confidence }
            .filter { seen.insert(($0.title + $0.artist + $0.album).searchKey).inserted }
            .prefix(6).map { $0 }
    }

    static func cover(_ url: URL?) async -> Data? {
        guard let url, let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return LibraryStore.downsizedJPEG(from: data)
    }

    private static func request(_ base: String, _ items: [String: String]) async throws -> Data {
        var components = URLComponents(string: base)!
        components.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        request.setValue("MGMuzik/2.0 (https://github.com/mglabs36/MG-Muzik)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private static func confidence(_ title: String, _ artist: String, _ seconds: Double, _ query: SongQuery, _ duration: Double) -> Double {
        let t = TitleCleaner.similarity(title, query.title)
        let a = query.artist.isEmpty ? 0.4 : TitleCleaner.similarity(artist, query.artist)
        guard t >= 0.5, query.artist.isEmpty || a > 0 else { return 0 }
        let gap = seconds > 0 && duration > 0 ? abs(seconds - duration) : 8
        return 0.45 * t + 0.35 * a + 0.2 * max(0, 1 - gap / 12)
    }

    private struct ITunesReply: Decodable {
        struct Song: Decodable {
            let trackName: String?
            let artistName: String?
            let collectionName: String?
            let primaryGenreName: String?
            let releaseDate: String?
            let trackNumber: Int?
            let trackCount: Int?
            let trackTimeMillis: Double?
            let artworkUrl100: String?
        }
        let results: [Song]
    }

    private static func iTunes(_ query: SongQuery, duration: Double) async throws -> [TagSuggestion] {
        let term = (query.artist + " " + query.title).trimmingCharacters(in: .whitespaces)
        let data = try await request("https://itunes.apple.com/search", [
            "term": term, "media": "music", "entity": "song", "country": "TR", "limit": "10"
        ])
        return try JSONDecoder().decode(ITunesReply.self, from: data).results.compactMap { song in
            guard let title = song.trackName, let artist = song.artistName else { return nil }
            var number = ""
            if let n = song.trackNumber { number = song.trackCount.map { "\(n)/\($0)" } ?? "\(n)" }
            return TagSuggestion(
                title: title, artist: artist, album: song.collectionName ?? "", genre: song.primaryGenreName ?? "",
                year: yearOnly(song.releaseDate ?? ""), trackNumber: number,
                coverURL: song.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "600x600")) },
                source: "iTunes", confidence: confidence(title, artist, (song.trackTimeMillis ?? 0) / 1000, query, duration)
            )
        }
    }

    private struct BrainzReply: Decodable {
        struct Credit: Decodable { let name: String? }
        struct Tag: Decodable { let name: String?; let count: Int? }
        struct Item: Decodable { let number: String? }
        struct Medium: Decodable { let track: [Item]? }
        struct Release: Decodable { let id: String?; let title: String?; let date: String?; let media: [Medium]? }
        struct Recording: Decodable {
            let title: String?
            let length: Double?
            let credits: [Credit]?
            let releases: [Release]?
            let tags: [Tag]?
            enum CodingKeys: String, CodingKey { case title, length, releases, tags, credits = "artist-credit" }
        }
        let recordings: [Recording]
    }

    private static func musicBrainz(_ query: SongQuery, duration: Double) async throws -> [TagSuggestion] {
        func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\\", with: "") + "\"" }
        var text = "recording:" + quoted(query.title)
        if !query.artist.isEmpty { text += " AND artist:" + quoted(query.artist) }
        let data = try await request("https://musicbrainz.org/ws/2/recording", ["query": text, "fmt": "json", "limit": "10"])
        return try JSONDecoder().decode(BrainzReply.self, from: data).recordings.compactMap { item in
            guard let title = item.title else { return nil }
            let artist = (item.credits ?? []).compactMap(\.name).joined(separator: ", ")
            guard !artist.isEmpty else { return nil }
            let release = item.releases?.first { !($0.date ?? "").isEmpty } ?? item.releases?.first
            let genre = item.tags?.max { ($0.count ?? 0) < ($1.count ?? 0) }?.name?.capitalized ?? ""
            return TagSuggestion(
                title: title, artist: artist, album: release?.title ?? "", genre: genre, year: yearOnly(release?.date ?? ""),
                trackNumber: release?.media?.first?.track?.first?.number ?? "",
                coverURL: release?.id.flatMap { URL(string: "https://coverartarchive.org/release/\($0)/front-500") },
                source: "MusicBrainz", confidence: confidence(title, artist, (item.length ?? 0) / 1000, query, duration)
            )
        }
    }
}

/// Eksik veya dağınık bilgili şarkıları tarayıp öneri toplar; onay verilmeden hiçbir şey değiştirmez.
@MainActor
final class TagFixer: ObservableObject {
    struct Proposal: Identifiable {
        let track: Track
        var suggestion: TagSuggestion
        var accepted: Bool
        var id: UUID { track.id }
    }

    @Published var proposals: [Proposal] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isApplying = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published var message: String?
    private var task: Task<Void, Never>?

    static func looksIncomplete(_ track: Track) -> Bool {
        guard !track.isLongForm else { return false }
        return !track.hasKnownArtist || !track.hasKnownAlbum || !track.hasArtwork || track.genre.isEmpty || track.year.isEmpty
            || track.title.searchKey.hasPrefix(track.artist.searchKey + " -") || TitleCleaner.clean(track.title) != track.title
    }

    func scan(_ tracks: [Track]) {
        guard !isScanning else { return }
        let pending = tracks.filter(Self.looksIncomplete)
        proposals = []
        message = nil
        done = 0
        total = pending.count
        guard total > 0 else { message = "Eksik bilgisi olan şarkı bulunmadı."; return }
        isScanning = true
        task = Task { [weak self] in
            var failures = 0
            for track in pending {
                if Task.isCancelled { break }
                var best: TagSuggestion?
                do { best = try await MetadataLookup.suggestions(for: track).first } catch { failures += 1 }
                guard let self else { return }
                if let best, best.confidence >= 0.6, best.differs(from: track) {
                    self.proposals.append(Proposal(track: track, suggestion: best, accepted: best.confidence >= 0.85))
                }
                self.done += 1
                // Servislerin istek sınırına uymak için
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            guard let self else { return }
            self.isScanning = false
            if self.proposals.isEmpty { self.message = failures > self.total / 2 ? "Kaynaklara ulaşılamadı. Bağlantını kontrol edip tekrar dene." : "Öneri bulunamadı." }
        }
    }

    func stop() {
        task?.cancel()
    }

    func applyAccepted(_ library: LibraryStore) async {
        isApplying = true
        defer { isApplying = false }
        var written = 0, onlyApp = 0
        for proposal in proposals where proposal.accepted {
            guard let track = library.track(proposal.track.id) else { continue }
            let cover = track.hasArtwork ? nil : await MetadataLookup.cover(proposal.suggestion.coverURL)
            let error = await library.saveTags(track, proposal.suggestion.values(for: track, cover: cover), toFile: true)
            if error == nil { written += 1 } else { onlyApp += 1 }
        }
        proposals.removeAll { $0.accepted }
        message = "\(written) şarkı dosyasına yazıldı." + (onlyApp > 0 ? " \(onlyApp) şarkının dosyasına yazılamadı, yalnızca uygulamada düzeltildi." : "")
    }
}

extension LibraryStore {
    /// Bilgileri kitaplığa ve istenirse ses dosyasına yazar. Dosyaya yazılamazsa hata metnini döndürür.
    func saveTags(_ track: Track, _ values: TagValues, toFile: Bool) async -> String? {
        var problem: String?
        if toFile {
            do { try await TagWriter.write(values, to: track.fileURL) } catch { problem = error.localizedDescription }
        }
        updateTrack(track.id, with: values)
        return problem
    }
}
