import XCTest
import AVFoundation
import Network
@testable import MGMuzik

@MainActor
final class LibraryTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Fixtures/" + name, withExtension: nil))
    }

    private func place(_ name: String, as file: String) throws -> URL {
        Storage.prepare()
        let url = Storage.musicDirectory.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: fixture(name), to: url)
        return url
    }

    private func track(_ title: String, artist: String = "Biri", file: String? = nil) -> Track {
        Track(id: UUID(), title: title, artist: artist, album: "A", fileName: file ?? title + ".mp3", duration: 200, hasArtwork: false, isFavorite: false,
              addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
    }

    /// Klasöre taşınan şarkı favori, liste ve dinleme bilgisini korur; yeniden açılışta da.
    func testMovingIntoFolderKeepsEverything() async throws {
        // Uygulamanın kendi kitaplığının bekleyen kaydı bu testin dosyasını ezmesin.
        AppModel.shared.library.flush()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let old = try place("v23.mp3", as: "tasi-beni.mp3")
        let library = LibraryStore()
        await library.scanMusicFolder()
        let first = try XCTUnwrap(library.tracks.first { $0.fileName == "tasi-beni.mp3" })
        library.toggleFavorite(first)
        library.recordPlay(first.id)
        let list = try XCTUnwrap(library.createPlaylist(named: "Taşıma \(UUID())", trackIDs: [first.id]))
        library.flush()
        try await Task.sleep(nanoseconds: 500_000_000)

        let folder = Storage.musicDirectory.appendingPathComponent("Klasör/İç", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("tasi-beni.mp3"))
        try FileManager.default.moveItem(at: old, to: folder.appendingPathComponent("tasi-beni.mp3"))

        // Uygulama kapalıyken taşınmış gibi
        let reopened = LibraryStore()
        XCTAssertNil(reopened.track(first.id))
        await reopened.scanMusicFolder()
        let moved = try XCTUnwrap(reopened.track(first.id))
        XCTAssertEqual(moved.fileName, "Klasör/İç/tasi-beni.mp3")
        XCTAssertTrue(moved.isFavorite)
        XCTAssertEqual(moved.playCount, 1)
        XCTAssertEqual(reopened.playlists.first { $0.id == list.id }?.trackIDs, [first.id])
        XCTAssertTrue(reopened.folder("").folders.contains("Klasör"))
        XCTAssertEqual(reopened.folder("Klasör/İç").tracks.map(\.id), [first.id])
        XCTAssertEqual(reopened.tracks(inFolder: "Klasör").map(\.id), [first.id])
        reopened.deletePlaylist(list)
        reopened.delete(moved)
    }

    func testBackupRoundTrip() async throws {
        let app = AppModel.shared
        let name = "yedek-\(UUID().uuidString.prefix(6)).mp3"
        _ = try place("v23.mp3", as: name)
        await app.library.scanMusicFolder()
        let song = try XCTUnwrap(app.library.tracks.first { $0.fileName == name })
        let cover = try Data(contentsOf: fixture("kapak.jpg"))
        app.library.setArtwork(for: song, imageData: cover)
        app.library.toggleFavorite(song)
        app.library.recordPlay(song.id)
        let timed = "[00:01.00]Bir\n[00:02.00]İki"
        LyricsStore.store(timed, trackID: song.id)
        LyricOffsets.set(1.5, for: song.id)
        app.history.record(PlayEvent(id: song.id, seconds: 123, completed: true))
        let listName = "Yedek \(UUID())"
        let list = try XCTUnwrap(app.library.createPlaylist(named: listName, trackIDs: [song.id]))
        app.library.setCover(cover, for: list)
        let smart = SmartPlaylist(name: "Akıllı")
        app.smartLists.save(smart)
        app.player.equalizer.mergeOverrides([song.id.uuidString: TrackEqualizer(isEnabled: true, bands: [EQBand(gain: 4)])])
        let url = try await BackupService.make(app)

        // Her şey silinir, şarkı yeni telefondaymış gibi baştan eklenir.
        app.library.deletePlaylist(try XCTUnwrap(app.library.playlists.first { $0.id == list.id }))
        app.library.delete(song)
        app.smartLists.delete(smart)
        _ = try place("v23.mp3", as: name)
        await app.library.scanMusicFolder()
        let fresh = try XCTUnwrap(app.library.tracks.first { $0.fileName == name })
        XCTAssertNotEqual(fresh.id, song.id)
        await BackupService.restore(app, from: url)
        print("MGLOG yedek", app.library.errorMessage ?? "-")
        app.library.errorMessage = nil

        let back = try XCTUnwrap(app.library.track(fresh.id))
        XCTAssertTrue(back.isFavorite)
        XCTAssertEqual(back.playCount, 1)
        XCTAssertTrue(back.hasArtwork)
        XCTAssertNotNil(ArtworkCache.image(for: back))
        XCTAssertEqual(LyricsStore.raw(for: back), timed)
        XCTAssertEqual(LyricsStore.load(for: back).lines.first?.time, 2.5)
        XCTAssertTrue(app.history.entries.contains { $0.id == back.id && $0.seconds == 123 })
        let restored = try XCTUnwrap(app.library.playlists.first { $0.name == listName })
        XCTAssertEqual(restored.trackIDs, [back.id])
        XCTAssertNotNil(PlaylistCovers.image(restored))
        XCTAssertTrue(app.smartLists.lists.contains { $0.id == smart.id })
        XCTAssertEqual(app.player.equalizer.overrides[back.id.uuidString]?.bands.first?.gain, 4)
        app.library.deletePlaylist(restored)
        app.library.delete(back)
        app.smartLists.delete(smart)

        // Eski sürümün yedeği de açılmalı
        struct Old: Codable { var tracks: [Track]; var playlists: [Playlist] }
        let old = try JSONEncoder().encode(Old(tracks: [song], playlists: []))
        XCTAssertEqual(try JSONDecoder().decode(FullBackup.self, from: old).tracks.count, 1)
    }

    func testBatchEditWritesFiles() async throws {
        let library = LibraryStore()
        for n in 1...3 { _ = try place(n == 2 ? "normal.m4a" : "v23.mp3", as: "toplu-\(n)." + (n == 2 ? "m4a" : "mp3")) }
        await library.scanMusicFolder()
        let songs = library.tracks.filter { $0.fileName.hasPrefix("toplu-") }
        XCTAssertEqual(songs.count, 3)
        let failed = await library.batchEdit(songs.map(\.id), .init(album: "Ortak Albüm", genre: "Rock")) { _ in }
        XCTAssertEqual(failed, 0)
        for song in songs {
            let tag = try XCTUnwrap(TagIO.read(song.fileURL))
            XCTAssertEqual(tag.album, "Ortak Albüm")
            XCTAssertEqual(tag.genre, "Rock")
            XCTAssertEqual(tag.title, song.title)
            library.delete(song)
        }
    }

    func testM3UAndSmartLists() {
        let library = LibraryStore()
        let saved = library.tracks
        defer { library.tracks = saved }
        var a = track("Işık", artist: "Şebnem", file: "Klasör/Işık.mp3"), b = track("Yol", file: "yol.flac"), c = track("Eski")
        a.isFavorite = true; a.year = "1998"; a.playCount = 9; a.lastPlayedAt = Date().addingTimeInterval(-40 * 86400)
        b.year = "2015"; b.genre = "Rock"; b.playCount = 2; b.lastPlayedAt = Date()
        c.addedAt = Date().addingTimeInterval(-90 * 86400)
        library.tracks = [a, b, c]
        let text = "\u{FEFF}#EXTM3U\r\n#PLAYLIST:Yolculuk\r\nC:\\Müzik\\I%C5%9F%C4%B1k.mp3\r\n#EXTINF:200,Biri - Yol\r\nbaska/ad.mp3\r\nyok.mp3\r\n"
        let result = library.matchM3U(text)
        XCTAssertEqual(result.name, "Yolculuk")
        XCTAssertEqual(result.ids, [a.id, b.id])
        XCTAssertEqual(result.total, 3)

        func names(_ all: Bool, _ rules: SmartRule...) -> Set<String> {
            Set(SmartPlaylist(rules: rules, matchAll: all).tracks(from: library.tracks, analysis: [:]).map(\.title))
        }
        XCTAssertEqual(names(true, SmartRule(field: .favorite), SmartRule(field: .notPlayedDays, number: 30)), ["Işık"])
        XCTAssertEqual(names(false, SmartRule(field: .genre, text: "rOck"), SmartRule(field: .neverPlayed)), ["Yol", "Eski"])
        XCTAssertEqual(names(true, SmartRule(field: .artist, text: "sebnem")), ["Işık"])
        XCTAssertEqual(names(true, SmartRule(field: .yearTo, number: 1999)), ["Işık"])
        XCTAssertEqual(names(true, SmartRule(field: .addedDays, number: 30)), ["Işık", "Yol"])
        XCTAssertEqual(SmartPlaylist(rules: [SmartRule(field: .playsAtLeast, number: 1)], order: .mostPlayed, limit: 1).tracks(from: library.tracks, analysis: [:]).map(\.title), ["Işık"])
    }

    func testChapters() async throws {
        for name in ["bolum.m4b", "bolum.mp3"] {
            let chapters = await ChapterLoader.load(try fixture(name))
            XCTAssertEqual(chapters.map(\.title), ["Giriş", "Şafak", "Son Söz"], name)
            XCTAssertEqual(chapters.map(\.start), [0, 2, 4.5], name)
        }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4b")
        try FileManager.default.copyItem(at: fixture("bolum.m4b"), to: copy)
        try await TagWriter.write(TagValues(title: "Yeni", artist: "Yazar"), to: copy)
        let kept = await ChapterLoader.load(copy)
        XCTAssertEqual(kept.count, 3, "etiket yazınca bölümler kaybolmamalı")
    }

    func testQueueIsRemembered() async throws {
        let songs = (0..<4).map { track("Sıra \($0)") }
        for song in songs { _ = try place("v23.mp3", as: song.fileName) }
        let lookup = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        let first = AudioPlayerManager()
        first.resolve = { lookup[$0] }
        first.play(songs[0], in: [songs[0], songs[1]])
        first.addToQueue(songs[2])
        first.playNext(songs[3])
        first.persistState()
        first.stop()
        let second = AudioPlayerManager()
        second.resolve = { lookup[$0] }
        second.restore()
        XCTAssertEqual(second.currentTrack?.id, songs[0].id)
        XCTAssertEqual(second.userQueue.map(\.id), [songs[3].id, songs[2].id])
        second.stop()
        for song in songs { try? FileManager.default.removeItem(at: song.fileURL) }
    }

    func testTrackEqualizer() {
        let model = EqualizerModel()
        let a = UUID(), b = UUID()
        model.activate(a)
        let global = model.bands
        model.setTrackSpecific(true)
        model.bands = [EQBand(gain: 7)]
        model.activate(b)
        XCTAssertFalse(model.isTrackSpecific)
        XCTAssertEqual(model.bands, global)
        let again = EqualizerModel()
        again.activate(a)
        XCTAssertTrue(again.isTrackSpecific)
        XCTAssertEqual(again.bands.first?.gain, 7)
        again.setTrackSpecific(false)
        XCTAssertEqual(again.bands, global)
    }

    func testRecap() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        func day(_ m: Int, _ d: Int, _ h: Int, year: Int = 2026) -> Date { calendar.date(from: DateComponents(year: year, month: m, day: d, hour: h))! }
        let a = track("A", artist: "X"), b = track("B", artist: "Y")
        let entries = [HistoryEntry(id: a.id, date: day(3, 1, 21), seconds: 200, completed: true), HistoryEntry(id: a.id, date: day(3, 2, 21), seconds: 200, completed: true),
                       HistoryEntry(id: b.id, date: day(3, 3, 9), seconds: 100, completed: true), HistoryEntry(id: b.id, date: day(5, 9, 9, year: 2025), seconds: 999, completed: true)]
        let recap = YearRecap(year: 2026, entries: entries, tracks: [a, b], analysis: [:], calendar: calendar)
        XCTAssertEqual(recap.seconds, 500)
        XCTAssertEqual(recap.songs.map(\.title), ["A", "B"])
        XCTAssertEqual(recap.topMonth, 3)
        XCTAssertEqual(recap.topHour, 21)
        XCTAssertEqual(recap.longestStreak, 3)
        XCTAssertEqual(YearRecap.years(entries, calendar: calendar), [2026, 2025])
        XCTAssertEqual(LyricsEmbedder.embeddedText("[00:01.00]Bir\n[00:05.00]İki", offset: -1.5), "[00:00.00]Bir\n[00:03.50]İki")
    }

    // MARK: Wi-Fi

    private func http(_ port: UInt16, _ head: String, _ body: Data = Data()) async -> String {
        await withCheckedContinuation { done in
            let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            var answer = Data(), finished = false
            func finish() { if !finished { finished = true; c.cancel(); done.resume(returning: String(decoding: answer, as: UTF8.self)) } }
            func read() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, end, error in
                    if let data { answer.append(data) }
                    if end || error != nil { finish() } else { read() }
                }
            }
            c.start(queue: DispatchQueue(label: "test"))
            c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in })
            read()
        }
    }

    func testWiFiTransfer() async throws {
        let server = WiFiServer()
        var names: [String] = [], sizes: [Int] = []
        server.onFile = { url in
            names.append(url.lastPathComponent)
            sizes.append((try? Data(contentsOf: url).count) ?? 0)
            return nil
        }
        server.start(port: 8123)
        for _ in 0..<100 { if case .running = server.state { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        print("MGLOG wifi", server.state)
        let port = try XCTUnwrap(server.port)
        let page = await http(port, "GET / HTTP/1.1\r\nHost: x\r\n\r\n")
        XCTAssertTrue(page.contains("200 OK") && page.contains("Şarkıları buraya bırak"))
        let song = try Data(contentsOf: fixture("ses.wav"))
        func put(_ code: String, _ name: String) -> String {
            "PUT /dosya HTTP/1.1\r\nHost: x\r\nX-Kod: \(code)\r\nX-Ad: \(name)\r\nContent-Length: \(song.count)\r\n\r\n"
        }
        let denied = await http(port, put("yanlis", "a.wav"), song)
        XCTAssertFalse(denied.contains("200 OK"))
        XCTAssertTrue(names.isEmpty)
        let ok = await http(port, put(server.code, "..%2F..%2F%C5%9Eark%C4%B1%20bir.wav"), song)
        XCTAssertTrue(ok.contains("200 OK"), ok)
        XCTAssertEqual(names, ["Şarkı bir.wav"])
        XCTAssertEqual(sizes, [song.count])
        let wrongType = await http(port, put(server.code, "kotu.exe"), song)
        XCTAssertFalse(wrongType.contains("200 OK"))
        for _ in 0..<10 { _ = await http(port, "GET /kod HTTP/1.1\r\nX-Kod: 1\r\n\r\n") }
        guard case .failed = server.state else { return XCTFail("yanlış kod sınırı çalışmadı: \(server.state)") }
        server.stop()
    }

    func testSiriPicksWhatWasAsked() {
        let library = LibraryStore()
        let savedTracks = library.tracks, savedLists = library.playlists
        defer { library.tracks = savedTracks; library.playlists = savedLists }
        var a = track("Kuzu Kuzu", artist: "Tarkan"), b = track("Şımarık", artist: "Tarkan"), c = track("Don't Stop", artist: "Işın Karaca")
        a.album = "Karma"; a.genre = "Pop"; b.album = "Ölürüm Sana"; c.album = "Diğer"; c.isFavorite = true
        library.tracks = [a, b, c]
        let list = Playlist(id: UUID(), name: "Yol Müzikleri", trackIDs: [c.id, a.id], createdAt: Date(), coverStamp: nil)
        library.playlists = [list]
        let picker = SiriPicker(library: library, smartLists: [], search: SearchIndex(), analysis: [:])

        XCTAssertEqual(picker.pick(SiriRequest(name: "tarkan")), .artist("Tarkan"))
        XCTAssertEqual(picker.pick(SiriRequest(artist: "Tarkan'dan")), .artist("Tarkan"))
        XCTAssertEqual(picker.pick(SiriRequest(name: "simarik", artist: "Tarkan")), .song(b.id))
        XCTAssertEqual(picker.pick(SiriRequest(kind: .song, name: "Don’t Stop")), .song(c.id))
        XCTAssertEqual(picker.pick(SiriRequest(name: "yol müzikleri")), .playlist(list.id))
        XCTAssertEqual(picker.pick(SiriRequest(kind: .album, name: "karma")), .album("Karma"))
        XCTAssertEqual(picker.pick(SiriRequest(name: "karma")), .album("Karma"))
        XCTAssertEqual(picker.pick(SiriRequest(genres: ["pop"])), .genre("Pop"))
        XCTAssertEqual(picker.pick(SiriRequest(name: "favorilerimi")), .favorites)
        XCTAssertEqual(picker.pick(SiriRequest()), .library)
        XCTAssertNil(picker.pick(SiriRequest(name: "olmayan bir şey")))
        XCTAssertEqual(picker.tracks(.playlist(list.id)).map(\.id), [c.id, a.id])
        for pick in [SiriPick.song(a.id), .playlist(list.id), .artist("A: B"), .mood(.sad), .favorites, .library] {
            XCTAssertEqual(SiriPick(id: pick.id), pick)
        }
    }
}
