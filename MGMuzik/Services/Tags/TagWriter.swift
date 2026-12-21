import Foundation
import AVFoundation

/// Bilgileri ses dosyasının kendisine yazar: önce geçici kopya, doğrulama, sonra tek adımda değiştirme.
enum TagWriter {
    static func write(_ values: TagValues, to url: URL) async throws {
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
        guard let back = TagIO.read(new), back.title == values.title, back.artist == values.artist, back.album == values.album else {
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
