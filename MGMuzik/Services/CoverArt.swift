import SwiftUI
import UIKit

/// Kapağı olmayan şarkılar için addan türetilen renk ve harf. Aynı sanatçı hep aynı rengi alır.
enum CoverArt {
    struct Look {
        let letter: String
        let hue: Double
        var top: UIColor { UIColor(hue: hue, saturation: 0.62, brightness: 0.86, alpha: 1) }
        var bottom: UIColor { UIColor(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.78, brightness: 0.5, alpha: 1) }
    }

    static func look(for track: Track) -> Look { look(track.hasKnownArtist ? track.artist : track.title) }

    static func look(_ name: String) -> Look {
        // Swift'in kendi özeti her açılışta değiştiği için sabit bir özet (FNV-1a) kullanılır.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in name.searchKey.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let first = name.first { $0.isLetter || $0.isNumber }
        return Look(letter: first.map { String($0).uppercased(with: Locale(identifier: "tr_TR")) } ?? "♪", hue: Double(hash % 24) / 24)
    }

    /// Kilit ekranı ve widget gibi resim isteyen yerler için.
    static func image(for track: Track, side: CGFloat = 600) -> UIImage {
        let look = look(for: track), size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [look.top.cgColor, look.bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
            }
            let base = UIFont.systemFont(ofSize: side * 0.5, weight: .bold)
            let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: side * 0.5) } ?? base
            let text = NSAttributedString(string: look.letter, attributes: [.font: font, .foregroundColor: UIColor.white.withAlphaComponent(0.92)])
            let box = text.size()
            text.draw(at: CGPoint(x: (side - box.width) / 2, y: (side - box.height) / 2))
        }
    }
}

struct LetterCover: View {
    let look: CoverArt.Look

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Color(look.top), Color(look.bottom)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(look.letter)
                    .font(.system(size: geo.size.width * 0.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
        }
    }
}
