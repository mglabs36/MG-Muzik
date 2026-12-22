import AVFoundation
import AudioToolbox

/// Stereo kaydın ortasında duran sesi (genelde vokal) kısar.
/// Ses bandında iki kanalın ortak kısmı çıkarılır; bas ve tizler olduğu gibi geçer.
final class VocalCutKernel {
    /// 0...1
    var amount: Float = 0

    private struct Filter {
        var b0: Float = 0, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1: Float = 0, z2: Float = 0

        init(cutoff: Double, rate: Double, highPass: Bool) {
            let w = 2 * Double.pi * min(cutoff, rate * 0.45) / rate, c = cos(w), alpha = sin(w) / (2 * 0.7071), a0 = 1 + alpha
            let edge = highPass ? (1 + c) : (1 - c)
            b0 = Float(edge / 2 / a0); b1 = Float((highPass ? -edge : edge) / a0); b2 = b0
            a1 = Float(-2 * c / a0); a2 = Float((1 - alpha) / a0)
        }

        @inline(__always)
        mutating func run(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private var highL, highR, lowL, lowR: Filter
    private var smooth: Float = 0

    init(rate: Double) {
        highL = Filter(cutoff: 160, rate: rate, highPass: true); highR = highL
        lowL = Filter(cutoff: 9000, rate: rate, highPass: false); lowR = lowL
    }

    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ count: Int) {
        let target = amount
        for i in 0..<count {
            smooth += (target - smooth) * 0.001
            let l = left[i], r = right[i], side = (l - r) * 0.5
            // İki kanala da aynı yönlü fark verilir ki tek hoparlörde ses kaybolmasın.
            left[i] = l - smooth * lowL.run(highL.run(l - side))
            right[i] = r - smooth * lowR.run(highR.run(r - side))
        }
    }
}

final class VocalCutUnit: AUAudioUnit {
    private(set) var kernel = VocalCutKernel(rate: 48000)
    private var inputs: AUAudioUnitBusArray!
    private var outputs: AUAudioUnitBusArray!
    private var scratch: [UnsafeMutablePointer<Float>] = []
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!

    private static let description = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: 0x766F636B /* vock */,
        componentManufacturer: 0x4D474C62 /* MGLb */, componentFlags: 0, componentFlagsMask: 0
    )
    private static let register: Void = AUAudioUnit.registerSubclass(VocalCutUnit.self, as: description, name: "MGLabs: Vokal", version: 1)

    static func makeNode() -> AVAudioUnitEffect {
        _ = register
        return AVAudioUnitEffect(audioComponentDescription: description)
    }

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: format)])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: format)])
        maximumFramesToRender = 4096
    }

    deinit { scratch.forEach { $0.deallocate() } }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var channelCapabilities: [NSNumber]? { [2, 2] }

    private var bypassed = false
    override var shouldBypassEffect: Bool {
        get { bypassed }
        set { bypassed = newValue; flags.pointee = newValue }
    }
    private let flags: UnsafeMutablePointer<Bool> = {
        let p = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        p.initialize(to: false)
        return p
    }()

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        scratch.forEach { $0.deallocate() }
        scratch = (0..<2).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: Int(maximumFramesToRender))
            p.initialize(repeating: 0, count: Int(maximumFramesToRender))
            return p
        }
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let kernel = kernel, flags = flags, scratch = scratch
        return { actionFlags, timestamp, frames, _, output, _, pull in
            guard let pull else { return kAudioUnitErr_NoConnection }
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            for i in 0..<buffers.count where buffers[i].mData == nil && i < scratch.count {
                buffers[i].mData = UnsafeMutableRawPointer(scratch[i])
            }
            var pullFlags = AudioUnitRenderActionFlags()
            let status = pull(&pullFlags, timestamp, frames, 0, output)
            guard status == noErr, !flags.pointee, buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return status }
            kernel.process(left, right, Int(frames))
            return noErr
        }
    }
}
