import SwiftUI

/// Kare albüm kapağı. Kapak yoksa gradyanlı nota simgesi gösterir.
struct ArtworkView: View {
    @ObservedObject var appSettings = AppSettings.shared
    let track: Track?
    var cornerRadius: CGFloat = 8
    var systemImage: String = "music.note"

    var body: some View {
        let image = track.flatMap { ArtworkCache.image(for: $0) }
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    GeometryReader { geo in
                        ZStack {
                            Theme.gradient
                            Image(systemName: systemImage)
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(Color.white.opacity(0.92))
                                .frame(width: geo.size.width * 0.4, height: geo.size.width * 0.4)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
