import SwiftUI
import Combine

/// Uygulamanın tek örneği. Siri ve widget komutları ekran açılmadan da buraya ulaşır.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let library = LibraryStore()
    let player = AudioPlayerManager()
    let analysis = AnalysisStore()
    let history = HistoryStore()
    let search = SearchIndex()
    let smartLists = SmartPlaylistStore()
    let bulkLyrics = BulkLyricsDownloader()
    let lyricsEmbedder = LyricsEmbedder()
    let tagFixer = TagFixer()
    let ui = UIState()
    let updater = UpdateService()
    private let spotlight = SpotlightIndexer()
    private(set) lazy var system = SystemIntegration(app: self)

    private var settings: AppSettings { .shared }
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private init() {
        AudioAlias.cleanUp()
        let library = library, player = player, analysis = analysis, history = history
        player.resolve = { library.track($0) }
        player.analysis = { analysis.results[$0] }
        player.albumLoudness = { track in
            track.hasKnownAlbum ? analysis.albumLoudness(library.tracks.filter { $0.album == track.album }) : nil
        }
        func recommender() -> Recommender {
            Recommender(tracks: library.tracks, history: history.entries, analysis: analysis.results)
        }
        player.shuffler = { list, current in
            AppSettings.shared.smartShuffle ? recommender().shuffled(list, after: current) : list.shuffled()
        }
        player.endlessProvider = { recommender().continuation(after: $0, excluding: $1) }
        player.toggleFavorite = { id in if let track = library.track(id) { library.toggleFavorite(track) } }

        PlaybackBridge.handler = { [weak self] command in await self?.run(command) }
        QuickSignal.listen { [weak self] quick in
            guard let self else { return }
            let command: PlaybackCommand
            switch quick {
            case .next: command = .next
            case .previous: command = .previous
            case .pause: command = .setPlaying(false)
            case .play: command = .setPlaying(true)
            case .favorite: command = .favorite
            }
            Task {
                let wasPlaying = self.player.isPlaying
                await self.run(command, patience: 0.9)
                // Durmuşken basılan sonraki/önceki de ses başlatır; başlamadıysa bu yol bir daha kullanılmaz.
                let failed = !wasPlaying && [.play, .next, .previous].contains(quick) && !self.player.isAudible
                if failed {
                    QuickSignal.canStart = false
                    self.system.refresh()
                }
                PressLog.note("hızlı \(quick.rawValue) bitti: " + (failed ? "BAŞLAMADI" : self.player.isPlaying ? "çalıyor" : "durdu"))
                QuickSignal.confirm(started: !failed)
            }
        }
        _ = system

        library.artworkChanged.sink { [weak self] in self?.system.forgetArtwork($0) }.store(in: &cancellables)
        library.trackChanged.sink { [weak self] track in
            player.refresh(track)
            // Kapaksız şarkının harfi ve rengi adından gelir; ad değişince yeniden çizilir.
            if !track.hasArtwork { self?.system.forgetArtwork(track.id) }
        }.store(in: &cancellables)
        analysis.updated.sink { id in if player.currentTrack?.id == id { player.applyGain() } }.store(in: &cancellables)
        player.playEnded.sink { [weak self] event in self?.whenIdle { history.record(event) } }.store(in: &cancellables)
        player.listeningRecorded.sink { [weak self] item in self?.whenIdle { library.addListening(item.0, seconds: item.1) } }.store(in: &cancellables)
        player.trackStarted.sink { [weak self] id in self?.whenIdle { self?.started(id) } }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: .mgLyricsUpdated)
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.reloadLyricsIndex() } }.store(in: &cancellables)
        library.$tracks.map(\.count).removeDuplicates().dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadLyricsIndex() }
                self?.analyze()
            }.store(in: &cancellables)
        player.$isPlaying.removeDuplicates().dropFirst().sink { [weak self] playing in
            guard let self else { return }
            if playing { self.awakeUntil = nil } else if UIApplication.shared.applicationState != .active { self.stayAwake() }
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            guard let self, !self.player.isPlaying, self.player.currentTrack != nil else { return }
            self.stayAwake()
            self.system.refresh()
        }.store(in: &cancellables)
        player.restore()
    }

    /// Arka plandayken sayaç ve geçmiş güncellemeleri biraz ertelenir: her biri görünmeyen ekranları da yeniden
    /// hesaplattığından widget düğmesinin ve yeni şarkının başlamasının önüne geçiyordu.
    private func whenIdle(_ work: @escaping @MainActor () -> Void) {
        guard UIApplication.shared.applicationState == .background else { work(); return }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            work()
        }
    }

    private func started(_ id: UUID) {
        library.recordPlay(id)
        analysis.prioritize([id] + (player.userQueue.first.map { [$0.id] } ?? []) + player.upcoming.prefix(2).map(\.id))
        analyze()
        if settings.autoLyrics, let track = library.track(id) {
            Task { await LyricsService.autoFetchIfNeeded(track) }
        }
    }

    private func run(_ command: PlaybackCommand, patience: Double = 4) async {
        // Sürecin ses başlayana ve bilgi yazılana kadar ayakta kalması istenir; düğme bunu beklemez.
        let wasPlaying = player.isPlaying
        keepAlive()
        PressLog.mark(.received)
        PressLog.note("duydu \(command), \(wasPlaying ? "çalıyordu" : "duruyordu")")
        switch command {
        case .toggle: startOrToggle()
        case .setPlaying(let on): if on != player.isPlaying { startOrToggle() }
        case .next: player.next()
        // Widget'ta süre görünmediğinden "başa sar" boş basılmış gibi duruyordu; doğrudan önceki şarkıya geçilir.
        case .previous: player.previous(force: true)
        case .favorite: player.perform(.favorite)
        case .shuffleAll: play(.library, shuffled: true)
        case .playlist(let id): if let id = UUID(uuidString: id) { play(.playlist(id)) }
        }
        system.refresh()
        // iOS arka planda ses başlatma iznini yalnızca komut sürerken verir; ses gelmeden dönülürse müzik başlamaz.
        if !wasPlaying, player.isPlaying { await player.waitUntilAudible(seconds: patience) }
    }

    /// Müzik arka planda durunca iOS uygulamayı uyutmadan önce yarım dakika kadar süre tanır.
    private(set) var awakeUntil: Date?

    private func stayAwake() {
        keepAlive(seconds: 28)
        awakeUntil = Date().addingTimeInterval(24)
    }

    private func keepAlive(seconds: UInt64 = 25) {
        var id = UIBackgroundTaskIdentifier.invalid
        func finish() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        id = UIApplication.shared.beginBackgroundTask(withName: "mg.komut") { finish() }
        Task {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            finish()
        }
    }

    private func startOrToggle() {
        if player.currentTrack == nil { play(.library, shuffled: true) } else { player.togglePlayPause() }
    }

    @discardableResult
    func play(_ pick: SiriPick, shuffled: Bool? = nil) -> Bool {
        let tracks = siriPicker.tracks(pick)
        guard !tracks.isEmpty else { return false }
        player.playAll(tracks, shuffled: shuffled ?? pick.shuffledByDefault)
        return true
    }

    /// Uygulama ekranı ilk açıldığında.
    func launch() async {
        guard !started else { return }
        started = true
        await library.scanMusicFolder()
        await reloadLyricsIndex()
        analyze()
        SiriMusic.prepare(self)
        spotlight.start(self)
        library.trash.purgeOld()
        await updater.checkIfDue()
    }

    func becameActive() {
        guard started else { return }
        Task { await library.scanMusicFolder() }
    }

    func leftForeground() {
        player.persistState()
        library.flush()
        analysis.save()
    }

    func analyze() {
        let library = library
        Task(priority: .utility) { await analysis.run { library.tracks } }
    }

    private func reloadLyricsIndex() async { await search.loadLyrics(library.tracks) }

    func mixes() -> [Mix] {
        Recommender(tracks: library.tracks, history: history.entries, analysis: analysis.results).mixes()
    }
}
