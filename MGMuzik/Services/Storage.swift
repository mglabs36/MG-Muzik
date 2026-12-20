import Foundation

enum Storage {
    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "alac", "mp4"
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

    static var libraryFile: URL {
        appSupport.appendingPathComponent("library.json")
    }

    static func prepare() {
        for dir in [musicDirectory, artworkDirectory] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
