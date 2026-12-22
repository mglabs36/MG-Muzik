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

/// Şarkı sözlerini ücretsiz ve anahtarsız açık servislerden indirir.
/// Sıra: LRCLIB → LRCMux → lyrics.ovh
enum LyricsService {
    struct Item: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?

        var synced: String? { syncedLyrics.flatMap { $0.isBlank ? nil : $0 } }
        var plain: String? { plainLyrics.flatMap { $0.isBlank ? nil : $0 } }
    }

    private struct Found {
        var text: String
        var synced: Bool
    }

    private enum Problem: Error { case unavailable }

    private static let sources = ["https://lrclib.net/api", "https://api.lrcmux.dev/compat/lrclib/api"]
    private static let triedKey = "mg.lyrics.tried.v2"
    private static let retryAfter: Double = 14 * 86400

    // MARK: - Dışarı açılan işlemler

    /// Sözleri indirip kaydeder. Başarılıysa ilgili ekranlara haber verir.
    static func fetchAndStore(_ track: Track) async -> LyricsOutcome {
        let (found, problem) = await fetch(track)
        guard let found else { return problem ? .failed : .notFound }
        LyricsStore.store(found.text, trackID: track.id)
        LyricOffsets.set(0, for: track.id)
        await MainActor.run {
            NotificationCenter.default.post(name: .mgLyricsUpdated, object: track.id)
        }
        if AppSettings.shared.embedLyrics { _ = await LyricsEmbedder.embed(track) }
        return .found(synced: found.synced)
    }

    /// Otomatik modda: sözü olmayan ve yakın zamanda denenmemiş şarkı için indirir.
    static func autoFetchIfNeeded(_ track: Track) async {
        guard !track.isLongForm, LyricsStore.raw(for: track).isEmpty, !wasTried(track.id) else { return }
        // Bağlantı veya servis hatasında işaretlenmez, sonraki çalışta yeniden denenir.
        if case .notFound = await fetchAndStore(track) { markTried(track.id) }
    }

    static func hasLyrics(_ track: Track) -> Bool { !LyricsStore.raw(for: track).isEmpty }

    /// Şarkı bilgisi düzeltilince otomatik arama yeniden denenebilsin.
    static func forgetAttempt(_ id: UUID) {
        var tried = attempts()
        tried[id.uuidString] = nil
        UserDefaults.standard.set(tried, forKey: triedKey)
    }

    // MARK: - İç işleyiş

    private static func attempts() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: triedKey) as? [String: Double] ?? [:]
    }

    private static func wasTried(_ id: UUID) -> Bool {
        guard let time = attempts()[id.uuidString] else { return false }
        return Date().timeIntervalSince1970 - time < retryAfter
    }

    private static func markTried(_ id: UUID) {
        var tried = attempts()
        tried[id.uuidString] = Date().timeIntervalSince1970
        UserDefaults.standard.set(tried, forKey: triedKey)
    }

    private static func get(_ base: String, _ query: [String: String]) async throws -> Data? {
        var components = URLComponents(string: base)
        if !query.isEmpty { components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("MGMuzik/2.0 (https://github.com/mglabs36/MG-Muzik)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return data }
        if status == 429 || status >= 500 { throw Problem.unavailable }
        return nil
    }

    private static func fetch(_ track: Track) async -> (Found?, Bool) {
        let queries = TitleCleaner.queries(title: track.title, artist: track.hasKnownArtist ? track.artist : nil)
        var problem = false
        var plain: Found?

        for source in sources {
            for query in queries.prefix(4) {
                var requests: [[String: String]] = []
                if !query.artist.isEmpty { requests.append(["track_name": query.title, "artist_name": query.artist]) }
                requests.append(["q": (query.artist + " " + query.title).trimmingCharacters(in: .whitespaces)])
                for request in requests {
                    do {
                        guard let data = try await get(source + "/search", request),
                              let items = try? JSONDecoder().decode([Item].self, from: data) else { continue }
                        if let pick = choose(items, for: query, duration: track.duration) {
                            if pick.synced { return (pick, false) }
                            if plain == nil { plain = pick }
                        }
                    } catch {
                        problem = true
                    }
                    if Task.isCancelled { return (plain, true) }
                }
                if plain != nil { break }
            }
        }
        if let plain { return (plain, false) }

        for query in queries.prefix(3) where !query.artist.isEmpty {
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?"))
            guard let artist = query.artist.addingPercentEncoding(withAllowedCharacters: allowed),
                  let title = query.title.addingPercentEncoding(withAllowedCharacters: allowed) else { continue }
            do {
                if let data = try await get("https://api.lyrics.ovh/v1/\(artist)/\(title)", [:]),
                   let answer = try? JSONDecoder().decode([String: String].self, from: data),
                   let text = answer["lyrics"], !text.isBlank {
                    return (Found(text: text, synced: false), false)
                }
            } catch {
                problem = true
            }
        }
        return (nil, problem)
    }

    /// Doğru şarkı olduğundan emin olunan en iyi sonucu seçer. Süre çok farklıysa zamanlı söz kayacağı için düz metni alınır.
    private static func choose(_ items: [Item], for query: SongQuery, duration: Double) -> Found? {
        var best: (score: Double, found: Found)?
        for item in items where item.instrumental != true {
            let title = TitleCleaner.similarity(item.trackName ?? "", query.title)
            let artist = query.artist.isEmpty ? 0.5 : TitleCleaner.similarity(item.artistName ?? "", query.artist)
            let gap = duration > 0 && (item.duration ?? 0) > 0 ? abs(item.duration! - duration) : 5
            guard title >= 0.5 else { continue }
            // Sanatçı bilinmiyorsa ya da tutmuyorsa süre kanıt sayılır.
            guard artist >= 0.5 && !query.artist.isEmpty || (title >= 0.99 && gap <= 2) else { continue }

            let found: Found
            if let synced = item.synced, gap <= 4 {
                found = Found(text: synced, synced: true)
            } else if let text = item.plain ?? item.synced.map(LyricsStore.stripTimes) {
                found = Found(text: text, synced: false)
            } else {
                continue
            }
            let score = title * 2 + artist * 2 - min(gap, 30) / 10 + (found.synced ? 2 : 0)
            if score > (best?.score ?? -100) { best = (score, found) }
        }
        return best?.found
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Kitaplıktaki tüm sözsüz şarkılar için toplu indirme.
@MainActor
final class BulkLyricsDownloader: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var found = 0
    private var task: Task<Void, Never>?
    private var run = 0

    func start(tracks: [Track]) {
        guard !isRunning else { return }
        let pending = tracks.filter { !$0.isLongForm && !LyricsService.hasLyrics($0) }
        total = pending.count
        done = 0
        found = 0
        guard total > 0 else { return }
        isRunning = true
        run += 1
        let mine = run
        task = Task { [weak self] in
            for track in pending {
                if Task.isCancelled { return }
                let outcome = await LyricsService.fetchAndStore(track)
                guard let self, self.run == mine else { return }
                if case .found = outcome { self.found += 1 }
                self.done += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            self?.isRunning = false
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        run += 1
        isRunning = false
    }
}

/// Uygulamadaki sözleri ses dosyalarının içine yazar: süresi olan sözler [dd:ss.ss] süreleriyle, olmayanlar düz metin olarak.
@MainActor
final class LyricsEmbedder: ObservableObject {
    enum Outcome { case written, already, noLyrics, failed }

    @Published private(set) var isRunning = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var message: String?
    private var task: Task<Void, Never>?

    nonisolated static func plainText(_ raw: String) -> String {
        LyricsStore.stripTimes(raw)
            .replacingOccurrences(of: "<\\d+:\\d+(\\.\\d+)?>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Dosyaya yazılacak metin.
    nonisolated static func embeddedText(_ raw: String, offset: Double = 0) -> String {
        let lyrics = LyricsStore.parse(raw)
        guard lyrics.isSynced else { return plainText(raw) }
        return lyrics.lines.map { line in
            let hundredths = Int((max(0, (line.time ?? 0) + offset) * 100).rounded())
            let stamp = String(format: "[%02d:%02d.%02d]", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
            return stamp + line.text.replacingOccurrences(of: "<\\d+:\\d+(\\.\\d+)?>", with: "", options: .regularExpression)
        }.joined(separator: "\n")
    }

    /// `allowRemoval`: kullanıcı sözü bilerek sildiyse dosyadaki söz de silinir.
    nonisolated static func embed(_ track: Track, allowRemoval: Bool = false) async -> Outcome {
        let url = track.fileURL
        let raw = LyricsStore.raw(for: track)
        let text = plainText(raw).isEmpty ? "" : embeddedText(raw, offset: LyricOffsets.value(track.id))
        if text.isEmpty, !allowRemoval { return .noLyrics }
        let existing = await Task.detached(priority: .utility) { TagIO.read(url)?.lyrics ?? "" }.value
        if existing == text { return .already }
        // Uygulamada düz metin, dosyada aynı sözün zamanlısı varsa süreler silinmesin.
        if !text.isEmpty, !LyricsStore.parse(raw).isSynced, plainText(existing) == text { return .already }
        do {
            try await TagWriter.write(TagValues(lyrics: text, onlyLyrics: true), to: url)
            return .written
        } catch {
            return .failed
        }
    }

    func start(_ tracks: [Track]) {
        guard !isRunning else { return }
        let pending = tracks.filter { LyricsService.hasLyrics($0) }
        done = 0
        total = pending.count
        message = nil
        guard total > 0 else { message = "Gömülecek söz yok. Önce sözleri indir."; return }
        isRunning = true
        task = Task { [weak self] in
            var written = 0, already = 0, failed = 0
            for track in pending {
                if Task.isCancelled { break }
                switch await Self.embed(track) {
                case .written: written += 1
                case .already: already += 1
                case .failed: failed += 1
                case .noLyrics: break
                }
                self?.done += 1
            }
            self?.isRunning = false
            self?.message = "\(written) şarkının sözü dosyasına yazıldı."
                + (already > 0 ? " \(already) dosyada zaten vardı." : "")
                + (failed > 0 ? " \(failed) dosyaya yazılamadı; bu dosyalar değişmedi." : "")
        }
    }

    func cancel() { task?.cancel() }
}
