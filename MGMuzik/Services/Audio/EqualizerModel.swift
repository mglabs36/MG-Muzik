import Foundation
import AVFoundation

struct EQBand: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case lowShelf, peak, highShelf, highPass, lowPass
        var id: String { rawValue }

        var title: String {
            switch self {
            case .lowShelf: return "Alçak Raf"
            case .peak: return "Tepe"
            case .highShelf: return "Yüksek Raf"
            case .highPass: return "Alçak Kesim"
            case .lowPass: return "Yüksek Kesim"
            }
        }

        var usesGain: Bool { self == .lowShelf || self == .peak || self == .highShelf }
        var usesQ: Bool { self == .peak }

        var unitType: AVAudioUnitEQFilterType {
            switch self {
            case .lowShelf: return .lowShelf
            case .peak: return .parametric
            case .highShelf: return .highShelf
            case .highPass: return .highPass
            case .lowPass: return .lowPass
            }
        }
    }

    var id = UUID()
    var kind: Kind = .peak
    var frequency: Double = 1000
    var gain: Double = 0
    var q: Double = 1

    /// Q değerinin oktav cinsinden bant genişliği karşılığı.
    var octaves: Double { min(5, max(0.05, 2 / log(2) * asinh(1 / (2 * q)))) }

    /// Verilen frekanstaki kazanç (dB); grafik için.
    func response(at f: Double, rate: Double = 48000) -> Double {
        let a = pow(10, gain / 40)
        let w0 = 2 * Double.pi * min(frequency, rate * 0.49) / rate
        let c = cos(w0), s = sin(w0)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        let slope = s / 2 * 2.0.squareRoot()
        switch kind {
        case .lowShelf:
            let beta = 2 * a.squareRoot() * slope
            b0 = a * ((a + 1) - (a - 1) * c + beta); b1 = 2 * a * ((a - 1) - (a + 1) * c); b2 = a * ((a + 1) - (a - 1) * c - beta)
            a0 = (a + 1) + (a - 1) * c + beta; a1 = -2 * ((a - 1) + (a + 1) * c); a2 = (a + 1) + (a - 1) * c - beta
        case .highShelf:
            let beta = 2 * a.squareRoot() * slope
            b0 = a * ((a + 1) + (a - 1) * c + beta); b1 = -2 * a * ((a - 1) + (a + 1) * c); b2 = a * ((a + 1) + (a - 1) * c - beta)
            a0 = (a + 1) - (a - 1) * c + beta; a1 = 2 * ((a - 1) - (a + 1) * c); a2 = (a + 1) - (a - 1) * c - beta
        case .peak:
            let alpha = s / (2 * max(0.05, q))
            b0 = 1 + alpha * a; b1 = -2 * c; b2 = 1 - alpha * a
            a0 = 1 + alpha / a; a1 = -2 * c; a2 = 1 - alpha / a
        case .highPass:
            b0 = (1 + c) / 2; b1 = -(1 + c); b2 = (1 + c) / 2
            a0 = 1 + slope; a1 = -2 * c; a2 = 1 - slope
        case .lowPass:
            b0 = (1 - c) / 2; b1 = 1 - c; b2 = (1 - c) / 2
            a0 = 1 + slope; a1 = -2 * c; a2 = 1 - slope
        }
        let w = 2 * Double.pi * f / rate
        func power(_ x0: Double, _ x1: Double, _ x2: Double) -> Double {
            let re = x0 + x1 * cos(w) + x2 * cos(2 * w)
            let im = x1 * sin(w) + x2 * sin(2 * w)
            return re * re + im * im
        }
        let top = power(b0, b1, b2), bottom = power(a0, a1, a2)
        guard top > 1e-12, bottom > 1e-12 else { return -60 }
        return max(-60, 10 * log10(top / bottom))
    }
}

/// Bir ekolayzer ayarının tamamı (genel ayar veya tek şarkıya özel).
struct TrackEqualizer: Codable, Hashable, Sendable {
    var isEnabled: Bool
    var bands: [EQBand]
}

struct EQPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let gains: [Double]
}

/// Parametrik ekolayzer: en fazla 10 bant; frekans, kazanç ve genişlik serbestçe ayarlanır.
final class EqualizerModel: ObservableObject {
    static let maxBands = 10
    static let presets: [EQPreset] = [
        EQPreset(id: "flat", name: "Düz", gains: [0, 0, 0, 0, 0]),
        EQPreset(id: "bass", name: "Bas Artır", gains: [6, 4, 0, 0, 0]),
        EQPreset(id: "treble", name: "Tiz Artır", gains: [0, 0, 0, 3, 6]),
        EQPreset(id: "vocal", name: "Vokal", gains: [-2, -1, 3, 4, 1]),
        EQPreset(id: "rock", name: "Rock", gains: [5, 2, -1, 3, 5]),
        EQPreset(id: "pop", name: "Pop", gains: [-1, 2, 4, 2, -1]),
        EQPreset(id: "electronic", name: "Elektronik", gains: [5, 3, 0, 2, 4]),
        EQPreset(id: "classical", name: "Klasik", gains: [3, 2, -1, 2, 3])
    ]
    private static let base: [(EQBand.Kind, Double)] = [
        (.lowShelf, 60), (.peak, 230), (.peak, 910), (.peak, 3600), (.highShelf, 12000)
    ]

    @Published var isEnabled: Bool { didSet { persist() } }
    @Published var bands: [EQBand] { didSet { persist() } }
    /// Çalan şarkının kendine ait ayarı kullanılıyor mu?
    @Published private(set) var isTrackSpecific = false
    private(set) var overrides: [String: TrackEqualizer] = [:]
    private var trackID: UUID?
    private var isLoading = false

    init() {
        let global = Self.loadGlobal()
        isEnabled = global.isEnabled
        bands = global.bands
        if let data = UserDefaults.standard.data(forKey: "mg.eq.tracks"),
           let saved = try? JSONDecoder().decode([String: TrackEqualizer].self, from: data) { overrides = saved }
    }

    private static func loadGlobal() -> TrackEqualizer {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "mg.eq.bands"), let saved = try? JSONDecoder().decode([EQBand].self, from: data) {
            return TrackEqualizer(isEnabled: d.bool(forKey: "mg.eq.enabled"), bands: Array(saved.prefix(maxBands)))
        }
        // Eski 5 bantlı ayar varsa aynen taşınır.
        let old = d.array(forKey: "mg.eq.gains") as? [Double] ?? []
        // Bir kez kaydedilir ki bantların kimliği her yüklemede aynı kalsın.
        let made = makeBands(old.count == 5 ? old : [0, 0, 0, 0, 0])
        if let data = try? JSONEncoder().encode(made) { d.set(data, forKey: "mg.eq.bands") }
        return TrackEqualizer(isEnabled: d.bool(forKey: "mg.eq.enabled"), bands: made)
    }

    private func persist() {
        guard !isLoading else { return }
        if isTrackSpecific, let trackID {
            overrides[trackID.uuidString] = TrackEqualizer(isEnabled: isEnabled, bands: bands)
            saveOverrides()
        } else {
            UserDefaults.standard.set(isEnabled, forKey: "mg.eq.enabled")
            if let data = try? JSONEncoder().encode(bands) { UserDefaults.standard.set(data, forKey: "mg.eq.bands") }
        }
    }

    private func saveOverrides() {
        if let data = try? JSONEncoder().encode(overrides) { UserDefaults.standard.set(data, forKey: "mg.eq.tracks") }
    }

    private func show(_ value: TrackEqualizer) {
        isLoading = true
        if bands != value.bands { bands = value.bands }
        if isEnabled != value.isEnabled { isEnabled = value.isEnabled }
        isLoading = false
    }

    /// Şarkı değişince çağrılır: varsa şarkının kendi ayarı, yoksa genel ayar yüklenir.
    func activate(_ id: UUID?) {
        trackID = id
        let own = id.flatMap { overrides[$0.uuidString] }
        isTrackSpecific = own != nil
        show(own ?? Self.loadGlobal())
    }

    func setTrackSpecific(_ on: Bool) {
        guard let trackID, on != isTrackSpecific else { return }
        if on {
            isTrackSpecific = true
            persist()
        } else {
            overrides[trackID.uuidString] = nil
            saveOverrides()
            activate(trackID)
        }
    }

    func mergeOverrides(_ other: [String: TrackEqualizer]) {
        guard !other.isEmpty else { return }
        overrides.merge(other) { _, new in new }
        saveOverrides()
        activate(trackID)
    }

    static func makeBands(_ gains: [Double]) -> [EQBand] {
        zip(base, gains).map { EQBand(kind: $0.0, frequency: $0.1, gain: $1, q: 1) }
    }

    var activePresetID: String? {
        guard bands.count == Self.base.count,
              zip(bands, Self.base).allSatisfy({ $0.kind == $1.0 && $0.frequency == $1.1 && $0.q == 1 }) else { return nil }
        return Self.presets.first { $0.gains == bands.map(\.gain) }?.id
    }

    func apply(_ preset: EQPreset) { bands = Self.makeBands(preset.gains) }

    func addBand() {
        guard bands.count < Self.maxBands else { return }
        bands.append(EQBand())
    }

    func response(at f: Double) -> Double { bands.reduce(0) { $0 + $1.response(at: f) } }

    /// Yükseltmelerin bozulmaya yol açmaması için gereken kısma (dB).
    var headroom: Double {
        var top = 0.0
        for i in 0...60 { top = max(top, response(at: 20 * pow(1000, Double(i) / 60))) }
        return -top
    }
}
