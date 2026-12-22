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
    private var last: NowPlayingSnapshot?
    /// Kapağı ve rengi hazırlanmış şarkılar.
    private var prepared: [UUID: Int] = [:]
    private var preparing = Set<UUID>()
    private var late: Task<Void, Never>?
    private var endTask: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
        // Önceki çalıştırmadan kalan etkinlikler kapatılır.
        for old in Activity<MusicActivityAttributes>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }

        let player = app.player
        player.nowPlayingChanged.merge(with: player.$currentTrack.map { _ in () }, player.$userQueue.map { _ in () },
                                       app.library.$playlists.map { _ in () })
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        AppSettings.shared.$liveActivity.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.appWillClose() }.store(in: &cancellables)
    }

    /// Widget'ın gördüğü bilgiyi hemen yazar; kapağı hazır olmayan şarkı beklenmez, hazır olunca yeniden yazılır.
    /// `fromWidget`: düğmeye widget'ta basıldıysa sistem widget'ı kendisi yeniler. Aynı anda ikinci istek
    /// göndermek sıraya girip gecikme yaptığı için bizimki yalnızca yedek olarak sonradan gönderilir.
    func refresh(fromWidget: Bool = false) {
        let player = app.player
        let current = player.currentTrack.map { app.library.track($0.id) ?? $0 }
        let shown = ([current].compactMap { $0 } + (current == nil ? [] : player.upNext.prefix(4).map { app.library.track($0.id) ?? $0 }))
        let fallback = UIColor(AppSettings.shared.accent.color).rgbValue

        var snapshot = NowPlayingSnapshot()
        snapshot.lists = app.library.playlists.filter { !$0.trackIDs.isEmpty }.prefix(3).map { SharedList(id: $0.id.uuidString, name: $0.name) }
        if current != nil {
            snapshot.isPlaying = player.isPlaying
            if player.isPlaying {
                snapshot.ends = Date().addingTimeInterval(max(0, player.duration - player.progress.time) / max(0.5, Double(player.playbackRate)))
            }
            let items = shown.map {
                SharedTrack(id: $0.id.uuidString, title: $0.title, artist: $0.artist, isFavorite: $0.isFavorite,
                            color: prepared[$0.id] ?? fallback, duration: $0.duration)
            }
            snapshot.track = items[0]
            snapshot.next = Array(items.dropFirst())
        }
        if !isSame(snapshot, last) {
            let changedTrack = snapshot.track?.id != last?.track?.id
            last = snapshot
            SharedStore.save(snapshot)
            if fromWidget {
                late?.cancel()
                late = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if !Task.isCancelled { self?.reloadWidgets() }
                }
            } else {
                reloadWidgets()
            }
            if changedTrack {
                SharedStore.keepArtwork(of: Set(shown.map(\.id.uuidString)))
                let ids = Set(shown.map(\.id))
                prepared = prepared.filter { ids.contains($0.key) }
                if let current { updateHandoff(current) }
            }
        }
        prepare(shown, fallback: fallback)
        if let current {
            updateActivity(current, snapshot.color)
        } else {
            endActivity()
            userActivity?.invalidate()
            userActivity = nil
        }
    }

    private func reloadWidgets() {
        late?.cancel()
        WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.widgetKind)
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadControls(ofKind: "PlayControl") }
    }

    /// Çalan ve sıradaki şarkıların küçük kapaklarını arka planda önceden hazırlar.
    private func prepare(_ tracks: [Track], fallback: Int) {
        let missing = tracks.filter { prepared[$0.id] == nil && !preparing.contains($0.id) }
        guard !missing.isEmpty else { return }
        preparing.formUnion(missing.map(\.id))
        Task { [weak self] in
            let colors = await Task.detached(priority: .userInitiated) {
                missing.map { track in
                    if let url = SharedStore.artworkURL(track.id.uuidString), !FileManager.default.fileExists(atPath: url.path),
                       let small = ArtworkCache.image(for: track)?.thumbnail(300) { try? small.write(to: url, options: .atomic) }
                    return (track.id, ArtworkCache.accent(for: track)?.rgbValue ?? fallback)
                }
            }.value
            guard let self else { return }
            for (id, color) in colors { self.prepared[id] = color; self.preparing.remove(id) }
            // Kapak yeni yazıldığı için bilgi aynı kalsa da widget bir kez daha çizilmeli. Yalnızca sıradakilerin
            // kapağı geldiyse acele edilmez; yoksa düğmeye basınca yapılan yenilemenin önüne geçer.
            let current = self.app.player.currentTrack?.id
            self.last = nil
            self.refresh(fromWidget: !colors.contains { $0.0 == current })
        }
    }

    /// Bitiş anındaki küçük oynamalar widget'ı boşuna yeniletmesin.
    private func isSame(_ a: NowPlayingSnapshot, _ b: NowPlayingSnapshot?) -> Bool {
        guard var b else { return false }
        if let x = a.ends, let y = b.ends, abs(x.timeIntervalSince(y)) < 3 { b.ends = x }
        return a == b
    }

    /// Kapak değiştirilince widget eskisini göstermesin.
    func forgetArtwork(_ id: UUID) {
        if let url = SharedStore.artworkURL(id.uuidString) { try? FileManager.default.removeItem(at: url) }
        prepared[id] = nil
        last = nil
    }

    private func appWillClose() {
        endActivity()
        guard var snapshot = last else { return }
        snapshot.isPlaying = false
        snapshot.ends = nil
        SharedStore.save(snapshot)
        reloadWidgets()
    }

    // MARK: Canlı Etkinlik

    private func updateActivity(_ track: Track, _ color: Int) {
        guard AppSettings.shared.liveActivity, ActivityAuthorizationInfo().areActivitiesEnabled else { endActivity(); return }
        let player = app.player
        let rate = max(0.5, Double(player.playbackRate)), total = max(1, player.duration)
        let start = Date().addingTimeInterval(-player.progress.time / rate)
        let state = MusicActivityAttributes.ContentState(
            trackID: track.id.uuidString, title: String(track.title.prefix(80)), artist: String(track.artist.prefix(80)), isPlaying: player.isPlaying,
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
