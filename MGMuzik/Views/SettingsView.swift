import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var storageBytes: Int64 = 0
    @State private var scanning = false
    @State private var backupURL: URL?
    @State private var showRestorePicker = false
    @StateObject private var bulkLyrics = BulkLyricsDownloader()

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                soundSection
                lyricsSection
                librarySection
                addMusicSection
                backupSection

                Section("Hakkında") {
                    stat("Sürüm", version)
                    stat("Uygulama", "MG Müzik")
                }
            }
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Bitti") { dismiss() }
                }
            }
            .task {
                storageBytes = library.storageUsed()
            }
            .fileImporter(
                isPresented: $showRestorePicker,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    library.restoreBackup(from: url)
                }
            }
        }
    }

    // MARK: Bölümler

    private var appearanceSection: some View {
        Section("Görünüm") {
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
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary, lineWidth: settings.accent == choice ? 3 : 0)
                                        .padding(-4)
                                )
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(choice.title)
                    }
                }
                .padding(.vertical, 4)
            }

            Picker("Tema", selection: $settings.appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            Picker("Oynatıcı Arka Planı", selection: $settings.playerBackground) {
                ForEach(PlayerBackgroundStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
        }
    }

    private var soundSection: some View {
        Section("Ses") {
            NavigationLink {
                EqualizerContent()
                    .navigationTitle("Ekolayzer")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("Ekolayzer", systemImage: "slider.vertical.3")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Şarkılar Arası Yumuşak Geçiş")
                    Spacer()
                    Text(settings.crossfadeSeconds < 1 ? "Kapalı" : "\(Int(settings.crossfadeSeconds)) sn")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $settings.crossfadeSeconds, in: 0...12, step: 1)
            }

            Toggle("Ses Seviyesini Eşitle", isOn: $settings.normalizeVolume)
            if settings.normalizeVolume {
                let pending = library.pendingLoudnessCount
                Text(pending > 0
                     ? "Şarkıların ses seviyesi arka planda ölçülüyor (\(pending) kaldı). Çok yüksek kayıtlar kısılır, böylece şarkılar arasında ani ses farkı olmaz."
                     : "Tüm şarkıların ses seviyesi ölçüldü. Çok yüksek kayıtlar kısılarak eşitlenir.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var lyricsSection: some View {
        Section {
            Toggle("Sözleri Otomatik İndir", isOn: $settings.autoLyrics)

            if bulkLyrics.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(bulkLyrics.done), total: Double(max(1, bulkLyrics.total)))
                    Text("\(bulkLyrics.done) / \(bulkLyrics.total) tarandı, \(bulkLyrics.found) şarkının sözü bulundu")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Durdur", role: .destructive) { bulkLyrics.cancel() }
                        .buttonStyle(.borderless)
                }
            } else {
                Button {
                    bulkLyrics.start(tracks: library.tracks)
                } label: {
                    Label("Tüm Şarkıların Sözlerini İndir", systemImage: "arrow.down.circle")
                }
                if bulkLyrics.total > 0 {
                    Text("Son işlem: \(bulkLyrics.total) şarkı tarandı, \(bulkLyrics.found) şarkının sözü bulundu.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Şarkı Sözleri")
        } footer: {
            Text("Sözler LRCLIB servisinden indirilir (internet gerekir). Zaman etiketli söz bulunursa şarkıyla birlikte akar. Elle eklediğin sözlerin üzerine yazılmaz.")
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
                DuplicatesView()
            } label: {
                Label("Çift Kopyaları Temizle", systemImage: "square.on.square")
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

            Text("Dosyalar uygulamasında “Bu iPhone'da > MG Müzik > Music” klasörüne attığın şarkılar ve aynı adlı .lrc söz dosyaları uygulama açılınca otomatik eklenir. Desteklenen biçimler: MP3, M4A, M4B, AAC, WAV, AIFF, FLAC, ALAC, CAF, AC3, AMR ve daha fazlası.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                backupURL = library.makeBackupFile()
            } label: {
                Label("Yedek Oluştur", systemImage: "externaldrive.badge.plus")
            }

            if let url = backupURL {
                ShareLink(item: url) {
                    Label("Yedeği Paylaş veya Dosyalara Kaydet", systemImage: "square.and.arrow.up")
                }
            }

            Button {
                showRestorePicker = true
            } label: {
                Label("Yedekten Geri Yükle", systemImage: "arrow.counterclockwise")
            }
        } header: {
            Text("Yedekleme")
        } footer: {
            Text("Yedek; favorileri, çalma listelerini, düzenlenen bilgileri ve dinleme istatistiklerini içerir. Müzik dosyaları yedeğe dahil değildir. Geri yüklerken şarkılar dosya adına göre eşleşir.")
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
    }
}
