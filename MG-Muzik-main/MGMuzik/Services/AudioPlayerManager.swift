import Foundation
import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import UIKit

enum RepeatMode: Int {
    case off, all, one
}

/// Çalma süresi ayrı tutulur; böylece listeler her yarım saniyede yeniden çizilmez.
final class PlaybackProgress: ObservableObject {
    @Published var time: Double = 0
}

/// Uygulama kapanınca son çalınanı hatırlamak için saklanan oturum.
struct PlayerSession: Codable {
    var queueIDs: [UUID]
    var currentID: UUID
    var anchorID: UUID?
    var position: Double
    var isShuffled: Bool
    var repeatMode: Int
    var rate: Float
}

final class AudioPlayerManager: ObservableObject {
    /// Ana çalma listesi (kullanıcının çalmaya başladığı bağlam).
    @Published private(set) var queue: [Track] = []
    /// "Sıradaki" olarak eklenenler; ana listeden önce çalınır.
    @Published private(set) var userQueue: [Track] = []
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var sleepTimerEnd: Date?
    @Published private(set) var anchorID: UUID?
    @Published private(set) var playbackRate: Float = 1.0
    /// Sesli kitap / podcast gibi uzun kayıt mı? (15 sn ileri-geri sarma, kaldığı yerden devam)
    @Published private(set) var isLongForm = false
    @Published var isShuffled = false
    @Published var repeatMode: RepeatMode = .off

    let progress = PlaybackProgress()
    let equalizer = EqualizerModel()
    /// Bir şarkı çalmaya başladığında şarkı kimliğini yayınlar.
    let trackStarted = PassthroughSubject<UUID, Never>()
    /// Dinlenen süreyi (şarkı kimliği, saniye) yayınlar.
    let listeningRecorded = PassthroughSubject<(UUID, Double), Never>()

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var history: [Track] = []
    private var artwork: UIImage?
    private var sleepTimer: Timer?
    private var eqProcessor: EQProcessor?
    private var cancellables = Set<AnyCancellable>()
    private var pendingListen: Double = 0
    private var lastTick: Double = -1
    private var lastPersist = Date.distantPast
    private var didRestore = false
    private let resumeKey = "mg.resume.positions"

    init() {
        configureAudioSession()
        addTimeObserver()
        setupRemoteCommands()
        observeSessionNotifications()

        Publishers.CombineLatest(equalizer.$gains, equalizer.$isEnabled)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.equalizerChanged()
            }
            .store(in: &cancellables)
    }

    /// Ana listede, çalan şarkıdan sonra gelenler.
    var upcoming: [Track] {
        guard let anchor = anchorID,
              let index = queue.firstIndex(where: { $0.id == anchor }),
              index + 1 < queue.count else { return [] }
        return Array(queue[(index + 1)...])
    }

    // MARK: - Çalma kontrolü

    func play(_ track: Track, in list: [Track]) {
        queue = list
        history.removeAll()
        load(track, anchor: true)
    }

    func playAll(_ tracks: [Track], shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        isShuffled = shuffled
        let first = shuffled ? (tracks.randomElement() ?? tracks[0]) : tracks[0]
        play(first, in: tracks)
    }

    func play() {
        guard currentTrack != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.defaultRate = playbackRate
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
        persistState()
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func next() {
        advance(auto: false)
    }

    func previous() {
        guard currentTrack != nil else { return }
        if progress.time > 3 {
            seek(to: 0)
            return
        }
        if let last = history.popLast() {
            load(last, anchor: queue.contains(where: { $0.id == last.id }))
            return
        }
        guard let anchor = anchorID,
              let index = queue.firstIndex(where: { $0.id == anchor }) else {
            seek(to: 0)
            return
        }
        if index > 0 {
            load(queue[index - 1], anchor: true)
        } else if repeatMode == .all, let last = queue.last {
            load(last, anchor: true)
        } else {
            seek(to: 0)
        }
    }

    func jump(to track: Track) {
        if let current = currentTrack { pushHistory(current) }
        load(track, anchor: true)
    }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        progress.time = target
        lastTick = -1
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.updateNowPlaying() }
        }
    }

    func skip(by seconds: Double) {
        seek(to: progress.time + seconds)
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        player.defaultRate = rate
        if isPlaying { player.rate = rate }
        updateNowPlaying()
    }

    /// Düzenlenen şarkı bilgisini çalan şarkıya yansıtır.
    func refreshCurrent(_ track: Track) {
        guard currentTrack?.id == track.id else { return }
        currentTrack = track
        artwork = ArtworkCache.image(for: track)
        updateNowPlaying()
    }

    // MARK: - Sıra yönetimi

    func playNext(_ track: Track) {
        if currentTrack == nil {
            play(track, in: [track])
        } else {
            userQueue.insert(track, at: 0)
        }
    }

    func addToQueue(_ track: Track) {
        if currentTrack == nil {
            play(track, in: [track])
        } else {
            userQueue.append(track)
        }
    }

    func removeFromUserQueue(at offsets: IndexSet) {
        userQueue.remove(atOffsets: offsets)
    }

    func moveUserQueue(from source: IndexSet, to destination: Int) {
        userQueue.move(fromOffsets: source, toOffset: destination)
    }

    func trackRemoved(_ track: Track) {
        queue.removeAll { $0.id == track.id }
        userQueue.removeAll { $0.id == track.id }
        history.removeAll { $0.id == track.id }
        if currentTrack?.id == track.id { stop() }
    }

    func stop() {
        flushListening()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
        eqProcessor = nil
        currentTrack = nil
        anchorID = nil
        isPlaying = false
        isLongForm = false
        duration = 0
        progress.time = 0
        artwork = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Uyku zamanlayıcısı

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEnd = nil
        guard let minutes = minutes else { return }
        let interval = Double(minutes) * 60
        sleepTimerEnd = Date().addingTimeInterval(interval)
        sleepTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.pause()
            self?.sleepTimerEnd = nil
            self?.sleepTimer = nil
        }
    }

    // MARK: - Oturumu hatırlama

    /// Uygulama arka plana giderken veya duraklatınca çağrılır.
    func persistState() {
        flushListening()
        saveResume()
        saveSession()
    }

    /// Uygulama açılınca son çalınan şarkıyı duraklatılmış olarak geri yükler.
    func restore(tracks: [Track]) {
        guard !didRestore, currentTrack == nil else { return }
        didRestore = true
        guard let data = try? Data(contentsOf: Storage.sessionFile),
              let session = try? JSONDecoder().decode(PlayerSession.self, from: data) else { return }

        var lookup: [UUID: Track] = [:]
        for track in tracks { lookup[track.id] = track }
        guard let current = lookup[session.currentID] else { return }

        var restoredQueue = session.queueIDs.compactMap { lookup[$0] }
        if restoredQueue.isEmpty { restoredQueue = [current] }
        queue = restoredQueue
        isShuffled = session.isShuffled
        repeatMode = RepeatMode(rawValue: session.repeatMode) ?? .off
        playbackRate = session.rate
        player.defaultRate = session.rate
        history.removeAll()

        load(current, anchor: true, autoplay: false, startAt: session.position)
        if let anchor = session.anchorID, restoredQueue.contains(where: { $0.id == anchor }) {
            anchorID = anchor
        }
    }

    private func saveSession() {
        lastPersist = Date()
        guard let current = currentTrack else { return }
        let ids = queue.prefix(1000).map { $0.id }
        let session = PlayerSession(
            queueIDs: Array(ids),
            currentID: current.id,
            anchorID: anchorID,
            position: progress.time,
            isShuffled: isShuffled,
            repeatMode: repeatMode.rawValue,
            rate: playbackRate
        )
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: Storage.sessionFile, options: .atomic)
        }
    }

    // MARK: - Uzun kayıtlar için kaldığı yerden devam

    private func resumePositions() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: resumeKey) as? [String: Double] ?? [:]
    }

    private func saveResume() {
        guard isLongForm, let id = currentTrack?.id, duration > 0 else { return }
        var positions = resumePositions()
        positions[id.uuidString] = progress.time
        UserDefaults.standard.set(positions, forKey: resumeKey)
    }

    private func clearResume(_ track: Track) {
        var positions = resumePositions()
        positions.removeValue(forKey: track.id.uuidString)
        UserDefaults.standard.set(positions, forKey: resumeKey)
    }

    private func resumePosition(for track: Track) -> Double {
        let saved = resumePositions()[track.id.uuidString] ?? 0
        return (saved > 5 && saved < track.duration - 15) ? saved : 0
    }

    // MARK: - Dinleme süresi

    private func flushListening() {
        if let id = currentTrack?.id, pendingListen >= 1 {
            listeningRecorded.send((id, pendingListen))
        }
        pendingListen = 0
    }

    // MARK: - İç işleyiş

    private func load(_ track: Track, anchor: Bool, autoplay: Bool = true, startAt: Double? = nil) {
        flushListening()
        saveResume()

        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
        let item = AVPlayerItem(url: track.fileURL)
        item.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: item)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.trackDidFinish()
        }

        if anchor { anchorID = track.id }
        currentTrack = track
        duration = track.duration
        progress.time = 0
        lastTick = -1
        artwork = ArtworkCache.image(for: track)
        isLongForm = track.isLongForm
        updateRemoteMode()

        var start = startAt ?? 0
        if startAt == nil && isLongForm {
            start = resumePosition(for: track)
        }

        if autoplay {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.defaultRate = playbackRate
            player.play()
            isPlaying = true
        } else {
            isPlaying = false
        }
        if start > 0 { seek(to: start) }
        updateNowPlaying()
        if autoplay { trackStarted.send(track.id) }

        eqProcessor = nil
        if equalizer.isActive { attachEqualizer() }
    }

    private func trackDidFinish() {
        flushListening()
        if repeatMode == .one {
            seek(to: 0)
            player.defaultRate = playbackRate
            player.play()
            isPlaying = true
            updateNowPlaying()
        } else {
            if let finished = currentTrack, finished.isLongForm { clearResume(finished) }
            advance(auto: true)
        }
    }

    private func pushHistory(_ track: Track) {
        history.append(track)
        if history.count > 100 { history.removeFirst() }
    }

    private func advance(auto: Bool) {
        guard let current = currentTrack else { return }

        if !userQueue.isEmpty {
            let upNext = userQueue.removeFirst()
            pushHistory(current)
            load(upNext, anchor: false)
            return
        }

        guard !queue.isEmpty else { return }

        if isShuffled && queue.count > 1 {
            let candidates = queue.filter { $0.id != current.id }
            if let pick = candidates.randomElement() {
                pushHistory(current)
                load(pick, anchor: true)
            }
            return
        }

        guard let anchor = anchorID,
              let index = queue.firstIndex(where: { $0.id == anchor }) else {
            load(queue[0], anchor: true)
            return
        }

        if index + 1 < queue.count {
            pushHistory(current)
            load(queue[index + 1], anchor: true)
        } else if repeatMode == .all || !auto {
            pushHistory(current)
            load(queue[0], anchor: true)
        } else {
            // Liste bitti
            player.pause()
            isPlaying = false
            seek(to: 0)
            updateNowPlaying()
        }
    }

    private func configureAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    private func addTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.timeTick(time.seconds)
        }
    }

    private func timeTick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        progress.time = seconds

        if isPlaying, lastTick >= 0 {
            let delta = seconds - lastTick
            if delta > 0 && delta < 2 { pendingListen += delta }
        }
        lastTick = seconds
        if pendingListen >= 30 { flushListening() }

        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - duration) > 0.5 {
            duration = d
            updateNowPlaying()
        }

        if Date().timeIntervalSince(lastPersist) > 10 {
            saveResume()
            saveSession()
        }
    }

    // MARK: - Ekolayzer

    private func equalizerChanged() {
        if equalizer.isActive {
            if let processor = eqProcessor {
                processor.update(gains: equalizer.gains)
            } else {
                attachEqualizer()
            }
        } else {
            eqProcessor = nil
            player.currentItem?.audioMix = nil
        }
    }

    private func attachEqualizer() {
        guard let item = player.currentItem else { return }
        let processor = EQProcessor(gains: equalizer.gains)
        eqProcessor = processor
        let asset = item.asset
        Task { [weak self] in
            guard let mix = await EQTap.makeAudioMix(asset: asset, processor: processor) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.player.currentItem === item else { return }
                item.audioMix = mix
            }
        }
    }

    // MARK: - Kilit ekranı / Denetim Merkezi

    private func updateNowPlaying() {
        guard let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: progress.time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackRate)
        ]
        if let image = artwork {
            info[MPMediaItemPropertyArtwork] = AudioPlayerManager.makeArtwork(image)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// Uzun kayıtlarda kilit ekranında 15 sn ileri/geri, diğerlerinde önceki/sonraki gösterilir.
    private func updateRemoteMode() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = !isLongForm
        center.previousTrackCommand.isEnabled = !isLongForm
        center.skipForwardCommand.isEnabled = isLongForm
        center.skipBackwardCommand.isEnabled = isLongForm
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]

        center.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.previous() }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            DispatchQueue.main.async { self?.skip(by: interval) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            DispatchQueue.main.async { self?.skip(by: -interval) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = event.positionTime
            DispatchQueue.main.async { self?.seek(to: position) }
            return .success
        }
    }

    private func observeSessionNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                self.isPlaying = false
                self.updateNowPlaying()
            case .ended:
                let optionRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                if AVAudioSession.InterruptionOptions(rawValue: optionRaw).contains(.shouldResume) {
                    self.play()
                }
            @unknown default:
                break
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable else { return }
            self?.pause()
        }
    }
}
