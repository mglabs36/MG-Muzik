import Foundation

/// Şarkının ses analizi: ses seviyesi, sessizlikler, tempo, ton ve ruh hali tahmini.
struct TrackAnalysis: Codable, Sendable, Equatable {
    static let currentVersion = 2

    var version = TrackAnalysis.currentVersion
    /// Bütünleşik ses yüksekliği (LUFS).
    var loudness = -16.0
    /// Tepe değer (dBFS).
    var peak = 0.0
    var duration = 0.0
    /// İlk ve son duyulabilir an (sn).
    var audibleStart = 0.0
    var audibleEnd = 0.0
    /// Ana enerjinin başladığı ve sönmeye başladığı an (sn).
    var introEnd = 0.0
    var outroStart = 0.0
    /// 0 ise tempo güvenilir bulunamadı.
    var bpm = 0.0
    /// Baştaki ve sondaki bölümde bir vuruşun denk geldiği an (sn).
    var firstBeat = 0.0
    var lastBeat = 0.0
    /// 0...11 (Do = 0), bilinmiyorsa -1.
    var key = -1
    var isMinor = false
    /// 0...1
    var energy = 0.5
    var positivity = 0.5
    var mood = Mood.relaxed
    /// Geçiş için ayrıntılar; eski sürümde yapılmış analizlerde yoktur.
    var mix: MixInfo?
}

/// Şarkının başının ve sonunun geçişte kullanılan ölçümleri.
struct MixInfo: Codable, Sendable, Equatable {
    /// Ölçülen baş ve son bölümün uzunluğu ve adımı (sn).
    static let span = 32.0
    static let step = 0.5
    /// Ritim ancak bu belirginliğin üstündeyse eşitlenir.
    static let clear = 1.9

    /// Baştaki ve sondaki yerel tempo; çalarak kaydedilen şarkılarda ikisi farklı olabilir.
    var headBPM = 0.0
    var tailBPM = 0.0
    var headClarity = 0.0
    var tailClarity = 0.0
    /// Baş ve son bölümde bir ölçü başının anı (sn).
    var firstBar = 0.0
    var lastBar = 0.0
    /// Şarkının ortalamasına göre ses gücü (1 = ortalama).
    var head: [Float] = []
    var tail: [Float] = []
}

enum Mood: String, Codable, CaseIterable, Identifiable, Sendable {
    case energetic, happy, relaxed, calm, sad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .energetic: return "Enerjik"
        case .happy: return "Neşeli"
        case .relaxed: return "Rahat"
        case .calm: return "Sakin"
        case .sad: return "Hüzünlü"
        }
    }

    var icon: String {
        switch self {
        case .energetic: return "bolt.fill"
        case .happy: return "sun.max.fill"
        case .relaxed: return "cup.and.saucer.fill"
        case .calm: return "leaf.fill"
        case .sad: return "cloud.rain.fill"
        }
    }

    /// Aramada bu ruh halini bulduran kelimeler (sadeleştirilmiş yazımla).
    var keywords: [String] {
        switch self {
        case .energetic: return ["enerjik", "hareketli", "spor", "hizli", "parti", "energetic", "workout"]
        case .happy: return ["neseli", "mutlu", "eglenceli", "pozitif", "happy"]
        case .relaxed: return ["rahat", "keyifli", "yolculuk", "chill", "relax"]
        case .calm: return ["sakin", "huzurlu", "uyku", "dinlendirici", "calm", "sleep"]
        case .sad: return ["huzunlu", "uzgun", "duygusal", "melankolik", "damar", "sad"]
        }
    }

    static func estimate(energy: Double, positivity: Double) -> Mood {
        if energy >= 0.6 { return positivity >= 0.6 ? .happy : .energetic }
        if energy <= 0.4 { return positivity >= 0.5 ? .calm : .sad }
        return positivity >= 0.6 ? .happy : (positivity < 0.35 ? .sad : .relaxed)
    }
}
