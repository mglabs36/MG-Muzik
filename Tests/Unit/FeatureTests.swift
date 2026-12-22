import XCTest
import AVFoundation
@testable import MGMuzik

@MainActor
final class FeatureTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Fixtures/" + name, withExtension: nil))
    }

    func testWidgetTimelineMovesToNextSongByItself() {
        func song(_ id: String, _ seconds: Double) -> SharedTrack {
            SharedTrack(id: id, title: id, artist: "", isFavorite: false, color: 0, duration: seconds)
        }
        let now = Date(timeIntervalSince1970: 1000)
        var state = NowPlayingSnapshot(track: song("a", 100), isPlaying: true, ends: now.addingTimeInterval(30), next: [song("b", 60), song("c", 90)])
        let line = state.timeline(from: now)
        XCTAssertEqual(line.map(\.state.track?.id), ["a", "b", "c"])
        XCTAssertEqual(line.map { $0.date.timeIntervalSince(now) }, [0, 30, 90])
        XCTAssertEqual(line[1].state.next.map(\.id), ["c"])
        // Şarkı bittikten sonra çizilirse doğrudan sıradaki görünür.
        XCTAssertEqual(state.timeline(from: now.addingTimeInterval(40)).first?.state.track?.id, "b")
        state.isPlaying = false
        XCTAssertEqual(state.timeline(from: now).count, 1)
    }

    func testVocalCutRemovesCentreAndKeepsSides() {
        let rate = 48000.0, count = 48000
        func rms(_ x: ArraySlice<Float>) -> Float { sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(x.count)) }
        func run(left: Double, right: Double, hz: Double) -> (Float, Float, Float) {
            let kernel = VocalCutKernel(rate: rate)
            kernel.amount = 1
            var l = (0..<count).map { Float(left * sin(2 * .pi * hz * Double($0) / rate)) }
            var r = (0..<count).map { Float(right * sin(2 * .pi * hz * Double($0) / rate)) }
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in kernel.process(a.baseAddress!, b.baseAddress!, count) } }
            let sum = zip(l, r).map { ($0 + $1) / 2 }
            return (rms(l[24000...]), rms(r[24000...]), rms(sum[24000...]))
        }
        let centre = run(left: 0.5, right: 0.5, hz: 1000)
        XCTAssertLessThan(centre.0, 0.35 * 0.35)
        let bass = run(left: 0.5, right: 0.5, hz: 50)
        XCTAssertGreaterThan(bass.0, 0.3)
        // Yana yaslı çalgı duyulur kalır; iki kanal toplanınca da kaybolmaz.
        let side = run(left: 0.5, right: 0, hz: 1000)
        XCTAssertGreaterThan(side.2, 0.1)
    }

    /// Motor vokal birimiyle birlikte ses üretmeye devam eder.
    func testVocalUnitIsInstalled() throws {
        let node = VocalCutUnit.makeNode()
        XCTAssertTrue(node.auAudioUnit is VocalCutUnit)
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        engine.attach(node); engine.attach(player)
        engine.connect(player, to: node, format: format)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        input.frameLength = 48000
        for c in 0..<2 { for i in 0..<48000 { input.floatChannelData![c][i] = 0.5 * sin(Float(i) * 2 * .pi * 1000 / 48000) } }
        func level(bypass: Bool) throws -> Float {
            node.bypass = bypass
            (node.auAudioUnit as! VocalCutUnit).kernel.amount = 1
            try engine.start()
            player.scheduleBuffer(input, at: nil)
            player.play()
            let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
            var last: Float = 0
            for _ in 0..<40 {
                XCTAssertEqual(try engine.renderOffline(1024, to: out), .success)
                last = (0..<Int(out.frameLength)).map { abs(out.floatChannelData![0][$0]) }.max() ?? 0
            }
            player.stop(); engine.stop()
            return last
        }
        XCTAssertGreaterThan(try level(bypass: true), 0.45)
        XCTAssertLessThan(try level(bypass: false), 0.2)
    }

    func testDeletedSongComesBackWithEverything() async throws {
        Storage.prepare()
        let url = Storage.musicDirectory.appendingPathComponent("cop-deneme.mp3")
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: fixture("v23.mp3"), to: url)
        let library = LibraryStore()
        await library.scanMusicFolder()
        let song = try XCTUnwrap(library.tracks.first { $0.fileName == "cop-deneme.mp3" })
        library.toggleFavorite(song)
        LyricsStore.store("Deneme sözü", trackID: song.id)
        let list = try XCTUnwrap(library.createPlaylist(named: "Çöp \(UUID())", trackIDs: [song.id]))
        library.delete(song)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(library.track(song.id))
        XCTAssertEqual(library.trash.items.first?.id, song.id)
        // Yeniden açılışta da durur.
        let item = try XCTUnwrap(TrashStore().items.first { $0.id == song.id })
        library.restore(item)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(library.track(song.id)?.isFavorite, true)
        XCTAssertEqual(LyricsStore.raw(for: song), "Deneme sözü")
        XCTAssertEqual(library.playlists.first { $0.id == list.id }?.trackIDs, [song.id])
        XCTAssertFalse(library.trash.items.contains { $0.id == song.id })
        // 30 günü geçen dosya gerçekten silinir.
        library.delete(song)
        library.trash.purgeOld(now: Date().addingTimeInterval(29 * 86400))
        XCTAssertTrue(library.trash.items.contains { $0.id == song.id })
        library.trash.purgeOld(now: Date().addingTimeInterval(31 * 86400))
        XCTAssertFalse(library.trash.items.contains { $0.id == song.id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.fileURL.path))
        library.deletePlaylist(list)
    }

    func testBadges() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 2))!
        let days = [0, 1, 2, 4].map { calendar.date(byAdding: .day, value: $0, to: start)! }
        XCTAssertEqual(BadgeBook.longestStreak(days + [days[0]], calendar: calendar), 3)
        XCTAssertEqual(BadgeBook.longestStreak([], calendar: calendar), 0)
        let history = days.map { HistoryEntry(id: UUID(), date: $0, seconds: 100, completed: true) }
        let badges = BadgeBook.badges(tracks: [], history: history, calendar: calendar)
        XCTAssertEqual(badges.filter(\.isEarned).map(\.id), ["seri3"])
        XCTAssertEqual(badges.first { $0.id == "gece" }?.value, 4)
        XCTAssertEqual(Set(badges.map(\.id)).count, badges.count)
    }

    func testWaveform() throws {
        for name in ["normal.m4a", "ses.flac", "v24.mp3", "ses.wav"] {
            guard let bars = Waveform.measure(try fixture(name)) else { continue }
            XCTAssertEqual(bars.count, Waveform.barCount, name)
            XCTAssertTrue(bars.allSatisfy { (0.05...1).contains($0) }, name)
            print("MGLOG dalga", name, bars.max() ?? 0)
        }
    }

    func testUpdateChoice() throws {
        func release(_ build: Int) -> UpdateService.Release {
            .init(id: build, build: build, version: "2.3.\(build)", notes: "", ipa: URL(string: "https://x.y/a")!, upload: "", manifests: [])
        }
        XCTAssertEqual(UpdateService.pick([release(9), release(12), release(10)], above: 9)?.build, 12)
        XCTAssertNil(UpdateService.pick([release(9)], above: 9))
        let signed = URL(string: "https://a.b/c?sig=x%2By&se=2026-12-22T13%3A16%3A22Z")!
        let link = UpdateService.installLink(signed)
        let back = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
        XCTAssertEqual(back, signed.absoluteString)
        let plist = try PropertyListSerialization.propertyList(from: UpdateService.manifest(ipa: signed, version: "2.3.1"), format: nil) as? [String: Any]
        let item = (plist?["items"] as? [[String: Any]])?.first
        XCTAssertEqual(((item?["assets"] as? [[String: Any]])?.first)?["url"] as? String, signed.absoluteString)
    }

    func testHomeOrderKeepsNewSections() {
        XCTAssertEqual(Set(AppSettings.shared.homeOrder), Set(HomeSection.allCases))
    }
}
