import Foundation
import AVFoundation
import AudioToolbox
import MediaToolbox

// MARK: - Hazır ayarlar

struct EQPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let gains: [Float]
}

enum EQ {
    static let frequencies: [Double] = [60, 230, 910, 3600, 14000]
    static let labels: [String] = ["60 Hz", "230 Hz", "910 Hz", "3,6 kHz", "14 kHz"]

    static let presets: [EQPreset] = [
        EQPreset(id: "flat", name: "Düz", gains: [0, 0, 0, 0, 0]),
        EQPreset(id: "bass", name: "Bas Artır", gains: [6, 4, 0, 0, 0]),
        EQPreset(id: "treble", name: "Tiz Artır", gains: [0, 0, 0, 3, 6]),
        EQPreset(id: "vocal", name: "Vokal", gains: [-2, -1, 3, 4, 1]),
        EQPreset(id: "rock", name: "Rock", gains: [5, 2, -1, 3, 5]),
        EQPreset(id: "pop", name: "Pop", gains: [-1, 2, 4, 2, -1]),
        EQPreset(id: "electronic", name: "Elektronik", gains: [5, 3, 0, 2, 4]),
        EQPreset(id: "classical", name: "Klasik", gains: [3, 2, -1, 2, 3])
    ]
}

// MARK: - Ayarların saklandığı model

final class EqualizerModel: ObservableObject {
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "mg.eq.enabled") }
    }

    @Published var gains: [Float] {
        didSet { UserDefaults.standard.set(gains.map { Double($0) }, forKey: "mg.eq.gains") }
    }

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: "mg.eq.enabled")
        if let saved = defaults.array(forKey: "mg.eq.gains") as? [Double],
           saved.count == EQ.frequencies.count {
            gains = saved.map { Float($0) }
        } else {
            gains = [0, 0, 0, 0, 0]
        }
    }

    /// Ekolayzer açık mı ve en az bir bant sıfırdan farklı mı?
    var isActive: Bool {
        isEnabled && gains.contains(where: { $0 != 0 })
    }

    var activePresetID: String? {
        EQ.presets.first(where: { $0.gains == gains })?.id
    }

    func apply(_ preset: EQPreset) {
        gains = preset.gains
    }

    func reset() {
        gains = [0, 0, 0, 0, 0]
    }
}

// MARK: - Ses işleme (biquad filtreleri)

final class EQProcessor {
    private let lock = NSLock()
    private var gains: [Float]
    private var sampleRate: Double = 44100
    private var channels: Int = 2
    private var interleaved = false
    private var isFloat = true
    /// Her bant için b0, b1, b2, a1, a2 (a0'a bölünmüş).
    private var coefficients: [[Double]] = []
    private var activeBands: [Bool] = []
    private var state: [Double] = []
    private var preGain: Double = 1.0

    init(gains: [Float]) {
        self.gains = gains
        rebuild()
    }

    func update(gains: [Float]) {
        lock.lock()
        self.gains = gains
        rebuild()
        lock.unlock()
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        lock.lock()
        defer { lock.unlock() }
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44100
        channels = max(1, Int(format.mChannelsPerFrame))
        isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        interleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        state = [Double](repeating: 0, count: channels * EQ.frequencies.count * 2)
        rebuild()
    }

    /// Kilit altında veya başlatma sırasında çağrılır.
    private func rebuild() {
        var list: [[Double]] = []
        var active: [Bool] = []
        let last = EQ.frequencies.count - 1
        for (index, frequency) in EQ.frequencies.enumerated() {
            let gain = index < gains.count ? Double(gains[index]) : 0
            let kind: Int = index == 0 ? 0 : (index == last ? 2 : 1)
            list.append(EQProcessor.biquad(kind: kind, frequency: frequency, gainDB: gain, sampleRate: sampleRate))
            active.append(abs(gain) > 0.01)
        }
        coefficients = list
        activeBands = active
        let maxBoost = max(0, gains.map { Double($0) }.max() ?? 0)
        preGain = pow(10.0, -maxBoost / 20.0)
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard isFloat, frames > 0, !coefficients.isEmpty else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(list)
        let bands = coefficients.count

        for (bufferIndex, buffer) in buffers.enumerated() {
            guard let raw = buffer.mData else { continue }
            let data = raw.assumingMemoryBound(to: Float.self)
            let channelsInBuffer = max(1, Int(buffer.mNumberChannels))
            let capacity = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let stride = interleaved ? channelsInBuffer : 1
            let count = min(frames, capacity / stride)

            for ch in 0..<(interleaved ? channelsInBuffer : 1) {
                let channelIndex = interleaved ? ch : bufferIndex
                if channelIndex >= channels { continue }
                for i in 0..<count {
                    let index = i * stride + (interleaved ? ch : 0)
                    var x = Double(data[index]) * preGain
                    for band in 0..<bands where activeBands[band] {
                        let c = coefficients[band]
                        let s = (channelIndex * bands + band) * 2
                        let y = c[0] * x + state[s]
                        state[s] = c[1] * x - c[3] * y + state[s + 1]
                        state[s + 1] = c[2] * x - c[4] * y
                        x = y
                    }
                    data[index] = Float(max(-1.0, min(1.0, x)))
                }
            }
        }
    }

    /// RBJ "Audio EQ Cookbook" biquad katsayıları. kind: 0 = alçak raf, 1 = zirve, 2 = yüksek raf.
    private static func biquad(kind: Int, frequency: Double, gainDB: Double, sampleRate: Double) -> [Double] {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW = cos(w0)
        let sinW = sin(w0)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0

        switch kind {
        case 0:
            let alpha = sinW / 2.0 * 2.0.squareRoot()
            let beta = 2.0 * a.squareRoot() * alpha
            b0 = a * ((a + 1) - (a - 1) * cosW + beta)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosW)
            b2 = a * ((a + 1) - (a - 1) * cosW - beta)
            a0 = (a + 1) + (a - 1) * cosW + beta
            a1 = -2 * ((a - 1) + (a + 1) * cosW)
            a2 = (a + 1) + (a - 1) * cosW - beta
        case 2:
            let alpha = sinW / 2.0 * 2.0.squareRoot()
            let beta = 2.0 * a.squareRoot() * alpha
            b0 = a * ((a + 1) + (a - 1) * cosW + beta)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosW)
            b2 = a * ((a + 1) + (a - 1) * cosW - beta)
            a0 = (a + 1) - (a - 1) * cosW + beta
            a1 = 2 * ((a - 1) - (a + 1) * cosW)
            a2 = (a + 1) - (a - 1) * cosW - beta
        default:
            let alpha = sinW / (2.0 * 1.0)
            b0 = 1 + alpha * a
            b1 = -2 * cosW
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosW
            a2 = 1 - alpha / a
        }

        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }
}

// MARK: - AVPlayer için ses işleme kancası (MTAudioProcessingTap)

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
    tapStorageOut.pointee = clientInfo
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, processingFormat in
    let processor = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    processor.prepare(processingFormat.pointee)
}

private let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }
    let processor = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    processor.process(bufferListInOut, frames: Int(numberFramesOut.pointee))
}

enum EQTap {
    /// Verilen varlığın ses kanalına ekolayzer kancasını bağlayan bir ses karışımı üretir.
    static func makeAudioMix(asset: AVAsset, processor: EQProcessor) async -> AVAudioMix? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = tracks.first else { return nil }

        let retained = Unmanaged.passRetained(processor)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: retained.toOpaque(),
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess
        )

        var tap: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tap
        )
        guard status == noErr, let created = tap else {
            retained.release()
            return nil
        }

        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = created.takeRetainedValue()
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}
