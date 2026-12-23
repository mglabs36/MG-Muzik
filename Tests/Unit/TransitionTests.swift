import XCTest
import AVFoundation
@testable import MGMuzik

/// AutoMix kararları: söz çakışması, ölçü başı eşleme, sönen bitiş ve sessiz giriş.
@MainActor
final class TransitionTests: XCTestCase {
    private let slots = Int(MixInfo.span / MixInfo.step)

    private func song(_ name: String) -> Track {
        Track(id: UUID(), title: name, artist: "S", album: "", fileName: name, duration: 200, hasArtwork: false, isFavorite: false,
              addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
    }

    private func info(bpm: Double, clear: Double = 3, bar: Double = 0.4, key: Int = 0, head: [Float]? = nil, tail: [Float]? = nil) -> TrackAnalysis {
        var a = TrackAnalysis()
        a.duration = 200; a.audibleEnd = 200; a.bpm = bpm; a.key = key
        var m = MixInfo()
        (m.headBPM, m.tailBPM, m.headClarity, m.tailClarity) = (bpm, bpm, clear, clear)
        m.firstBar = bar
        m.lastBar = bar + (180 / (240 / bpm)).rounded(.down) * 240 / bpm
        m.head = head ?? Array(repeating: 1, count: slots)
        m.tail = tail ?? Array(repeating: 1, count: slots)
        a.mix = m
        return a
    }

    private func plan(_ x: TrackAnalysis, _ y: TrackAnalysis, _ va: [Float]?, _ vb: [Float]?, now: Double = 100) -> TransitionPlan {
        let p = TransitionPlanner.plan(from: song("a"), to: song("b"), duration: 200, analysisA: x, analysisB: y, enabled: true, style: .autoMix, seconds: 6,
                                       inAlbumOrder: false, vocalsA: va, vocalsB: vb, now: now)
        print("MGLOG geçiş", p)
        XCTAssertGreaterThan(p.outStart, now)
        XCTAssertLessThanOrEqual(p.outStart + p.overlap, 200.5)
        return p
    }

    private func voice(_ on: (Double) -> Bool) -> [Float] { (0..<slots).map { on(Double($0) * MixInfo.step) ? 1 : 0 } }

    func testBarsAreAlignedWhenTemposMatch() {
        let x = info(bpm: 120), y = info(bpm: 124, bar: 0.9)
        // A'da söz son 14 saniyede yok, B'de 12. saniyede başlıyor.
        let p = plan(x, y, voice { $0 < 18 }, voice { $0 > 12 })
        XCTAssertEqual(p.kind, .autoMix)
        XCTAssertEqual(p.inRate, 120.0 / 124, accuracy: 0.001)
        let bar = 2.0, inBar = 240.0 / 124
        XCTAssertEqual(((p.outStart - 0.4) / bar).rounded() * bar, p.outStart - 0.4, accuracy: 0.001)
        XCTAssertEqual(((p.inStart - 0.9) / inBar).rounded() * inBar, p.inStart - 0.9, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(p.overlap, 4)
        XCTAssertGreaterThanOrEqual(p.outStart + p.overlap / 2, 185, "söz bitmeden sönmemeli")
    }

    func testVocalsDoNotOverlap() {
        // A sonuna kadar söylüyor, B hemen söze giriyor: uzun karışım yapılmamalı.
        let p = plan(info(bpm: 120), info(bpm: 121), voice { _ in true }, voice { _ in true })
        XCTAssertLessThanOrEqual(p.overlap, 2.5)
        XCTAssertGreaterThan(p.outStart, 196)
        XCTAssertEqual(p.inStart, 0, accuracy: 0.01, "yeni şarkının sözü atlanmamalı")
    }

    func testDifferentTemposGetShortHandover() {
        let p = plan(info(bpm: 90, key: 0), info(bpm: 128, key: 6), voice { $0 < 24 }, voice { $0 > 10 })
        XCTAssertEqual(p.kind, .crossfade)
        XCTAssertEqual(p.inRate, 1)
        XCTAssertLessThanOrEqual(p.overlap, 4)
    }

    func testLongFadeDoesNotLeaveSilence() {
        // Son 20 saniyede yavaşça sönüyor.
        let tail = (0..<slots).map { i -> Float in let t = Double(i) * MixInfo.step; return t < 12 ? 1 : Float(max(0, 1 - (t - 12) / 14)) }
        let p = plan(info(bpm: 90, tail: tail), info(bpm: 128), voice { $0 < 10 }, voice { $0 > 10 })
        XCTAssertLessThan(p.outStart, 193)
        XCTAssertGreaterThan(p.outStart, 178)
    }

    func testLateSeekStillPlansAhead() {
        _ = plan(info(bpm: 120), info(bpm: 120), voice { $0 < 10 }, voice { $0 > 10 }, now: 192)
        let p = TransitionPlanner.plan(from: song("a"), to: song("b"), duration: 200, analysisA: info(bpm: 120), analysisB: info(bpm: 120), enabled: true,
                                       style: .autoMix, seconds: 6, inAlbumOrder: false, now: 199)
        XCTAssertLessThanOrEqual(p.overlap, 4)
    }

    func testOldAnalysisStillDecodes() throws {
        var old = info(bpm: 100)
        old.mix = nil
        old.version = 1
        let back = try JSONDecoder().decode(TrackAnalysis.self, from: JSONEncoder().encode(old))
        XCTAssertNil(back.mix)
        XCTAssertEqual(plan(back, info(bpm: 100), nil, nil).kind, .crossfade)
    }

    /// Ölçü başında güçlü bas olan ritimde ölçü başı ve belirginlik bulunur; gürültüde ritim var sanılmaz.
    func testAnalyzerFindsBars() throws {
        let rate = TrackAnalyzer.rate, bpm = 118.0, lead = 0.7
        var seed: UInt64 = 7
        func noise() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) * 2 - 1 }
        let beatSeconds = 60 / bpm
        let rhythm = (0..<Int(60 * rate)).map { i -> Float in
            let t = Double(i) / rate - lead
            guard t >= 0 else { return 0 }
            let beat = Int(t / beatSeconds), into = t - Double(beat) * beatSeconds
            let kick = beat % 4 == 0 ? sin(2 * .pi * 60 * into) * exp(-into * 14) * 0.8 : 0
            let hat = Double(noise()) * exp(-into * 60) * 0.3
            return Float(kick + hat + sin(2 * .pi * 330 * t) * 0.05)
        }
        let a = TrackAnalyzer.analyze(rhythm), mix = try XCTUnwrap(a.mix)
        print("MGLOG ritim", a.bpm, mix.headBPM, mix.headClarity, mix.tailClarity, mix.firstBar, mix.lastBar)
        XCTAssertGreaterThan(mix.headClarity, MixInfo.clear)
        XCTAssertGreaterThan(mix.tailClarity, MixInfo.clear)
        for (at, tempo) in [(mix.firstBar, mix.headBPM), (mix.lastBar, mix.tailBPM)] {
            XCTAssertEqual(tempo, bpm, accuracy: 0.7)
            let bar = beatSeconds * 4, off = ((at - lead) / bar).rounded() * bar - (at - lead)
            XCTAssertLessThan(abs(off), 0.08, "ölçü başı kaydı")
        }
        XCTAssertEqual(mix.tail.count, slots)
        let hiss = TrackAnalyzer.analyze((0..<Int(60 * rate)).map { _ in noise() * 0.2 })
        print("MGLOG gürültü", hiss.bpm, hiss.mix?.headClarity ?? 0)
        XCTAssertLessThan(hiss.mix?.headClarity ?? 0, MixInfo.clear)
    }

    func testEdgeVocalsFollowTheVoice() throws {
        let file = URL(fileURLWithPath: "/tmp/ayirma/0-karisim.wav"), voice = URL(fileURLWithPath: "/tmp/ayirma/0-vokal.wav")
        try XCTSkipIf(!FileManager.default.fileExists(atPath: file.path), "Örnek kayıt yok")
        let separator = try VocalSeparator()
        let sung = try EdgeVocals.measure(file, tail: true, with: separator)
        XCTAssertGreaterThan(sung.max() ?? 0, 0.6)
        XCTAssertEqual(Double(sung.count), 14, accuracy: 1)
        // Vokali çıkarılmış hâlinde söz bulunmamalı.
        let a = try AVAudioFile(forReading: file), b = try AVAudioFile(forReading: voice)
        let x = AVAudioPCMBuffer(pcmFormat: a.processingFormat, frameCapacity: AVAudioFrameCount(a.length))!, y = AVAudioPCMBuffer(pcmFormat: b.processingFormat, frameCapacity: AVAudioFrameCount(b.length))!
        try a.read(into: x); try b.read(into: y)
        for c in 0..<2 { for i in 0..<Int(x.frameLength) { x.floatChannelData![c][i] -= y.floatChannelData![c][i] } }
        let music = FileManager.default.temporaryDirectory.appendingPathComponent("muzik.wav")
        try? FileManager.default.removeItem(at: music)
        do { let out = try AVAudioFile(forWriting: music, settings: a.fileFormat.settings); try out.write(from: x) }
        let none = try EdgeVocals.measure(music, tail: false, with: separator)
        print("MGLOG söz", sung, none)
        XCTAssertLessThan(none.reduce(0, +) / Float(none.count), 0.25)
    }
}
