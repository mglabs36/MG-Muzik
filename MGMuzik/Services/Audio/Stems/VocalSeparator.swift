import Accelerate
import CoreML

/// Stereo sesi yapay zekâ modeliyle (MDX-Net) vokal ve müzik olarak ayırır. Tek seferde yaklaşık altı saniye işler.
final class VocalSeparator: @unchecked Sendable {
    enum Problem: Error { case missingModel, badOutput }

    static let rate = 44100.0
    static let hop = 1024
    static let slices = 256
    /// Modelin eğitildiği pencere boyu ve frekans dilimi sayısı.
    static let size = 7680
    static let bins = 3072
    /// Kenar etkisi atıldıktan sonra kullanılabilen örnek sayısı.
    static let usable = hop * (slices - 1) - size
    /// `run`a verilecek örnek sayısı: başta ve sonda birer pencere boyu pay.
    static let inputLength = hop * (slices - 1) + size
    static let lead = size

    private let model: MLModel
    private let forward: OpaquePointer
    private let inverse: OpaquePointer
    private let window: [Float]
    private let inputName: String
    private let outputName: String

    init() throws {
        guard let url = Bundle.main.url(forResource: "Ayirici", withExtension: "mlmodelc") else { throw Problem.missingModel }
        let config = MLModelConfiguration()
        #if targetEnvironment(simulator)
        config.computeUnits = .cpuOnly
        #else
        // Ekran kapalıyken ekran işlemcisi kullanılamaz; sinir motoru arka planda da çalışır.
        config.computeUnits = .cpuAndNeuralEngine
        #endif
        model = try MLModel(contentsOf: url, configuration: config)
        guard let input = model.modelDescription.inputDescriptionsByName.keys.first,
              let output = model.modelDescription.outputDescriptionsByName.keys.first,
              let f = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(Self.size), .FORWARD),
              let i = vDSP_DFT_zop_CreateSetup(f, vDSP_Length(Self.size), .INVERSE) else { throw Problem.missingModel }
        inputName = input
        outputName = output
        forward = f
        inverse = i
        window = (0..<Self.size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(Self.size))) }
    }

    deinit {
        vDSP_DFT_DestroySetup(forward)
        vDSP_DFT_DestroySetup(inverse)
    }

    /// `inputLength` uzunluğunda iki kanal alır, aynı uzunlukta vokal döndürür. Yalnızca `lead`ten sonraki `usable` örnek güvenilirdir.
    func run(_ left: [Float], _ right: [Float]) throws -> (left: [Float], right: [Float]) {
        precondition(left.count == Self.inputLength && right.count == Self.inputLength)
        let n = Self.size, bins = Self.bins, slices = Self.slices, plane = bins * slices
        let input = try MLMultiArray(shape: [1, 4, bins as NSNumber, slices as NSNumber], dataType: .float32)
        var frames = [Float](repeating: 0, count: plane * 4) // [parça][dilim][frekans]
        var re = [Float](repeating: 0, count: n), im = re, outRe = re, outIm = re

        frames.withUnsafeMutableBufferPointer { spec in
            for t in 0..<slices {
                left.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + t * Self.hop, 1, window, 1, &re, 1, vDSP_Length(n)) }
                right.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + t * Self.hop, 1, window, 1, &im, 1, vDSP_Length(n)) }
                // İki gerçek kanal tek karmaşık dönüşümle hesaplanır.
                vDSP_DFT_Execute(forward, re, im, &outRe, &outIm)
                outRe.withUnsafeBufferPointer { a in
                    outIm.withUnsafeBufferPointer { b in
                        let lr = spec.baseAddress! + t * bins, li = lr + plane, rr = li + plane, ri = rr + plane
                        // İlk üç dilim (duyulmayan çok alçak sesler) eğitimdeki gibi boş bırakılır.
                        for k in 3..<bins {
                            let m = n - k
                            lr[k] = (a[k] + a[m]) * 0.5
                            li[k] = (b[k] - b[m]) * 0.5
                            rr[k] = (b[k] + b[m]) * 0.5
                            ri[k] = (a[m] - a[k]) * 0.5
                        }
                    }
                }
            }
            let target = input.dataPointer.assumingMemoryBound(to: Float.self)
            for c in 0..<4 { vDSP_mtrans(spec.baseAddress! + c * plane, 1, target + c * plane, 1, vDSP_Length(bins), vDSP_Length(slices)) }
        }

        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: input)]))
        guard let output = result.featureValue(for: outputName)?.multiArrayValue, output.shape.map(\.intValue) == [1, 4, bins, slices],
              output.dataType == .float32 else { throw Problem.badOutput }
        let steps = output.strides.map(\.intValue)

        var l = [Float](repeating: 0, count: Self.inputLength), r = l, weight = l
        var square = [Float](repeating: 0, count: n)
        vDSP_vsq(window, 1, &square, 1, vDSP_Length(n))
        output.withUnsafeBufferPointer(ofType: Float.self) { data in
            let base = data.baseAddress!
            for t in 0..<slices {
                let lr = base + t * steps[3], li = lr + steps[1], rr = li + steps[1], ri = rr + steps[1], s = steps[2]
                vDSP_vclr(&re, 1, vDSP_Length(n))
                vDSP_vclr(&im, 1, vDSP_Length(n))
                re.withUnsafeMutableBufferPointer { a in
                    im.withUnsafeMutableBufferPointer { b in
                        for k in 3..<bins {
                            let x = k * s, m = n - k
                            a[k] = lr[x] - ri[x]
                            b[k] = li[x] + rr[x]
                            a[m] = lr[x] + ri[x]
                            b[m] = rr[x] - li[x]
                        }
                    }
                }
                vDSP_DFT_Execute(inverse, re, im, &outRe, &outIm)
                func add(_ part: [Float], _ total: inout [Float]) {
                    total.withUnsafeMutableBufferPointer { out in
                        let at = out.baseAddress! + t * Self.hop
                        vDSP_vma(part, 1, window, 1, at, 1, at, 1, vDSP_Length(n))
                    }
                }
                add(outRe, &l)
                add(outIm, &r)
                weight.withUnsafeMutableBufferPointer { out in
                    let at = out.baseAddress! + t * Self.hop
                    vDSP_vadd(square, 1, at, 1, at, 1, vDSP_Length(n))
                }
            }
        }
        // Pencerelerin toplamına bölünür; dönüşümün kendi çarpanı da burada kalkar.
        var scale = Float(n), floor: Float = 1e-3
        vDSP_vthr(weight, 1, &floor, &weight, 1, vDSP_Length(weight.count))
        vDSP_vsmul(weight, 1, &scale, &weight, 1, vDSP_Length(weight.count))
        vDSP_vdiv(weight, 1, l, 1, &l, 1, vDSP_Length(l.count))
        vDSP_vdiv(weight, 1, r, 1, &r, 1, vDSP_Length(r.count))
        return (l, r)
    }
}
