import Foundation
import AVFoundation

/// Bilgileri ses dosyasının kendisine yazar: önce geçici kopya, doğrulama, sonra tek adımda değiştirme.
enum TagWriter {
    /// Yazmalar sırayla yapılır: etiket kaydı ile söz gömme aynı dosyada birbirini ezmesin.
    private actor Line {
        private var last: Task<Void, Never>?

        func run(_ work: @escaping @Sendable () async throws -> Void) async throws {
            let previous = last
            let task = Task<Void, Error> {
                await previous?.value
                try await work()
            }
            last = Task { _ = try? await task.value }
            try await task.value
        }
    }

    private static let line = Line()

    static func write(_ values: TagValues, to url: URL) async throws {
        try await line.run { try await writeNow(values, to: url) }
    }

    private static func writeNow(_ values: TagValues, to url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("mg-tag-\(UUID().uuidString).\(url.pathExtension)")
            defer { try? FileManager.default.removeItem(at: temp) }
            try TagIO.rewrite(source: url, destination: temp, values: values)
            try await validate(temp, against: url, values: values)
            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } catch {
                throw TagWriteError.failed("Dosya değiştirilemedi.")
            }
        }.value
    }

    private static func validate(_ new: URL, against old: URL, values: TagValues) async throws {
        // Yalnızca söz yazılırken diğer bilgilerin aynen kaldığı da denetlenir.
        let expected = values.onlyLyrics ? (TagIO.read(old) ?? TagValues()) : values
        guard let back = TagIO.read(new), back.title == expected.title, back.artist == expected.artist, back.album == expected.album,
              values.lyrics == nil || (back.lyrics ?? "") == values.lyrics else {
            throw TagWriteError.failed("Yazılan bilgiler geri okunamadı; orijinal korundu.")
        }
        let before = await probe(old)
        let after = await probe(new)
        // Orijinali de açılamayan dosyada karşılaştırma yapılamaz; yazma ses verisine dokunmadığı için devam edilir.
        guard before.playable else { return }
        guard after.playable else {
            throw TagWriteError.failed("Yazılan dosya doğrulanamadı; orijinal korundu.")
        }
        if before.seconds > 0, abs(before.seconds - after.seconds) > max(2, before.seconds * 0.02) {
            throw TagWriteError.failed("Yazılan dosyanın süresi tutmadı; orijinal korundu.")
        }
    }

    private static func probe(_ original: URL) async -> (playable: Bool, seconds: Double) {
        let url = AudioAlias.url(for: original)
        if let file = try? AVAudioFile(forReading: url), file.length > 0 {
            return (true, Double(file.length) / file.processingFormat.sampleRate)
        }
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true else { return (false, 0) }
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        return (true, seconds.isFinite ? seconds : 0)
    }
}
