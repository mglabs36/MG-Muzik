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

enum TransitionStyle: String, CaseIterable, Identifiable {
    case autoMix, crossfade
    var id: String { rawValue }

    var title: String { self == .autoMix ? "AutoMix" : "Çapraz Geçiş" }

    var detail: String {
        self == .autoMix
            ? "Sözler çakışmadan, tempo ve ölçü başlarını eşleyerek en uygun anda geçiş yapar."
            : "Belli bir sürede bir parçadan diğerine basit parça geçişleri."
    }
}

enum DolbyMode: String, CaseIterable, Identifiable {
    case automatic, always, off
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Otomatik"
        case .always: return "Hep Açık"
        case .off: return "Kapalı"
        }
    }
}

enum NormalizationMode: String, CaseIterable, Identifiable {
    case off, track, album
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Kapalı"
        case .track: return "Parçaya Göre"
        case .album: return "Albüme Göre"
        }
    }
}

enum ReverbStyle: String, CaseIterable, Identifiable {
    case off, smallRoom, mediumHall, largeHall, plate, cathedral
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Kapalı"
        case .smallRoom: return "Küçük Oda"
        case .mediumHall: return "Salon"
        case .largeHall: return "Konser Salonu"
        case .plate: return "Stüdyo (Plaka)"
        case .cathedral: return "Katedral"
        }
    }
}

enum ArtworkAnimation: String, CaseIterable, Identifiable {
    case off, pulse, shatter
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Kapalı"
        case .pulse: return "Nabız"
        case .shatter: return "Parçalanma"
        }
    }
}

enum ArtworkTransitionStyle: String, CaseIterable, Identifiable {
    case standard, fade, slide, flip, zoom, blur
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Varsayılan"
        case .fade: return "Solma"
        case .slide: return "Kaydırma"
        case .flip: return "Çevirme"
        case .zoom: return "Yakınlaşma"
        case .blur: return "Bulanıklaşma"
        }
    }
}

enum VisualizerStyle: String, CaseIterable, Identifiable {
    case off, spectrum, oscilloscope
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Kapalı"
        case .spectrum: return "Spektrum"
        case .oscilloscope: return "Osiloskop"
        }
    }
}

enum HeadphoneAction: String, CaseIterable, Identifiable {
    case next, previous, forward15, back15, favorite, shuffle
    var id: String { rawValue }

    var title: String {
        switch self {
        case .next: return "Sonraki Şarkı"
        case .previous: return "Önceki Şarkı"
        case .forward15: return "15 sn İleri"
        case .back15: return "15 sn Geri"
        case .favorite: return "Favorilere Ekle / Çıkar"
        case .shuffle: return "Karıştırmayı Aç / Kapat"
        }
    }
}

/// Kullanıcının tercihleri (UserDefaults'ta saklanır).
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    // Görünüm
    @Published var accent: AccentChoice { didSet { save(accent, "accent") } }
    @Published var appearance: AppearanceMode { didSet { save(appearance, "appearance") } }
    @Published var playerBackground: PlayerBackgroundStyle { didSet { save(playerBackground, "playerBackground") } }
    @Published var dynamicTheme: Bool { didSet { save(dynamicTheme, "dynamicTheme") } }
    @Published var artworkAnimation: ArtworkAnimation { didSet { save(artworkAnimation, "artworkAnimation") } }
    @Published var artworkTransition: ArtworkTransitionStyle { didSet { save(artworkTransition, "artworkTransition") } }
    @Published var waveformBar: Bool { didSet { save(waveformBar, "waveformBar") } }
    @Published var homeOrder: [HomeSection] { didSet { UserDefaults.standard.set(homeOrder.map(\.rawValue), forKey: "mg.homeOrder") } }
    @Published var homeHidden: Set<HomeSection> { didSet { UserDefaults.standard.set(homeHidden.map(\.rawValue), forKey: "mg.homeHidden") } }
    @Published var visualizer: VisualizerStyle { didSet { save(visualizer, "visualizer") } }
    /// Çalan kapaktan türetilen renk; yalnızca dinamik tema açıkken kullanılır.
    @Published var dynamicColor: Color?

    // Ses
    @Published var transitionsEnabled: Bool { didSet { save(transitionsEnabled, "transitions") } }
    @Published var transitionStyle: TransitionStyle { didSet { save(transitionStyle, "transitionStyle") } }
    @Published var crossfadeSeconds: Double { didSet { save(crossfadeSeconds, "crossfade") } }
    @Published var dolby: DolbyMode { didSet { save(dolby, "dolby") } }
    @Published var normalization: NormalizationMode { didSet { save(normalization, "normalization") } }
    @Published var monoAudio: Bool { didSet { save(monoAudio, "mono") } }
    /// -1 sol ... 1 sağ
    @Published var balance: Double { didSet { save(balance, "balance") } }
    @Published var reverb: ReverbStyle { didSet { save(reverb, "reverb") } }
    @Published var reverbAmount: Double { didSet { save(reverbAmount, "reverbAmount") } }

    /// 0 kapalı ... 1 en güçlü
    @Published var vocalCut: Double { didSet { save(vocalCut, "vocalCut"); if vocalCut > 0, musicCut > 0 { musicCut = 0 } } }
    /// 0 kapalı ... 1 yalnızca vokal kalır. İkisi birden kısılırsa ses kalmayacağından biri açılınca öteki kapanır.
    @Published var musicCut: Double { didSet { save(musicCut, "musicCut"); if musicCut > 0, vocalCut > 0 { vocalCut = 0 } } }

    // Çalma
    @Published var endlessPlay: Bool { didSet { save(endlessPlay, "endless") } }
    @Published var smartShuffle: Bool { didSet { save(smartShuffle, "smartShuffle") } }
    @Published var doubleTap: HeadphoneAction { didSet { save(doubleTap, "doubleTap") } }
    @Published var tripleTap: HeadphoneAction { didSet { save(tripleTap, "tripleTap") } }
    @Published var liveActivity: Bool { didSet { save(liveActivity, "liveActivity2") } }

    // Sözler
    @Published var autoLyrics: Bool { didSet { save(autoLyrics, "autoLyrics") } }
    @Published var embedLyrics: Bool { didSet { save(embedLyrics, "embedLyrics") } }
    @Published var largeLyrics: Bool { didSet { save(largeLyrics, "largeLyrics") } }
    @Published var pronunciation: Bool { didSet { save(pronunciation, "pronunciation") } }

    /// Dinamik tema açıksa kapak rengi, değilse seçilen vurgu rengi.
    var tint: Color { dynamicTheme ? (dynamicColor ?? accent.color) : accent.color }
    var secondaryTint: Color { dynamicTheme ? (dynamicColor.map { $0.opacity(0.6) } ?? accent.secondary) : accent.secondary }

    private init() {
        let d = UserDefaults.standard
        func pick<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            T(rawValue: d.string(forKey: "mg." + key) ?? "") ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: "mg." + key) as? Bool ?? fallback }
        func number(_ key: String, _ fallback: Double) -> Double { d.object(forKey: "mg." + key) as? Double ?? fallback }

        accent = pick("accent", .violet)
        appearance = pick("appearance", .system)
        playerBackground = pick("playerBackground", .artwork)
        dynamicTheme = flag("dynamicTheme", false)
        artworkAnimation = pick("artworkAnimation", .off)
        artworkTransition = pick("artworkTransition", .standard)
        visualizer = pick("visualizer", .off)
        waveformBar = flag("waveformBar", true)
        let order = (d.stringArray(forKey: "mg.homeOrder") ?? []).compactMap(HomeSection.init(rawValue:))
        homeOrder = order + HomeSection.allCases.filter { !order.contains($0) }
        homeHidden = Set((d.stringArray(forKey: "mg.homeHidden") ?? []).compactMap(HomeSection.init(rawValue:)))
        // Önceki sürümde geçişi 0 yaparak kapatmış olanlar kapalı başlar.
        let oldFade = number("crossfade", 6)
        transitionsEnabled = flag("transitions", oldFade >= 1)
        transitionStyle = pick("transitionStyle", .autoMix)
        crossfadeSeconds = min(12, max(1, oldFade < 1 ? 6 : oldFade))
        dolby = pick("dolby", .automatic)
        normalization = pick("normalization", flag("normalize", true) ? .track : .off)
        monoAudio = flag("mono", false)
        balance = number("balance", 0)
        reverb = pick("reverb", .off)
        reverbAmount = number("reverbAmount", 20)
        let vocal = min(1, max(0, number("vocalCut", 0)))
        vocalCut = vocal
        musicCut = vocal > 0 ? 0 : min(1, max(0, number("musicCut", 0)))
        endlessPlay = flag("endless", true)
        smartShuffle = flag("smartShuffle", true)
        doubleTap = pick("doubleTap", .next)
        tripleTap = pick("tripleTap", .previous)
        // iOS çalan müziği adada kendisi de gösterir; ikisi yan yana durmasın diye kapalı başlar.
        liveActivity = flag("liveActivity2", false)
        autoLyrics = flag("autoLyrics", true)
        embedLyrics = flag("embedLyrics", true)
        largeLyrics = flag("largeLyrics", false)
        pronunciation = flag("pronunciation", false)
    }

    private func save<T: RawRepresentable>(_ value: T, _ key: String) where T.RawValue == String {
        UserDefaults.standard.set(value.rawValue, forKey: "mg." + key)
    }
    private func save(_ value: Bool, _ key: String) { UserDefaults.standard.set(value, forKey: "mg." + key) }
    private func save(_ value: Double, _ key: String) { UserDefaults.standard.set(value, forKey: "mg." + key) }
}
