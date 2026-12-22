import CoreSpotlight
import SwiftUI

@main
struct MGMuzikApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let app = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app.library)
                .environmentObject(app.player)
                .environmentObject(app.analysis)
                .environmentObject(app.history)
                .environmentObject(app.search)
                .environmentObject(app.smartLists)
                .environmentObject(app.bulkLyrics)
                .environmentObject(app.lyricsEmbedder)
                .environmentObject(app.tagFixer)
                .environmentObject(app.ui)
                .environmentObject(app.updater)
                .environmentObject(AppSettings.shared)
                .onContinueUserActivity(SystemIntegration.handoffType) { app.system.continueListening($0) }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let pick = SiriPick(id: id), app.play(pick) {
                        app.ui.showPlayer = true
                    }
                }
        }
    }
}

extension AppearanceMode {
    /// Tema tüm pencerelere (açık sayfalar dahil) anında uygulanır.
    @MainActor
    func apply() {
        let style: UIUserInterfaceStyle = self == .system ? .unspecified : (self == .dark ? .dark : .light)
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                UIView.transition(with: window, duration: 0.25, options: .transitionCrossDissolve) {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
    }
}
