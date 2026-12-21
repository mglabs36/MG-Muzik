import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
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
        .tint(settings.tint)
        .sheet(isPresented: $ui.showPlayer) {
            PlayerView()
                .environment(\.colorScheme, .dark)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $ui.showSettings) {
            SettingsView().tint(settings.tint)
        }
        .fileImporter(isPresented: $ui.showImporter, allowedContentTypes: Storage.importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await library.importFiles(urls) } }
        }
        .overlay {
            if library.isImporting {
                ProgressView("İçe aktarılıyor…")
                    .padding(22)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .alert("Bilgi", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(library.errorMessage ?? "")
        }
        .onAppear { settings.appearance.apply() }
        .onChange(of: settings.appearance) { _, mode in mode.apply() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                settings.appearance.apply()
                AppModel.shared.becameActive()
            } else {
                AppModel.shared.leftForeground()
            }
        }
        .task { await AppModel.shared.launch() }
    }
}
