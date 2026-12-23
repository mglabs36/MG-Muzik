import Accelerate

/// Pencereli sinc ile örnekleme hızı dönüşümü. Hazır dönüştürücülerin eklediği gecikme burada yoktur;
/// ayrılan vokalin özgün kayıttan çıkarılabilmesi için örneklerin tam üst üste gelmesi gerekir.
struct Sinc {
    static let half = 32
    private static let phases = 512
    private let table: [Float]

    /// `cutoff`: hedef hız daha düşükse hedef / kaynak, değilse 1.
    init(cutoff: Double) {
        let taps = Self.half * 2
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 { term *= (x / 2 / Double(k)) * (x / 2 / Double(k)); sum += term }
            return sum
        }
        let beta = 9.0, top = bessel(beta)
        var out: [Float] = []
        out.reserveCapacity((Self.phases + 1) * taps)
        for p in 0...Self.phases {
            let f = Double(p) / Double(Self.phases)
            var row = (0..<taps).map { m -> Double in
                let t = Double(m - Self.half + 1) - f, edge = t / Double(Self.half)
                guard abs(edge) < 1 else { return 0 }
                let x = .pi * t * cutoff
                return (abs(x) < 1e-9 ? 1 : sin(x) / x) * bessel(beta * (1 - edge * edge).squareRoot()) / top
            }
            let sum = row.reduce(0, +)
            for m in row.indices { row[m] /= sum }
            out += row.map(Float.init)
        }
        table = out
    }

    /// `input` içinde `start`tan başlayıp `step` aralıklarla `count` örnek okur. Kenarda `half` kadar pay bulunmalıdır.
    func read(_ input: [Float], start: Double, step: Double, count: Int) -> [Float] {
        let taps = Self.half * 2
        var out = [Float](repeating: 0, count: count)
        input.withUnsafeBufferPointer { x in
            table.withUnsafeBufferPointer { h in
                for n in 0..<count {
                    let at = start + Double(n) * step, whole = Int(at.rounded(.down)), first = whole - Self.half + 1
                    guard first >= 0, first + taps <= x.count else { continue }
                    let pos = (at - Double(whole)) * Double(Self.phases), p = min(Self.phases - 1, Int(pos)), mix = Float(pos - Double(p))
                    var a: Float = 0, b: Float = 0
                    vDSP_dotpr(x.baseAddress! + first, 1, h.baseAddress! + p * taps, 1, &a, vDSP_Length(taps))
                    vDSP_dotpr(x.baseAddress! + first, 1, h.baseAddress! + (p + 1) * taps, 1, &b, vDSP_Length(taps))
                    out[n] = a + (b - a) * mix
                }
            }
        }
        return out
    }
}
