import Foundation

struct Badge: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let value: Double
    let goal: Double

    var isEarned: Bool { value >= goal }
    var fraction: Double { min(1, max(0, value / goal)) }
}

enum BadgeBook {
    static func badges(tracks: [Track], history: [HistoryEntry], calendar: Calendar = .current) -> [Badge] {
        let hours = tracks.reduce(0) { $0 + $1.listenedSeconds } / 3600
        let plays = Double(tracks.reduce(0) { $0 + $1.playCount })
        let artists = Double(Set(tracks.filter { $0.playCount > 0 && $0.hasKnownArtist }.map(\.artist)).count)
        let favorites = Double(tracks.filter(\.isFavorite).count)
        let streak = Double(longestStreak(history.map(\.date), calendar: calendar))
        let clock = history.map { calendar.component(.hour, from: $0.date) }
        let night = Double(clock.filter { $0 < 5 }.count), morning = Double(clock.filter { (5..<8).contains($0) }.count)
        let top = Double(tracks.map(\.playCount).max() ?? 0)

        var out: [Badge] = []
        func add(_ id: String, _ title: String, _ detail: String, _ icon: String, _ value: Double, _ goal: Double) {
            out.append(Badge(id: id, title: title, detail: detail, icon: icon, value: value, goal: goal))
        }
        add("saat1", "İlk Saat", "1 saat dinle", "clock", hours, 1)
        add("saat10", "Isındık", "10 saat dinle", "clock.fill", hours, 10)
        add("saat100", "Yüzler Kulübü", "100 saat dinle", "medal.fill", hours, 100)
        add("saat500", "Efsane", "500 saat dinle", "crown.fill", hours, 500)
        add("calma100", "Yüzüncü Şarkı", "100 kez şarkı çal", "play.circle.fill", plays, 100)
        add("calma1000", "Bin Bir Şarkı", "1000 kez şarkı çal", "star.circle.fill", plays, 1000)
        add("seri3", "Üç Gün Üst Üste", "3 gün arka arkaya dinle", "flame", streak, 3)
        add("seri7", "Tam Hafta", "7 gün arka arkaya dinle", "flame.fill", streak, 7)
        add("seri30", "Bir Ay Aralıksız", "30 gün arka arkaya dinle", "calendar", streak, 30)
        add("sanatci10", "Meraklı", "10 farklı sanatçı dinle", "person.2.fill", artists, 10)
        add("sanatci50", "Kâşif", "50 farklı sanatçı dinle", "globe.europe.africa.fill", artists, 50)
        add("favori25", "Gönül Listesi", "25 şarkıyı beğen", "heart.fill", favorites, 25)
        add("tekrar50", "Takıntı", "Bir şarkıyı 50 kez çal", "repeat.1", top, 50)
        add("gece", "Gece Kuşu", "Gece 00–05 arası 25 şarkı", "moon.stars.fill", night, 25)
        add("sabah", "Erkenci", "Sabah 05–08 arası 25 şarkı", "sunrise.fill", morning, 25)
        return out
    }

    /// En uzun kesintisiz gün serisi.
    static func longestStreak(_ dates: [Date], calendar: Calendar) -> Int {
        let days = Set(dates.map { calendar.startOfDay(for: $0) }).sorted()
        var best = days.isEmpty ? 0 : 1, run = best
        for (a, b) in zip(days, days.dropFirst()) {
            run = calendar.dateComponents([.day], from: a, to: b).day == 1 ? run + 1 : 1
            best = max(best, run)
        }
        return best
    }
}
