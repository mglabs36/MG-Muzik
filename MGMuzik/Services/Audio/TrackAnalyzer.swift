import Foundation
import AVFoundation
import Accelerate

/// Şarkıyı bir kez çözerek geçiş, ses eşitleme ve ruh hali için gereken ölçümleri yapar.
enum TrackAnalyzer {
    static let rate = 22050.0

    static func analyze(_ url: URL) async -> TrackAnalysis? {
        guard let samples = await decode(url), samples.count > Int(rate) else { return nil }
        return analyze(samples)
    }

    // MARK: Çözme

    private static func decode(_ url: URL) async -> [Float]? {
        let asset = AVURLAsset(url: AudioAlias.url(for: url))
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: rate
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var samples: [Float] = []
        while !Task.isCancelled, let buffer = output.copyNextSampleBuffer() {
            autoreleasepool {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
                let count = CMBlockBufferGetDataLength(block) / 4
                guard count > 0 else { return }
                let start = samples.count
                samples.append(contentsOf: repeatElement(0, count: count))
                samples.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: base + start * 4)
                    }
                }
            }
        }
        return reader.status == .completed ? samples : nil
    }

    // MARK: Ölçümler

    static func analyze(_ x: [Float]) -> TrackAnalysis {
        var out = TrackAnalysis()
        out.duration = Double(x.count) / rate
        var peak: Float = 0
        vDSP_maxmgv(x, 1, &peak, vDSP_Length(x.count))
        out.peak = peak > 0 ? 20 * log10(Double(peak)) : -90

        let powers = measureLoudness(x, &out)

        let spectral = spectrum(x)
        let tempo = estimateTempo(spectral.onsets, frameRate: spectral.frameRate)
        out.bpm = tempo
        if tempo > 0 {
            let n = spectral.onsets.count
            let window = min(n, Int(30 * spectral.frameRate))
            let startFrame = min(n - window, Int(out.audibleStart * spectral.frameRate))
            let endFrame = max(0, min(n, Int(out.audibleEnd * spectral.frameRate)) - window)
            out.firstBeat = beatPhase(spectral.onsets, from: startFrame, count: window, bpm: tempo, frameRate: spectral.frameRate)
            out.lastBeat = beatPhase(spectral.onsets, from: endFrame, count: window, bpm: tempo, frameRate: spectral.frameRate)
        }
        out.mix = mixInfo(out, powers: powers, onsets: spectral.onsets, bass: spectral.bass, frameRate: spectral.frameRate)
        let key = estimateKey(x)
        out.key = key.key
        out.isMinor = key.minor

        func unit(_ v: Double, _ low: Double, _ high: Double) -> Double { min(1, max(0, (v - low) / (high - low))) }
        let speed = tempo > 0 ? unit(tempo, 70, 145) : 0.4
        out.energy = 0.4 * unit(spectral.centroid, 700, 2600) + 0.3 * speed + 0.3 * unit(out.loudness, -22, -8)
        out.positivity = (out.key < 0 ? 0.5 : (out.isMinor ? 0.3 : 0.7)) * 0.7 + 0.3 * speed
        out.mood = Mood.estimate(energy: out.energy, positivity: out.positivity)
        return out
    }

    // MARK: Geçiş ölçümleri

    private static func mixInfo(_ info: TrackAnalysis, powers: [Double], onsets: [Float], bass: [Float], frameRate: Double) -> MixInfo {
        var out = MixInfo()
        let average = max(1e-9, powers.reduce(0, +) / Double(max(1, powers.count)))
        let group = Int(MixInfo.step * 10), slots = Int(MixInfo.span / MixInfo.step)
        func level(_ from: Int) -> Float {
            let part = powers[max(0, from)..<min(powers.count, max(0, from) + group)]
            guard !part.isEmpty else { return 0 }
            return Float(((part.reduce(0, +) / Double(part.count) / average).squareRoot() * 100).rounded() / 100)
        }
        out.head = stride(from: 0, to: min(powers.count, slots * group), by: group).map(level)
        // Son bölüm tam şarkının bitişinde biter.
        out.tail = stride(from: max(0, powers.count - slots * group), to: powers.count, by: group).map(level)
        guard info.bpm > 0 else { return out }
        let count = Int(24 * frameRate)
        guard onsets.count > count else { return out }
        let head = localBeat(onsets, bass, from: min(onsets.count - count, Int(info.audibleStart * frameRate)), count: count, bpm: info.bpm, frameRate: frameRate)
        let tail = localBeat(onsets, bass, from: max(0, min(onsets.count, Int(info.audibleEnd * frameRate)) - count), count: count, bpm: info.bpm, frameRate: frameRate)
        (out.headBPM, out.headClarity, out.firstBar) = head
        (out.tailBPM, out.tailClarity, out.lastBar) = tail
        return out
    }

    /// Bölümün kendi temposunu, ritmin belirginliğini ve ölçü başını bulur.
    private static func localBeat(_ onsets: [Float], _ bass: [Float], from: Int, count: Int, bpm: Double, frameRate: Double) -> (bpm: Double, clarity: Double, bar: Double) {
        // Vuruş yarım kare kayabilir; komşu karenin büyüğü alınır.
        func at(_ list: [Float], _ t: Double) -> Float {
            let i = from + Int(t)
            return i + 1 < min(list.count, from + count) ? max(list[i], list[i + 1]) : 0
        }
        var total: Float = 0
        for i in 0..<count { total += at(onsets, Double(i)) }
        let mean = max(1e-6, total / Float(count))
        var best = (score: Float(-1), bpm: bpm, phase: 0.0)
        for change in stride(from: -0.015, through: 0.015, by: 0.001) {
            let period = 60 * frameRate / (bpm * (1 + change))
            var phase = 0.0
            while phase < period {
                var score: Float = 0, n: Float = 0, t = phase
                while t < Double(count) - 1 { score += at(onsets, t); n += 1; t += period }
                if score / n > best.score { best = (score / n, bpm * (1 + change), phase) }
                phase += 1
            }
        }
        // Dört vuruştan basın en güçlü olduğu, ölçü başı sayılır.
        let period = 60 * frameRate / best.bpm
        let sums = (0..<4).map { shift -> Float in
            var sum: Float = 0, t = best.phase + Double(shift) * period
            while t < Double(count) - 1 { sum += at(bass, t); t += period * 4 }
            return sum
        }
        let shift = sums.indices.max { sums[$0] < sums[$1] } ?? 0
        return (best.bpm, Double(best.score / mean), (Double(from) + best.phase + Double(shift) * period + 0.5) / frameRate + 512 / rate)
    }

    /// ITU-R BS.1770 yöntemi: K ağırlığı, 400 ms bloklar, mutlak ve göreli eşik.
    private static func measureLoudness(_ x: [Float], _ out: inout TrackAnalysis) -> [Double] {
        let shelf = kShelf(), high = kHighPass()
        var s = [Double](repeating: 0, count: 4)
        let hop = Int(rate / 10)
        var weighted: [Double] = []
        var plain: [Double] = []
        x.withUnsafeBufferPointer { p in
            var i = 0
            while i < p.count {
                let end = min(p.count, i + hop)
                var kSum = 0.0, sum = 0.0
                for j in i..<end {
                    let v = Double(p[j])
                    sum += v * v
                    let a = shelf[0] * v + s[0]
                    s[0] = shelf[1] * v - shelf[3] * a + s[1]
                    s[1] = shelf[2] * v - shelf[4] * a
                    let b = high[0] * a + s[2]
                    s[2] = high[1] * a - high[3] * b + s[3]
                    s[3] = high[2] * a - high[4] * b
                    kSum += b * b
                }
                weighted.append(kSum / Double(end - i))
                plain.append(sum / Double(end - i))
                i = end
            }
        }
        // Tek kanala indirgenmiş ses için iki kanalın toplamına karşılık +3 dB.
        func lufs(_ power: Double) -> Double { power > 0 ? -0.691 + 10 * log10(power * 2) : -120 }
        var blocks: [Double] = []
        if weighted.count >= 4 {
            for i in 0...(weighted.count - 4) { blocks.append((weighted[i] + weighted[i + 1] + weighted[i + 2] + weighted[i + 3]) / 4) }
        } else {
            blocks = weighted
        }
        func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        let loud = blocks.filter { lufs($0) > -70 }
        let gate = lufs(mean(loud)) - 10
        out.loudness = max(-70, lufs(mean(loud.filter { lufs($0) > gate })))

        let average = mean(plain)
        let floor = max(1e-6, average * 0.0008)
        let step = Double(hop) / rate
        let first = plain.firstIndex { $0 > floor } ?? 0
        let last = plain.lastIndex { $0 > floor } ?? plain.count - 1
        out.audibleStart = first == 0 ? 0 : fine(x, around: first * hop, hop: hop, floor: floor, forward: true)
        out.audibleEnd = last == plain.count - 1 ? out.duration : fine(x, around: last * hop, hop: hop, floor: floor, forward: false)

        // 1,5 saniyelik ortalama, genel ortalamanın 8 dB altına inince "sönme" sayılır.
        let span = 15
        func smooth(_ i: Int) -> Double {
            let a = max(0, i - span / 2), b = min(plain.count, i + span / 2 + 1)
            return mean(Array(plain[a..<b]))
        }
        let limit = average * 0.16
        out.introEnd = Double((first...max(first, last)).first { smooth($0) > limit } ?? first) * step
        out.outroStart = min(out.audibleEnd, Double(((first...max(first, last)).last { smooth($0) > limit } ?? last) + 1) * step)
        return plain
    }

    /// Duyulabilir sınırı 100 ms'lik blok içinde ~3 ms hassasiyetle bulur.
    private static func fine(_ x: [Float], around: Int, hop: Int, floor: Double, forward: Bool) -> Double {
        let small = 64
        let steps = Array(stride(from: max(0, around - small), to: min(x.count, around + hop), by: small))
        for i in forward ? steps : steps.reversed() {
            var power: Float = 0
            let count = min(small, x.count - i)
            x.withUnsafeBufferPointer { vDSP_measqv($0.baseAddress! + i, 1, &power, vDSP_Length(count)) }
            if Double(power) > floor { return Double(forward ? i : i + count) / rate }
        }
        return Double(around) / rate
    }

    private static func kShelf() -> [Double] {
        let k = tan(Double.pi * 1681.974450955533 / rate)
        let q = 0.7071752369554196
        let vh = pow(10.0, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        return [(vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]
    }

    private static func kHighPass() -> [Double] {
        let k = tan(Double.pi * 38.13547087602444 / rate)
        let q = 0.5003270373238773
        let a0 = 1 + k / q + k * k
        return [1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]
    }

    // MARK: Spektrum, tempo, ton

    private static func spectrum(_ x: [Float]) -> (onsets: [Float], bass: [Float], frameRate: Double, centroid: Double) {
        let size = 1024, hop = 256
        guard let fft = PowerFFT(size: size), x.count > size else { return ([], [], rate / Double(hop), 1000) }
        var previous = [Float](repeating: 0, count: size / 2)
        var current = previous
        var onsets: [Float] = [], bass: [Float] = []
        onsets.reserveCapacity(x.count / hop)
        bass.reserveCapacity(x.count / hop)
        var weighted = 0.0, total = 0.0
        x.withUnsafeBufferPointer { p in
            var i = 0
            while i + size <= p.count {
                fft.magnitudes(p.baseAddress! + i, &current)
                var flux: Float = 0, low: Float = 0
                var top: Float = 0, sum: Float = 0
                for k in 1..<(size / 2) {
                    let m = current[k]
                    top += m * Float(k)
                    sum += m
                    let l = log1p(m * 100)
                    let d = l - previous[k]
                    if d > 0 { flux += d; if k < 8 { low += d } }
                    previous[k] = l
                }
                onsets.append(flux)
                bass.append(low)
                weighted += Double(top)
                total += Double(sum)
                i += hop
            }
        }
        // Yavaş değişen kısmı çıkar: yalnızca vuruşlar kalsın.
        let window = 40
        var running: Float = 0
        var flat = onsets
        for i in onsets.indices {
            running += onsets[i]
            if i >= window { running -= onsets[i - window] }
            flat[i] = max(0, onsets[i] - running / Float(min(i + 1, window)))
        }
        let centroid = total > 0 ? weighted / total * rate / Double(size) : 1000
        return (flat, bass, rate / Double(hop), centroid)
    }

    private static func estimateTempo(_ onsets: [Float], frameRate: Double) -> Double {
        guard onsets.count > Int(frameRate * 12) else { return 0 }
        let n = min(onsets.count, Int(frameRate * 120))
        let from = (onsets.count - n) / 2
        let part = Array(onsets[from..<(from + n)])
        func correlation(_ lag: Int) -> Double {
            var value: Float = 0
            part.withUnsafeBufferPointer { vDSP_dotpr($0.baseAddress!, 1, $0.baseAddress! + lag, 1, &value, vDSP_Length(n - lag)) }
            return Double(value) / Double(n - lag)
        }
        let zero = correlation(0)
        guard zero > 0 else { return 0 }
        var best = (score: 0.0, bpm: 0.0, raw: 0.0)
        for lag in Int(frameRate * 60 / 180)...Int(frameRate * 60 / 60) {
            let bpm = 60 * frameRate / Double(lag)
            let raw = correlation(lag) / zero
            let double = lag * 2 < n ? correlation(lag * 2) / zero : 0
            let octave = log2(bpm / 115)
            let score = (raw + 0.5 * double) * exp(-0.5 * pow(octave / 0.7, 2))
            if score > best.score { best = (score, bpm, raw) }
        }
        guard best.raw > 0.12 else { return 0 }
        // Uzun aralıkta tarayarak tempoyu inceltir.
        var refined = (score: -1.0, bpm: best.bpm)
        var bpm = best.bpm * 0.97
        while bpm <= best.bpm * 1.03 {
            let period = 60 * frameRate / bpm
            var score = 0.0
            for k in [8.0, 16.0, 32.0] {
                let lag = period * k
                let low = Int(lag)
                guard low + 1 < n / 2 else { continue }
                let f = lag - Double(low)
                score += correlation(low) * (1 - f) + correlation(low + 1) * f
            }
            if score > refined.score { refined = (score, bpm) }
            bpm += 0.02
        }
        return refined.bpm
    }

    /// Vuruş ızgarasının en iyi oturduğu ilk anı verir (sn).
    private static func beatPhase(_ onsets: [Float], from: Int, count: Int, bpm: Double, frameRate: Double) -> Double {
        let period = 60 * frameRate / bpm
        var best = (score: Float(-1), phase: 0.0)
        var phase = 0.0
        while phase < period {
            var score: Float = 0
            var t = phase
            while t < Double(count) - 1 {
                let i = from + Int(t.rounded())
                if i < onsets.count { score += onsets[i] }
                t += period
            }
            if score > best.score { best = (score, phase) }
            phase += 0.5
        }
        return (Double(from) + best.phase) / frameRate + 512 / rate
    }

    private static func estimateKey(_ x: [Float]) -> (key: Int, minor: Bool) {
        let size = 8192
        guard let fft = PowerFFT(size: size), x.count > size * 4 else { return (-1, false) }
        var chroma = [Double](repeating: 0, count: 12)
        var mags = [Float](repeating: 0, count: size / 2)
        var bins = [Int](repeating: -1, count: size / 2)
        for k in 1..<(size / 2) {
            let f = Double(k) * rate / Double(size)
            guard f > 80, f < 2000 else { continue }
            let note = Int((12 * log2(f / 440) + 69).rounded())
            bins[k] = ((note % 12) + 12) % 12
        }
        x.withUnsafeBufferPointer { p in
            var i = 0
            while i + size <= p.count {
                fft.magnitudes(p.baseAddress! + i, &mags)
                for k in 1..<(size / 2) where bins[k] >= 0 { chroma[bins[k]] += Double(mags[k]) }
                i += size * 2
            }
        }
        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        func correlation(_ profile: [Double], _ shift: Int) -> Double {
            let mp = profile.reduce(0, +) / 12, mc = chroma.reduce(0, +) / 12
            var a = 0.0, b = 0.0, c = 0.0
            for i in 0..<12 {
                let p = profile[i] - mp, q = chroma[(i + shift) % 12] - mc
                a += p * q; b += p * p; c += q * q
            }
            return b * c > 0 ? a / (b * c).squareRoot() : 0
        }
        var best = (score: 0.3, key: -1, minor: false)
        for shift in 0..<12 {
            let ma = correlation(major, shift), mi = correlation(minor, shift)
            if ma > best.score { best = (ma, shift, false) }
            if mi > best.score { best = (mi, shift, true) }
        }
        return (best.key, best.minor)
    }
}

/// Pencerelenmiş FFT genlikleri (vDSP).
final class PowerFFT {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var buffer: [Float]
    private var real: [Float]
    private var imag: [Float]

    init?(size: Int) {
        self.size = size
        log2n = vDSP_Length(size.trailingZeroBitCount)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        buffer = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imag = [Float](repeating: 0, count: size / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// `out` en az size/2 uzunluğunda olmalı.
    func magnitudes(_ x: UnsafePointer<Float>, _ out: inout [Float]) {
        let half = size / 2
        vDSP_vmul(x, 1, window, 1, &buffer, 1, vDSP_Length(size))
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                buffer.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &out, 1, vDSP_Length(half))
            }
        }
        var scale = 1 / Float(size)
        vDSP_vsmul(out, 1, &scale, &out, 1, vDSP_Length(half))
    }
}
