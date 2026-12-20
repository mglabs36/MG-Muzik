import SwiftUI

@main
struct MGMuzikApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = AudioPlayerManager()
    @StateObject private var ui = UIState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(ui)
                .environmentObject(AppSettings.shared)
        }
    }
}
