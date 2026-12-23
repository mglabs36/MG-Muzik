import SwiftUI
import AppIntents
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance, sound, playback, lyrics, library, system, backup
    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "Görünüm"
        case .sound: return "Ses"
        case .playback: return "Çalma"
        case .lyrics: return "Şarkı Sözleri"
        case .library: return "Kitaplık ve Müzik Ekleme"
        case .system: return "Siri ve Widget"
        case .backup: return "Yedekleme"
        }
    }

    var icon: String {
        switch self {
        case .appearance: return "paintbrush.fill"
        case .sound: return "speaker.wave.2.fill"
        case .playback: return "play.fill"
        case .lyrics: return "quote.bubble.fill"
        case .library: return "music.note.house.fill"
        case .system: return "square.grid.2x2.fill"
        case .backup: return "externaldrive.fill"
        }
    }

    var color: Color {
        switch self {
        case .appearance: return .purple
        case .sound: return .pink
        case .playback: return .blue
        case .lyrics: return .orange
        case .library: return .red
        case .system: return .indigo
        case .backup: return .green
        }
    }

    /// Aramada bulunan ayar adları.
    var items: [String] {
        switch self {
        case .appearance: return ["Tema", "Vurgu Rengi", "Dinamik Renk Teması", "Uygulama Simgesi", "Ana Sayfa Düzeni", "Oynatıcı Arka Planı",
                                  "Animasyonlu Kapak", "Kapak Geçiş Efekti", "Dalga Formlu İlerleme Çubuğu", "Ses Görselleştirme"]
        case .sound: return ["Parça Geçişleri", "Dolby Atmos", "Ekolayzer", "Yankı", "Vokal Kısma", "Müzik Kısma", "Ses Seviyesi Dengeleme", "Mono Ses", "Sol / Sağ Denge"]
        case .playback: return ["Sonsuz Otomatik Çalma", "Geçmişe Duyarlı Karıştırma", "Kulaklıkta Çift Dokunma", "Kulaklıkta Üç Dokunma"]
        case .lyrics: return ["Büyük Metin", "Telaffuz", "Sözleri Otomatik İndir", "Tüm Şarkıların Sözlerini İndir", "Sözü Olmayan Şarkılar", "Sözleri Dosyaya Göm"]
        case .library: return ["Dinleme İstatistikleri", "Son Silinenler", "Çift Kopyaları Temizle", "Etiketleri Otomatik Düzelt", "Kullanılan Alan",
                               "Dosyalardan Seç", "Bilgisayardan Wi-Fi ile Aktar", "Music Klasörünü Yeniden Tara"]
        case .system: return ["Dynamic Island", "Kısayollar", "Siri", "Widget", "Denetim Merkezi"]
        case .backup: return ["Yedek Oluştur", "Yedekten Geri Yükle"]
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var updater: UpdateService
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.isBlank { menu } else { results }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Ayarlarda ara")
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Bitti") { dismiss() } } }
        }
    }

    @ViewBuilder
    private var menu: some View {
        if UpdateService.isAvailable {
            Section {
                NavigationLink { UpdateView() } label: {
                    LabeledContent { if updater.available != nil { Text("Yeni sürüm") } } label: { row("Güncelleme", "arrow.down.app.fill", .teal) }
                }
            }
        }
        Section {
            ForEach(SettingsPage.allCases) { page in
                NavigationLink { SettingsPageView(page: page) { dismiss() } } label: { row(page.title, page.icon, page.color) }
            }
        }
        Section {
            NavigationLink { AboutView() } label: { row("Hakkında", "info", .gray) }
        }
    }

    @ViewBuilder
    private var results: some View {
        let words = query.searchKey.split(separator: " ").map(String.init)
        let hits = SettingsPage.allCases.flatMap { page in
            page.items.filter { item in
                let key = (item + " " + page.title).searchKey
                return words.allSatisfy { key.contains($0) }
            }.map { (page: page, item: $0) }
        }
        if hits.isEmpty {
            Text("“\(query)” için ayar bulunamadı.").foregroundStyle(.secondary)
        }
        ForEach(hits, id: \.item) { hit in
            NavigationLink { SettingsPageView(page: hit.page) { dismiss() } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.item)
                    Text(hit.page.title).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ title: String, _ icon: String, _ color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .padding(.vertical, 2)
    }
}

struct SettingsPageView: View {
    let page: SettingsPage
    /// Ayarlar sayfasını tümüyle kapatır.
    let close: () -> Void

    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var analysis: AnalysisStore
    @EnvironmentObject private var bulkLyrics: BulkLyricsDownloader
    @EnvironmentObject private var embedder: LyricsEmbedder
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var settings: AppSettings

    @State private var storageBytes: Int64 = 0
    @State private var scanning = false
    @State private var backupURL: URL?
    @State private var showRestorePicker = false
    @State private var backupBusy = false

    var body: some View {
        Form {
            switch page {
            case .appearance: appearanceSection
            case .sound: soundSection
            case .playback: playbackSection
            case .lyrics: lyricsSection
            case .library:
                addMusicSection
                librarySection
            case .system: systemSection
            case .backup: backupSection
            }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == .library { storageBytes = library.storageUsed() } }
        .fileImporter(isPresented: $showRestorePicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                backupBusy = true
                Task {
                    await BackupService.restore(AppModel.shared, from: url)
                    backupBusy = false
                }
            }
        }
    }

    // MARK: Bölümler

    private var appearanceSection: some View {
        Section {
            Picker("Tema", selection: $settings.appearance) { ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) } }
            VStack(alignment: .leading, spacing: 10) {
                Text("Vurgu Rengi")
                HStack(spacing: 12) {
                    ForEach(AccentChoice.allCases) { choice in
                        Button {
                            Haptics.tap()
                            settings.accent = choice
                        } label: {
                            Circle()
                                .fill(choice.color)
                                .frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color.primary, lineWidth: settings.accent == choice ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(choice.title)
                        .accessibilityAddTraits(settings.accent == choice ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            Toggle("Dinamik Renk Teması", isOn: $settings.dynamicTheme)
            NavigationLink("Uygulama Simgesi") { AppIconView() }
            NavigationLink("Ana Sayfa Düzeni") { HomeLayoutView() }
            Picker("Oynatıcı Arka Planı", selection: $settings.playerBackground) { ForEach(PlayerBackgroundStyle.allCases) { Text($0.title).tag($0) } }
            Picker("Animasyonlu Kapak", selection: $settings.artworkAnimation) { ForEach(ArtworkAnimation.allCases) { Text($0.title).tag($0) } }
            Picker("Kapak Geçiş Efekti", selection: $settings.artworkTransition) { ForEach(ArtworkTransitionStyle.allCases) { Text($0.title).tag($0) } }
            Toggle("Dalga Formlu İlerleme Çubuğu", isOn: $settings.waveformBar)
            Picker("Ses Görselleştirme", selection: $settings.visualizer) { ForEach(VisualizerStyle.allCases) { Text($0.title).tag($0) } }
        } footer: {
            Text("Dinamik tema açıkken düğme ve vurgu renkleri çalan albüm kapağından alınır.")
        }
    }

    private var soundSection: some View {
        Section {
            NavigationLink { TransitionsView() } label: {
                LabeledContent("Parça Geçişleri", value: settings.transitionsEnabled ? settings.transitionStyle.title : "Kapalı")
            }
            NavigationLink { DolbyView() } label: { LabeledContent("Dolby Atmos", value: settings.dolby.title) }
            NavigationLink {
                EqualizerContent().navigationTitle("Ekolayzer").navigationBarTitleDisplayMode(.inline)
            } label: { Text("Ekolayzer") }
            Picker("Yankı", selection: $settings.reverb) { ForEach(ReverbStyle.allCases) { Text($0.title).tag($0) } }
            if settings.reverb != .off {
                LabeledContent("Yankı Miktarı") {
                    Slider(value: $settings.reverbAmount, in: 5...60, step: 1).accessibilityLabel("Yankı miktarı")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent("Vokal Kısma", value: settings.vocalCut == 0 ? "Kapalı" : "%\(Int((settings.vocalCut * 100).rounded()))")
                Slider(value: $settings.vocalCut, in: 0...1, step: 0.1).accessibilityLabel("Vokal kısma")
            }
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent("Müzik Kısma", value: settings.musicCut == 0 ? "Kapalı" : "%\(Int((settings.musicCut * 100).rounded()))")
                Slider(value: $settings.musicCut, in: 0...1, step: 0.1).accessibilityLabel("Müzik kısma")
                Text("Vokal ve müziği yapay zekâ telefonda ayırır, şarkı hiçbir yere gönderilmez. Biri kısılınca öteki kalır. Yeni şarkıda ayırma bitene kadar özgün ses duyulur. Model: Ultimate Vocal Remover (MDX-Net).").font(.caption).foregroundStyle(.secondary)
            }
            StemCacheRow(stems: player.stems)
            Picker("Ses Seviyesi Dengeleme", selection: $settings.normalization) { ForEach(NormalizationMode.allCases) { Text($0.title).tag($0) } }
            Toggle("Mono Ses", isOn: $settings.monoAudio)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Sol / Sağ Denge")
                    Spacer()
                    Button("Ortala") { settings.balance = 0 }.buttonStyle(.borderless).disabled(settings.balance == 0)
                }
                HStack {
                    Text("Sol").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $settings.balance, in: -1...1, step: 0.05).accessibilityLabel("Sol sağ denge")
                    Text("Sağ").font(.caption).foregroundStyle(.secondary)
                }
            }
        } footer: {
            let pending = analysis.pendingCount(library.tracks)
            Text(pending > 0
                 ? "Şarkılar geçiş ve ses dengeleme için arka planda analiz ediliyor (\(pending) kaldı)."
                 : "Ses dengeleme, farklı albümlerdeki şarkıları aynı yükseklikte çalar. “Albüme Göre” seçeneği albüm içindeki farkları korur.")
        }
    }

    private var playbackSection: some View {
        Section {
            Toggle("Sonsuz Otomatik Çalma", isOn: $settings.endlessPlay)
            Toggle("Geçmişe Duyarlı Karıştırma", isOn: $settings.smartShuffle)
            Picker("Kulaklıkta Çift Dokunma", selection: $settings.doubleTap) { ForEach(HeadphoneAction.allCases) { Text($0.title).tag($0) } }
            Picker("Kulaklıkta Üç Dokunma", selection: $settings.tripleTap) { ForEach(HeadphoneAction.allCases) { Text($0.title).tag($0) } }
        } footer: {
            Text("Dokunma ayarları AirPods, Bluetooth ve kablolu kulaklıkta geçerlidir. Tek dokunma oynatır/duraklatır. Uzun basmayı iOS yönetir: Ayarlar > AirPods bölümünden değiştirilir.")
        }
    }

    private var lyricsSection: some View {
        Section {
            Toggle("Büyük Metin", isOn: $settings.largeLyrics)
            Toggle("Telaffuz", isOn: $settings.pronunciation)
            Toggle("Sözleri Otomatik İndir", isOn: $settings.autoLyrics)
            if bulkLyrics.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(bulkLyrics.done), total: Double(max(1, bulkLyrics.total)))
                    Text("\(bulkLyrics.done) / \(bulkLyrics.total) tarandı, \(bulkLyrics.found) şarkının sözü bulundu")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Durdur", role: .destructive) { bulkLyrics.cancel() }.buttonStyle(.borderless)
                }
            } else {
                Button { bulkLyrics.start(tracks: library.tracks) } label: { Label("Tüm Şarkıların Sözlerini İndir", systemImage: "arrow.down.circle") }
                if bulkLyrics.total > 0 {
                    Text("Son işlem: \(bulkLyrics.done) şarkı tarandı, \(bulkLyrics.found) şarkının sözü bulundu.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            NavigationLink { MissingLyricsView() } label: { Label("Sözü Olmayan Şarkılar", systemImage: "text.badge.xmark") }
            Toggle("Sözleri Dosyaya Göm", isOn: $settings.embedLyrics)
            if embedder.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(embedder.done), total: Double(max(1, embedder.total)))
                    Text("\(embedder.done) / \(embedder.total) dosya işlendi").font(.footnote).foregroundStyle(.secondary)
                    Button("Durdur", role: .destructive) { embedder.cancel() }.buttonStyle(.borderless)
                }
            } else {
                Button { embedder.start(library.tracks) } label: { Label("Tüm Sözleri Dosyalara Göm", systemImage: "square.and.arrow.down.on.square") }
                    .disabled(bulkLyrics.isRunning)
                if let message = embedder.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        } footer: {
            Text("“Sözleri Dosyaya Göm” açıkken indirdiğin veya düzenlediğin sözler ses dosyasının içine yazılır; sildiğin söz dosyadan da silinir. Süresi olan sözler süreleriyle gömülür ve destekleyen oynatıcılarda akar, olmayanlar düz yazı olarak gömülür.\n\nTelaffuz, Latin harfli olmayan sözlerin (Japonca, Korece, Arapça, Rusça…) okunuşunu altına yazar. Sözler sırayla LRCLIB, LRCMux ve lyrics.ovh servislerinde aranır; şarkı ve sanatçı adı bu servislere gönderilir. Elle eklediğin sözlerin üzerine yazılmaz.")
        }
    }

    private var systemSection: some View {
        Section {
            Toggle("Ek Canlı Etkinlik (Dynamic Island)", isOn: $settings.liveActivity)
            ShortcutsLink().frame(maxWidth: .infinity)
        } footer: {
            Text("Siri'ye örneğin “MG Müzik ile bu şarkıyı beğen” veya “MG Müzik ile Tarkan çal” veya “MG Müzik ile Yol Müzikleri listesini çal” diyebilirsin. Widget eklemek için ana ekranda boş bir yere basılı tut. Denetim Merkezi düğmeleri için Denetim Merkezi'ni açıp sol üstteki + simgesine dokun.\n\niOS çalan şarkıyı Dynamic Island'da zaten gösterir. Ek Canlı Etkinlik açılırsa adada iki simge görünür.")
        }
    }

    private var librarySection: some View {
        Section("Kitaplık") {
            NavigationLink {
                StatsView()
            } label: {
                Label("Dinleme İstatistikleri", systemImage: "chart.bar.fill")
            }
            NavigationLink {
                TrashView(trash: library.trash)
            } label: {
                Label("Son Silinenler", systemImage: "trash")
            }
            NavigationLink {
                DuplicatesView()
            } label: {
                Label("Çift Kopyaları Temizle", systemImage: "square.on.square")
            }
            NavigationLink {
                TagFixView()
            } label: {
                Label("Etiketleri Otomatik Düzelt", systemImage: "wand.and.stars")
            }
            stat("Şarkı", "\(library.tracks.count)")
            stat("Albüm", "\(library.albums.count)")
            stat("Sanatçı", "\(library.artists.count)")
            stat("Çalma Listesi", "\(library.playlists.count)")
            stat("Kullanılan Alan", ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))
        }
    }

    private var addMusicSection: some View {
        Section("Müzik Ekle") {
            Button {
                close()
                // Sayfa kapanırken dosya seçicinin çakışmaması için kısa gecikme
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    ui.showImporter = true
                }
            } label: {
                Label("Dosyalardan Seç", systemImage: "folder.badge.plus")
            }

            NavigationLink { WiFiTransferView() } label: { Label("Bilgisayardan Wi-Fi ile Aktar", systemImage: "wifi") }

            Button {
                scanning = true
                Task {
                    await library.scanMusicFolder()
                    storageBytes = library.storageUsed()
                    scanning = false
                    Haptics.success()
                }
            } label: {
                HStack {
                    Label("Music Klasörünü Yeniden Tara", systemImage: "arrow.triangle.2.circlepath")
                    if scanning {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(scanning)

            Text("Dosyalar uygulamasında “Bu iPhone'da > MG Müzik > Music” klasörüne (veya içindeki klasörlere) attığın şarkılar ve aynı adlı .lrc söz dosyaları uygulama açılınca otomatik eklenir. Desteklenen biçimler: MP3, M4A, M4B, AAC, WAV, AIFF, FLAC, ALAC, CAF, AC3, AMR ve daha fazlası.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                backupBusy = true
                Task {
                    do { backupURL = try await BackupService.make(AppModel.shared) } catch { library.errorMessage = "Yedek oluşturulamadı." }
                    backupBusy = false
                }
            } label: {
                HStack {
                    Label("Yedek Oluştur", systemImage: "externaldrive.badge.plus")
                    if backupBusy { Spacer(); ProgressView() }
                }
            }
            .disabled(backupBusy)

            if let url = backupURL {
                ShareLink(item: url) { Label("Yedeği Paylaş veya Dosyalara Kaydet", systemImage: "square.and.arrow.up") }
            }

            Button { showRestorePicker = true } label: { Label("Yedekten Geri Yükle", systemImage: "arrow.counterclockwise") }
                .disabled(backupBusy)
            if let message = library.errorMessage { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } footer: {
            Text("Yedek; favorileri, listeleri ve kapaklarını, akıllı listeleri, düzenlenen bilgileri, sözleri ve zamanlama ayarlarını, dosyada gömülü olmayan kapakları, şarkıya özel ekolayzerleri ve dinleme geçmişini içerir. Müzik dosyaları dahil değildir: yeni telefonda önce şarkıları ekle, sonra yedeği yükle.")
        }
    }

    private func stat(_ title: String, _ value: String) -> some View { LabeledContent(title, value: value) }
}

// MARK: - Parça geçişleri

struct TransitionsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Parça Geçişleri", isOn: $settings.transitionsEnabled)
            } footer: {
                Text("Parçaların başlangıcı ve bitişi birbirine karışır. Albümler ve bazı müzik türleri geçiş olmadan, boşluksuz çalmaya devam eder.")
            }
            if settings.transitionsEnabled {
                Section("Geçiş Stili") {
                    ForEach(TransitionStyle.allCases) { style in
                        Button {
                            Haptics.tap()
                            settings.transitionStyle = style
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: style == .autoMix ? "circlebadge.2.fill" : "point.topleft.down.to.point.bottomright.curvepath.fill")
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color.gray, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(style.title).foregroundStyle(Color.primary)
                                    Text(style.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if settings.transitionStyle == style {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(settings.transitionStyle == style ? .isSelected : [])
                    }
                }
                if settings.transitionStyle == .crossfade {
                    Section {
                        LabeledContent("Süre", value: "\(Int(settings.crossfadeSeconds)) sn")
                        Slider(value: $settings.crossfadeSeconds, in: 1...12, step: 1).accessibilityLabel("Geçiş süresi")
                    }
                }
            }
        }
        .navigationTitle("Parça Geçişleri")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Dolby Atmos

struct DolbyView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Dolby Atmos", selection: $settings.dolby) { ForEach(DolbyMode.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.inline)
                    .labelsHidden()
            } footer: {
                Text("""
                Desteklenen parçaları Dolby Atmos ve diğer Dolby Audio biçimlerinde çalar.

                Otomatik seçeneği, AirPods gibi uzamsal ses destekleyen çıkışlarda çok kanallı parçaları uzamsal çalar. Hep Açık, stereo Dolby parçalarını da uzamsallaştırır.

                Yalnızca Dolby olarak kaydedilmiş dosyalar (E-AC-3, .m4a/.mp4/.ec3) Atmos çalar; normal bir MP3 Atmos'a dönüşmez. Dolby parçalarda ekolayzer, yankı, mono ve görselleştirme uygulanmaz.
                """)
            }
        }
        .navigationTitle("Dolby Atmos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Hakkında

struct AboutView: View {
    static let source = "https://github.com/mglabs36/MG-Muzik/releases/download/latest/apps.json"
    static var sideStoreLink: URL {
        var parts = URLComponents()
        parts.scheme = "sidestore"
        parts.host = "source"
        parts.queryItems = [URLQueryItem(name: "url", value: source)]
        return parts.url!
    }

    @State private var copied = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image("Logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 112, height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
                        .accessibilityHidden(true)
                    Text("MG Müzik").font(.title2.bold())
                    Text("Sürüm \(version)").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section("Uygulama") {
                Text("MG Müzik, kendi müzik arşivini iPhone'unda dinlemen için yapıldı. Şarkıların cihazında kalır; hesap, reklam ve abonelik yoktur. Akıllı geçişler, boşluksuz çalma, ekolayzer, şarkı sözleri ve dinleme alışkanlığına göre hazırlanan mix'ler tek uygulamada.")
            }
            Section("Geliştirici") {
                Text("MGLabs by Mahsun").font(.headline)
            }
            if !UpdateService.isAvailable {
            Section {
                Link(destination: Self.sideStoreLink) { Label("SideStore'a Kaynak Olarak Ekle", systemImage: "plus.app") }
                Button { UIPasteboard.general.string = Self.source; copied = true } label: {
                    Label(copied ? "Kopyalandı" : "Kaynak Adresini Kopyala", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } header: { Text("Güncellemeler") } footer: {
                Text("Bir kez ekledikten sonra yeni sürümler SideStore'da görünür; IPA indirmen gerekmez.")
            }
            }
            Section("Kullanılan Açık Kaynaklar") {
                Text("Şarkı sözleri: LRCLIB, LRCMux, lyrics.ovh\nŞarkı bilgileri: MusicBrainz, Cover Art Archive, iTunes Arama")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Hakkında")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Ayrılmış şarkıların kapladığı yer (en çok yaklaşık 800 MB; eskiler kendiliğinden silinir).
private struct StemCacheRow: View {
    @ObservedObject var stems: StemService
    @State private var size = 0

    var body: some View {
        Group {
            if size > 1_000_000 {
                HStack {
                    LabeledContent("Ayrılmış Şarkılar", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    Button("Temizle") {
                        stems.clearCache()
                        measure()
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .task { measure() }
    }

    private func measure() {
        Task { size = await Task.detached { StemSong.cacheSize() }.value }
    }
}
