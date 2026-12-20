import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var storageBytes: Int64 = 0
    @State private var scanning = false

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kitaplık") {
                    stat("Şarkı", "\(library.tracks.count)")
                    stat("Albüm", "\(library.albums.count)")
                    stat("Sanatçı", "\(library.artists.count)")
                    stat("Çalma Listesi", "\(library.playlists.count)")
                    stat("Kullanılan Alan", ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))
                }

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

                    Text("Dosyalar uygulamasında “Bu iPhone'da > MG Müzik > Music” klasörüne attığın şarkılar uygulama açılınca otomatik eklenir.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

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
