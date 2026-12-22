import SwiftUI
import UIKit

enum Theme {
    /// Kullanıcının seçtiği vurgu rengi.
    static var accent: Color {
        AppSettings.shared.tint
    }

    static var gradient: LinearGradient {
        LinearGradient(
            colors: [AppSettings.shared.tint, AppSettings.shared.secondaryTint],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension View {
    /// iOS 26'da Liquid Glass, eski sürümlerde buzlu cam.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

@MainActor
enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

extension Double {
    /// 3:25 veya 1:02:10 biçiminde süre.
    var clockString: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let total = Int(self)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "2 sa 15 dk" gibi uzun süre.
    var durationText: String {
        guard isFinite, self >= 60 else { return "0 dk" }
        let totalMinutes = Int(self) / 60
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return h > 0 ? "\(h) sa \(m) dk" : "\(m) dk"
    }
}

extension UIImage {
    /// Görseldeki en canlı baskın renk (24x24'e küçültüp ton kümelerine ayırarak).
    var vividColor: UIColor? {
        guard let cgImage else { return nil }
        let n = 24
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var weight = [CGFloat](repeating: 0, count: 12)
        var sum = [[CGFloat]](repeating: [0, 0, 0], count: 12)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = CGFloat(pixels[i]) / 255, g = CGFloat(pixels[i + 1]) / 255, b = CGFloat(pixels[i + 2]) / 255
            let top = max(r, g, b), low = min(r, g, b), d = top - low
            guard d > 0.08, top > 0.15 else { continue }
            var hue = top == r ? (g - b) / d : (top == g ? 2 + (b - r) / d : 4 + (r - g) / d)
            if hue < 0 { hue += 6 }
            let bin = min(11, Int(hue * 2)), w = d * top
            weight[bin] += w
            sum[bin][0] += r * w; sum[bin][1] += g * w; sum[bin][2] += b * w
        }
        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > 4 else { return nil }
        let w = weight[best]
        return UIColor(red: sum[best][0] / w, green: sum[best][1] / w, blue: sum[best][2] / w, alpha: 1)
    }

    /// Görselin ortalama rengi (1x1 piksele küçültülerek hesaplanır).
    var averageColor: UIColor? {
        guard let cgImage = cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn: Bool = pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: info
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        return UIColor(
            red: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: 1
        )
    }
}

extension UIColor {
    /// Koyu bir arka plan gradyanı için uygun hale getirilmiş renk.
    var playerTint: UIColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let saturation = s < 0.12 ? s : min(max(s, 0.35), 0.85)
        let brightness = min(max(b, 0.35), 0.6)
        return UIColor(hue: h, saturation: saturation, brightness: brightness, alpha: 1)
    }
}
