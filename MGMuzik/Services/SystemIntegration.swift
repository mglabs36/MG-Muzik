import UIKit
import SwiftUI
import Combine
import ActivityKit
import WidgetKit

/// Widget, Canlı Etkinlik (Dynamic Island) ve Handoff.
@MainActor
final class SystemIntegration {
    static let handoffType = "com.mgmuzik.app.listening"

    private unowned let app: AppModel
    private var cancellables = Set<AnyCancellable>()
    private var activity: Activity<MusicActivityAttributes>?
    private var userActivity: NSUserActivity?
    private var last: (UUID?, Bool, Bool, Int)?
    private var endTask: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
        // Önceki çalıştırmadan kalan etkinlikler kapatılır.
        for old in Activity<MusicActivityAttributes>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }

        let player = app.player
        player.nowPlayingChanged.merge(with: player.$currentTrack.map { _ in () })
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        AppSettings.shared.$liveActivity.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.endActivity() }.store(in: &cancellables)
    }

    func refresh() {
        let player = app.player
        guard let current = player.currentTrack else {
            SharedStore.save(.empty, artwork: nil)
            WidgetCenter.shared.reloadAllTimelines()
            endActivity()
            userActivity?.invalidate()
            userActivity = nil
            last = nil
            return
        }
        let track = app.library.track(current.id) ?? current
        let color = (ArtworkCache.accent(for: track) ?? UIColor(AppSettings.shared.accent.color)).rgbValue
        let state = (track.id as UUID?, player.isPlaying, track.isFavorite, color)
        if last == nil || last! != state {
            last = state
            let snapshot = NowPlayingSnapshot(title: track.title, artist: track.artist, isPlaying: player.isPlaying,
                                              isFavorite: track.isFavorite, color: color, updated: Date())
            SharedStore.save(snapshot, artwork: ArtworkCache.image(for: track)?.thumbnail(300))
            WidgetCenter.shared.reloadAllTimelines()
            updateHandoff(track)
        }
        updateActivity(track, color)
    }

    // MARK: Canlı Etkinlik

    private func updateActivity(_ track: Track, _ color: Int) {
        guard AppSettings.shared.liveActivity, ActivityAuthorizationInfo().areActivitiesEnabled else { endActivity(); return }
        let player = app.player
        let rate = max(0.5, Double(player.playbackRate)), total = max(1, player.duration)
        let start = Date().addingTimeInterval(-player.progress.time / rate)
        let state = MusicActivityAttributes.ContentState(
            title: String(track.title.prefix(80)), artist: String(track.artist.prefix(80)), isPlaying: player.isPlaying,
            isFavorite: track.isFavorite, color: color, start: start, end: start.addingTimeInterval(total / rate),
            fraction: min(1, player.progress.time / total)
        )
        endTask?.cancel()
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            Task { await activity.update(content) }
        } else if player.isPlaying, UIApplication.shared.applicationState != .background {
            activity = try? Activity.request(attributes: MusicActivityAttributes(), content: content)
        }
        if !player.isPlaying {
            // Uzun süre duraklatılmış kalırsa ekranı meşgul etmesin.
            endTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10 * 60 * 1_000_000_000)
                if !Task.isCancelled { self?.endActivity() }
            }
        }
    }

    private func endActivity() {
        guard let old = activity else { return }
        activity = nil
        Task { await old.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: Handoff

    private func updateHandoff(_ track: Track) {
        let item = userActivity ?? NSUserActivity(activityType: Self.handoffType)
        item.title = track.title
        item.isEligibleForHandoff = true
        item.isEligibleForSearch = false
        item.userInfo = ["title": track.title, "artist": track.artist, "file": track.fileName,
                         "position": app.player.progress.time, "date": Date().timeIntervalSince1970, "playing": app.player.isPlaying]
        item.becomeCurrent()
        userActivity = item
    }

    /// Diğer cihazda çalan şarkıyı, bu cihazda da varsa aynı yerden sürdürür.
    func continueListening(_ item: NSUserActivity) {
        guard let info = item.userInfo, let title = info["title"] as? String else { return }
        let artist = info["artist"] as? String ?? "", file = info["file"] as? String ?? ""
        let tracks = app.library.tracks
        guard let track = tracks.first(where: { $0.fileName == file && $0.title.searchKey == title.searchKey })
                ?? tracks.first(where: { $0.title.searchKey == title.searchKey && $0.artist.searchKey == artist.searchKey }) else {
            app.library.errorMessage = "“\(title)” bu cihazın kitaplığında yok."
            return
        }
        var position = info["position"] as? Double ?? 0
        if info["playing"] as? Bool == true, let date = info["date"] as? Double { position += Date().timeIntervalSince1970 - date }
        app.player.play(track, in: tracks)
        if position > 3, position < track.duration - 5 { app.player.seek(to: position) }
    }
}

extension UIColor {
    var rgbValue: Int {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
}

extension UIImage {
    func thumbnail(_ side: CGFloat) -> Data? {
        let scale = min(1, side / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
