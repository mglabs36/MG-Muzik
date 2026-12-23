import XCTest
import AVFoundation
@testable import MGMuzik

/// Vokal / müzik ayırma, sıra düzenleme, A–B tekrarı, şarkı bitince durma ve söz kartı.
@MainActor
final class StemTests: XCTestCase {
    private func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return done()
    }

    private func makeTrack(_ name: String, seconds: Double, rate: Double = 44100) throws -> Track {
        Storage.prepare()
        let url = Storage.musicDirectory.appendingPathComponent(name), count = Int(seconds * rate)
        try? FileManager.default.removeItem(at: url)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        for c in 0..<2 { for i in 0..<count { buffer.floatChannelData![c][i] = 0.3 * sin(Float(i) * 2 * .pi * Float(c == 0 ? 220 : 330) / Float(rate)) } }
        try file.write(from: buffer)
        return Track(id: UUID(), title: name, artist: "Deneme", album: "Bilinmeyen Albüm", fileName: name, duration: seconds,
                     hasArtwork: false, isFavorite: false, addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
    }

    override func tearDown() async throws {
        AppSettings.shared.vocalCut = 0
        AppSettings.shared.musicCut = 0
        AppSettings.shared.transitionsEnabled = false
    }

    // MARK: Ayırma

    func testSincKeepsTimingAndLevel() {
        let from = 48000.0, to = 44100.0, count = 48000
        let x = (0..<count).map { Float(sin(2 * .pi * 5000 * Double($0) / from)) }
        let y = Sinc(cutoff: to / from).read(x, start: 100, step: from / to, count: 40000)
        var worst: Float = 0
        for n in 0..<40000 { worst = max(worst, abs(y[n] - Float(sin(2 * .pi * 5000 * (100 + Double(n) * from / to) / from)))) }
        XCTAssertLessThan(worst, 0.001)
    }

    /// Gerçek kayıtlarda ayırma kalitesi. Örnekler GitHub'da test sırasında iner (Tests/ornek_indir.py); yoksa atlanır.
    func testSeparationQualityOnRealSongs() throws {
        let folder = URL(fileURLWithPath: "/tmp/ayirma")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasSuffix("-karisim.wav") }.sorted { $0.path < $1.path }
        try XCTSkipIf(files.isEmpty, "Örnek kayıt yok")
        let separator = try VocalSeparator()
        func samples(_ url: URL) throws -> [[Float]] {
            let file = try AVAudioFile(forReading: url), buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            return (0..<2).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: Int(buffer.frameLength))) }
        }
        func ratio(_ wanted: [[Float]], _ got: [[Float]]) -> Double {
            var signal = 1e-7, noise = 1e-7
            for c in 0..<2 { for i in wanted[c].indices { signal += Double(wanted[c][i] * wanted[c][i]); let d = wanted[c][i] - got[c][i]; noise += Double(d * d) } }
            return 10 * log10(signal / noise)
        }
        var voices: [Double] = [], musics: [Double] = []
        for file in files {
            let id = UUID(), began = Date()
            let song = try StemSong.decode(id, from: file)
            while let piece = song.nextPiece(near: 3) { try song.separate(piece, with: separator) }
            XCTAssertTrue(song.isComplete && song.isReady(0, song.frames))
            let mix = try samples(file), voice = try samples(URL(fileURLWithPath: file.path.replacingOccurrences(of: "-karisim", with: "-vokal")))
            let music = (0..<2).map { c in zip(mix[c], voice[c]).map { $0 - $1 } }
            func take(_ level: StemLevels.Value) -> [[Float]] {
                (0..<2).map { c in
                    var out = [Float](repeating: 0, count: song.frames)
                    out.withUnsafeMutableBufferPointer { song.read(0, song.frames, channel: c, start: level, end: level, into: $0.baseAddress!) }
                    return out
                }
            }
            XCTAssertGreaterThan(ratio(mix, take(.original)), 60, "kısma kapalıyken ses değişmemeli")
            voices.append(ratio(voice, take(.init(music: 0, vocal: 1))))
            musics.append(ratio(music, take(.init(music: 1, vocal: 0))))
            print("MGLOG ayırma", file.lastPathComponent, song.rate, String(format: "vokal %.2f müzik %.2f dB, %.1f sn", voices.last!, musics.last!, Date().timeIntervalSince(began)))
            XCTAssertNotNil(StemSong.cached(id))
            try? FileManager.default.removeItem(at: StemSong.root.appendingPathComponent(id.uuidString))
            XCTAssertNil(StemSong.cached(id))
        }
        XCTAssertGreaterThan(voices.sorted()[voices.count / 2], 7)
        XCTAssertGreaterThan(musics.sorted()[musics.count / 2], 11)
    }

    func testPlayerSwitchesToSeparatedSongAndBack() async throws {
        let player = AudioPlayerManager(), track = try makeTrack("ayir.wav", seconds: 14, rate: 48000), next = try makeTrack("ayir2.wav", seconds: 8)
        AppSettings.shared.transitionsEnabled = false
        AppSettings.shared.endlessPlay = false
        player.play(track, in: [track, next])
        _ = await wait(5) { player.progress.time > 0.3 }
        // Yavaş makinede şarkı ayırma bitmeden sona ermesin.
        player.pause()
        AppSettings.shared.vocalCut = 1
        var ok = await wait(240) { player.stems.states[track.id] == .ready }
        XCTAssertTrue(ok, "ayrılmadı: \(String(describing: player.stems.states[track.id]))")
        ok = await wait(180) { player.stems.states[next.id] == .ready }
        XCTAssertTrue(ok, "sıradaki hazırlanmadı")
        player.play()
        ok = await wait(3) { player.isAudible }
        XCTAssertTrue(ok)
        for target in [2.0, 9, 4] {
            player.seek(to: target)
            ok = await wait(3) { player.progress.time > target + 0.4 }
            XCTAssertTrue(ok, "sarma \(target)")
            XCTAssertLessThan(player.progress.time, target + 1.5)
        }
        // Öteki kısma açılınca bu kapanır.
        AppSettings.shared.musicCut = 1
        XCTAssertEqual(AppSettings.shared.vocalCut, 0)
        _ = await wait(1) { false }
        XCTAssertEqual(player.stems.levels.value, .init(music: 0, vocal: 1))
        player.pause()
        let held = player.progress.time
        player.play()
        ok = await wait(3) { player.progress.time > held + 0.3 }
        XCTAssertTrue(ok, "duraklatma sonrası")
        // Çalarken kapatınca yerinde devam eder.
        let before = player.progress.time
        AppSettings.shared.musicCut = 0
        ok = await wait(3) { player.progress.time > before + 0.5 }
        XCTAssertTrue(ok)
        XCTAssertLessThan(player.progress.time, before + 1.5)
        // Ayrılmış kayıt da sonuna gelince sıradakine geçer.
        AppSettings.shared.vocalCut = 1
        player.seek(to: 12)
        ok = await wait(6) { player.currentTrack?.id == next.id && player.progress.time > 0.5 }
        XCTAssertTrue(ok, "sıradakine geçmedi")
        player.stop()
        for id in [track.id, next.id] { try? FileManager.default.removeItem(at: StemSong.root.appendingPathComponent(id.uuidString)) }
    }

    // MARK: Sıra

    func testQueueCanBeEdited() async throws {
        let player = AudioPlayerManager(), songs = try (0..<5).map { try makeTrack("sira\($0).wav", seconds: 6) }
        player.play(songs[1], in: songs)
        player.pause()
        XCTAssertEqual(player.upcoming.map(\.title), ["sira2.wav", "sira3.wav", "sira4.wav"])
        player.moveUpcoming(from: [2], to: 0)
        XCTAssertEqual(player.queue.map(\.title), ["sira0.wav", "sira1.wav", "sira4.wav", "sira2.wav", "sira3.wav"])
        player.removeFromUpcoming(at: [1])
        XCTAssertEqual(player.upcoming.map(\.title), ["sira4.wav", "sira3.wav"])
        XCTAssertEqual(player.currentTrack?.id, songs[1].id)
        // Karışıkken çıkarılan, karıştırma kapanınca geri gelmez.
        player.setShuffle(true)
        let gone = player.upcoming[0]
        player.removeFromUpcoming(at: [0])
        player.setShuffle(false)
        XCTAssertFalse(player.queue.contains { $0.id == gone.id })
        player.stop()
    }

    // MARK: Zamanlayıcı ve tekrar

    func testStopsWhenTrackEnds() async throws {
        AppSettings.shared.transitionsEnabled = true
        let player = AudioPlayerManager(), a = try makeTrack("dur-a.wav", seconds: 8), b = try makeTrack("dur-b.wav", seconds: 8)
        player.play(a, in: [a, b])
        _ = await wait(5) { player.progress.time > 0.2 }
        player.stopAfterTrack()
        player.seek(to: 6)
        let ok = await wait(6) { !player.isPlaying }
        XCTAssertTrue(ok, "durmadı")
        _ = await wait(1.5) { false }
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.stopsAfterTrack)
        XCTAssertEqual(player.currentTrack?.id, b.id, "sıradaki hazır beklemeli")
        XCTAssertEqual(player.progress.time, 0, accuracy: 0.05)
        player.play()
        let resumed = await wait(4) { player.progress.time > 0.3 }
        XCTAssertTrue(resumed)
        player.stop()
    }

    func testLoopRepeatsRange() async throws {
        let player = AudioPlayerManager(), a = try makeTrack("ab.wav", seconds: 20), b = try makeTrack("ab2.wav", seconds: 8)
        player.play(a, in: [a, b])
        _ = await wait(5) { player.progress.time > 0.2 }
        player.seek(to: 6)
        player.markLoop()
        XCTAssertEqual(try XCTUnwrap(player.loop?.start), 6, accuracy: 0.3)
        player.seek(to: 8)
        player.markLoop()
        let range = try XCTUnwrap(player.loop), end = try XCTUnwrap(range.end)
        var turns = 0, last = 0.0, top = 0.0
        _ = await wait(7) {
            let now = player.progress.time
            if now < last - 1 { turns += 1 }
            last = now
            top = max(top, now)
            return false
        }
        print("MGLOG A-B", range, "tur", turns, "en ileri", top)
        XCTAssertGreaterThanOrEqual(turns, 2)
        XCTAssertLessThan(top, end + 0.2)
        player.markLoop()
        XCTAssertNil(player.loop)
        let passed = await wait(5) { player.progress.time > end + 0.5 }
        XCTAssertTrue(passed, "kapatınca devam etmedi")
        player.markLoop()
        player.next()
        XCTAssertNil(player.loop, "şarkı değişince tekrar kalkmalı")
        // Bitişi şarkının sonuna denk gelen aralık
        _ = await wait(4) { player.progress.time > 0.2 }
        player.seek(to: 5.5)
        player.markLoop()
        player.seek(to: 7.7)
        player.markLoop()
        _ = await wait(5) { false }
        XCTAssertEqual(player.currentTrack?.id, b.id)
        XCTAssertTrue(player.isPlaying)
        player.stop()
    }

    // MARK: Söz kartı

    func testLyricSelection() {
        var s = LyricSelection(3)
        s.toggle(5)
        XCTAssertEqual(s.range, 3...5)
        s.toggle(3)
        XCTAssertEqual(s.range, 4...5)
        s.toggle(5)
        s.toggle(4)
        XCTAssertNil(s.range)
        s.toggle(1)
        s.toggle(20)
        XCTAssertEqual(s.range, 20...20, "uzak satır yeni seçim başlatır")
    }

    func testLyricCardImage() throws {
        let track = Track(id: UUID(), title: "Deneme", artist: "Sanatçı", album: "", fileName: "x.mp3", duration: 100, hasArtwork: false, isFavorite: false,
                          addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
        for style in LyricCardStyle.allCases {
            let image = try XCTUnwrap(LyricCard.image(track: track, lines: ["Bir deneme satırı", "Şu ışıklı yolda"], style: style))
            XCTAssertEqual(image.cgImage?.width, 1080)
            XCTAssertEqual(image.cgImage?.height, 1350)
        }
        XCTAssertNil(LyricCard.image(track: track, lines: [], style: .dark))
    }
}
