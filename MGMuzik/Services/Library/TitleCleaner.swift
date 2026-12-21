import Foundation

struct SongQuery: Hashable {
    var artist: String
    var title: String
}

/// Dosya adından gelen dağınık başlıkları aranabilir hâle getirir:
/// "Adamlar - Doldum (Official Video) [HD]" → Adamlar / Doldum
enum TitleCleaner {
    private static let noise = "official|video|klip|clip|audio|lyric|lyrics|şarkı sözleri|sözleri|sozleri|hd|hq|4k|1080p|720p|320 ?kbps|remaster(ed)?|full|yeni|mp3|visualizer|music|resmi|orijinal|original mix"

    static func clean(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "_", with: " ")
        // İçinde gürültü kelimesi geçen parantezler atılır; "(Akustik)" gibi anlamlı olanlar kalır.
        t = t.replacingOccurrences(of: "[\\(\\[][^\\)\\]]*\\b(\(noise))\\b[^\\)\\]]*[\\)\\]]", with: " ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\(\\d+\\)\\s*$", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "^\\s*\\d{1,3}\\s*[\\.\\-\\)]\\s*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\b(official (music )?video|official audio|lyric video|resmi klip|orijinal klip)\\b", with: " ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\s*[|#].*$", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let result = t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—_."))
        return result.isEmpty ? text : result
    }

    static func withoutFeaturing(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s*[\\(\\[]?\\b(feat|ft|featuring|düet)\\b\\.?.*$", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    static func withoutBrackets(_ text: String) -> String {
        let t = text.replacingOccurrences(of: "[\\(\\[][^\\)\\]]*[\\)\\]]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? text : t
    }

    /// Denenecek sanatçı/başlık çiftleri, en olasıdan başlayarak.
    static func queries(title rawTitle: String, artist rawArtist: String?) -> [SongQuery] {
        let title = clean(rawTitle)
        let artist = rawArtist.map { withoutFeaturing(clean($0)) }
        var out: [SongQuery] = []
        func add(_ a: String?, _ t: String) {
            let plain = withoutFeaturing(t)
            for candidate in [plain, withoutBrackets(plain)] where !candidate.isEmpty {
                let q = SongQuery(artist: a ?? "", title: candidate)
                if !out.contains(q) { out.append(q) }
            }
        }
        // "Sanatçı - Şarkı" ve "Sanatçı-Şarkı"
        var parts = title.components(separatedBy: " - ")
        if parts.count < 2 { parts = title.components(separatedBy: CharacterSet(charactersIn: "–—")) }
        if parts.count < 2, artist == nil || title.searchKey.hasPrefix((artist ?? "").searchKey + "-") {
            parts = title.components(separatedBy: "-")
        }
        parts = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count >= 2 {
            let left = parts[0], right = parts.dropFirst().joined(separator: " - ")
            if let artist, right.searchKey == artist.searchKey {
                add(artist, left)
            } else if let artist, left.searchKey == artist.searchKey || left.searchKey.contains(artist.searchKey) {
                add(artist, right)
            } else {
                add(left, right)
                if artist == nil { add(right, left) } else { add(artist, title); add(artist, right) }
            }
        } else {
            add(artist, title)
        }
        return out
    }

    /// İki metnin kelime benzerliği (0...1).
    static func similarity(_ a: String, _ b: String) -> Double {
        func words(_ s: String) -> Set<String> {
            Set(withoutBrackets(s).searchKey.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(max(x.count, y.count))
    }
}
