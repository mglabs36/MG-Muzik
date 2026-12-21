import Foundation

struct TransitionPlan: Equatable {
    enum Kind: Equatable { case gapless, crossfade, autoMix }
    var kind: Kind
    /// Biten şarkıda sıradakinin başlayacağı an (sn).
    var outStart: Double
    /// Üst üste binme süresi (gerçek zaman, sn). Boşluksuzda 0.
    var overlap: Double
    /// Sıradaki şarkının başlayacağı nokta (sn).
    var inStart: Double
    /// Sıradaki şarkının başlangıç hızı (tempo eşitleme); 1 = değişmez.
    var inRate: Double = 1
}

/// İki şarkının analizine bakarak geçişin nerede, ne kadar ve nasıl olacağına karar verir.
enum TransitionPlanner {
    /// Bu türlerde şarkılar karıştırılmaz, olduğu gibi peş peşe çalar.
    static let untouchedGenres = ["klasik", "classical", "opera", "senfoni", "symphony", "live", "konser", "audiobook", "sesli kitap", "podcast", "speech"]

    static func plan(from a: Track, to b: Track, duration: Double, analysisA: TrackAnalysis?, analysisB: TrackAnalysis?,
                     enabled: Bool, style: TransitionStyle, seconds: Double, inAlbumOrder: Bool) -> TransitionPlan {
        // Yalnızca kodlayıcıdan kalan çok kısa boşluklar kırpılır; bilerek konmuş sessizlik korunur.
        let tail = analysisA.map { duration - $0.audibleEnd } ?? 0
        let lead = analysisB?.audibleStart ?? 0
        let gapless = TransitionPlan(kind: .gapless, outStart: tail > 0 && tail < 0.12 ? duration - tail : duration,
                                     overlap: 0, inStart: lead < 0.12 ? lead : 0)

        let genres = [a.genre, b.genre].map { $0.searchKey }
        let untouched = genres.contains { g in untouchedGenres.contains { g.contains($0) } }
        guard enabled, !inAlbumOrder, !untouched, !a.isLongForm, !b.isLongForm, duration > 30, b.duration > 30, a.id != b.id else {
            return gapless
        }

        let end = min(duration, analysisA?.audibleEnd ?? duration)
        let start = min(analysisB?.audibleStart ?? 0, 15)

        if style == .crossfade {
            let overlap = min(seconds, duration * 0.3, b.duration * 0.3)
            return TransitionPlan(kind: .crossfade, outStart: max(0, end - overlap), overlap: overlap, inStart: start)
        }

        guard let x = analysisA, let y = analysisB else {
            // Henüz analiz edilmemiş şarkılarda sade ve güvenli bir geçiş.
            return TransitionPlan(kind: .crossfade, outStart: max(0, end - 5), overlap: min(5, duration * 0.2), inStart: start)
        }

        // Sönen bir bitiş varsa sönmenin içinden, sert bitiyorsa son anlardan geçilir.
        let fadeTail = end - x.outroStart
        var overlap = min(10, max(4, fadeTail + 2))
        if !keysMatch(x, y) { overlap = min(overlap, 6) }

        var plan = TransitionPlan(kind: .autoMix, outStart: max(0, end - overlap), overlap: overlap, inStart: start)

        guard x.bpm > 0, y.bpm > 0 else { return plan }
        var ratio = x.bpm / y.bpm
        if ratio > 1.5 { ratio /= 2 } else if ratio < 0.67 { ratio *= 2 }
        guard abs(ratio - 1) <= 0.07 else { return plan }

        // Tempolar yakın: 4 vuruşluk ölçülere yuvarla ve vuruşları üst üste getir.
        let beat = 60 / x.bpm
        let bar = beat * 4
        let bars = max(1, (overlap / bar).rounded())
        plan.overlap = min(14, bars * bar)
        let wanted = max(0, end - plan.overlap)
        plan.outStart = x.lastBeat + ((wanted - x.lastBeat) / beat).rounded(.down) * beat
        if plan.outStart < 0 { plan.outStart = wanted }
        let inBeat = 60 / y.bpm
        var first = y.firstBeat
        while first - inBeat >= start { first -= inBeat }
        while first < start { first += inBeat }
        plan.inStart = first
        plan.inRate = ratio
        return plan
    }

    /// Camelot çarkında aynı ya da komşu tonlar uyumludur.
    static func keysMatch(_ a: TrackAnalysis, _ b: TrackAnalysis) -> Bool {
        guard a.key >= 0, b.key >= 0 else { return true }
        func wheel(_ t: TrackAnalysis) -> Int { ((t.isMinor ? t.key + 3 : t.key) * 7) % 12 }
        let d = abs(wheel(a) - wheel(b))
        return min(d, 12 - d) <= 1
    }

    /// Geçişin p (0...1) anındaki seviyeleri.
    static func levels(_ kind: TransitionPlan.Kind, _ p: Double) -> (out: Double, inn: Double, outBass: Double, inBass: Double) {
        let q = min(1, max(0, p))
        if kind != .autoMix { return (cos(q * .pi / 2), sin(q * .pi / 2), 0, 0) }
        let rise = min(1, q / 0.6), fall = max(0, (q - 0.4) / 0.6)
        // Baslar çakışmasın: ortada biri diğerine devreder.
        let swap = min(1, max(0, (q - 0.42) / 0.16))
        return (cos(fall * .pi / 2), sin(rise * .pi / 2), -20 * swap, -20 * (1 - swap))
    }
}

extension String {
    /// Türkçe karakter ve büyük/küçük harf farkını yok sayan arama anahtarı.
    var searchKey: String {
        replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "ı", with: "i")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
