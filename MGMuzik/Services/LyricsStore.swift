import Foundation

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: Double?
    let text: String
}

struct Lyrics {
    var lines: [LyricLine]
    var isSynced: Bool

    static let empty = Lyrics(lines: [], isSynced: false)
}

/// Şarkı sözleri: düzenlenen metin > şarkıyla aynı adlı .lrc dosyası > gömülü sözler.
enum LyricsStore {
    private static func storedURL(for trackID: UUID) -> URL {
        Storage.lyricsDirectory.appendingPathComponent("\(trackID.uuidString).txt")
    }

    private static func sidecarURL(for track: Track) -> URL {
        let base = (track.fileName as NSString).deletingPathExtension
        return Storage.musicDirectory.appendingPathComponent(base + ".lrc")
    }

    static func hasSidecar(fileName: String) -> Bool {
        let base = (fileName as NSString).deletingPathExtension
        let url = Storage.musicDirectory.appendingPathComponent(base + ".lrc")
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func raw(for track: Track) -> String {
        let fm = FileManager.default
        let stored = storedURL(for: track.id)
        let sidecar = sidecarURL(for: track)
        let url: URL
        if fm.fileExists(atPath: stored.path) {
            url = stored
        } else if fm.fileExists(atPath: sidecar.path) {
            url = sidecar
        } else {
            return ""
        }
        if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        if let text = try? String(contentsOf: url, encoding: .isoLatin1) { return text }
        return ""
    }

    static func load(for track: Track) -> Lyrics {
        let text = raw(for: track)
        if text.isEmpty { return .empty }
        var lyrics = parse(text)
        let offset = LyricOffsets.value(track.id)
        if lyrics.isSynced, offset != 0 {
            lyrics.lines = lyrics.lines.map { LyricLine(id: $0.id, time: $0.time.map { max(0, $0 + offset) }, text: $0.text) }
        }
        return lyrics
    }

    /// Kullanıcının yazdığı veya yapıştırdığı sözleri kaydeder (boşsa siler).
    static func save(_ text: String, for track: Track) {
        store(text, trackID: track.id)
    }

    static func store(_ text: String, trackID: UUID) {
        let url = storedURL(for: trackID)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Zaman etiketlerini atıp düz metin bırakır.
    static func stripTimes(_ raw: String) -> String {
        parse(raw).lines.map(\.text).joined(separator: "\n")
    }

    // MARK: - Ayrıştırma

    static func parse(_ raw: String) -> Lyrics {
        var timed: [(Double, String)] = []
        var plain: [String] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            var times: [Double] = []
            var isMeta = false

            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let tag = String(line[line.index(after: line.startIndex)..<close])
                guard tag.contains(":") else { break }
                if let t = parseTime(tag) {
                    times.append(t)
                } else {
                    isMeta = true
                }
                line = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            }

            if isMeta && times.isEmpty { continue }
            if times.isEmpty {
                plain.append(line)
            } else {
                for t in times { timed.append((t, line)) }
            }
        }

        if !timed.isEmpty {
            let sorted = timed.sorted { $0.0 < $1.0 }
            let lines = sorted.enumerated().map { entry in
                LyricLine(id: entry.offset, time: entry.element.0, text: entry.element.1)
            }
            return Lyrics(lines: lines, isSynced: true)
        }

        var trimmed = plain
        while let first = trimmed.first, first.isEmpty { trimmed.removeFirst() }
        while let last = trimmed.last, last.isEmpty { trimmed.removeLast() }
        let lines = trimmed.enumerated().map { entry in
            LyricLine(id: entry.offset, time: nil, text: entry.element)
        }
        return Lyrics(lines: lines, isSynced: false)
    }

    private static func parseTime(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Double(String(parts[0])) else { return nil }
        let secondsText = String(parts[1]).replacingOccurrences(of: ",", with: ".")
        guard let seconds = Double(secondsText) else { return nil }
        return minutes * 60 + seconds
    }
}

/// Latin harfli olmayan sözlerin okunuşunu cihazda üretir (Japonca, Korece, Arapça, Rusça, Yunanca...).
enum Romanizer {
    static func needsRomanization(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x24F && !(0x1E00...0x1EFF).contains($0.value) }
    }

    static func romanize(_ text: String) -> String? {
        guard needsRomanization(text) else { return nil }
        let isJapanese = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
        if isJapanese, let reading = japanese(text) { return reading }
        let latin = text.applyingTransform(.toLatin, reverse: false)
        return latin?.applyingTransform(.stripCombiningMarks, reverse: false)?.lowercased()
    }

    /// Kanji okunuşu bağlama göre değiştiği için kelime kelime çözülür.
    private static func japanese(_ text: String) -> String? {
        let ns = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(nil, ns, CFRange(location: 0, length: ns.length),
                                                      kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale) else { return nil }
        var words: [String] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                words.append(latin)
            }
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
