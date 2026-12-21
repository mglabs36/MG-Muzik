import SwiftUI

enum AccentChoice: String, CaseIterable, Identifiable {
    case violet, blue, pink, red, orange, green, teal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .violet: return "Mor"
        case .blue: return "Mavi"
        case .pink: return "Pembe"
        case .red: return "Kırmızı"
        case .orange: return "Turuncu"
        case .green: return "Yeşil"
        case .teal: return "Turkuaz"
        }
    }

    var color: Color {
        switch self {
        case .violet: return Color(red: 0.49, green: 0.30, blue: 0.98)
        case .blue: return Color(red: 0.15, green: 0.47, blue: 0.98)
        case .pink: return Color(red: 0.95, green: 0.25, blue: 0.55)
        case .red: return Color(red: 0.92, green: 0.22, blue: 0.25)
        case .orange: return Color(red: 1.00, green: 0.50, blue: 0.10)
        case .green: return Color(red: 0.12, green: 0.70, blue: 0.40)
        case .teal: return Color(red: 0.05, green: 0.64, blue: 0.72)
        }
    }

    var secondary: Color {
        switch self {
        case .violet: return Color(red: 0.89, green: 0.25, blue: 0.65)
        case .blue: return Color(red: 0.20, green: 0.80, blue: 0.95)
        case .pink: return Color(red: 1.00, green: 0.55, blue: 0.35)
        case .red: return Color(red: 1.00, green: 0.50, blue: 0.30)
        case .orange: return Color(red: 1.00, green: 0.30, blue: 0.35)
        case .green: return Color(red: 0.25, green: 0.85, blue: 0.75)
        case .teal: return Color(red: 0.35, green: 0.45, blue: 0.98)
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Sistem"
        case .light: return "Açık"
        case .dark: return "Koyu"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum PlayerBackgroundStyle: String, CaseIterable, Identifiable {
    case artwork, accent, black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .artwork: return "Albüm Rengi"
        case .accent: return "Vurgu Rengi"
        case .black: return "Siyah"
        }
    }
}

/// Kullanıcının görünüm tercihleri (UserDefaults'ta saklanır).
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var accent: AccentChoice {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: "mg.accent") }
    }

    @Published var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "mg.appearance") }
    }

    @Published var playerBackground: PlayerBackgroundStyle {
        didSet { UserDefaults.standard.set(playerBackground.rawValue, forKey: "mg.playerBackground") }
    }

    /// Şarkılar arası yumuşak geçiş süresi (sn). 0 = kapalı.
    @Published var crossfadeSeconds: Double {
        didSet { UserDefaults.standard.set(crossfadeSeconds, forKey: "mg.crossfade") }
    }

    /// Şarkıların ses seviyesini eşitle.
    @Published var normalizeVolume: Bool {
        didSet { UserDefaults.standard.set(normalizeVolume, forKey: "mg.normalize") }
    }

    /// Çalan şarkının sözleri yoksa internetten otomatik indir.
    @Published var autoLyrics: Bool {
        didSet { UserDefaults.standard.set(autoLyrics, forKey: "mg.autoLyrics") }
    }

    private init() {
        let defaults = UserDefaults.standard
        accent = AccentChoice(rawValue: defaults.string(forKey: "mg.accent") ?? "") ?? .violet
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "mg.appearance") ?? "") ?? .system
        playerBackground = PlayerBackgroundStyle(rawValue: defaults.string(forKey: "mg.playerBackground") ?? "") ?? .artwork
        crossfadeSeconds = (defaults.object(forKey: "mg.crossfade") as? Double) ?? 4
        normalizeVolume = (defaults.object(forKey: "mg.normalize") as? Bool) ?? true
        autoLyrics = (defaults.object(forKey: "mg.autoLyrics") as? Bool) ?? true
    }
}
