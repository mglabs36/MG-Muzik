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
    private static let triedKey = "mg.lyrics.tried.v4"
    private static let retryAfter: Double = 14 * 86400

    // MARK: - Dışarı açılan işlemler

    /// Sözleri indirip kaydeder. Başarılıysa ilgili ekranlara haber verir.
    static func fetchAndStore(_ track: Track) async -> LyricsOutcome {
        let (found, problem) = await fetch(track)
        guard let found else {
            // Bağlantı veya servis hatasında işaretlenmez, sonra yeniden denenir.
            if problem { return .failed }
            markTried(track.id)
            return .notFound
        }
        await use(found.text, for: track)
        return .found(synced: found.synced)
    }

    /// Sözü kaydeder, ekranlara haber verir ve ayar açıksa dosyaya da yazar.
    static func use(_ text: String, for track: Track) async {
        LyricsStore.store(text, trackID: track.id)
        LyricOffsets.set(0, for: track.id)
        await MainActor.run {
            NotificationCenter.default.post(name: .mgLyricsUpdated, object: track.id)
        }
        if AppSettings.shared.embedLyrics { _ = await LyricsEmbedder.embed(track) }
    }

    // MARK: - Başka yorumcular

    struct Version: Identifiable {
        let id = UUID()
        let title: String
        let artist: String
        let text: String
        /// Şarkı adının tutma oranı
        let match: Double

        var preview: String { text.split(separator: "\n").filter { !String($0).isBlank }.prefix(2).joined(separator: " / ") }
    }

    /// Aynı adlı şarkıyı söyleyen herkes. Söyleyiş hızı farklı olduğundan söz hep süresiz metin olarak verilir.
    static func otherVersions(of track: Track) async -> [Version] {
        var titles: [String] = [], out: [Version] = [], seen = Set<String>()
        for query in TitleCleaner.queries(title: track.title, artist: track.hasKnownArtist ? track.artist : nil) where !titles.contains(query.title) { titles.append(query.title) }
        for title in titles.prefix(3) {
            for request in [["track_name": title], ["q": title]] {
                guard let data = try? await patientGet(sources[0] + "/search", request), let items = try? JSONDecoder().decode([Item].self, from: data) else { continue }
                for item in items where item.instrumental != true {
                    guard let text = item.plain ?? item.synced.map(LyricsStore.stripTimes), let artist = item.artistName, let name = item.trackName else { continue }
                    let match = titleLikeness(item, SongQuery(artist: "", title: title))
                    guard match >= 0.6, seen.insert(artist.searchKey).inserted else { continue }
                    out.append(Version(title: name, artist: artist, text: text, match: match))
                }
            }
            if Task.isCancelled { break }
        }
        return Array(out.sorted { $0.match > $1.match }.prefix(20))
    }

    /// Adı uzun ve kendine özgü şarkılarda (çoğu türkü ve yeniden yorum) başka yorumcunun sözü kendiliğinden kullanılır.
    /// Sanatçısı bilinmeyen şarkıda benzer adlı başka bir şarkıyla karışabileceğinden yapılmaz.
    private static func borrowed(_ track: Track) async -> Found? {
        guard track.hasKnownArtist else { return nil }
        guard let title = TitleCleaner.queries(title: track.title, artist: track.artist).last?.title else { return nil }
        let words = title.searchKey.split { !$0.isLetter && !$0.isNumber }
        guard words.count >= 3, words.joined().count >= 12 else { return nil }
        return await otherVersions(of: track).first { $0.match >= 0.95 }.map { Found(text: $0.text, synced: false) }
    }

    /// Otomatik modda: sözü olmayan ve yakın zamanda denenmemiş şarkı için indirir.
    static func autoFetchIfNeeded(_ track: Track) async {
        guard !track.isLongForm, LyricsStore.raw(for: track).isEmpty, !wasTried(track.id) else { return }
        _ = await fetchAndStore(track)
    }

    /// Aranmış ama hiçbir kaynakta bulunamamış şarkıların kimlikleri.
    static func searchedWithoutLuck() -> Set<String> { Set(attempts().keys) }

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

    /// Kota dolduysa kısa bir bekleyişten sonra bir kez daha dener.
    private static func patientGet(_ base: String, _ query: [String: String]) async throws -> Data? {
        do { return try await get(base, query) } catch Problem.unavailable {
            try await Task.sleep(nanoseconds: 2_500_000_000)
            return try await get(base, query)
        }
    }

    /// Önce şarkının kendi adıyla, bulunamazsa gerçek adı saptanarak, sonra dosya adıyla aranır.
    private static func fetch(_ track: Track) async -> (Found?, Bool) {
        let artist = track.hasKnownArtist ? track.artist : nil
        var tried: [SongQuery] = [], problem = false, plain: Found?

        func search(_ queries: [SongQuery]) async -> Found? {
            let fresh = queries.filter { !tried.contains($0) }
            tried += fresh
            let (found, trouble) = await ask(fresh, duration: track.duration)
            problem = problem || trouble
            if let found, found.synced { return found }
            plain = plain ?? found
            return nil
        }

        if let found = await search(Array(TitleCleaner.queries(title: track.title, artist: artist).prefix(4))) { return (found, false) }
        if Task.isCancelled { return (plain, true) }
        if plain == nil {
            // Etiket yanlış veya eksik yazılmış olabilir: şarkının gerçek adı müzik kataloglarından bulunur.
            let known = ((try? await MetadataLookup.suggestions(for: track)) ?? []).filter { $0.confidence >= 0.55 }.prefix(2)
            if let found = await search(known.flatMap { TitleCleaner.queries(title: $0.title, artist: $0.artist).prefix(2) }) { return (found, false) }
        }
        if Task.isCancelled { return (plain, true) }
        if plain == nil {
            let name = ((track.fileName as NSString).lastPathComponent as NSString).deletingPathExtension
            if let found = await search(Array(TitleCleaner.queries(title: name, artist: nil).prefix(3))) { return (found, false) }
        }
        if let plain { return (plain, false) }

        for query in tried.filter({ !$0.artist.isEmpty }).prefix(5) {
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
        if let found = await borrowed(track) { return (found, false) }
        return (nil, problem)
    }

    /// Verilen adları kaynaklarda sırayla arar. Zamanlı söz bulununca durur, yoksa ilk düz metni döndürür.
    private static func ask(_ queries: [SongQuery], duration: Double) async -> (Found?, Bool) {
        var problem = false, plain: Found?
        for source in sources {
            for query in queries {
                var requests: [[String: String]] = []
                if !query.artist.isEmpty { requests.append(["track_name": query.title, "artist_name": query.artist]) }
                // İkinci kaynak yalnızca ad ve sanatçıyla arama kabul ediyor.
                if source == sources[0] {
                    requests.append(["q": (query.artist + " " + query.title).trimmingCharacters(in: .whitespaces)])
                    // Sanatçı başka yazılmış olabilir; yalnız adla gelenlerde süre kanıt sayılır.
                    if !query.artist.isEmpty { requests.append(["track_name": query.title]) }
                }
                for request in requests {
                    do {
                        guard let data = try await patientGet(source + "/search", request),
                              let items = try? JSONDecoder().decode([Item].self, from: data) else { continue }
                        if let pick = choose(items, for: query, duration: duration) {
                            if pick.synced { return (pick, false) }
                            plain = plain ?? pick
                        }
                    } catch {
                        problem = true
                    }
                    if Task.isCancelled { return (plain, true) }
                }
                if plain != nil { break }
            }
        }
        return (plain, problem)
    }

    /// Kaynakta ad "Sanatçı - Şarkı" diye yazılmışsa sanatçı kısmı sayılmaz.
    private static func titleLikeness(_ item: Item, _ query: SongQuery) -> Double {
        let name = item.trackName ?? "", parts = name.components(separatedBy: " - ")
        let whole = likeness(name, query.title)
        guard parts.count == 2, let artist = item.artistName, likeness(parts[0], artist) >= 0.5 else { return whole }
        return max(whole, likeness(parts[1], query.title))
    }

    /// Yazım farklarını hoş gören benzerlik: "Başkaldırıyorm" ≈ "Başkaldırıyorum", "Adamlar, Ceza" ⊃ "Adamlar".
    static func likeness(_ a: String, _ b: String) -> Double {
        func words(_ s: String) -> [String] {
            let all = TitleCleaner.withoutFeaturing(TitleCleaner.withoutBrackets(s)).searchKey.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        let small = x.count <= y.count ? x : y, large = x.count <= y.count ? y : x
        let hits = small.filter { w in large.contains { near(w, $0) } }.count
        if hits == small.count, small.count < large.count { return max(0.6, Double(hits) / Double(large.count)) }
        // Boşluk farkı: "Deli Zaman" ≈ "Delizaman"
        if near(x.joined(), y.joined()) { return 0.95 }
        return Double(hits) / Double(large.count)
    }

    /// Kısa kelimelerde birebir, uzunlarda bir-iki harf farkıyla eşleşir.
    private static func near(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b), room = min(x.count, y.count) >= 9 ? 2 : (min(x.count, y.count) >= 5 ? 1 : 0)
        guard room > 0, abs(x.count - y.count) <= room else { return false }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var corner = row[0]
            row[0] = i
            for j in 1...y.count {
                let old = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, corner + (x[i - 1] == y[j - 1] ? 0 : 1))
                corner = old
            }
        }
        return row[y.count] <= room
    }

    /// Doğru şarkı olduğundan emin olunan en iyi sonucu seçer. Süre çok farklıysa zamanlı söz kayacağı için düz metni alınır.
    private static func choose(_ items: [Item], for query: SongQuery, duration: Double) -> Found? {
        var best: (score: Double, found: Found)?
        for item in items where item.instrumental != true {
            let title = titleLikeness(item, query)
            let artist = query.artist.isEmpty ? 0.5 : likeness(item.artistName ?? "", query.artist)
            let gap = duration > 0 && (item.duration ?? 0) > 0 ? abs(item.duration! - duration) : 5
            // Adın yalnızca bir bölümü tutuyorsa başka şarkı olabilir; süre de tutmalıdır.
            guard title >= 0.85 || (title >= 0.6 && gap <= 3) else { continue }
            // Sanatçı bilinmiyorsa ya da tutmuyorsa süre kanıt sayılır; ad da kısa ve yaygın olmamalıdır.
            let telling = query.title.searchKey.count >= 8
            guard artist >= 0.5 && !query.artist.isEmpty || (title >= 0.95 && gap <= (telling ? 2 : 0.7)) else { continue }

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
