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

    /// `vocalsA`: biten şarkının sonundaki, `vocalsB`: sıradakinin başındaki söz yoğunluğu (0...1, yarım saniyelik adımlar).
    /// `now`: çalan şarkının şu anki yeri; geçiş bundan önceye kurulmaz.
    static func plan(from a: Track, to b: Track, duration: Double, analysisA: TrackAnalysis?, analysisB: TrackAnalysis?,
                     enabled: Bool, style: TransitionStyle, seconds: Double, inAlbumOrder: Bool,
                     vocalsA: [Float]? = nil, vocalsB: [Float]? = nil, now: Double = 0) -> TransitionPlan {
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

        let simple = TransitionPlan(kind: .crossfade, outStart: max(0, end - 4), overlap: 4, inStart: start)
        guard let x = analysisA, let y = analysisB, let out = x.mix, let inn = y.mix else { return simple }
        return Search(x: x, y: y, out: out, inn: inn, duration: duration, end: end, start: start,
                      vocalsA: vocalsA, vocalsB: vocalsB, now: now).best() ?? simple
    }

    /// Olası geçiş noktalarını tek tek puanlar. En düşük ceza en temiz duyulan geçiştir.
    private struct Search {
        let x: TrackAnalysis, y: TrackAnalysis, out: MixInfo, inn: MixInfo
        let duration: Double, end: Double, start: Double
        let vocalsA: [Float]?, vocalsB: [Float]?
        let now: Double
        private var step: Double { MixInfo.step }

        private func levelA(_ t: Double) -> Double { value(out.tail, t - (duration - Double(out.tail.count) * step), 1, 0) }
        private func levelB(_ t: Double) -> Double { value(inn.head, t, 0, 1) }
        // Söz bilgisi yoksa enerjiden kaba bir tahmin yapılır: yüksek bölümde söz olması daha olasıdır.
        private func voiceA(_ t: Double) -> Double {
            guard let v = vocalsA else { return levelA(t) > 0.7 ? 0.5 : 0 }
            return value(v, t - (duration - Double(v.count) * step), 1, 0)
        }
        private func voiceB(_ t: Double) -> Double {
            guard let v = vocalsB else { return levelB(t) > 0.7 ? 0.5 : 0 }
            return value(v, t, 0, 1)
        }
        private func value(_ list: [Float], _ at: Double, _ before: Double, _ after: Double) -> Double {
            if at < 0 { return before }
            let i = Int(at / step)
            return i < list.count ? Double(list[i]) : after
        }

        func best() -> TransitionPlan? {
            var winner: (cost: Double, plan: TransitionPlan)?
            func consider(_ plan: TransitionPlan) {
                let price = cost(plan)
                if price < (winner?.cost ?? .infinity) { winner = (price, plan) }
            }
            let first = max(now + 1.5, duration - Double(out.tail.count) * step, duration * 0.5)
            let lastIn = min(start + 16, y.duration * 0.25)

            // Tempoları yakın ve ritmi belirgin şarkılar: ölçü başları üst üste getirilir.
            if let ratio = tempoRatio() {
                let bar = 240 / out.tailBPM, inBar = 240 / inn.headBPM
                var entries: [Double] = []
                var t = inn.firstBar - ((inn.firstBar - start) / inBar).rounded(.down) * inBar
                while t < start - 0.03 { t += inBar }
                while t <= lastIn || entries.isEmpty { entries.append(t); t += inBar }
                var at = out.lastBar - ((out.lastBar - first) / bar).rounded(.down) * bar
                while at < first { at += bar }
                while at < end {
                    for bars in [2.0, 4, 8] where at + bars * bar <= end + 0.3 && bars * bar <= 17 {
                        for entry in entries {
                            consider(TransitionPlan(kind: .autoMix, outStart: at, overlap: bars * bar, inStart: entry, inRate: ratio))
                        }
                    }
                    at += bar
                }
            }

            // Uyuşmayan şarkılar uzun süre üst üste çalınmaz; söz bitince veya ses sönerken kısa bir devir yapılır.
            var entries = [start]
            if inn.headClarity > MixInfo.clear {
                let inBar = 240 / inn.headBPM
                var t = inn.firstBar - ((inn.firstBar - start) / inBar).rounded(.down) * inBar
                while t <= lastIn { if t > start + 0.05 { entries.append(t) }; t += inBar }
            }
            var at = first
            while at < end - 1 {
                for overlap in [1.5, 2.5, 4, 6, 8] where at + overlap <= end + 0.3 {
                    for entry in entries { consider(TransitionPlan(kind: .crossfade, outStart: at, overlap: overlap, inStart: entry)) }
                }
                at += step
            }
            return winner?.plan
        }

        private func tempoRatio() -> Double? {
            guard out.tailBPM > 0, inn.headBPM > 0, out.tailClarity > MixInfo.clear, inn.headClarity > MixInfo.clear else { return nil }
            var ratio = out.tailBPM / inn.headBPM
            if ratio > 1.5 { ratio /= 2 } else if ratio < 0.67 { ratio *= 2 }
            return abs(ratio - 1) <= 0.05 ? ratio : nil
        }

        private func cost(_ plan: TransitionPlan) -> Double {
            let matched = plan.kind == .autoMix, tuned = TransitionPlanner.keysMatch(x, y)
            var total = 0.0
            // Üst üste binen bölüm
            var t = step / 2
            while t < plan.overlap {
                let gain = TransitionPlanner.levels(plan.kind, t / plan.overlap)
                let ta = plan.outStart + t, tb = plan.inStart + t * plan.inRate
                let la = levelA(ta) * gain.out, lb = levelB(tb) * gain.inn
                let va = voiceA(ta), vb = voiceB(tb)
                total += 6 * va * gain.out * vb * gain.inn * step          // iki söz aynı anda
                total += 2 * va * (1 - gain.out) * step                      // sönerken kaybolan söz
                total += 1.5 * vb * (1 - gain.inn) * step                    // yeni şarkının duyulmayan sözü
                total += (matched ? (tuned ? 0 : 0.7) : (tuned ? 1.1 : 1.6)) * min(la, lb) * step // çakışan ritim ve ton
                total += 2 * max(0, 0.55 - (la * la + lb * lb).squareRoot()) * step              // enerji çukuru
                t += step
            }
            // Biten şarkıdan atılan kısım
            t = plan.outStart + plan.overlap + step / 2
            while t < end {
                total += (5 * voiceA(t) + 0.5 * levelA(t)) * step
                t += step
            }
            // Geçişten önce şarkı çoktan sönmüşse bekletmek sıkıcıdır.
            t = max(plan.outStart - 12, now)
            while t < plan.outStart { total += 1.5 * max(0, 0.35 - levelA(t)) * step; t += step }
            // Yeni şarkının atlanan başı
            t = start + step / 2
            while t < plan.inStart {
                total += (10 * voiceB(t) + 0.8 * levelB(t) + 0.05) * step
                t += step
            }
            // Yeni şarkı uzun ve kısık bir girişle başlıyorsa geçiş sonrası boşluk
            t = plan.inStart + plan.overlap * plan.inRate
            let after = t + 6
            while t < after { total += 0.8 * max(0, 0.45 - levelB(t)) * step; t += step }
            if matched { total -= 0.22 * min(plan.overlap, 16) + 0.5 }
            if plan.overlap < 2 { total += 0.8 }
            total += abs(plan.inRate - 1) * 12
            return total
        }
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
        let rise = min(1, q / 0.5), fall = max(0, (q - 0.5) / 0.5)
        // Baslar çakışmasın: tam ortadaki ölçü başında biri diğerine devreder.
        let swap = min(1, max(0, (q - 0.47) / 0.06))
        return (cos(fall * .pi / 2), sin(rise * .pi / 2), -24 * swap, -24 * (1 - swap))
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
