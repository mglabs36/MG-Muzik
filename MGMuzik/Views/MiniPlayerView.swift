import SwiftUI

/// Sekme çubuğunun hemen üstünde duran mini oynatıcı.
struct MiniPlayerInset: ViewModifier {
    @EnvironmentObject private var player: AudioPlayerManager

    func body(content: Content) -> some View {
        content
            // Güvenli alan gezinme yığınının içine geçmediğinden son satırlar oynatıcının altında kalmasın.
            .contentMargins(.bottom, player.currentTrack == nil ? 0 : 80, for: .scrollContent)
            .safeAreaInset(edge: .bottom, spacing: 0) {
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

/// Sağa/sola kaydırınca şarkı değişir; alttaki çubuktan ileri/geri sarılır; dokununca oynatıcı açılır.
struct MiniPlayerView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var library: LibraryStore

    @State private var scrubTime: Double?

    var body: some View {
        if let current = player.currentTrack {
            let track = library.track(current.id) ?? current
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    HStack(spacing: 12) {
                        ArtworkView(track: track)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(scrubTime.map { "\($0.clockString) / \(player.duration.clockString)" } ?? track.artist)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Color(.secondaryLabel))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .modifier(SwipeToSkip())
                    .onTapGesture { ui.showPlayer = true }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("mini-oynatici")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Oynatıcıyı açar. Kaydırınca şarkı değişir.")

                    button(player.isPlaying ? "pause.fill" : "play.fill", player.isPlaying ? "Duraklat" : "Oynat") { player.togglePlayPause() }
                    button("forward.fill", "Sonraki şarkı") { player.next() }
                }
                .clipped()
                ScrubBar(progress: player.progress, duration: player.duration, tint: Theme.accent, track: Color.secondary.opacity(0.25),
                         thickness: 3, showsTimes: false, onScrub: { scrubTime = $0 }) { player.seek(to: $0) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .glass(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.title3)
                .frame(width: 44, height: 44)
        }
        .foregroundStyle(Color.primary)
        .accessibilityLabel(label)
    }
}
