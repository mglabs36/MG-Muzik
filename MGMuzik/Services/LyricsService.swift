import Foundation

extension Notification.Name {
    /// Bir şarkının sözleri indirilip kaydedildiğinde yayınlanır (object: şarkı UUID'si).
    static let mgLyricsUpdated = Notification.Name("mg.lyrics.updated")
}

enum LyricsOutcome {
    case found(synced: Bool)
    case notFound
    case failed
}

/// Şarkı sözlerini LRCLIB (ücretsiz, anahtarsız açık servis) üzerinden indirir.
enum LyricsService {
    private struct Item: Decodable {
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?

        var best: (text: String, synced: Bool)? {
            if instrumental == true { return nil }
            if let s = syncedLyrics, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (s, true) }
            if let p = plainLyrics, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (p, false) }
            return nil
        }
    }

    private static let base = "https://lrclib.net/api"
    private static let unknownArtist = "Bilinmeyen Sanatçı"
    private static let unknownAlbum = "Bilinmeyen Albüm"
    private static let triedKey = "mg.lyrics.tried"

    // MARK: - Dışarı açılan işlemler

    /// Sözleri indirip kaydeder. Başarılıysa ilgili ekranlara haber verir.
    static func fetchAndStore(_ track: Track) async -> LyricsOutcome {
        let result = await fetch(track)
        switch result {
        case .success(let value?):
            LyricsStore.store(value.text, trackID: track.id)
            await MainActor.run {
                NotificationCenter.default.post(name: .mgLyricsUpdated, object: track.id)
            }
            return .found(synced: value.synced)
        case .success(nil):
            return .notFound
        case .failure:
            return .failed
        }
    }

    /// Otomatik modda: sözü olmayan ve daha önce denenmemiş şarkı için indirir.
    static func autoFetchIfNeeded(_ track: Track) async {
        guard LyricsStore.raw(for: track).isEmpty, !wasTried(track.id) else { return }
        let outcome = await fetchAndStore(track)
        if case .notFound = outcome { markTried(track.id) }
    }

    static func hasLyrics(_ track: Track) -> Bool {
        !LyricsStore.raw(for: track).isEmpty
    }

    // MARK: - İç işleyiş

    private static func wasTried(_ id: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: triedKey) ?? []).contains(id.uuidString)
    }

    private static func markTried(_ id: UUID) {
        var list = UserDefaults.standard.stringArray(forKey: triedKey) ?? []
        list.append(id.uuidString)
        UserDefaults.standard.set(Array(list.suffix(5000)), forKey: triedKey)
    }

    private static func makeRequest(_ path: String, _ query: [URLQueryItem]) -> URLRequest? {
        var components = URLComponents(string: base + path)
        components?.queryItems = query
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MGMuzik/1.0 (https://github.com/mglabs36/MG-Muzik)", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// .success(nil) = bulunamadı, .failure = ağ hatası.
    private static func fetch(_ track: Track) async -> Result<(text: String, synced: Bool)?, Error> {
        let hasArtist = track.artist != unknownArtist
        let hasAlbum = track.album != unknownAlbum
        let seconds = Int(track.duration.rounded())

        do {
            // 1) Tam eşleşme: başlık + sanatçı + albüm + süre
            if hasArtist, hasAlbum, seconds > 0,
               let request = makeRequest("/get", [
                URLQueryItem(name: "track_name", value: track.title),
                URLQueryItem(name: "artist_name", value: track.artist),
                URLQueryItem(name: "album_name", value: track.album),
                URLQueryItem(name: "duration", value: String(seconds))
               ]) {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode == 200,
                   let item = try? JSONDecoder().decode(Item.self, from: data),
                   let best = item.best {
                    return .success(best)
                }
            }

            // 2) Arama
            var queries: [[URLQueryItem]] = []
            var first = [URLQueryItem(name: "track_name", value: track.title)]
            if hasArtist { first.append(URLQueryItem(name: "artist_name", value: track.artist)) }
            queries.append(first)
            if hasArtist {
                queries.append([URLQueryItem(name: "q", value: "\(track.artist) \(track.title)")])
            }

            for query in queries {
                guard let request = makeRequest("/search", query) else { continue }
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let items = try? JSONDecoder().decode([Item].self, from: data) else { continue }
                if let pick = choose(items, duration: track.duration) { return .success(pick) }
            }
            return .success(nil)
        } catch {
            return .failure(error)
        }
    }

    /// Süresi en yakın olanı seçer (en fazla 5 sn fark); eşitlikte zaman etiketlisini tercih eder.
    private static func choose(_ items: [Item], duration: Double) -> (text: String, synced: Bool)? {
        var best: (text: String, synced: Bool, diff: Double)?
        for item in items {
            guard let lyrics = item.best else { continue }
            let diff = duration > 0 ? abs((item.duration ?? duration) - duration) : 0
            if duration > 0, diff > 5 { continue }
            if let current = best {
                let better = diff < current.diff - 0.5 || (abs(diff - current.diff) <= 0.5 && lyrics.synced && !current.synced)
                if better { best = (lyrics.text, lyrics.synced, diff) }
            } else {
                best = (lyrics.text, lyrics.synced, diff)
            }
        }
        if let best = best { return (best.text, best.synced) }
        return nil
    }
}

/// Kitaplıktaki tüm sözsüz şarkılar için toplu indirme.
@MainActor
final class BulkLyricsDownloader: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var found = 0
    private var task: Task<Void, Never>?

    func start(tracks: [Track]) {
        guard !isRunning else { return }
        let pending = tracks.filter { !LyricsService.hasLyrics($0) }
        total = pending.count
        done = 0
        found = 0
        guard total > 0 else { return }
        isRunning = true
        task = Task { [weak self] in
            for track in pending {
                if Task.isCancelled { break }
                let outcome = await LyricsService.fetchAndStore(track)
                guard let self = self else { return }
                if case .found = outcome { self.found += 1 }
                self.done += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            self?.isRunning = false
        }
    }

    func cancel() {
        task?.cancel()
        isRunning = false
    }
}
