import Foundation
import AVFoundation
import Accelerate
import QuartzCore

/// Çalan sesin anlık görüntüsü (spektrum, dalga biçimi, seviye). Ses iş parçacığı yazar, ekran okur.
final class VisualizerFeed: @unchecked Sendable {
    struct Frame {
        var time: CFTimeInterval
        var bands: [Float]
        var wave: [Float]
        var level: Float
    }

    static let bandCount = 32
    static let waveCount = 256

    private let lock = NSLock()
    private var frames: [Frame] = []
    private let fft = PowerFFT(size: 2048)
    private var mags = [Float](repeating: 0, count: 1024)
    private var mono = [Float]()

    static let silent = Frame(time: 0, bands: [Float](repeating: 0, count: bandCount), wave: [Float](repeating: 0, count: waveCount), level: 0)

    func process(_ buffer: AVAudioPCMBuffer, latency: Double) {
        guard let data = buffer.floatChannelData, let fft else { return }
        let n = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        mono.append(contentsOf: UnsafeBufferPointer(start: data[0], count: n))
        if buffer.format.channelCount > 1 {
            let start = mono.count - n
            for i in 0..<n { mono[start + i] = (mono[start + i] + data[1][i]) / 2 }
        }
        let hop = max(256, Int(rate / 40))
        let now = CACurrentMediaTime() + latency
        var made: [Frame] = []
        var pos = 0
        while pos + 2048 <= mono.count {
            made.append(mono.withUnsafeBufferPointer { frame($0.baseAddress! + pos, rate, fft) })
            pos += hop
        }
        mono.removeFirst(min(pos, mono.count))
        for i in made.indices { made[i].time = now + Double(i * hop) / rate }

        lock.lock()
        frames.removeAll { $0.time < now - 1 }
        frames.append(contentsOf: made)
        lock.unlock()
    }

    private func frame(_ p: UnsafePointer<Float>, _ rate: Double, _ fft: PowerFFT) -> Frame {
        fft.magnitudes(p, &mags)
        var bands = [Float](repeating: 0, count: Self.bandCount)
        let top = min(16000.0, rate * 0.45)
        for b in 0..<Self.bandCount {
            let f0 = 40 * pow(top / 40, Double(b) / Double(Self.bandCount))
            let f1 = 40 * pow(top / 40, Double(b + 1) / Double(Self.bandCount))
            let a = max(1, Int(f0 * 2048 / rate)), z = min(1023, max(a, Int(f1 * 2048 / rate)))
            var peak: Float = 0
            for k in a...z { peak = max(peak, mags[k]) }
            let db = 20 * log10(peak + 1e-6) + Float(b) * 0.5
            bands[b] = min(1, max(0, (db + 62) / 56))
        }
        let step = 1024 / Self.waveCount
        let wave = (0..<Self.waveCount).map { p[$0 * step] }
        let level = bands[0..<8].reduce(0, +) / 8
        return Frame(time: 0, bands: bands, wave: wave, level: level)
    }

    /// Şu an hoparlörden çıkan sese en yakın kare.
    func current() -> Frame {
        lock.lock()
        defer { lock.unlock() }
        let now = CACurrentMediaTime()
        guard let frame = frames.last(where: { $0.time <= now }), now - frame.time < 0.4 else { return Self.silent }
        return frame
    }

    func reset() {
        lock.lock()
        frames.removeAll()
        lock.unlock()
    }
}
