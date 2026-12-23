import Foundation
import AVFoundation

/// Yüklenmiş tek bir şarkı. İki türü var: motor (tüm efektler) ve AVPlayer (Dolby Atmos / çok kanallı).
@MainActor
protocol PlaybackVoice: AnyObject {
    var duration: Double { get }
    var currentTime: Double { get }
    var isDolby: Bool { get }
    /// Ses gerçekten akıyor mu
    var isAudible: Bool { get }
    /// Dosyanın sonuna gelindiğinde çağrılır.
    var onEnd: (() -> Void)? { get set }

    func play()
    /// Belirtilen makine saatinde başlar (boşluksuz geçiş). Desteklemiyorsa false.
    func play(atHost time: UInt64) -> Bool
    func hostTime(forSource seconds: Double) -> UInt64?
    func pause()
    func seek(to seconds: Double)
    func setRate(_ rate: Double)
    /// Geçiş seviyesi 0...1
    func setFade(_ level: Double)
    /// Ses eşitleme kazancı (dB)
    func setGain(_ db: Double)
    /// Geçişte bas kısma (dB, 0 = kapalı)
    func setBassCut(_ db: Double)
    func stop()
}

enum HostClock {
    static var now: UInt64 { mach_absolute_time() }
    static func seconds(_ time: UInt64) -> Double { AVAudioTime.seconds(forHostTime: time) }
    static func ticks(_ seconds: Double) -> UInt64 { AVAudioTime.hostTime(forSeconds: max(0, seconds)) }
}

// MARK: - Motor

@MainActor
final class EngineVoice: PlaybackVoice {
    let duration: Double
    let isDolby = false
    var onEnd: (() -> Void)?

    private let graph: AudioGraph
    private let deck: Deck
    private let file: AVAudioFile
    private let sampleRate: Double
    private var startFrame: AVAudioFramePosition = 0
    private var endFrame: AVAudioFramePosition
    private var generation = 0
    private var cached: Double = 0
    private var rolling = false
    var isAudible: Bool { rolling && graph.engine.isRunning }
    private var stopped = false
    private var rate = 1.0
    /// Doluysa ses dosyadan değil, vokali ayrılmış kayıttan okunur.
    private var feed: StemFeed?
    var stemSong: StemSong? { feed?.song }

    init?(graph: AudioGraph, file: AVAudioFile, start: Double, end: Double?, stems: StemFeed? = nil) {
        guard let deck = graph.freeDeck() else { return nil }
        self.graph = graph
        self.deck = deck
        self.file = file
        sampleRate = file.processingFormat.sampleRate
        duration = Double(file.length) / sampleRate
        endFrame = file.length
        if let end, end > 1 { endFrame = min(file.length, AVAudioFramePosition(end * sampleRate)) }
        deck.owner = self
        feed = usable(stems)
        graph.connect(deck, format: file.processingFormat)
        deck.eq.globalGain = 0
        deck.eq.bands[0].gain = 0
        deck.mixer.outputVolume = 1
        applyRate(1)
        schedule(from: start)
    }

    var currentTime: Double {
        guard rolling, let node = deck.player.lastRenderTime,
              let time = deck.player.playerTime(forNodeTime: node) else { return cached }
        let t = (Double(startFrame) + Double(max(0, time.sampleTime))) / sampleRate
        cached = min(duration, t)
        return cached
    }

    private func schedule(from seconds: Double) {
        generation += 1
        let mine = generation
        startFrame = max(0, min(file.length, AVAudioFramePosition(seconds * sampleRate)))
        if startFrame >= endFrame { endFrame = file.length }
        cached = Double(startFrame) / sampleRate
        let count = endFrame - startFrame
        guard count > 0 else {
            DispatchQueue.main.async { [weak self] in self?.finished(mine) }
            return
        }
        if let feed {
            feed.start(deck.player, format: file.processingFormat, from: Int(startFrame), to: Int(endFrame)) { [weak self] in
                DispatchQueue.main.async { self?.finished(mine) }
            }
            return
        }
        deck.player.scheduleSegment(file, startingFrame: startFrame, frameCount: AVAudioFrameCount(count), at: nil,
                                    completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.finished(mine) }
        }
    }

    private func usable(_ stems: StemFeed?) -> StemFeed? {
        // Dosya bu arada değiştiyse (uzunluğu tutmuyorsa) özgün ses çalınır.
        guard let stems, abs(stems.song.frames - Int(file.length)) < 16, stems.song.rate == sampleRate else { return nil }
        return stems
    }

    /// Çalarken ayrılmış kayda geçer veya özgün dosyaya döner; konum korunur.
    func setStems(_ stems: StemFeed?) {
        let next = usable(stems)
        guard !stopped, next != nil || feed != nil else { return }
        let resume = rolling, at = currentTime
        halt()
        feed = next
        endFrame = file.length
        schedule(from: at)
        if resume { play() }
    }

    /// Kuyruktaki sesi atar. Besleme önce durdurulur ki boşalan oynatıcıya yeniden ses koymasın.
    private func halt() {
        generation += 1
        rolling = false
        feed?.cancel()
        deck.player.stop()
    }

    private func finished(_ id: Int) {
        guard id == generation, !stopped else { return }
        cached = duration
        rolling = false
        onEnd?()
    }

    func play() {
        guard !stopped, graph.start() else { return }
        deck.player.play()
        rolling = true
    }

    func play(atHost time: UInt64) -> Bool {
        guard !stopped, graph.start() else { return false }
        // Tempo eşitleme açıkken birimin gecikmesi kadar erken başlatılır.
        let early = deck.pitch.bypass ? 0 : HostClock.ticks(deck.pitch.latency)
        deck.player.play(at: AVAudioTime(hostTime: time > early ? time - early : time))
        rolling = true
        return true
    }

    func hostTime(forSource seconds: Double) -> UInt64? {
        guard rolling, let node = deck.player.lastRenderTime, node.isHostTimeValid,
              let time = deck.player.playerTime(forNodeTime: node) else { return nil }
        let at = (Double(startFrame) + Double(time.sampleTime)) / sampleRate
        let wait = (seconds - at) / rate
        guard wait > 0 else { return nil }
        return node.hostTime + HostClock.ticks(wait)
    }

    func pause() {
        _ = currentTime
        rolling = false
        deck.player.pause()
    }

    func seek(to seconds: Double) {
        guard !stopped else { return }
        let resume = rolling
        halt()
        endFrame = file.length
        schedule(from: seconds)
        if resume { play() }
    }

    func setRate(_ rate: Double) { applyRate(rate) }

    private func applyRate(_ value: Double) {
        rate = value
        deck.pitch.rate = Float(value)
        // Hız 1 iken birim tamamen devre dışı kalır; ses hiç işlenmeden geçer.
        // Çalarken kapatmak tıkırtı yapacağı için yalnızca duruyorken kapatılır.
        if value != 1 { deck.pitch.bypass = false } else if !rolling { deck.pitch.bypass = true }
    }

    func setFade(_ level: Double) { deck.mixer.outputVolume = Float(min(1, max(0, level))) }
    func setGain(_ db: Double) { deck.eq.globalGain = Float(min(12, max(-30, db))) }
    func setBassCut(_ db: Double) { deck.eq.bands[0].gain = Float(db) }

    func stop() {
        guard !stopped else { return }
        stopped = true
        onEnd = nil
        halt()
        feed = nil
        deck.owner = nil
    }

    /// Ses çıkışı değişince motor durur; bulunduğu yerden yeniden kurulur.
    func recover(play resume: Bool) {
        guard !stopped else { return }
        let at = cached
        halt()
        schedule(from: at)
        if resume { play() }
    }
}

// MARK: - AVPlayer (Dolby Atmos ve çok kanallı ses)

@MainActor
final class StreamVoice: PlaybackVoice {
    private(set) var duration: Double
    let isDolby: Bool
    var onEnd: (() -> Void)?

    private let player = AVPlayer()
    private var observer: NSObjectProtocol?
    private var rate = 1.0
    private var fade = 1.0
    private var gain = 1.0
    private var pendingSeek: Double?
    var isAudible: Bool { player.timeControlStatus != .paused }

    init(url: URL, duration: Double, isDolby: Bool, mode: DolbyMode, start: Double) {
        self.duration = duration
        self.isDolby = isDolby
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        switch mode {
        case .automatic: item.allowedAudioSpatializationFormats = .multichannel
        case .always: item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        case .off: item.allowedAudioSpatializationFormats = []
        }
        player.replaceCurrentItem(with: item)
        observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnd?() }
        }
        if start > 0 { seek(to: start) }
    }

    var currentTime: Double {
        if let pendingSeek { return pendingSeek }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    func play() {
        player.defaultRate = Float(rate)
        player.play()
    }

    func play(atHost time: UInt64) -> Bool { false }
    func hostTime(forSource seconds: Double) -> UInt64? { nil }
    func pause() { player.pause() }

    func seek(to seconds: Double) {
        pendingSeek = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
            guard done else { return }
            DispatchQueue.main.async { self?.pendingSeek = nil }
        }
    }

    func setRate(_ rate: Double) {
        self.rate = rate
        player.defaultRate = Float(rate)
        if player.rate != 0 { player.rate = Float(rate) }
    }

    func setFade(_ level: Double) { fade = level; player.volume = Float(fade * gain) }
    func setGain(_ db: Double) { gain = min(1, pow(10, db / 20)); player.volume = Float(fade * gain) }
    func setBassCut(_ db: Double) {}

    func stop() {
        onEnd = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

// MARK: - Dosyayı açma

enum VoiceLoader {
    enum Source {
        case engine(AVAudioFile)
        case stream(url: URL, duration: Double, dolby: Bool)
    }

    /// Dosyayı arka planda açar ve hangi yolla çalınacağına karar verir.
    static func open(_ original: URL, duration: Double) async -> Source {
        await Task.detached(priority: .userInitiated) {
            let url = AudioAlias.url(for: original)
            let dolby = await isDolby(url)
            if !dolby, let file = try? AVAudioFile(forReading: url), file.length > 0, file.processingFormat.channelCount <= 2 {
                return Source.engine(file)
            }
            return Source.stream(url: url, duration: duration, dolby: dolby)
        }.value
    }

    private static func isDolby(_ url: URL) async -> Bool {
        guard !["mp3", "flac", "wav", "aif", "aiff"].contains(url.pathExtension.lowercased()) else { return false }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let formats = try? await track.load(.formatDescriptions) else { return false }
        return formats.contains {
            let type = CMFormatDescriptionGetMediaSubType($0)
            return type == kAudioFormatEnhancedAC3 || type == kAudioFormatAC3 || type == 0x61632D34 // 'ac-4'
        }
    }
}
