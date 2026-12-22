import Foundation
import AVFoundation

struct Chapter: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let start: Double
}

/// Sesli kitap ve uzun kayıtlardaki bölümler (M4B/M4A bölümleri, MP3 CHAP).
enum ChapterLoader {
    static func load(_ original: URL) async -> [Chapter] {
        await Task.detached(priority: .utility) {
            let url = AudioAlias.url(for: original)
            var found: [(String, Double)] = []
            let asset = AVURLAsset(url: url)
            if let groups = try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["tr", "en", "und"]) {
                for group in groups {
                    var title = ""
                    for item in group.items where item.commonKey == .commonKeyTitle {
                        title = (try? await item.load(.stringValue)) ?? ""
                    }
                    found.append((title, group.timeRange.start.seconds))
                }
            }
            if found.count < 2, AudioContainer.detect(original) == .id3, let handle = try? FileHandle(forReadingFrom: original) {
                defer { try? handle.close() }
                if let tag = try? ID3File.readTag(handle) { found = tag.chapters }
            }
            let sorted = found.filter { $0.1.isFinite && $0.1 >= 0 }.sorted { $0.1 < $1.1 }
            guard sorted.count > 1 else { return [] }
            return sorted.enumerated().map { n, item in
                Chapter(id: n, title: item.0.isBlank ? "Bölüm \(n + 1)" : item.0, start: item.1)
            }
        }.value
    }
}

extension ID3Tag {
    /// CHAP: kimlik \0, başlangıç ve bitiş (ms), iki bayt konumu, ardından alt çerçeveler (TIT2).
    var chapters: [(String, Double)] {
        frames.filter { $0.id == "CHAP" }.compactMap { frame in
            let b = frame.body
            guard let end = b.firstIndex(of: 0), end + 17 <= b.count else { return nil }
            let start = Double(Bytes.be32(b, end + 1)) / 1000
            var pos = end + 17
            while pos + 10 <= b.count {
                let size = major == 4 ? Self.syncsafe(b, pos + 4) : Bytes.be32(b, pos + 4)
                guard size >= 0, pos + 10 + size <= b.count else { break }
                if Bytes.fourCC(b, pos) == "TIT2" { return (Self.text(Array(b[(pos + 10)..<(pos + 10 + size)])), start) }
                pos += 10 + size
            }
            return ("", start)
        }
    }
}
