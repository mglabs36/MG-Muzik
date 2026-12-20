import UIKit

enum ArtworkCache {
    private static let cache = NSCache<NSUUID, UIImage>()
    private static let tintCache = NSCache<NSUUID, UIColor>()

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
        guard let color = image(for: track)?.averageColor?.playerTint else { return nil }
        tintCache.setObject(color, forKey: key)
        return color
    }

    static func remove(_ track: Track) {
        let key = track.id as NSUUID
        cache.removeObject(forKey: key)
        tintCache.removeObject(forKey: key)
    }
}
