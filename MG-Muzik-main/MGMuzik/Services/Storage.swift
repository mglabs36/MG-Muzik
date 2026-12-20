import Foundation
import UniformTypeIdentifiers

enum Storage {
    /// iOS'un yerel olarak çalabildiği ses biçimleri.
    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "m4r", "aac", "adts", "wav", "wave",
        "aif", "aiff", "aifc", "caf", "flac", "alac", "mp2",
        "ac3", "ec3", "eac3", "amr", "3gp", "3g2", "mp4", "opus"
    ]

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Dosyalar uygulamasında "MG Müzik > Music" olarak görünür.
    static var musicDirectory: URL {
        documents.appendingPathComponent("Music", isDirectory: true)
    }

    static var artworkDirectory: URL {
        appSupport.appendingPathComponent("Artwork", isDirectory: true)
    }

    static var lyricsDirectory: URL {
        appSupport.appendingPathComponent("Lyrics", isDirectory: true)
    }

    static var libraryFile: URL {
        appSupport.appendingPathComponent("library.json")
    }

    static var sessionFile: URL {
        appSupport.appendingPathComponent("session.json")
    }

    static func prepare() {
        for dir in [musicDirectory, artworkDirectory, lyricsDirectory] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Dosya seçicide gösterilecek türler (ses dosyaları ve .lrc söz dosyaları).
    static var importTypes: [UTType] {
        var types: [UTType] = [.audio]
        for ext in audioExtensions.sorted() + ["lrc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }
}
