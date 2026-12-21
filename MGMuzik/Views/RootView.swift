import SwiftUI
import Combine
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Ana Sayfa", systemImage: "house.fill") }

            LibraryRootView()
                .tabItem { Label("Kitaplık", systemImage: "books.vertical.fill") }

            PlaylistsView()
                .tabItem { Label("Listeler", systemImage: "music.note.list") }

            SearchView()
                .tabItem { Label("Ara", systemImage: "magnifyingglass") }
        }
        .tint(settings.accent.color)
        .id(settings.accent)
        .preferredColorScheme(settings.appearance.scheme)
        .sheet(isPresented: $ui.showPlayer) {
            PlayerView()
                .preferredColorScheme(.dark)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $ui.showSettings) {
            SettingsView()
                .tint(settings.accent.color)
        }
        .fileImporter(
            isPresented: $ui.showImporter,
            allowedContentTypes: Storage.importTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await library.importFiles(urls) }
            }
        }
        .overlay {
            if library.isImporting {
                ProgressView("İçe aktarılıyor…")
                    .padding(22)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .alert(
            "Bilgi",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { if !$0 { library.errorMessage = nil } }
            )
        ) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(library.errorMessage ?? "")
        }
        .onReceive(player.trackStarted.receive(on: DispatchQueue.main)) { id in
            library.recordPlay(id)
            if settings.autoLyrics, let track = library.tracks.first(where: { $0.id == id }) {
                Task { await LyricsService.autoFetchIfNeeded(track) }
            }
        }
        .onReceive(library.loudnessUpdated) { track in
            player.refreshCurrent(track)
        }
        .onChange(of: library.tracks.count) { _ in
            if settings.normalizeVolume {
                Task { await library.analyzeLoudnessIfNeeded() }
            }
        }
        .onChange(of: settings.normalizeVolume) { isOn in
            if isOn { Task { await library.analyzeLoudnessIfNeeded() } }
        }
        .onReceive(player.listeningRecorded.receive(on: DispatchQueue.main)) { entry in
            library.addListening(entry.0, seconds: entry.1)
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                player.persistState()
            }
        }
        .task {
            await library.scanMusicFolder()
            player.restore(tracks: library.tracks)
            if settings.normalizeVolume {
                await library.analyzeLoudnessIfNeeded()
            }
        }
    }
}
