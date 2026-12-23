import UIKit

enum ArtworkCache {
    private static let cache = NSCache<NSUUID, UIImage>()
    private static let tintCache = NSCache<NSUUID, UIColor>()
    private static let accentCache = NSCache<NSUUID, UIColor>()

    static func image(for track: Track) -> UIImage? {
        guard track.hasArtwork else { return nil }
        let key = track.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: track.artworkURL.path) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Kapaktan türetilen, koyu zemine uygun baskın renk.
    static func tint(for track: Track) -> UIColor? {
        let key = track.id as NSUUID
        if let cached = tintCache.object(forKey: key) { return cached }
        guard track.hasArtwork else { return CoverArt.look(for: track).bottom.playerTint }
        guard let color = image(for: track)?.averageColor?.playerTint else { return nil }
        tintCache.setObject(color, forKey: key)
        return color
    }

    /// Düğme ve vurgularda kullanılan, okunaklı parlaklıkta canlı kapak rengi.
    static func accent(for track: Track) -> UIColor? {
        let key = track.id as NSUUID
        if let cached = accentCache.object(forKey: key) { return cached }
        guard track.hasArtwork else { return CoverArt.look(for: track).top }
        guard let base = image(for: track)?.vividColor else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard base.getHue(&h, saturation: &s, brightness: &b, alpha: &a), s > 0.12 else { return nil }
        let color = UIColor(hue: h, saturation: min(max(s, 0.5), 0.9), brightness: min(max(b, 0.7), 0.9), alpha: 1)
        accentCache.setObject(color, forKey: key)
        return color
    }

    static func remove(_ track: Track) {
        let key = track.id as NSUUID
        cache.removeObject(forKey: key)
        tintCache.removeObject(forKey: key)
        accentCache.removeObject(forKey: key)
    }
}
