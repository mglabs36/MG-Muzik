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

    func testPausedWidgetFallsBackWhenAppSleeps() {
        let now = Date(timeIntervalSince1970: 1000)
        let song = SharedTrack(id: "a", title: "a", artist: "", isFavorite: false, color: 0, duration: 100)
        let state = NowPlayingSnapshot(track: song, isPlaying: false, awakeUntil: now.addingTimeInterval(20))
        let line = state.timeline(from: now)
        XCTAssertEqual(line.map { $0.date.timeIntervalSince(now) }, [0, 20])
        XCTAssertEqual(line.map(\.state.isAwake), [true, false])
        XCTAssertEqual(state.timeline(from: now.addingTimeInterval(30)).map(\.state.isAwake), [false])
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
        let release = try JSONDecoder().decode(UpdateService.Release.self, from: Data(#"{"build":12,"version":"2.3.12","notes":"- Yeni"}"#.utf8))
        XCTAssertEqual(UpdateService.newer(release, than: 11)?.version, "2.3.12")
        XCTAssertNil(UpdateService.newer(release, than: 12))
        XCTAssertEqual(UpdateService.installLink.scheme, "itms-services")
    }

    func testHomeOrderKeepsNewSections() {
        XCTAssertEqual(Set(AppSettings.shared.homeOrder), Set(HomeSection.allCases))
    }

    /// Widget düğmesi döndüğü anda widget'ın okuyacağı bilgi yeni olmalı; yoksa eski şarkı yeniden çizilir.
    func testWidgetButtonsWriteStateBeforeReturning() async throws {
        let app = AppModel.shared
        for i in 0..<3 {
            let url = Storage.musicDirectory.appendingPathComponent("widget-\(i).mp3")
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: fixture("v24.mp3"), to: url)
        }
        await app.library.scanMusicFolder()
        let songs = app.library.tracks.filter { $0.fileName.hasPrefix("widget-") }.sorted { $0.fileName < $1.fileName }
        XCTAssertEqual(songs.count, 3)
        app.player.playAll(songs, shuffled: false)
        app.system.refresh()
        try XCTSkipIf(SharedStore.load().track == nil, "Simülatörde ortak klasör yok")
        let handler = try XCTUnwrap(PlaybackBridge.handler)

        func press(_ command: PlaybackCommand) async -> Double {
            let start = Date()
            await handler(command)
            return Date().timeIntervalSince(start) * 1000
        }
        var times = [await press(.next)]
        XCTAssertEqual(SharedStore.load().track?.id, songs[1].id.uuidString)
        times.append(await press(.next))
        XCTAssertEqual(SharedStore.load().track?.id, songs[2].id.uuidString)
        times.append(await press(.toggle))
        XCTAssertFalse(SharedStore.load().isPlaying)
        times.append(await press(.toggle))
        XCTAssertTrue(SharedStore.load().isPlaying)
        // Widget sürecinden gelen sinyal de aynı işi yapar ve yanıtlanır.
        let answer = QuickSignal.answer
        QuickSignal.send(.toggle)
        for _ in 0..<100 where QuickSignal.answer == answer { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(QuickSignal.answer, answer)
        XCTAssertFalse(SharedStore.load().isPlaying)
        let second = QuickSignal.answer
        QuickSignal.send(.toggle)
        for _ in 0..<150 where QuickSignal.answer == second { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(QuickSignal.answer.hasPrefix("tamam"), QuickSignal.answer)
        XCTAssertTrue(SharedStore.load().isPlaying)
        XCTAssertTrue(app.player.isAudible)
        print("MGLOG widget düğmesi (ms)", times.map { Int($0) })
        app.player.stop()
        for song in songs { app.library.delete(song) }
        app.library.trash.erase(app.library.trash.items.filter { $0.track.fileName.hasPrefix("widget-") })
    }

    func testAlbumsStayFreshWhenOnlyCountsChange() {
        let library = LibraryStore()
        let saved = library.tracks
        defer { library.tracks = saved }
        func song(_ title: String, _ artist: String, _ album: String) -> Track {
            Track(id: UUID(), title: title, artist: artist, album: album, fileName: title + ".mp3", duration: 100, hasArtwork: false, isFavorite: false,
                  addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
        }
        library.tracks = [song("Z", "Tarkan", "Karma"), song("A", "Tarkan", "Karma"), song("B", "Sezen", "Git")]
        XCTAssertEqual(library.albums.map(\.name), ["Git", "Karma"])
        XCTAssertEqual(library.albums[1].tracks.map(\.title), ["A", "Z"])
        library.tracks[0].playCount = 7
        XCTAssertEqual(library.albums[1].tracks[1].playCount, 7)
        XCTAssertEqual(library.mostPlayed.map(\.title), ["Z"])
        library.tracks[0].artist = "Ajda"
        XCTAssertEqual(library.artists.map(\.name), ["Ajda", "Sezen", "Tarkan"])
        XCTAssertEqual(library.albums[1].artist, "Çeşitli Sanatçılar")
    }

    func testLetterCovers() {
        XCTAssertEqual(CoverArt.look("ışın karaca").letter, "I")
        XCTAssertEqual(CoverArt.look("“İzel”").letter, "İ")
        XCTAssertEqual(CoverArt.look("Tarkan").hue, CoverArt.look("TARKAN").hue)
        XCTAssertNotEqual(CoverArt.look("Tarkan").hue, CoverArt.look("Sezen Aksu").hue)
    }

    func testEverySettingIsSearchable() {
        let all = SettingsPage.allCases.flatMap(\.items)
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertTrue(SettingsPage.allCases.allSatisfy { !$0.items.isEmpty })
    }

    func testAudioIsRunningWhenWidgetPlayReturns() async throws {
        let app = AppModel.shared
        let url = Storage.musicDirectory.appendingPathComponent("uyan.mp3")
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: fixture("v24.mp3"), to: url)
        await app.library.scanMusicFolder()
        let song = try XCTUnwrap(app.library.tracks.first { $0.fileName == "uyan.mp3" })
        app.player.playAll([song], shuffled: false)
        await app.player.waitUntilAudible()
        XCTAssertTrue(app.player.isAudible)
        app.player.pause()
        XCTAssertFalse(app.player.isAudible)
        await PlaybackBridge.handler?(.toggle)
        XCTAssertTrue(app.player.isAudible, "komut ses başlamadan döndü")
        app.player.pause()
        await PlaybackBridge.handler?(.next)
        XCTAssertTrue(app.player.isAudible, "dururken sonraki ses başlamadan döndü")
        app.player.stop()
        app.library.delete(song)
        app.library.trash.erase(app.library.trash.items.filter { $0.track.fileName == "uyan.mp3" })
    }

    func testLyricsLikenessForgivesTypos() {
        XCTAssertGreaterThan(LyricsService.likeness("Başkaldırıyorm", "Başkaldırıyorum"), 0.9)
        XCTAssertGreaterThan(LyricsService.likeness("Delizaman", "Deli Zaman"), 0.9)
        XCTAssertGreaterThanOrEqual(LyricsService.likeness("Adamlar & Emre Malikler", "Adamlar"), 0.5)
        XCTAssertGreaterThan(LyricsService.likeness("Xêro Abbas", "Xero Abbas"), 0.95)
        XCTAssertLessThan(LyricsService.likeness("Mustafa Ceceli", "Adamlar"), 0.1)
        XCTAssertLessThan(LyricsService.likeness("Hikaye", "Hayal"), 0.5)
    }
}
