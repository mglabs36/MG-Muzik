import SwiftUI
import Combine
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var ui: UIState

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
        .sheet(isPresented: $ui.showPlayer) {
            PlayerView()
                .preferredColorScheme(.dark)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $ui.showSettings) {
            SettingsView()
        }
        .fileImporter(
            isPresented: $ui.showImporter,
            allowedContentTypes: [.audio],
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
        }
        .task {
            await library.scanMusicFolder()
        }
    }
}
