import SwiftUI
import AppIntents
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var analysis: AnalysisStore
    @EnvironmentObject private var bulkLyrics: BulkLyricsDownloader
    @EnvironmentObject private var embedder: LyricsEmbedder
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var storageBytes: Int64 = 0
    @State private var scanning = false
    @State private var backupURL: URL?
    @State private var showRestorePicker = false
    @State private var backupBusy = false

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                soundSection
                playbackSection
                lyricsSection
                librarySection
                addMusicSection
                systemSection
                backupSection
                Section {
                    if UpdateService.isAvailable {
                        NavigationLink { UpdateView() } label: { Label("Güncelleme", systemImage: "arrow.down.app") }
                    }
                    NavigationLink { AboutView() } label: { Label("Hakkında", systemImage: "info.circle") }
                }
            }
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Bitti") { dismiss() } } }
            .task { storageBytes = library.storageUsed() }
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
        } header: { Text("Görünüm") } footer: {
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
                LabeledContent("Vokal Kısma", value: settings.vocalCut == 0 ? "Kapalı" : "%\(Int(settings.vocalCut * 100))")
                Slider(value: $settings.vocalCut, in: 0...1, step: 0.1).accessibilityLabel("Vokal kısma")
                Text("Stereo kayıtlarda ortadaki sesi kısar. Sonuç şarkıya göre değişir, vokal tamamen kaybolmayabilir.").font(.caption).foregroundStyle(.secondary)
            }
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
        } header: { Text("Ses") } footer: {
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
        } header: { Text("Çalma") } footer: {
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
        } header: { Text("Şarkı Sözleri") } footer: {
            Text("“Sözleri Dosyaya Göm” açıkken indirdiğin veya düzenlediğin sözler ses dosyasının içine yazılır; sildiğin söz dosyadan da silinir. Süresi olan sözler süreleriyle gömülür ve destekleyen oynatıcılarda akar, olmayanlar düz yazı olarak gömülür.\n\nTelaffuz, Latin harfli olmayan sözlerin (Japonca, Korece, Arapça, Rusça…) okunuşunu altına yazar. Sözler sırayla LRCLIB, LRCMux ve lyrics.ovh servislerinde aranır; şarkı ve sanatçı adı bu servislere gönderilir. Elle eklediğin sözlerin üzerine yazılmaz.")
        }
    }

    private var systemSection: some View {
        Section {
            Toggle("Ek Canlı Etkinlik (Dynamic Island)", isOn: $settings.liveActivity)
            ShortcutsLink().frame(maxWidth: .infinity)
        } header: { Text("Siri, Kısayollar ve Widget") } footer: {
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
                dismiss()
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
        } header: {
            Text("Yedekleme")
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
                Text("Parçaların başlangıcı ve bitişi kusursuz bir şekilde birbirine karışır. Albümler ve bazı müzik türleri geçiş olmadan, boşluksuz çalmaya devam eder.")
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
