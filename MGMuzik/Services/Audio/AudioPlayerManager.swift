import Foundation
import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import UIKit

enum RepeatMode: Int {
    case off, all, one
}

/// Çalma süresi ayrı tutulur; böylece listeler her çeyrek saniyede yeniden çizilmez.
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
    var originalIDs: [UUID]?
    var userQueueIDs: [UUID]?
}

struct LoopRange: Equatable {
    var start: Double
    var end: Double?
}

struct PlayEvent {
    let id: UUID
    let seconds: Double
    let completed: Bool
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    /// Çalma sırası (karıştırma açıksa karıştırılmış hâli).
    @Published private(set) var queue: [Track] = []
    /// "Sıradaki" olarak eklenenler; ana listeden önce çalınır.
    @Published private(set) var userQueue: [Track] = []
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var sleepTimerEnd: Date?
    /// Açıksa çalan şarkı bitince müzik durur.
    @Published private(set) var stopsAfterTrack = false
    /// A–B tekrarı: önce başlangıç, sonra bitiş işaretlenir.
    @Published private(set) var loop: LoopRange?
    @Published private(set) var anchorID: UUID?
    @Published private(set) var playbackRate: Float = 1.0
    @Published private(set) var isLongForm = false
    @Published private(set) var isShuffled = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var isDolby = false
    /// Son değişimin yönü: kapak geçiş efektinde kullanılır (1 ileri, -1 geri).
    @Published private(set) var direction = 1

    /// Çalan kaydın bölümleri (yoksa boş).
    @Published private(set) var chapters: [Chapter] = []

    let progress = PlaybackProgress()
    let equalizer = EqualizerModel()
    let graph = AudioGraph()
    let stems = StemService()

    /// Bir şarkı çalmaya başladığında kimliğini yayınlar.
    let trackStarted = PassthroughSubject<UUID, Never>()
    /// Bir şarkının dinlenmesi bittiğinde yayınlanır.
    let playEnded = PassthroughSubject<PlayEvent, Never>()
    /// Konum, hız veya çalma durumu değiştiğinde yayınlanır.
    let nowPlayingChanged = PassthroughSubject<Void, Never>()
    let listeningRecorded = PassthroughSubject<(UUID, Double), Never>()

    // Kitaplık bağlantıları (AppModel kurar)
    var resolve: (UUID) -> Track? = { _ in nil }
    var analysis: (UUID) -> TrackAnalysis? = { _ in nil }
    var albumLoudness: (Track) -> Double? = { _ in nil }
    var shuffler: ([Track], Track?) -> [Track] = { list, _ in list.shuffled() }
    var endlessProvider: (Track, Set<UUID>) -> [Track] = { _, _ in [] }
    var toggleFavorite: (UUID) -> Void = { _ in }

    private var settings: AppSettings { .shared }
    private var voice: PlaybackVoice?
    private var outgoing: PlaybackVoice?
    private var originalQueue: [Track] = []
    private var history: [Track] = []
    private var artwork: UIImage?
    private var loadToken = 0
    private var ticker: Timer?
    private var cancellables = Set<AnyCancellable>()

    // Sıradaki şarkının hazırlığı
    private struct Upcoming {
        var track: Track
        var plan: TransitionPlan
        var voice: PlaybackVoice?
        var startHost: UInt64?
    }
    private var upcomingItem: Upcoming?
    /// Söz ölçümü beklenen sıradaki şarkı
    private var awaited: Next?
    private var prepareToken = 0
    private var commitTimer: DispatchSourceTimer?

    // Süren geçiş
    private var fadeTimer: DispatchSourceTimer?

    private var sleepTimer: Timer?
    private var pendingListen: Double = 0
    private var trackListen: Double = 0
    private var lastTick: Double = -1
    private var lastPersist = Date.distantPast
    private var didRestore = false
    private var wasPlayingBeforeInterruption = false
    private let resumeKey = "mg.resume.positions"

    init() {
        configureSession()
        setupRemoteCommands()
        observeSystem()
        observeSettings()
        applyEffects()
        stems.changed = { [weak self] in self?.attachStems() }
    }

    /// Ana listede, çalan şarkıdan sonra gelenler.
    var upcoming: [Track] {
        guard let index = anchorIndex, index + 1 < queue.count else { return [] }
        return Array(queue[(index + 1)...])
    }

    /// Gerçek çalma sırasıyla bundan sonrakiler ("Sıradaki"ne eklenenler önce).
    var upNext: [Track] {
        if repeatMode == .one { return [] }
        let list = userQueue + upcoming
        return list.isEmpty && repeatMode == .all && !isShuffled ? queue : list
    }

    private var anchorIndex: Int? {
        guard let anchorID else { return nil }
        return queue.firstIndex { $0.id == anchorID }
    }

    // MARK: - Çalma kontrolü

    func play(_ track: Track, in list: [Track]) {
        originalQueue = list
        history.removeAll()
        if isShuffled {
            queue = [track] + shuffler(list.filter { $0.id != track.id }, track)
        } else {
            queue = list
        }
        direction = 1
        load(track, anchor: true)
    }

    func playAll(_ tracks: [Track], shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        isShuffled = shuffled
        let first = shuffled ? (shuffler(tracks, nil).first ?? tracks[0]) : tracks[0]
        play(first, in: tracks)
    }

    func play() {
        guard let track = currentTrack else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = true
        if let voice {
            voice.play()
        } else {
            load(track, anchor: false, startAt: progress.time, silent: true)
        }
        startTicker()
        updateNowPlaying()
    }

    func pause() {
        cancelUpcoming()
        finishFade()
        voice?.pause()
        isPlaying = false
        syncTime()
        stopTicker()
        graph.pause()
        updateNowPlaying()
        persistState()
    }

    var isAudible: Bool { voice?.isAudible ?? false }

    /// Oynat dendikten sonra ses gerçekten başlayana dek bekler, başlamadıysa yeniden dener (en çok `seconds`).
    func waitUntilAudible(seconds: Double = 4) async {
        for attempt in 0..<Int(seconds * 20) {
            guard isPlaying else { return }
            if let voice {
                if voice.isAudible { return }
                if attempt % 6 == 5 {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    voice.play()
                }
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        // Ses başlatılamadıysa çalıyormuş gibi gösterilmez.
        if voice?.isAudible != true { pause() }
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func next() {
        direction = 1
        advance(auto: false)
    }

    /// `force`: kaydırma hareketinde olduğu gibi, şarkı ilerlemiş olsa da önceki şarkıya geçer.
    func previous(force: Bool = false) {
        guard currentTrack != nil else { return }
        if progress.time > 3, !force {
            seek(to: 0)
            return
        }
        direction = -1
        if let last = history.popLast() {
            load(last, anchor: queue.contains { $0.id == last.id })
        } else if let index = anchorIndex, index > 0 {
            load(queue[index - 1], anchor: true)
        } else if repeatMode == .all, let last = queue.last {
            load(last, anchor: true)
        } else {
            seek(to: 0)
        }
    }

    func jump(to track: Track) {
        if let current = currentTrack { pushHistory(current) }
        direction = 1
        load(track, anchor: true)
    }

    func seek(to seconds: Double) {
        guard currentTrack != nil else { return }
        cancelUpcoming()
        finishFade()
        let target = max(0, duration > 0 ? min(seconds, max(0, duration - 0.3)) : seconds)
        voice?.seek(to: target)
        progress.time = target
        lastTick = -1
        updateNowPlaying()
    }

    func skip(by seconds: Double) { seek(to: progress.time + seconds) }

    func cycleRepeat() {
        switch repeatMode {
        case .off: setRepeat(.all)
        case .all: setRepeat(.one)
        case .one: setRepeat(.off)
        }
    }

    func setRepeat(_ mode: RepeatMode) {
        repeatMode = mode
        cancelUpcoming()
        updateNowPlaying()
    }

    func toggleShuffle() { setShuffle(!isShuffled) }

    func setShuffle(_ on: Bool) {
        guard on != isShuffled else { return }
        isShuffled = on
        cancelUpcoming()
        let anchor = anchorIndex.map { queue[$0] }
        if on {
            originalQueue = queue
            let rest = queue.filter { $0.id != anchor?.id }
            queue = (anchor.map { [$0] } ?? []) + shuffler(rest, currentTrack)
        } else if !originalQueue.isEmpty {
            queue = originalQueue
        }
        updateNowPlaying()
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        cancelUpcoming()
        finishFade()
        voice?.setRate(Double(rate))
        updateNowPlaying()
    }

    /// Düzenlenen bilgileri sıradaki ve çalan şarkıya yansıtır.
    func refresh(_ track: Track) {
        opened[track.fileName] = nil
        func update(_ list: inout [Track]) {
            for i in list.indices where list[i].id == track.id && list[i] != track { list[i] = track }
        }
        update(&queue); update(&userQueue); update(&originalQueue); update(&history)
        guard currentTrack?.id == track.id else { return }
        currentTrack = track
        artwork = ArtworkCache.image(for: track) ?? CoverArt.image(for: track)
        applyGain()
        updateNowPlaying()
    }

    // MARK: - Sıra yönetimi

    func playNext(_ track: Track) {
        if currentTrack == nil { play(track, in: [track]); return }
        userQueue.insert(track, at: 0)
        cancelUpcoming()
        saveSession()
    }

    func addToQueue(_ track: Track) {
        if currentTrack == nil { play(track, in: [track]); return }
        userQueue.append(track)
        cancelUpcoming()
        saveSession()
    }

    func removeFromUserQueue(at offsets: IndexSet) {
        userQueue.remove(atOffsets: offsets)
        cancelUpcoming()
        saveSession()
    }

    func moveUserQueue(from source: IndexSet, to destination: Int) {
        userQueue.move(fromOffsets: source, toOffset: destination)
        cancelUpcoming()
        saveSession()
    }

    func removeFromUpcoming(at offsets: IndexSet) {
        guard let index = anchorIndex else { return }
        let base = index + 1, places = IndexSet(offsets.map { $0 + base }.filter { queue.indices.contains($0) })
        let gone = places.map { queue[$0].id }
        queue.remove(atOffsets: places)
        // Karıştırma kapatılınca çıkarılan şarkı geri gelmesin.
        if isShuffled { for id in gone { if let i = originalQueue.firstIndex(where: { $0.id == id }) { originalQueue.remove(at: i) } } }
        cancelUpcoming()
        saveSession()
    }

    func moveUpcoming(from source: IndexSet, to destination: Int) {
        guard let index = anchorIndex else { return }
        let base = index + 1
        queue.move(fromOffsets: IndexSet(source.map { $0 + base }), toOffset: destination + base)
        cancelUpcoming()
        saveSession()
    }

    func trackRemoved(_ track: Track) {
        opened.removeAll()
        if anchorID == track.id, currentTrack?.id != track.id, let i = anchorIndex {
            anchorID = i > 0 ? queue[i - 1].id : nil
        }
        queue.removeAll { $0.id == track.id }
        userQueue.removeAll { $0.id == track.id }
        history.removeAll { $0.id == track.id }
        originalQueue.removeAll { $0.id == track.id }
        stems.want(stems.wantedTracks.filter { $0.id != track.id })
        cancelUpcoming()
        if currentTrack?.id == track.id { stop() }
    }

    func stop() {
        endListening(completed: false)
        loadToken += 1
        cancelUpcoming()
        finishFade()
        voice?.stop()
        voice = nil
        graph.pause()
        stopTicker()
        currentTrack = nil
        anchorID = nil
        loop = nil
        stopsAfterTrack = false
        stems.want([])
        isPlaying = false
        isLongForm = false
        isDolby = false
        duration = 0
        progress.time = 0
        artwork = nil
        chapters = []
        equalizer.activate(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Uyku zamanlayıcısı

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEnd = nil
        stopsAfterTrack = false
        guard let minutes else { return }
        let interval = Double(minutes) * 60
        sleepTimerEnd = Date().addingTimeInterval(interval)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pause()
                self?.sleepTimerEnd = nil
                self?.sleepTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
    }

    /// Çalan şarkı yarıda kesilmeden bitince durur.
    func stopAfterTrack() {
        setSleepTimer(minutes: nil)
        stopsAfterTrack = true
        cancelUpcoming()
    }

    // MARK: - A–B tekrarı

    /// İlk basış başlangıcı, ikincisi bitişi işaretler, üçüncüsü kapatır.
    func markLoop() {
        syncTime()
        let now = progress.time
        guard let current = loop else { loop = LoopRange(start: now, end: nil); return }
        guard current.end == nil else { clearLoop(); return }
        // Geri sarılıp işaretlendiyse iki uç yer değiştirir; çok kısa aralık kullanılamaz.
        let start = min(current.start, now), end = max(current.start, now)
        guard end - start >= 1 else { return }
        loop = LoopRange(start: start, end: end)
        cancelUpcoming()
        seek(to: start)
    }

    func clearLoop() {
        loop = nil
        loopTimer?.cancel()
        loopTimer = nil
    }

    private var loopTimer: DispatchSourceTimer?

    /// Bitişe az kala tam ana kurulur; böylece tekrar noktası çeyrek saniyelik saate bağlı kalmaz.
    private func scheduleLoop(at time: Double) {
        guard let loop, let end = loop.end, loopTimer == nil else { return }
        let wait = (end - time) / Double(playbackRate)
        guard wait < 0.6 else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0, wait), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.loopTimer = nil
                // Bu arada başka yere sarılmış ya da durdurulmuş olabilir.
                guard let range = self.loop, let end = range.end, self.isPlaying, let voice = self.voice, voice.currentTime >= end - 0.1 else { return }
                self.seek(to: range.start)
            }
        }
        timer.resume()
        loopTimer = timer
    }

    // MARK: - Oturumu hatırlama

    func persistState() {
        flushListening()
        saveResume()
        saveSession()
    }

    /// Uygulama açılınca son çalınan şarkıyı duraklatılmış olarak geri yükler.
    func restore() {
        guard !didRestore else { return }
        didRestore = true
        guard currentTrack == nil,
              let data = try? Data(contentsOf: Storage.sessionFile),
              let session = try? JSONDecoder().decode(PlayerSession.self, from: data),
              let current = resolve(session.currentID) else { return }
        let restored = session.queueIDs.compactMap(resolve)
        queue = restored.isEmpty ? [current] : restored
        originalQueue = session.originalIDs?.compactMap(resolve) ?? queue
        userQueue = session.userQueueIDs?.compactMap(resolve) ?? []
        isShuffled = session.isShuffled
        repeatMode = RepeatMode(rawValue: session.repeatMode) ?? .off
        playbackRate = session.rate
        load(current, anchor: true, autoplay: false, startAt: session.position)
        if let anchor = session.anchorID, queue.contains(where: { $0.id == anchor }) { anchorID = anchor }
    }

    private func saveSession() {
        lastPersist = Date()
        guard let current = currentTrack else { return }
        // Uzun listelerde çalan şarkının çevresi saklanır.
        let center = anchorIndex ?? 0
        let from = max(0, min(center - 100, queue.count - 2000))
        let ids = queue.dropFirst(from).prefix(2000).map(\.id)
        let session = PlayerSession(
            queueIDs: Array(ids), currentID: current.id, anchorID: anchorID, position: progress.time,
            isShuffled: isShuffled, repeatMode: repeatMode.rawValue, rate: playbackRate,
            originalIDs: isShuffled ? originalQueue.prefix(5000).map(\.id) : nil,
            userQueueIDs: userQueue.map(\.id)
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

    private func resumePosition(for track: Track) -> Double {
        let saved = resumePositions()[track.id.uuidString] ?? 0
        return (saved > 5 && saved < track.duration - 15) ? saved : 0
    }

    // MARK: - Dinleme kaydı

    private func flushListening() {
        if let id = currentTrack?.id, pendingListen >= 1 {
            listeningRecorded.send((id, pendingListen))
            pendingListen = 0
        }
    }

    private func endListening(completed: Bool) {
        flushListening()
        if let id = currentTrack?.id, trackListen > 1 {
            playEnded.send(PlayEvent(id: id, seconds: trackListen, completed: completed || trackListen > duration * 0.6))
        }
        pendingListen = 0
        trackListen = 0
    }

    // MARK: - Yükleme

    private func load(_ requested: Track, anchor: Bool, autoplay: Bool = true, startAt: Double? = nil, silent: Bool = false) {
        endListening(completed: false)
        saveResume()
        cancelUpcoming()
        finishFade()
        voice?.stop()
        voice = nil
        loadToken += 1
        let token = loadToken

        let track = resolve(requested.id) ?? requested
        present(track, anchor: anchor)
        let start = startAt ?? (track.isLongForm ? resumePosition(for: track) : 0)
        progress.time = start
        isPlaying = autoplay
        if autoplay { try? AVAudioSession.sharedInstance().setActive(true) }
        updateNowPlaying()

        Task { [weak self] in
            guard let source = await self?.source(for: track), let self, token == self.loadToken else { return }
            // Dosya açılırken kullanıcı ileri sarmış olabilir.
            self.voice = self.makeVoice(source, track: track, start: self.progress.time, end: nil)
            guard let voice = self.voice else { self.isPlaying = false; return }
            self.adopt(voice)
            if self.isPlaying {
                voice.play()
                self.startTicker()
            }
            self.updateNowPlaying()
        }
        if autoplay && !silent { trackStarted.send(track.id) }
    }

    /// Ekranda ve kilit ekranında görünen şarkıyı değiştirir.
    private func present(_ track: Track, anchor: Bool) {
        if currentTrack?.id != track.id { clearLoop() }
        if anchor { anchorID = track.id }
        equalizer.activate(track.id)
        chapters = []
        if track.duration > 600 {
            Task { [weak self] in
                let found = await ChapterLoader.load(track.fileURL)
                if self?.currentTrack?.id == track.id { self?.chapters = found }
            }
        }
        artwork = ArtworkCache.image(for: track) ?? CoverArt.image(for: track)
        settings.dynamicColor = ArtworkCache.accent(for: track).map { Color($0) }
        currentTrack = track
        duration = track.duration
        isLongForm = track.isLongForm
        lastTick = -1
        updateRemoteMode()
    }

    private func makeVoice(_ source: VoiceLoader.Source, track: Track, start: Double, end: Double?) -> PlaybackVoice? {
        let made: PlaybackVoice?
        switch source {
        case .engine(let file):
            made = EngineVoice(graph: graph, file: file, start: start, end: end, stems: stemFeed(for: track))
        case .stream(let url, let seconds, let dolby):
            made = StreamVoice(url: url, duration: seconds, isDolby: dolby, mode: settings.dolby, start: start)
        }
        made?.setGain(gain(for: track))
        made?.setRate(Double(playbackRate))
        return made
    }

    /// Önceden açılmış dosyalar. Uzun MP3'lerin açılması saniyeyi bulabildiğinden sıradaki ve önceki şarkı hazır bekletilir.
    private var opened: [String: Task<VoiceLoader.Source, Never>] = [:]

    private func source(for track: Track) async -> VoiceLoader.Source {
        // Açılmış dosya tek kez kullanılır; aynı nesneyi iki güverte okuyamaz.
        if let ready = opened.removeValue(forKey: track.fileName) { return await ready.value }
        return await VoiceLoader.open(track.fileURL, duration: track.duration)
    }

    private func openNeighbours() {
        let wanted = [upNext.first, history.last].compactMap { $0 }.filter { $0.id != currentTrack?.id }
        opened = opened.filter { item in wanted.contains { $0.fileName == item.key } }
        for track in wanted where opened[track.fileName] == nil {
            opened[track.fileName] = Task { await VoiceLoader.open(track.fileURL, duration: track.duration) }
        }
    }

    private func adopt(_ new: PlaybackVoice) {
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.openNeighbours() } }
        voice = new
        isDolby = new.isDolby
        stems.playhead = new.currentTime
        updateStems()
        if new.duration > 0 { duration = new.duration }
        new.onEnd = { [weak self, weak new] in
            guard let self, let new, self.voice === new else { return }
            self.voiceEnded()
        }
    }

    private func voiceEnded() {
        if let loop, loop.end != nil {
            voice?.seek(to: loop.start)
            voice?.play()
            progress.time = loop.start
            lastTick = -1
            updateNowPlaying()
            return
        }
        if stopsAfterTrack {
            stopsAfterTrack = false
            stopAtEnd()
            return
        }
        if let item = upcomingItem, item.voice != nil {
            commit()
            return
        }
        if repeatMode == .one, let current = currentTrack {
            endListening(completed: true)
            load(current, anchor: false, startAt: 0)
            return
        }
        advance(auto: true)
    }

    private func pushHistory(_ track: Track) {
        history.append(track)
        if history.count > 100 { history.removeFirst() }
    }

    // MARK: - Sıradaki

    private struct Next {
        var track: Track
        var fromUserQueue: Bool
    }

    /// Sırayı değiştirmeden sıradaki şarkıyı söyler.
    private func peekNext(auto: Bool) -> Next? {
        guard let current = currentTrack else { return nil }
        if auto, repeatMode == .one { return Next(track: current, fromUserQueue: false) }
        if let first = userQueue.first { return Next(track: resolve(first.id) ?? first, fromUserQueue: true) }
        guard !queue.isEmpty else { return nil }
        let index = anchorIndex ?? -1
        if index + 1 < queue.count {
            let track = queue[index + 1]
            return Next(track: resolve(track.id) ?? track, fromUserQueue: false)
        }
        if repeatMode == .all || (!auto && !settings.endlessPlay) {
            if isShuffled, queue.count > 2 {
                // Yeni tur yeni sırayla başlar; çalan şarkı sona konur ki hemen tekrarlanmasın.
                queue = shuffler(queue.filter { $0.id != current.id }, current) + [current]
            }
            return Next(track: queue[0], fromUserQueue: false)
        }
        if settings.endlessPlay {
            let more = endlessProvider(current, Set(queue.map(\.id)).union(history.map(\.id)))
            if let first = more.first {
                queue.append(contentsOf: more)
                originalQueue.append(contentsOf: more)
                return Next(track: first, fromUserQueue: false)
            }
        }
        return auto ? nil : Next(track: queue[0], fromUserQueue: false)
    }

    private func consume(_ next: Next) {
        if next.fromUserQueue, !userQueue.isEmpty { userQueue.removeFirst() }
        if let current = currentTrack, current.id != next.track.id { pushHistory(current) }
    }

    /// Sıradaki şarkıyı açar ama çalmaz.
    private func stopAtEnd() {
        guard let next = peekNext(auto: true) else {
            endListening(completed: true)
            pause()
            seek(to: 0)
            return
        }
        endListening(completed: true)
        if repeatMode != .one { consume(next) }
        pause()
        load(next.track, anchor: !next.fromUserQueue, autoplay: false, startAt: 0)
    }

    private func advance(auto: Bool) {
        guard currentTrack != nil else { return }
        guard let next = peekNext(auto: auto) else {
            // Liste bitti
            endListening(completed: true)
            pause()
            seek(to: 0)
            return
        }
        endListening(completed: auto)
        consume(next)
        if auto { direction = 1 }
        load(next.track, anchor: !next.fromUserQueue)
    }

    // MARK: - Geçiş hazırlığı

    private func cancelUpcoming() {
        awaited = nil
        prepareToken += 1
        commitTimer?.cancel()
        commitTimer = nil
        upcomingItem?.voice?.stop()
        upcomingItem = nil
    }

    private func inAlbumOrder(_ a: Track, _ b: Track) -> Bool {
        guard !isShuffled, a.hasKnownAlbum, a.album == b.album, let i = queue.firstIndex(where: { $0.id == a.id }) else { return false }
        // Yalnızca gerçekten albüm dinlenirken: çevredeki şarkılar da aynı albümden olmalı.
        let around = queue[max(0, i - 1)...min(queue.count - 1, i + 2)]
        return around.allSatisfy { $0.album == a.album }
    }

    private func prepareUpcoming(at time: Double) {
        guard upcomingItem == nil, !stopsAfterTrack, loop?.end == nil, isPlaying, fadeTimer == nil, let current = currentTrack, duration > 5,
              (analysis(current.id)?.audibleEnd ?? duration) - time < 100, let next = awaited ?? peekNext(auto: true) else { return }
        let left = (analysis(current.id)?.audibleEnd ?? duration) - time
        // Sözlerin yeri geçişten önce ölçülür; yetişmezse onsuz karar verilir.
        var ending: [Float]?, opening: [Float]?
        if settings.transitionsEnabled, settings.transitionStyle == .autoMix, repeatMode != .one, !inAlbumOrder(current, next.track) {
            let a = stems.vocals(current, tail: true), b = stems.vocals(next.track, tail: false)
            // Beklerken karışık sıra yeniden dağıtılıp sıradaki şarkı değişmesin.
            if !(a.known && b.known), left > 45 { awaited = next; return }
            (ending, opening) = (a.values, b.values)
        } else if left > 40 { return }
        awaited = nil
        let plan = TransitionPlanner.plan(
            from: current, to: next.track, duration: duration,
            analysisA: analysis(current.id), analysisB: analysis(next.track.id),
            enabled: settings.transitionsEnabled && repeatMode != .one,
            style: settings.transitionStyle, seconds: settings.crossfadeSeconds,
            inAlbumOrder: inAlbumOrder(current, next.track),
            vocalsA: ending, vocalsB: opening, now: time
        )
        prepareToken += 1
        let token = prepareToken
        upcomingItem = Upcoming(track: next.track, plan: plan, voice: nil, startHost: nil)
        Task { [weak self] in
            guard let source = await self?.source(for: next.track), let self, token == self.prepareToken else { return }
            guard let made = self.makeVoice(source, track: next.track, start: plan.inStart, end: nil) else { return }
            if plan.kind == .autoMix, plan.inRate != 1 { made.setRate(plan.inRate * Double(self.playbackRate)) }
            if plan.kind != .gapless { made.setFade(0) }
            self.upcomingItem?.voice = made
        }
    }

    /// Geçiş anı yaklaşınca sıradaki şarkıyı tam o ana kurar.
    private func scheduleUpcoming(at time: Double) {
        guard let item = upcomingItem, let next = item.voice, item.startHost == nil, let voice else { return }
        let wait = (item.plan.outStart - time) / Double(playbackRate)
        guard wait < 2 else { return }
        if wait > 0.12, let host = voice.hostTime(forSource: item.plan.outStart), next.play(atHost: host) {
            upcomingItem?.startHost = host
            fireCommit(after: HostClock.seconds(host) - HostClock.seconds(HostClock.now))
        } else if item.plan.kind == .gapless {
            // Tam zamanlı başlatılamıyorsa şarkının bitişi beklenir (voiceEnded).
        } else {
            upcomingItem?.startHost = 0
            fireCommit(after: max(0, wait))
        }
    }

    private func fireCommit(after seconds: Double) {
        commitTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0, seconds), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.commit() }
        }
        timer.resume()
        commitTimer = timer
    }

    /// Hazırlanan şarkıyı "çalan" yapar ve geçişi başlatır.
    private func commit() {
        commitTimer?.cancel()
        commitTimer = nil
        guard let item = upcomingItem, let new = item.voice, let old = voice else { return }
        upcomingItem = nil
        prepareToken += 1

        endListening(completed: true)
        let next = Next(track: item.track, fromUserQueue: repeatMode != .one && userQueue.first?.id == item.track.id)
        consume(next)
        direction = 1
        if repeatMode != .one || currentTrack?.id != item.track.id { present(item.track, anchor: !next.fromUserQueue) }
        lastTick = -1

        let scheduled = (item.startHost ?? 0) > 0
        if !scheduled { new.play() }
        old.onEnd = nil
        adopt(new)
        progress.time = new.currentTime
        updateNowPlaying()
        trackStarted.send(item.track.id)

        if item.plan.kind == .gapless {
            // Eski şarkının son örnekleri tampondan çıkana kadar beklenir.
            outgoing = old
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.outgoing === old else { return }
                old.stop()
                self.outgoing = nil
            }
        } else {
            var plan = item.plan
            plan.overlap = min(plan.overlap, max(0.3, old.duration - old.currentTime))
            let start = scheduled ? item.startHost! : HostClock.now
            beginFade(from: old, to: new, plan: plan, start: start)
        }
    }

    private func beginFade(from old: PlaybackVoice, to new: PlaybackVoice, plan: TransitionPlan, start: UInt64) {
        outgoing = old
        let origin = HostClock.seconds(start)
        let rate = Double(playbackRate)
        let length = max(0.3, plan.overlap / rate)
        let settle = plan.inRate == 1 ? 0 : 10.0
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(15), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let elapsed = HostClock.seconds(HostClock.now) - origin
                let p = elapsed / length
                if p < 1 {
                    let level = TransitionPlanner.levels(plan.kind, p)
                    old.setFade(level.out)
                    new.setFade(level.inn)
                    old.setBassCut(level.outBass)
                    new.setBassCut(level.inBass)
                    return
                }
                if self.outgoing != nil {
                    old.stop()
                    self.outgoing = nil
                    new.setFade(1)
                    new.setBassCut(0)
                }
                // Tempo eşitlendiyse şarkı yavaşça kendi hızına döner.
                let q = settle > 0 ? min(1, (elapsed - length) / settle) : 1
                if settle > 0 { new.setRate(rate * (plan.inRate + (1 - plan.inRate) * q)) }
                if q >= 1 { self.finishFade() }
            }
        }
        timer.resume()
        fadeTimer = timer
    }

    /// Süren geçişi hemen bitirir.
    private func finishFade() {
        let wasFading = fadeTimer != nil
        fadeTimer?.cancel()
        fadeTimer = nil
        outgoing?.stop()
        outgoing = nil
        guard wasFading, let voice else { return }
        voice.setFade(1)
        voice.setBassCut(0)
        voice.setRate(Double(playbackRate))
    }

    // MARK: - Ses ayarları

    private func gain(for track: Track) -> Double {
        guard settings.normalization != .off, !track.isLongForm, let info = analysis(track.id) else { return 0 }
        let loudness = settings.normalization == .album ? (albumLoudness(track) ?? info.loudness) : info.loudness
        let wanted = -16 - loudness
        // Yükseltme, tepe değeri bozulma sınırına dayanmayacak kadar yapılır.
        return max(-15, min(wanted, min(8, max(0, -info.peak - 1))))
    }

    func applyGain() {
        if let track = currentTrack { voice?.setGain(gain(for: track)) }
    }

    private func applyEffects() {
        graph.apply(equalizer)
        graph.apply(reverb: settings.reverb, amount: settings.reverbAmount)
        graph.apply(mono: settings.monoAudio, balance: settings.balance)
        updateStems()
    }

    // MARK: - Vokal / müzik ayırma

    var separates: Bool { settings.vocalCut > 0 || settings.musicCut > 0 }

    /// Dolby ve çok kanallı dosyalar motorla çalınmadığından ayrılamaz.
    var canSeparate: Bool { voice == nil || voice is EngineVoice }

    private func stemFeed(for track: Track) -> StemFeed? {
        guard separates, let song = stems.song(track.id) ?? StemSong.cached(track.id) else { return nil }
        return StemFeed(song: song, levels: stems.levels)
    }

    private func updateStems() {
        guard separates, let track = currentTrack, canSeparate else {
            stems.want([])
            detachStems()
            return
        }
        stems.levels.value = StemLevels.Value(music: Float(1 - settings.musicCut), vocal: Float(1 - settings.vocalCut))
        stems.want([track] + (upNext.first.map { $0.id == track.id ? [] : [resolve($0.id) ?? $0] } ?? []))
        attachStems()
    }

    private func detachStems() {
        for item in [voice, upcomingItem?.voice] { (item as? EngineVoice)?.setStems(nil) }
    }

    /// Çözülen şarkıyı çalan sese bağlar. Sıradaki şarkı tam zamanlı kurulmuşsa ona dokunulmaz.
    private func attachStems() {
        guard separates else { return }
        func attach(_ target: PlaybackVoice?, _ track: Track?) {
            guard let engine = target as? EngineVoice, let track, let song = stems.song(track.id), engine.stemSong !== song else { return }
            engine.setStems(StemFeed(song: song, levels: stems.levels))
        }
        attach(voice, currentTrack)
        if upcomingItem?.startHost == nil { attach(upcomingItem?.voice, upcomingItem?.track) }
    }

    private func observeSettings() {
        func on<P: Publisher>(_ publisher: P, _ action: @escaping @MainActor (AudioPlayerManager) -> Void) where P.Failure == Never {
            publisher.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }.store(in: &cancellables)
        }
        on(equalizer.$bands) { $0.graph.apply($0.equalizer) }
        on(equalizer.$isEnabled) { $0.graph.apply($0.equalizer) }
        on(settings.$reverb) { $0.graph.apply(reverb: $0.settings.reverb, amount: $0.settings.reverbAmount) }
        on(settings.$reverbAmount) { $0.graph.apply(reverb: $0.settings.reverb, amount: $0.settings.reverbAmount) }
        on(settings.$monoAudio) { $0.graph.apply(mono: $0.settings.monoAudio, balance: $0.settings.balance) }
        on(settings.$balance) { $0.graph.apply(mono: $0.settings.monoAudio, balance: $0.settings.balance) }
        on(settings.$vocalCut) { $0.updateStems() }
        on(settings.$musicCut) { $0.updateStems() }
        on(settings.$normalization) { $0.applyGain() }
        on(settings.$transitionsEnabled) { $0.cancelUpcoming() }
        on(settings.$transitionStyle) { $0.cancelUpcoming() }
        on(settings.$crossfadeSeconds) { $0.cancelUpcoming() }
        on(settings.$dolby) { $0.configureSession(); $0.reloadDolby() }
        on(settings.$doubleTap) { $0.updateRemoteMode() }
        on(settings.$tripleTap) { $0.updateRemoteMode() }
    }

    private func reloadDolby() {
        guard isDolby, let track = currentTrack else { return }
        load(track, anchor: false, autoplay: isPlaying, startAt: progress.time, silent: true)
    }

    // MARK: - Zaman

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
        lastTick = -1
    }

    private func syncTime() {
        if let voice { progress.time = voice.currentTime }
    }

    private func tick() {
        guard isPlaying, let voice else { return }
        let time = voice.currentTime
        progress.time = time
        if lastTick >= 0 {
            let delta = time - lastTick
            if delta > 0, delta < 2 { pendingListen += delta; trackListen += delta }
        }
        lastTick = time
        if pendingListen >= 30 { flushListening() }
        if voice.duration > 0, abs(voice.duration - duration) > 0.5 {
            duration = voice.duration
            updateNowPlaying()
        }
        stems.playhead = time
        scheduleLoop(at: time)
        prepareUpcoming(at: time)
        scheduleUpcoming(at: time)
        if Date().timeIntervalSince(lastPersist) > 10 {
            saveResume()
            saveSession()
        }
    }

    // MARK: - Kilit ekranı / Denetim Merkezi

    private func updateNowPlaying() {
        guard let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.hasKnownAlbum ? track.album : "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPMediaItemPropertyMediaType: MPMediaType.music.rawValue,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: progress.time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackRate),
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: anchorIndex ?? 0
        ]
        if !track.genre.isEmpty { info[MPMediaItemPropertyGenre] = track.genre }
        if track.trackIndex > 0 { info[MPMediaItemPropertyAlbumTrackNumber] = track.trackIndex }
        if let image = artwork { info[MPMediaItemPropertyArtwork] = Self.makeArtwork(image) }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
        nowPlayingChanged.send()
        let remote = MPRemoteCommandCenter.shared()
        remote.likeCommand.isActive = track.isFavorite
        remote.changeShuffleModeCommand.currentShuffleType = isShuffled ? .items : .off
        remote.changeRepeatModeCommand.currentRepeatType = repeatMode == .off ? .off : (repeatMode == .one ? .one : .all)
    }

    nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private var onHeadphones: Bool {
        let types: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { types.contains($0.portType) }
    }

    /// Uzun kayıtlarda kilit ekranında 15 sn ileri/geri, diğerlerinde önceki/sonraki gösterilir.
    private func updateRemoteMode() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = !isLongForm
        center.previousTrackCommand.isEnabled = !isLongForm
        center.skipForwardCommand.isEnabled = isLongForm
        center.skipBackwardCommand.isEnabled = isLongForm
    }

    func perform(_ action: HeadphoneAction) {
        switch action {
        case .next: next()
        case .previous: previous()
        case .forward15: skip(by: 15)
        case .back15: skip(by: -15)
        case .favorite: if let id = currentTrack?.id { toggleFavorite(id) }
        case .shuffle: toggleShuffle()
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (AudioPlayerManager, MPRemoteCommandEvent) -> Void) {
            command.isEnabled = true
            command.addTarget { [weak self] event in
                DispatchQueue.main.async { if let self { action(self, event) } }
                return .success
            }
        }
        add(center.playCommand) { me, _ in me.play() }
        add(center.pauseCommand) { me, _ in me.pause() }
        add(center.togglePlayPauseCommand) { me, _ in me.togglePlayPause() }
        // Kulaklıkta çift dokunma "sonraki", üç dokunma "önceki" komutu olarak gelir.
        add(center.nextTrackCommand) { me, _ in me.perform(me.onHeadphones ? me.settings.doubleTap : .next) }
        add(center.previousTrackCommand) { me, _ in me.perform(me.onHeadphones ? me.settings.tripleTap : .previous) }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        add(center.skipForwardCommand) { me, _ in me.skip(by: 15) }
        add(center.skipBackwardCommand) { me, _ in me.skip(by: -15) }
        add(center.changePlaybackPositionCommand) { me, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { me.seek(to: event.positionTime) }
        }
        add(center.changePlaybackRateCommand) { me, event in
            if let event = event as? MPChangePlaybackRateCommandEvent { me.setRate(event.playbackRate) }
        }
        center.changePlaybackRateCommand.supportedPlaybackRates = [0.75, 1, 1.25, 1.5, 2]
        add(center.changeShuffleModeCommand) { me, event in
            if let event = event as? MPChangeShuffleModeCommandEvent { me.setShuffle(event.shuffleType != .off) }
        }
        add(center.changeRepeatModeCommand) { me, event in
            guard let event = event as? MPChangeRepeatModeCommandEvent else { return }
            me.setRepeat(event.repeatType == .one ? .one : (event.repeatType == .all ? .all : .off))
        }
        center.likeCommand.localizedTitle = "Favori"
        add(center.likeCommand) { me, _ in me.perform(.favorite) }
        updateRemoteMode()
    }

    // MARK: - Sistem olayları

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setSupportsMultichannelContent(settings.dolby != .off)
    }

    private func observeSystem() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any? = nil, _ action: @escaping @MainActor (AudioPlayerManager, Notification) -> Void) {
            center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { if let self { action(self, note) } }
            }
        }
        on(AVAudioSession.interruptionNotification) { me, note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            if raw == AVAudioSession.InterruptionType.began.rawValue {
                me.wasPlayingBeforeInterruption = me.isPlaying
                if me.isPlaying { me.pause() }
            } else {
                let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                // Yalnızca aramadan önce gerçekten çalıyorsa devam edilir.
                if options.contains(.shouldResume), me.wasPlayingBeforeInterruption { me.play() }
                me.wasPlayingBeforeInterruption = false
            }
        }
        on(AVAudioSession.routeChangeNotification) { me, note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, me.isPlaying else { return }
            me.pause()
        }
        on(.AVAudioEngineConfigurationChange, graph.engine) { me, _ in me.recoverEngine() }
        on(AVAudioSession.mediaServicesWereResetNotification) { me, _ in
            me.configureSession()
            me.recoverEngine()
        }
    }

    /// Kulaklık takma gibi çıkış değişikliklerinde motor durur; kaldığı yerden sürdürülür.
    private func recoverEngine() {
        cancelUpcoming()
        finishFade()
        guard let engineVoice = voice as? EngineVoice else { return }
        engineVoice.recover(play: isPlaying)
    }
}
