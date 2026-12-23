import Foundation
import AVFoundation

/// Bir "güverte": tek şarkının çalındığı zincir. Geçişlerde iki güverte aynı anda çalar.
final class Deck {
    let player = AVAudioPlayerNode()
    let pitch = AVAudioUnitTimePitch()
    /// 0: geçiş sırasında bası kısan raf. globalGain: ses eşitleme.
    let eq = AVAudioUnitEQ(numberOfBands: 1)
    let mixer = AVAudioMixerNode()
    weak var owner: EngineVoice?
    var format: AVAudioFormat?

    init() {
        let band = eq.bands[0]
        band.filterType = .lowShelf
        band.frequency = 180
        band.gain = 0
        band.bypass = false
    }
}

/// AVAudioEngine zinciri:
/// güverteler → karışım → vokal kısma → ekolayzer → yankı → sınırlayıcı → mono/denge → çıkış
@MainActor
final class AudioGraph {
    let engine = AVAudioEngine()
    let decks = [Deck(), Deck(), Deck()]
    let feed = VisualizerFeed()

    private let bus = AVAudioMixerNode()
    private let vocal = VocalCutUnit.makeNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: EqualizerModel.maxBands)
    private let reverb = AVAudioUnitReverb()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0
    ))
    private let output = AVAudioMixerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private let monoFormat = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    private var isMono = false
    private var tapWanted = false
    private var tapInstalled = false

    init() {
        for node in [bus, vocal, equalizer, reverb, limiter, output] as [AVAudioNode] { engine.attach(node) }
        engine.connect(bus, to: vocal, format: format)
        engine.connect(vocal, to: equalizer, format: format)
        vocal.bypass = true
        engine.connect(equalizer, to: reverb, format: format)
        engine.connect(reverb, to: limiter, format: format)
        engine.connect(limiter, to: output, format: format)
        engine.connect(output, to: engine.mainMixerNode, format: format)
        reverb.wetDryMix = 0
        equalizer.bypass = true
        for deck in decks {
            for node in [deck.player, deck.pitch, deck.eq, deck.mixer] as [AVAudioNode] { engine.attach(node) }
            connect(deck, format: format)
            engine.connect(deck.mixer, to: bus, format: format)
        }
        engine.prepare()
    }

    /// Güverteyi dosyanın kendi biçimine göre bağlar; örnekleme hızı dönüşümünü güverte karıştırıcısı yapar.
    func connect(_ deck: Deck, format: AVAudioFormat) {
        if let old = deck.format, old == format { return }
        deck.format = format
        // Zincir önce tamamen ayrılır; yarısı eski yarısı yeni biçimde kalırsa motor hata verir.
        for node in [deck.eq, deck.pitch, deck.player] as [AVAudioNode] { engine.disconnectNodeOutput(node) }
        engine.connect(deck.player, to: deck.pitch, format: format)
        engine.connect(deck.pitch, to: deck.eq, format: format)
        engine.connect(deck.eq, to: deck.mixer, format: format)
    }

    func freeDeck() -> Deck? { decks.first { $0.owner == nil } }

    @discardableResult
    func start() -> Bool {
        if engine.isRunning { return true }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            PressLog.note("motor hatası \((error as NSError).code)")
            return false
        }
        updateTap()
        return true
    }

    func pause() {
        if engine.isRunning { engine.pause() }
        feed.reset()
    }

    // MARK: Efektler

    func apply(_ model: EqualizerModel) {
        equalizer.bypass = !model.isEnabled
        for (index, band) in equalizer.bands.enumerated() {
            guard index < model.bands.count else { band.bypass = true; continue }
            let source = model.bands[index]
            band.filterType = source.kind.unitType
            band.frequency = Float(source.frequency)
            band.gain = Float(source.gain)
            band.bandwidth = Float(source.octaves)
            band.bypass = source.kind.usesGain && source.gain == 0
        }
        equalizer.globalGain = Float(max(-24, model.headroom))
    }

    /// 0 kapalı, 1 en güçlü.
    func apply(vocalCut amount: Double) {
        (vocal.auAudioUnit as? VocalCutUnit)?.kernel.amount = Float(amount)
        vocal.bypass = amount <= 0
    }

    func apply(reverb style: ReverbStyle, amount: Double) {
        switch style {
        case .off: reverb.wetDryMix = 0; return
        case .smallRoom: reverb.loadFactoryPreset(.smallRoom)
        case .mediumHall: reverb.loadFactoryPreset(.mediumHall)
        case .largeHall: reverb.loadFactoryPreset(.largeHall)
        case .plate: reverb.loadFactoryPreset(.plate)
        case .cathedral: reverb.loadFactoryPreset(.cathedral)
        }
        reverb.wetDryMix = Float(min(60, max(0, amount)))
    }

    func apply(mono: Bool, balance: Double) {
        if mono != isMono {
            isMono = mono
            let wasRunning = engine.isRunning
            if wasRunning { engine.pause() }
            // limiter çıkışı tek kanala indirgenir, ana karıştırıcı iki kulağa eşit verir.
            engine.connect(output, to: engine.mainMixerNode, format: mono ? monoFormat : format)
            if wasRunning { try? engine.start() }
        }
        output.pan = Float(min(1, max(-1, balance)))
    }

    // MARK: Görselleştirme

    func setVisualizer(_ on: Bool) {
        tapWanted = on
        updateTap()
    }

    private func updateTap() {
        if tapWanted, !tapInstalled {
            tapInstalled = true
            let feed = self.feed
            let latency = AVAudioSession.sharedInstance().outputLatency
            Self.installTap(on: limiter, format: format, feed: feed, latency: latency)
        } else if !tapWanted, tapInstalled {
            tapInstalled = false
            limiter.removeTap(onBus: 0)
            feed.reset()
        }
    }

    /// Kapanış ana aktöre bağlanmasın diye ayrı ve yalıtımsız.
    nonisolated private static func installTap(on node: AVAudioNode, format: AVAudioFormat, feed: VisualizerFeed, latency: Double) {
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            feed.process(buffer, latency: latency)
        }
    }
}
