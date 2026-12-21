import Foundation

struct Mix: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tracks: [Track]
}

/// Yalnızca cihazdaki dinleme geçmişine ve şarkı analizine dayanan öneriler.
struct Recommender {
    let tracks: [Track]
    let history: [HistoryEntry]
    let analysis: [UUID: TrackAnalysis]
    var now = Date()

    private var playable: [Track] { tracks.filter { !$0.isLongForm } }

    /// Son çalınma zamanı ve atlama oranına göre karıştırma: yeni çalınanlar sona doğru kayar.
    func shuffled(_ list: [Track], after current: Track? = nil) -> [Track] {
        var lastPlay: [UUID: Date] = [:]
        var skips: [UUID: Int] = [:], plays: [UUID: Int] = [:]
        for entry in history.suffix(2000) {
            lastPlay[entry.id] = entry.date
            plays[entry.id, default: 0] += 1
            if !entry.completed { skips[entry.id, default: 0] += 1 }
        }
        let scored = list.map { track -> (Track, Double) in
            let last = lastPlay[track.id] ?? track.lastPlayedAt
            let hours = last.map { max(0, now.timeIntervalSince($0) / 3600) } ?? 1000
            // 0 (az önce çalındı) ... 1 (günlerdir çalınmadı)
            let rest = 1 - exp(-hours / 30)
            let count = Double(plays[track.id] ?? 0)
            let skipRate = count >= 3 ? Double(skips[track.id] ?? 0) / count : 0
            let weight = max(0.02, (0.05 + 0.95 * rest) * (1 - 0.6 * skipRate) * (track.isFavorite ? 1.25 : 1))
            // Ağırlıklı rastgele sıralama
            return (track, pow(Double.random(in: 0.0001...1), 1 / weight))
        }
        return Self.spread(scored.sorted { $0.1 > $1.1 }.map(\.0), after: current)
    }

    /// Aynı sanatçının art arda gelmesini azaltır.
    static func spread(_ list: [Track], after current: Track?) -> [Track] {
        var rest = list
        var out: [Track] = []
        out.reserveCapacity(list.count)
        var lastArtist = current?.artist
        while !rest.isEmpty {
            let limit = min(rest.count, 12)
            let pick = (0..<limit).first { rest[$0].artist != lastArtist || !rest[$0].hasKnownArtist } ?? 0
            let track = rest.remove(at: pick)
            lastArtist = track.artist
            out.append(track)
        }
        return out
    }

    /// İki şarkının benzerliği (0...1).
    func similarity(_ a: Track, _ b: Track) -> Double {
        var score = 0.0
        if a.hasKnownArtist, a.artist.searchKey == b.artist.searchKey { score += 0.3 }
        if !a.genre.isEmpty, a.genre.searchKey == b.genre.searchKey { score += 0.25 }
        if let x = analysis[a.id], let y = analysis[b.id] {
            let distance = abs(x.energy - y.energy) + 0.7 * abs(x.positivity - y.positivity)
            score += 0.35 * max(0, 1 - distance * 1.6)
            if x.mood == y.mood { score += 0.1 }
        }
        return score
    }

    /// Dinleme alışkanlığına göre bir şarkının ne kadar sevildiği (0...1).
    private func affinity() -> [UUID: Double] {
        var points: [UUID: Double] = [:]
        for entry in history.suffix(3000) {
            let days = now.timeIntervalSince(entry.date) / 86400
            points[entry.id, default: 0] += (entry.completed ? 1 : -0.5) * exp(-days / 45)
        }
        var out: [UUID: Double] = [:]
        for track in tracks {
            let recent = points[track.id] ?? 0
            let base = log1p(Double(track.playCount)) / 5
            out[track.id] = min(1, max(0, 0.35 * base + 0.45 * tanh(recent / 3) + (track.isFavorite ? 0.3 : 0)))
        }
        return out
    }

    /// Sonsuz çalma: çalan şarkıya benzeyen, sevilen ve yakın zamanda çalınmamış şarkılar.
    func continuation(after seed: Track, excluding: Set<UUID>, count: Int = 15) -> [Track] {
        let love = affinity()
        let recent = Set(history.suffix(min(40, playable.count / 3)).map(\.id))
        var pool = playable.filter { $0.id != seed.id && !excluding.contains($0.id) }
        if pool.count < 5 { pool = playable.filter { $0.id != seed.id && !recent.contains($0.id) } }
        if pool.isEmpty { pool = playable.filter { $0.id != seed.id } }
        let ranked = pool.map { track -> (Track, Double) in
            let score = similarity(seed, track) + 0.4 * (love[track.id] ?? 0) - (recent.contains(track.id) ? 0.4 : 0)
            return (track, score + Double.random(in: 0...0.25))
        }
        return Self.spread(ranked.sorted { $0.1 > $1.1 }.prefix(count).map(\.0), after: seed)
    }

    // MARK: Mix'ler

    func mixes() -> [Mix] {
        let all = playable
        guard all.count >= 5 else { return [] }
        // Gün içinde liste sabit kalsın diye günün tarihiyle tohumlanır.
        var random = SeededRandom(seed: UInt64(max(0, now.timeIntervalSince1970 / 86400)))
        let love = affinity()
        let lastPlay = Dictionary(history.map { ($0.id, $0.date) }, uniquingKeysWith: { max($0, $1) })
        func last(_ t: Track) -> Date { lastPlay[t.id] ?? t.lastPlayedAt ?? .distantPast }
        var out: [Mix] = []
        func add(_ id: String, _ title: String, _ subtitle: String, _ icon: String, _ list: [Track], minimum: Int = 4) {
            if list.count >= minimum { out.append(Mix(id: id, title: title, subtitle: subtitle, icon: icon, tracks: Array(list.prefix(30)))) }
        }

        let loved = all.filter { (love[$0.id] ?? 0) > 0.15 }.sorted { (love[$0.id] ?? 0) > (love[$1.id] ?? 0) }
        if !loved.isEmpty {
            // Sevilenlere benzeyen ama az dinlenmiş şarkılarla harmanlanır.
            let seeds = Array(loved.prefix(8))
            let fresh = all.filter { $0.playCount < 3 }.map { t in (t, seeds.map { similarity($0, t) }.max() ?? 0) }
                .sorted { $0.1 > $1.1 }.prefix(15).map(\.0)
            var seen = Set<UUID>()
            let blend = (Array(loved.prefix(18)) + fresh).filter { seen.insert($0.id).inserted }.shuffled(using: &random)
            add("for-you", "Senin İçin", "Sevdiklerin ve benzerleri", "sparkles", blend)
        }

        let monthAgo = now.addingTimeInterval(-30 * 86400)
        var recentCounts: [UUID: Int] = [:]
        for entry in history where entry.date > monthAgo && entry.completed { recentCounts[entry.id, default: 0] += 1 }
        add("heavy", "Yoğun Dinlediklerin", "Son 30 günün en çok çalanları", "flame.fill",
            all.filter { (recentCounts[$0.id] ?? 0) >= 2 }.sorted { (recentCounts[$0.id] ?? 0) > (recentCounts[$1.id] ?? 0) })

        let cutoff = now.addingTimeInterval(-21 * 86400)
        add("rediscover", "Yeniden Keşfet", "Bir zamanlar sevdiğin, uzun süredir çalmadıkların", "arrow.uturn.backward.circle.fill",
            all.filter { ($0.playCount >= 3 || $0.isFavorite) && last($0) < cutoff }.sorted { last($0) < last($1) })

        add("unplayed", "Hiç Çalmadıkların", "Kitaplığında seni bekleyenler", "gift.fill",
            all.filter { $0.playCount == 0 }.shuffled(using: &random))
        add("favorites", "Favori Mix", "Kalp verdiklerin, karışık", "heart.fill", all.filter(\.isFavorite).shuffled(using: &random))

        for mood in Mood.allCases {
            add("mood-" + mood.id, mood.title + " Mix", "Ses analizine göre", mood.icon,
                all.filter { analysis[$0.id]?.mood == mood }.shuffled(using: &random), minimum: 6)
        }
        let genres = Dictionary(grouping: all.filter { !$0.genre.isEmpty }, by: { $0.genre.searchKey })
        for (key, list) in genres.sorted(by: { $0.value.count > $1.value.count }).prefix(4) {
            add("genre-" + key, list[0].genre + " Mix", "Kitaplığındaki " + list[0].genre, "guitars.fill", list.shuffled(using: &random), minimum: 6)
        }
        return out
    }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
