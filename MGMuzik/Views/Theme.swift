import SwiftUI
import UIKit

enum Theme {
    static let accent = Color(red: 0.49, green: 0.30, blue: 0.98)

    static let gradient = LinearGradient(
        colors: [
            Color(red: 0.36, green: 0.22, blue: 0.90),
            Color(red: 0.89, green: 0.25, blue: 0.65)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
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
}

extension UIImage {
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
