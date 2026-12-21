import XCTest
import AVFoundation
import Combine
@testable import MGMuzik

@MainActor
final class AudioTests: XCTestCase {
    /// Ritimli deneme sesi.
    private func signal(bpm: Double, seconds: Double, lead: Double = 0, frequency: Double = 330, rate: Double = 44100, fadeOut: Double = 0) -> [Float] {
        let n = Int(seconds * rate)
        return (0..<n).map { i in
            let t = Double(i) / rate - lead
            guard t >= 0 else { return 0 }
            let beat = t.truncatingRemainder(dividingBy: 60 / bpm)
            let click = sin(2 * .pi * 90 * beat) * exp(-beat * 25) * 0.7
            let end = seconds - lead - t
            return Float((click + sin(2 * .pi * frequency * t) * 0.08) * (fadeOut > 0 ? min(1, end / fadeOut) : 1))
        }
    }

    private func makeTrack(_ name: String, _ x: [Float], rate: Double = 44100) throws -> Track {
        Storage.prepare()
        let url = Storage.musicDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count))!
        buffer.frameLength = buffer.frameCapacity
        x.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        try file.write(from: buffer)
        return Track(id: UUID(), title: name, artist: "Deneme", album: "Bilinmeyen Albüm", fileName: name, duration: Double(x.count) / rate,
                     hasArtwork: false, isFavorite: false, addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
    }

    func testAnalyzer() async throws {
        for bpm in [92.0, 120, 128] {
            let track = try makeTrack("analiz.wav", signal(bpm: bpm, seconds: 40, lead: 1.5))
            let measured = await TrackAnalyzer.analyze(track.fileURL)
            let a = try XCTUnwrap(measured)
            print("MGLOG analiz", bpm, a)
            XCTAssertEqual(a.bpm, bpm, accuracy: 0.6)
            XCTAssertEqual(a.audibleStart, 1.5, accuracy: 0.05)
            let period = 60 / bpm
            let off = abs((a.firstBeat - 1.5).truncatingRemainder(dividingBy: period))
            XCTAssertLessThan(min(off, period - off), 0.06, "vuruş kaydı \(bpm)")
        }
    }

    private func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return done()
    }

    func testSeekPauseResume() async throws {
        let player = AudioPlayerManager()
        let track = try makeTrack("sar.wav", signal(bpm: 120, seconds: 60))
        player.play(track, in: [track])
        var ok = await wait(5) { player.progress.time > 0.5 }
        XCTAssertTrue(ok, "çalma başlamadı")
        for target in [30.0, 5, 45, 12.5] {
            player.seek(to: target)
            XCTAssertEqual(player.progress.time, target, accuracy: 0.01)
            try await Task.sleep(nanoseconds: 700_000_000)
            print("MGLOG sarma", target, player.progress.time)
            XCTAssertGreaterThan(player.progress.time, target)
            XCTAssertLessThan(player.progress.time, target + 1.5)
        }
        player.pause()
        let held = player.progress.time
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(player.progress.time, held)
        player.play()
        ok = await wait(3) { player.progress.time > held + 0.3 }
        XCTAssertTrue(ok, "duraklatma sonrası devam etmedi")
        player.stop()
    }

    private func transition(style: TransitionStyle?, a: Track, b: Track, from: Double, withAnalysis: Bool = true) async throws -> (gap: Double, position: Double) {
        let settings = AppSettings.shared
        settings.transitionsEnabled = style != nil
        settings.transitionStyle = style ?? .autoMix
        settings.crossfadeSeconds = 4
        let player = AudioPlayerManager()
        if withAnalysis {
            var results: [UUID: TrackAnalysis] = [:]
            for t in [a, b] { results[t.id] = await TrackAnalyzer.analyze(t.fileURL) }
            player.analysis = { results[$0] }
        }
        player.play(a, in: [a, b])
        _ = await wait(5) { player.progress.time > 0.2 }
        player.seek(to: from)
        let began = Date()
        let changed = await wait(20) { player.currentTrack?.id == b.id }
        XCTAssertTrue(changed, "sıradakine geçmedi")
        let gap = Date().timeIntervalSince(began)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let position = player.progress.time
        XCTAssertTrue(player.isPlaying)
        XCTAssertGreaterThan(position, 0.5, "yeni şarkı ilerlemiyor")
        player.stop()
        return (gap, position)
    }

    func testTransitions() async throws {
        let a = try makeTrack("gecis-a.wav", signal(bpm: 120, seconds: 40, fadeOut: 4))
        let b = try makeTrack("gecis-b.wav", signal(bpm: 124, seconds: 40, frequency: 440))
        let gapless = try await transition(style: nil, a: a, b: b, from: 34)
        print("MGLOG boşluksuz", gapless)
        XCTAssertEqual(gapless.gap, 6, accuracy: 0.5)
        let cross = try await transition(style: .crossfade, a: a, b: b, from: 30)
        print("MGLOG çapraz", cross)
        XCTAssertEqual(cross.gap, 6, accuracy: 0.6)
        let mix = try await transition(style: .autoMix, a: a, b: b, from: 25)
        print("MGLOG automix", mix)
        XCTAssertLessThan(mix.gap, 12)
    }

    /// Kesintisiz tek bir ton iki dosyaya bölünür; boşluksuz çalmada birleşme noktasında ses kesilmemeli.
    func testGaplessHasNoHole() async throws {
        let rate = 48000.0
        func tone(_ from: Int, _ count: Int) -> [Float] { (from..<(from + count)).map { Float(sin(2 * .pi * 300 * Double($0) / rate) * 0.5) } }
        let n = Int(8 * rate)
        let a = try makeTrack("ton-a.wav", tone(0, n), rate: rate), b = try makeTrack("ton-b.wav", tone(n, n), rate: rate)
        AppSettings.shared.transitionsEnabled = false
        AppSettings.shared.normalization = .off
        let player = AudioPlayerManager()
        let recorder = Recorder()
        player.play(a, in: [a, b])
        _ = await wait(5) { player.progress.time > 0.2 }
        Recorder.install(on: player.graph.engine.mainMixerNode, recorder)
        player.seek(to: 4)
        _ = await wait(12) { player.currentTrack?.id == b.id && player.progress.time > 1.5 }
        player.graph.engine.mainMixerNode.removeTap(onBus: 0)
        player.stop()
        let hole = recorder.longestHole()
        print("MGLOG en uzun sessizlik (ms)", hole * 1000, "kayıt", recorder.seconds)
        XCTAssertGreaterThan(recorder.seconds, 4)
        XCTAssertLessThan(hole, 0.004)
    }

    func testDolbyUsesSystemPlayer() async throws {
        let bundle = Bundle(for: Self.self)
        let source = try XCTUnwrap(bundle.url(forResource: "Fixtures/dolby.mp4", withExtension: nil))
        Storage.prepare()
        let url = Storage.musicDirectory.appendingPathComponent("dolby.mp4")
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: source, to: url)
        var track = try makeTrack("yedek.wav", [Float](repeating: 0, count: 4410))
        track.fileName = "dolby.mp4"
        track.duration = 6
        let player = AudioPlayerManager()
        player.play(track, in: [track])
        let ok = await wait(8) { player.progress.time > 0.5 }
        print("MGLOG dolby", player.isDolby, player.progress.time)
        XCTAssertTrue(player.isDolby)
        XCTAssertTrue(ok)
        player.stop()
    }

    func testRecommenderShuffle() {
        func t(_ i: Int) -> Track {
            Track(id: UUID(), title: "\(i)", artist: "S\(i % 7)", album: "A", fileName: "\(i)", duration: 200, hasArtwork: false, isFavorite: i % 5 == 0,
                  addedAt: Date(), playCount: i % 9, lastPlayedAt: nil, listenedSeconds: 0)
        }
        let tracks = (0..<60).map(t)
        let recent = tracks.prefix(15).map { HistoryEntry(id: $0.id, date: Date().addingTimeInterval(-600), seconds: 180, completed: true) }
        let r = Recommender(tracks: tracks, history: recent, analysis: [:])
        var early = 0
        for _ in 0..<40 {
            let order = r.shuffled(tracks)
            XCTAssertEqual(Set(order.map(\.id)).count, 60)
            early += order.prefix(20).filter { x in recent.contains { $0.id == x.id } }.count
        }
        // Rastgele olsaydı ortalama 5 olurdu.
        XCTAssertLessThan(Double(early) / 40, 2)
        XCTAssertFalse(r.continuation(after: tracks[0], excluding: []).isEmpty)
        XCTAssertTrue(r.mixes().contains { $0.id == "for-you" })
    }

    /// Bilgi amaçlı: sözlerin ve etiketlerin gerçek servislerden gelip gelmediği günlüğe yazılır.
    func testOnlineSources() async throws {
        let songs = [("Adamlar - Doldum", "Adamlar", 224.0), ("Acının İlacı", "Adamlar", 250), ("Tarkan - Kuzu Kuzu (Official Video)", "Bilinmeyen Sanatçı", 236),
                     ("Sezen Aksu - Vazgeçtim", "Bilinmeyen Sanatçı", 260), ("Duman - Senden Daha Güzel", "Duman", 238)]
        for (title, artist, seconds) in songs {
            var track = Track(id: UUID(), title: title, artist: artist, album: Track.unknownAlbum, fileName: "x.mp3", duration: seconds, hasArtwork: false,
                              isFavorite: false, addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
            track.genre = ""
            let lyrics = await LyricsService.fetchAndStore(track)
            let tags = (try? await MetadataLookup.suggestions(for: track)) ?? []
            print("MGLOG çevrimiçi", title, "| söz:", lyrics, "| etiket:", tags.first.map { "\($0.artist) / \($0.title) / \($0.album) / \($0.year) %\(Int($0.confidence * 100)) \($0.source)" } ?? "yok")
        }
    }
}

private final class Recorder: @unchecked Sendable {
    private var data: [Float] = []
    private var rate = 48000.0
    private let lock = NSLock()

    nonisolated static func install(on node: AVAudioNode, _ recorder: Recorder) {
        node.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
            guard let p = buffer.floatChannelData else { return }
            recorder.lock.lock()
            recorder.rate = buffer.format.sampleRate
            recorder.data.append(contentsOf: UnsafeBufferPointer(start: p[0], count: Int(buffer.frameLength)))
            recorder.lock.unlock()
        }
    }

    var seconds: Double { Double(data.count) / rate }

    /// Sarma anından (ilk 1 sn) sonraki en uzun sessiz aralık.
    func longestHole() -> Double {
        var longest = 0, run = 0
        for v in data.dropFirst(Int(rate)) {
            if abs(v) < 0.004 { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        return Double(longest) / rate
    }
}
