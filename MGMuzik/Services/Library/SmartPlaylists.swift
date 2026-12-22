import Foundation

struct SmartRule: Codable, Hashable, Identifiable, Sendable {
    enum Field: String, Codable, CaseIterable, Identifiable, Sendable {
        case favorite, neverPlayed, hasLyrics
        case artist, album, genre, title
        case mood
        case yearFrom, yearTo, playsAtLeast, playsAtMost, notPlayedDays, playedDays, addedDays, longerThan, shorterThan
        var id: String { rawValue }

        enum Kind { case flag, text, mood, number }

        var kind: Kind {
            switch self {
            case .favorite, .neverPlayed, .hasLyrics: return .flag
            case .artist, .album, .genre, .title: return .text
            case .mood: return .mood
            default: return .number
            }
        }

        var title: String {
            switch self {
            case .favorite: return "Favori olanlar"
            case .neverPlayed: return "Hiç çalınmamış"
            case .hasLyrics: return "Sözü olanlar"
            case .artist: return "Sanatçı içerir"
            case .album: return "Albüm içerir"
            case .genre: return "Tür içerir"
            case .title: return "Şarkı adı içerir"
            case .mood: return "Ruh hali"
            case .yearFrom: return "Şu yıl ve sonrası"
            case .yearTo: return "Şu yıl ve öncesi"
            case .playsAtLeast: return "En az şu kadar çalınmış"
            case .playsAtMost: return "En çok şu kadar çalınmış"
            case .notPlayedDays: return "Şu kadar gündür çalınmamış"
            case .playedDays: return "Son şu kadar günde çalınmış"
            case .addedDays: return "Son şu kadar günde eklenmiş"
            case .longerThan: return "Şu kadar dakikadan uzun"
            case .shorterThan: return "Şu kadar dakikadan kısa"
            }
        }

        var defaultNumber: Int {
            switch self {
            case .yearFrom: return 2000
            case .yearTo: return 1999
            case .playsAtLeast: return 5
            case .playsAtMost: return 2
            case .longerThan, .shorterThan: return 4
            default: return 30
            }
        }
    }

    var id = UUID()
    var field: Field = .favorite
    var text = ""
    var number = 30
    var mood: Mood = .energetic
}

struct SmartPlaylist: Codable, Hashable, Identifiable, Sendable {
    enum Order: String, Codable, CaseIterable, Identifiable, Sendable {
        case title, artist, mostPlayed, leastRecent, newest, random
        var id: String { rawValue }

        var title: String {
            switch self {
            case .title: return "Şarkı adı"
            case .artist: return "Sanatçı"
            case .mostPlayed: return "En çok çalınan"
            case .leastRecent: return "En uzun süredir çalınmayan"
            case .newest: return "Yeni eklenen"
            case .random: return "Rastgele (her gün değişir)"
            }
        }
    }

    var id = UUID()
    var name = ""
    var rules: [SmartRule] = [SmartRule()]
    var matchAll = true
    var order: Order = .title
    /// 0 = sınırsız
    var limit = 0

    func tracks(from all: [Track], analysis: [UUID: TrackAnalysis], now: Date = Date(),
                hasLyrics: (Track) -> Bool = { !LyricsStore.raw(for: $0).isEmpty }) -> [Track] {
        guard !rules.isEmpty else { return [] }
        func matches(_ rule: SmartRule, _ t: Track) -> Bool {
            func contains(_ value: String) -> Bool { !rule.text.isBlank && value.searchKey.contains(rule.text.searchKey) }
            func days(_ date: Date) -> Double { now.timeIntervalSince(date) / 86400 }
            switch rule.field {
            case .favorite: return t.isFavorite
            case .neverPlayed: return t.playCount == 0
            case .hasLyrics: return hasLyrics(t)
            case .artist: return contains(t.artist)
            case .album: return contains(t.album)
            case .genre: return contains(t.genre)
            case .title: return contains(t.title)
            case .mood: return analysis[t.id]?.mood == rule.mood
            case .yearFrom: return (Int(t.year) ?? 0) >= rule.number
            case .yearTo: return Int(t.year).map { $0 <= rule.number } ?? false
            case .playsAtLeast: return t.playCount >= rule.number
            case .playsAtMost: return t.playCount <= rule.number
            case .notPlayedDays: return t.lastPlayedAt.map { days($0) >= Double(rule.number) } ?? true
            case .playedDays: return t.lastPlayedAt.map { days($0) <= Double(rule.number) } ?? false
            case .addedDays: return days(t.addedAt) <= Double(rule.number)
            case .longerThan: return t.duration > Double(rule.number) * 60
            case .shorterThan: return t.duration < Double(rule.number) * 60
            }
        }
        var list = all.filter { t in matchAll ? rules.allSatisfy { matches($0, t) } : rules.contains { matches($0, t) } }
        func byTitle(_ a: Track, _ b: Track) -> Bool { a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending }
        switch order {
        case .title: list.sort(by: byTitle)
        case .artist: list.sort { $0.artist == $1.artist ? byTitle($0, $1) : $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .mostPlayed: list.sort { $0.playCount == $1.playCount ? byTitle($0, $1) : $0.playCount > $1.playCount }
        case .leastRecent: list.sort { ($0.lastPlayedAt ?? .distantPast) < ($1.lastPlayedAt ?? .distantPast) }
        case .newest: list.sort { $0.addedAt > $1.addedAt }
        case .random:
            var random = SeededRandom(seed: UInt64(max(0, now.timeIntervalSince1970 / 86400)))
            list.sort { $0.id.uuidString < $1.id.uuidString }
            list.shuffle(using: &random)
        }
        return limit > 0 ? Array(list.prefix(limit)) : list
    }
}

@MainActor
final class SmartPlaylistStore: ObservableObject {
    @Published private(set) var lists: [SmartPlaylist] = []
    private static var file: URL { Storage.appSupport.appendingPathComponent("smart-playlists.json") }

    init() {
        if let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode([SmartPlaylist].self, from: data) { lists = saved }
    }

    func save(_ list: SmartPlaylist) {
        if let i = lists.firstIndex(where: { $0.id == list.id }) { lists[i] = list } else { lists.append(list) }
        write()
    }

    func delete(_ list: SmartPlaylist) {
        lists.removeAll { $0.id == list.id }
        write()
    }

    func merge(_ other: [SmartPlaylist]) {
        for list in other where !lists.contains(where: { $0.id == list.id }) { lists.append(list) }
        write()
    }

    private func write() {
        if let data = try? JSONEncoder().encode(lists) { try? data.write(to: Self.file, options: .atomic) }
    }
}
