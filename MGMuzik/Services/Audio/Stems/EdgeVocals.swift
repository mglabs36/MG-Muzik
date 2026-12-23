import Accelerate
import AVFoundation

/// Şarkının başında veya sonunda nerede söz olduğunu yapay zekâ modeliyle ölçer; geçişte sözler çakışmasın diye kullanılır.
enum EdgeVocals {
    /// Yarım saniyelik adımlarla söz yoğunluğu (0...1).
    static func measure(_ url: URL, tail: Bool, with separator: VocalSeparator) throws -> [Float] {
        let file = try AVAudioFile(forReading: url), format = file.processingFormat
        guard format.channelCount <= 2, format.commonFormat == .pcmFormatFloat32 else { throw StemSong.Problem.unreadable }
        let frames = min(Int(MixInfo.span * format.sampleRate), Int(file.length))
        if tail { file.framePosition = file.length - AVAudioFramePosition(frames) }
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { throw StemSong.Problem.unreadable }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(frames))
        guard let data = buffer.floatChannelData else { throw StemSong.Problem.unreadable }
        let ratio = VocalSeparator.rate / format.sampleRate, count = Int(Double(buffer.frameLength) * ratio)
        let sinc = Sinc(cutoff: min(1, ratio))
        let sides = (0..<2).map { c -> [Float] in
            let pad = [Float](repeating: 0, count: Sinc.half + 1)
            let x = pad + UnsafeBufferPointer(start: data[format.channelCount == 1 ? 0 : c], count: Int(buffer.frameLength)) + pad
            return sinc.read(x, start: Double(pad.count), step: 1 / ratio, count: count)
        }
        let step = Int(MixInfo.step * VocalSeparator.rate), slots = Int((Double(count) / Double(step)).rounded(.up))
        var voice = [Double](repeating: 0, count: slots), mix = voice
        var begin = 0
        while begin < count {
            let piece = sides.map { side -> [Float] in
                var out = [Float](repeating: 0, count: VocalSeparator.inputLength)
                let from = begin - VocalSeparator.lead
                for i in max(0, -from)..<min(out.count, count - from) { out[i] = side[from + i] }
                return out
            }
            let result = try autoreleasepool { try separator.run(piece[0], piece[1]) }
            for i in 0..<min(VocalSeparator.usable, count - begin) {
                let j = VocalSeparator.lead + i, slot = (begin + i) / step
                voice[slot] += Double(result.left[j] * result.left[j] + result.right[j] * result.right[j])
                mix[slot] += Double(piece[0][j] * piece[0][j] + piece[1][j] * piece[1][j])
            }
            begin += VocalSeparator.usable
        }
        // Fısıltı ve ayırmadan kalan sızıntı söz sayılmaz.
        let quiet = pow(10, -42.0 / 10) * Double(step) * 2
        return (0..<slots).map { i in
            guard voice[i] > quiet, mix[i] > 0 else { return 0 }
            return Float(min(1, max(0, ((voice[i] / mix[i]).squareRoot() - 0.15) / 0.3)))
        }
    }
}
