import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var showQueue = false

    /// Favori durumu kitaplıktaki güncel kayıttan okunur.
    private var track: Track? {
        library.tracks.first { $0.id == player.currentTrack?.id } ?? player.currentTrack
    }

    var body: some View {
        VStack(spacing: 22) {
            header

            if let track = track {
                ArtworkView(track: track, cornerRadius: 22)
                    .frame(maxWidth: 360, maxHeight: 360)
                    .shadow(color: Color.black.opacity(0.45), radius: 24, y: 14)
                    .scaleEffect(player.isPlaying ? 1 : 0.88)
                    .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)
                    .padding(.horizontal, 30)

                titleRow(track)

                ProgressSection(progress: player.progress, duration: player.duration) { value in
                    player.seek(to: value)
                }
                .padding(.horizontal, 28)

                controls
                    .padding(.horizontal, 12)

                bottomBar
                    .padding(.horizontal, 28)

                Spacer(minLength: 0)
            } else {
                Spacer()
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backgroundView)
        .sheet(isPresented: $showQueue) {
            QueueView()
        }
        .onChange(of: player.currentTrack?.id) { id in
            if id == nil { dismiss() }
        }
    }

    // MARK: Parçalar

    private var header: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Kapat")
            Spacer()
            VStack(spacing: 0) {
                Text("ÇALIYOR")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let album = track?.album {
                    Text(album)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
    }

    private func titleRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.title2.bold())
                    .lineLimit(1)
                Text(track.artist)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                Haptics.tap()
                library.toggleFavorite(track)
            } label: {
                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(track.isFavorite ? Color.pink : Color.primary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(track.isFavorite ? "Favoriden çıkar" : "Favorilere ekle")
        }
        .padding(.horizontal, 28)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.tap()
                player.isShuffled.toggle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.title3)
                    .foregroundStyle(player.isShuffled ? Theme.accent : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Karışık çal")

            Button {
                Haptics.tap()
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.primary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Önceki şarkı")

            Button {
                Haptics.tap()
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 76))
                    .foregroundStyle(Color.primary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel(player.isPlaying ? "Duraklat" : "Oynat")

            Button {
                Haptics.tap()
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.primary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Sonraki şarkı")

            Button {
                Haptics.tap()
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.title3)
                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : Theme.accent)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Tekrar")
        }
    }

    private var bottomBar: some View {
        HStack {
            speedMenu
                .frame(maxWidth: .infinity)
            sleepMenu
                .frame(maxWidth: .infinity)
            AirPlayButton()
                .frame(width: 44, height: 44)
                .frame(maxWidth: .infinity)
            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Sıradaki şarkılar")
        }
    }

    private var speedMenu: some View {
        Menu {
            Picker("Hız", selection: Binding(
                get: { player.playbackRate },
                set: { player.setRate($0) }
            )) {
                ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Text(rateLabel(rate)).tag(rate)
                }
            }
        } label: {
            Text(rateLabel(player.playbackRate))
                .font(.footnote.weight(.bold))
                .foregroundStyle(player.playbackRate == 1.0 ? Color.primary : Theme.accent)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Oynatma hızı")
    }

    private var sleepMenu: some View {
        Menu {
            Button("15 dakika") { player.setSleepTimer(minutes: 15) }
            Button("30 dakika") { player.setSleepTimer(minutes: 30) }
            Button("60 dakika") { player.setSleepTimer(minutes: 60) }
            if player.sleepTimerEnd != nil {
                Button("Zamanlayıcıyı Kapat", role: .destructive) {
                    player.setSleepTimer(minutes: nil)
                }
            }
        } label: {
            Image(systemName: player.sleepTimerEnd == nil ? "moon.zzz" : "moon.zzz.fill")
                .font(.title3)
                .foregroundStyle(player.sleepTimerEnd == nil ? Color.primary : Theme.accent)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Uyku zamanlayıcısı")
    }

    private func rateLabel(_ rate: Float) -> String {
        String(format: "%g×", Double(rate))
    }

    /// Albüm kapağının baskın rengine göre değişen koyu gradyan.
    private var backgroundView: some View {
        let tint: Color
        if let t = track, let ui = ArtworkCache.tint(for: t) {
            tint = Color(ui)
        } else {
            tint = Theme.accent
        }
        return ZStack {
            Color.black
            LinearGradient(
                colors: [tint.opacity(0.95), tint.opacity(0.5), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: track?.id)
    }
}

struct ProgressSection: View {
    @ObservedObject var progress: PlaybackProgress
    let duration: Double
    let onSeek: (Double) -> Void

    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    private var shownTime: Double {
        scrubbing ? scrubValue : progress.time
    }

    var body: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { shownTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = progress.time
                        scrubbing = true
                    } else {
                        onSeek(scrubValue)
                        scrubbing = false
                    }
                }
            )
            .tint(Color.white)

            HStack {
                Text(shownTime.clockString)
                Spacer()
                Text("-" + max(duration - shownTime, 0).clockString)
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }
}
