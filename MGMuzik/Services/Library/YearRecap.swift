import Foundation

/// Bir yılın dinleme özeti; yalnızca cihazdaki geçmişten hesaplanır.
struct YearRecap: Equatable {
    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let seconds: Double
        var track: Track?
    }

    let year: Int
    var seconds = 0.0
    var plays = 0
    var songs: [Item] = []
    var artists: [Item] = []
    var genre: String?
    var mood: Mood?
    /// 1...12
    var topMonth: Int?
    /// 0...23
    var topHour: Int?
    var longestStreak = 0
    var firstDate: Date?

    static func years(_ entries: [HistoryEntry], calendar: Calendar = .current) -> [Int] {
        Set(entries.map { calendar.component(.year, from: $0.date) }).sorted(by: >)
    }

    init(year: Int, entries all: [HistoryEntry], tracks: [Track], analysis: [UUID: TrackAnalysis], calendar: Calendar = .current) {
        self.year = year
        let entries = all.filter { calendar.component(.year, from: $0.date) == year }
        firstDate = entries.map(\.date).min()
        plays = entries.count
        seconds = entries.reduce(0) { $0 + $1.seconds }
        let lookup = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var bySong: [UUID: (Double, Int)] = [:], byArtist: [String: (Double, Set<UUID>)] = [:]
        var genres: [String: (String, Double)] = [:], moods: [Mood: Double] = [:], months: [Int: Double] = [:], hours: [Int: Double] = [:]
        var days = Set<Date>()
        for e in entries {
            months[calendar.component(.month, from: e.date), default: 0] += e.seconds
            hours[calendar.component(.hour, from: e.date), default: 0] += e.seconds
            days.insert(calendar.startOfDay(for: e.date))
            guard let t = lookup[e.id] else { continue }
            bySong[t.id, default: (0, 0)].0 += e.seconds
            bySong[t.id]!.1 += 1
            if t.hasKnownArtist {
                byArtist[t.artist, default: (0, [])].0 += e.seconds
                byArtist[t.artist]!.1.insert(t.id)
            }
            if !t.genre.isEmpty { genres[t.genre.searchKey, default: (t.genre, 0)].1 += e.seconds }
            if let m = analysis[t.id]?.mood { moods[m, default: 0] += e.seconds }
        }
        songs = bySong.sorted { $0.value.0 > $1.value.0 }.prefix(5).compactMap { id, v in
            lookup[id].map { Item(id: id.uuidString, title: $0.title, detail: "\($0.artist) • \(v.1) kez", seconds: v.0, track: $0) }
        }
        artists = byArtist.sorted { $0.value.0 > $1.value.0 }.prefix(5).map { name, v in
            Item(id: name, title: name, detail: "\(v.1.count) şarkı", seconds: v.0, track: tracks.first { $0.artist == name && $0.hasArtwork })
        }
        genre = genres.values.max { $0.1 < $1.1 }?.0
        mood = moods.max { $0.value < $1.value }?.key
        topMonth = months.max { $0.value < $1.value }?.key
        topHour = hours.max { $0.value < $1.value }?.key
        var run = 0
        var last: Date?
        for day in days.sorted() {
            run = last.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == day ? run + 1 : 1
            longestStreak = max(longestStreak, run)
            last = day
        }
    }
}
