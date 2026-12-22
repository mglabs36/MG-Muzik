import XCTest
import AVFoundation
@testable import MGMuzik

final class TagTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let bundle = Bundle(for: Self.self)
        let source = try XCTUnwrap(bundle.url(forResource: "Fixtures/" + name, withExtension: nil))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    private func samples(_ url: URL) throws -> (Int64, [Float]) {
        let file = try AVAudioFile(forReading: AudioAlias.url(for: url))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return (file.length, Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))))
    }

    private func systemTitle(_ url: URL) async throws -> String? {
        for item in try await AVURLAsset(url: AudioAlias.url(for: url)).load(.commonMetadata) where item.commonKey == .commonKeyTitle {
            return try await item.load(.stringValue)
        }
        return nil
    }

    /// Her biçimde: bilgiler dosyaya yazılıyor, sistem okuyabiliyor ve ses bire bir aynı kalıyor.
    func testWritesEveryFormat() async throws {
        let cover = try Data(contentsOf: fixture("kapak.jpg"))
        let names = ["v23.mp3", "v24.mp3", "bare.mp3", "normal.m4a", "faststart.m4a", "fragmented.m4a", "gercekte_m4a.mp3",
                     "ses.flac", "ses.wav", "ses.aiff", "ses.aac"]
        for name in names {
            let url = try fixture(name)
            let before = try samples(url)
            let systemReads = try await systemTitle(url) != nil
            let values = TagValues(title: "Acının İlacı", artist: "Adamlar Şğüöç", album: "Rüyalarda Buruşmuşum", genre: "Alternatif",
                                   year: "2014", trackNumber: "3/12", artwork: cover)
            for round in 1...2 {
                do { try await TagWriter.write(values, to: url) } catch { XCTFail("\(name) tur \(round): \(error.localizedDescription)"); continue }
            }
            var back = try XCTUnwrap(TagIO.read(url), name)
            XCTAssertEqual(back.artwork, cover, name)
            back.artwork = cover
            XCTAssertEqual(back, values, name)

            let after = try samples(url)
            XCTAssertEqual(before.0, after.0, name)
            XCTAssertEqual(before.1, after.1, name)

            // Başka uygulamaların kullandığı sistem okuyucusu da aynı başlığı görmeli.
            let title = try await systemTitle(url)
            print("MGLOG sistem başlığı", name, title ?? "-", "önce okunuyor muydu:", systemReads)
            if systemReads { XCTAssertEqual(title, "Acının İlacı", name) }
            // Bağımsız bir araçla (ffprobe) da denetlenebilsin diye dışarı kopyalanır.
            let out = URL(fileURLWithPath: "/tmp/mgtag/" + name)
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: out)
            try? FileManager.default.copyItem(at: url, to: out)
        }
    }

    /// Söz gömme: söz yazılıyor, diğer etiketler ve ses değişmiyor, ikinci yazma ve silme çalışıyor.
    func testEmbedsLyrics() async throws {
        let text = "Şu dağların ardı\nİçimde bir ışık\n\nÇok güzel öğle"
        let cover = try Data(contentsOf: fixture("kapak.jpg"))
        for name in ["v23.mp3", "v24.mp3", "bare.mp3", "normal.m4a", "faststart.m4a", "fragmented.m4a", "gercekte_m4a.mp3",
                     "ses.flac", "ses.wav", "ses.aiff", "ses.aac"] {
            let url = try fixture(name)
            let tags = TagValues(title: "Ad", artist: "Sanatçı", album: "Albüm", genre: "Pop", year: "2001", trackNumber: "2", artwork: cover)
            try await TagWriter.write(tags, to: url)
            let before = try samples(url)
            for words in ["eski söz", text] {
                try await TagWriter.write(TagValues(lyrics: words, onlyLyrics: true), to: url)
                var expected = tags
                expected.lyrics = words
                XCTAssertEqual(TagIO.read(url), expected, name)
            }
            // Etiket kaydı gömülü sözü silmemeli; aynı anda gelen iki yazma birbirini ezmemeli.
            var renamed = tags
            renamed.title = "Yeni Ad"
            let edit = renamed
            async let first: Void = TagWriter.write(edit, to: url)
            async let second: Void = TagWriter.write(TagValues(lyrics: text + "\nson", onlyLyrics: true), to: url)
            _ = try await (first, second)
            renamed.lyrics = text + "\nson"
            XCTAssertEqual(TagIO.read(url), renamed, name)
            let after = try samples(url)
            XCTAssertEqual(before.0, after.0, name)
            XCTAssertEqual(before.1, after.1, name)
            let system = try? await AVURLAsset(url: AudioAlias.url(for: url)).load(.lyrics)
            print("MGLOG sistem sözü", name, (system ?? nil)?.count ?? 0, "beklenen", (text + "\nson").count)
            let out = URL(fileURLWithPath: "/tmp/mgtag/soz-" + name)
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: out)
            try? FileManager.default.copyItem(at: url, to: out)
            try await TagWriter.write(TagValues(lyrics: "", onlyLyrics: true), to: url)
            XCTAssertNil(TagIO.read(url)?.lyrics, name)
        }
        XCTAssertEqual(LyricsEmbedder.embeddedText("[ti:x]\n[00:12.50]Bir\n[01:15.07]<01:15.10>İki"), "[00:12.50]Bir\n[01:15.07]İki")
        XCTAssertEqual(LyricsEmbedder.embeddedText("\nBir\nİki\n"), "Bir\nİki")
        XCTAssertEqual(LyricsEmbedder.plainText("[ti:x]\n[00:12.50]Bir\n[00:15.00]İki"), "Bir\nİki")
    }

    /// Süreli söz dosyaya süreleriyle girer, geri okununca akmaya devam eder; düz söz eldeki süreleri silmez.
    func testEmbedsTimedLyrics() async throws {
        Storage.prepare()
        for name in ["v23.mp3", "normal.m4a", "ses.flac", "ses.wav"] {
            let file = "soz-" + UUID().uuidString + "-" + name
            try FileManager.default.moveItem(at: fixture(name), to: Storage.musicDirectory.appendingPathComponent(file))
            let track = Track(id: UUID(), title: "Ad", artist: "Biri", album: "", fileName: file, duration: 6, hasArtwork: false, isFavorite: false,
                              addedAt: Date(), playCount: 0, lastPlayedAt: nil, listenedSeconds: 0)
            let before = try samples(track.fileURL)
            func step(_ raw: String, _ outcome: LyricsEmbedder.Outcome, _ expected: String) async {
                LyricsStore.store(raw, trackID: track.id)
                let got = await LyricsEmbedder.embed(track)
                XCTAssertEqual(got, outcome, name)
                XCTAssertEqual(TagIO.read(track.fileURL)?.lyrics, expected, name)
            }
            let timed = "[00:01.00]Şu dağlar\n[00:02.50]Işık"
            await step("Şu dağlar\nIşık", .written, "Şu dağlar\nIşık")
            await step(timed, .written, timed)
            await step(timed, .already, timed)
            await step("Şu dağlar\nIşık", .already, timed)
            XCTAssertTrue(LyricsStore.parse(TagIO.read(track.fileURL)?.lyrics ?? "").isSynced)
            let after = try samples(track.fileURL)
            XCTAssertEqual(before.1, after.1, name)
            LyricsStore.store("", trackID: track.id)
            try? FileManager.default.removeItem(at: track.fileURL)
        }
    }

    func testClearingFieldsAndArtwork() async throws {
        let url = try fixture("normal.m4a")
        let cover = try Data(contentsOf: fixture("kapak.jpg"))
        try await TagWriter.write(TagValues(title: "A", artist: "B", album: "C", genre: "D", year: "2000", trackNumber: "1", artwork: cover), to: url)
        try await TagWriter.write(TagValues(title: "A", removeArtwork: true), to: url)
        XCTAssertEqual(TagIO.read(url), TagValues(title: "A"))
    }

    func testCleanerAndPlanner() {
        XCTAssertEqual(TitleCleaner.queries(title: "Adamlar - Doldum (Official Video) [HD]", artist: "Adamlar").first, SongQuery(artist: "Adamlar", title: "Doldum"))
        XCTAssertEqual(TitleCleaner.queries(title: "İlkay AKKAYA - Zamanım Yok", artist: nil).first, SongQuery(artist: "İlkay AKKAYA", title: "Zamanım Yok"))
        XCTAssertEqual("IŞIK".searchKey, "ışık".searchKey)
        XCTAssertEqual(Romanizer.romanize("Привет"), "privet")
        XCTAssertNil(Romanizer.romanize("Şarkı söylüyor"))
        XCTAssertNotNil(Romanizer.romanize("夜に駆ける"))
    }
}
