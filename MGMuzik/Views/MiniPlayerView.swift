import SwiftUI

/// Sekme çubuğunun hemen üstünde duran mini oynatıcı.
struct MiniPlayerInset: ViewModifier {
    @EnvironmentObject private var player: AudioPlayerManager

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if player.currentTrack != nil {
                MiniPlayerView()
            }
        }
    }
}

extension View {
    func miniPlayerInset() -> some View {
        modifier(MiniPlayerInset())
    }
}

struct MiniPlayerView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        if let track = library.tracks.first(where: { $0.id == player.currentTrack?.id }) ?? player.currentTrack {
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    ArtworkView(track: track)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Button {
                        Haptics.tap()
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                    }
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel(player.isPlaying ? "Duraklat" : "Oynat")

                    Button {
                        Haptics.tap()
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                    }
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel("Sonraki şarkı")
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    ui.showPlayer = true
                }

                MiniProgressBar(progress: player.progress, duration: player.duration)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }
}

struct MiniProgressBar: View {
    @ObservedObject var progress: PlaybackProgress
    let duration: Double

    private var fraction: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(progress.time / duration, 0), 1))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(Theme.accent)
                    .frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 3)
    }
}
