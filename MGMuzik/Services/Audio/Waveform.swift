import AVFoundation

/// İlerleme çubuğunda gösterilen dalga formu. Dosyanın tamamı çözülmez, eşit aralıklı kısa kesitler ölçülür.
enum Waveform {
    static let barCount = 90
    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Waveforms", isDirectory: true)
    }

    static func load(_ track: Track) async -> [Float] {
        let source = track.fileURL, cached = folder.appendingPathComponent(track.id.uuidString)
        return await Task.detached(priority: .userInitiated) {
            if let data = try? Data(contentsOf: cached), data.count == barCount { return data.map { Float($0) / 255 } }
            guard let bars = measure(AudioAlias.url(for: source)) else { return [] }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(bars.map { UInt8($0 * 255) }).write(to: cached, options: .atomic)
            return bars
        }.value
    }

    static func measure(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 8192 else { return nil }
        let window: AVAudioFrameCount = 2048, reads = 2
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: window) else { return nil }
        var bars = [Float](repeating: 0, count: barCount)
        let last = file.length - AVAudioFramePosition(window)
        for i in 0..<(barCount * reads) {
            if Task.isCancelled { return nil }
            file.framePosition = last * AVAudioFramePosition(i) / AVAudioFramePosition(barCount * reads)
            guard (try? file.read(into: buffer, frameCount: window)) != nil, let data = buffer.floatChannelData else { continue }
            var sum: Float = 0
            for n in 0..<Int(buffer.frameLength) { sum += data[0][n] * data[0][n] }
            bars[i / reads] += sqrt(sum / Float(max(1, buffer.frameLength))) / Float(reads)
        }
        guard let top = bars.max(), top > 0.0001 else { return nil }
        // Kareye alma, sıkıştırılmış şarkılarda da iniş çıkışların görünmesini sağlar.
        return bars.map { min(1, max(0.08, pow($0 / top, 1.6))) }
    }
}
