import Foundation

/// Şarkı başına söz kaydırması (sn). Artı değer sözleri geciktirir, eksi değer öne alır.
enum LyricOffsets {
    private static let key = "mg.lyrics.offsets"

    static var all: [String: Double] { UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:] }

    static func value(_ id: UUID) -> Double { all[id.uuidString] ?? 0 }

    static func set(_ seconds: Double, for id: UUID) {
        var values = all
        values[id.uuidString] = seconds == 0 ? nil : min(30, max(-30, seconds))
        UserDefaults.standard.set(values, forKey: key)
    }
}
