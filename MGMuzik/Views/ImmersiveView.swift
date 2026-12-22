import SwiftUI

/// Tam ekran müzik modu: kapak, saat ve akan sözler. Ekran açık kalır, telefon yatay kullanılır.
struct ImmersiveView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var lyrics = Lyrics.empty
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?

    private var track: Track? { player.currentTrack.map { library.track($0.id) ?? $0 } }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 36)) : AnyLayout(VStackLayout(spacing: 24))
            let side = wide ? min(geo.size.height - 56, geo.size.width * 0.4) : min(geo.size.width - 64, geo.size.height * 0.4)
            layout {
                if let track {
                    ArtworkView(track: track, cornerRadius: 22)
                        .frame(width: max(80, side), height: max(80, side))
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                        .id(track.id)
                        .transition(.opacity)
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        TimelineView(.everyMinute) { context in
                            Text(context.date, format: .dateTime.hour().minute())
                                .font(.system(size: 44, weight: .thin, design: .rounded))
                                .monospacedDigit()
                        }
                        Spacer()
                        if showControls {
                            Button { dismiss() } label: {
                                Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44)
                            }
                            .glass(Circle(), interactive: true)
                            .accessibilityLabel("Tam ekrandan çık")
                        }
                    }
                    if let track {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.title2.bold()).lineLimit(1)
                            Text(track.artist).font(.headline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if lyrics.isSynced {
                        FlowingLyrics(lyrics: lyrics, progress: player.progress)
                        Spacer(minLength: 0)
                    }
                    if showControls {
                        HStack(spacing: 40) {
                            control("backward.fill", "Önceki şarkı") { player.previous() }
                            control(player.isPlaying ? "pause.fill" : "play.fill", player.isPlaying ? "Duraklat" : "Oynat") { player.togglePlayPause() }
                            control("forward.fill", "Sonraki şarkı") { player.next() }
                        }
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .background { backdrop }
        .contentShape(Rectangle())
        .onTapGesture { reveal() }
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .animation(.easeInOut(duration: 0.35), value: showControls)
        .animation(.easeInOut(duration: 0.5), value: track?.id)
        .task(id: track?.id) {
            guard let track else { dismiss(); return }
            lyrics = await Task.detached { LyricsStore.load(for: track) }.value
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            reveal()
        }
        .task {
            // Sistem, ekran açılma canlandırması bitmeden gelen döndürme isteğini yok sayar.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { rotate(.landscapeRight) }
        }
        .onDisappear {
            hideTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            rotate(.portrait)
        }
    }

    private var backdrop: some View {
        ZStack {
            Color.black
            if let track, let image = ArtworkCache.image(for: track) {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().blur(radius: 70, opaque: true).opacity(0.55)
            } else {
                Theme.gradient.opacity(0.45)
            }
        }
        .ignoresSafeArea()
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action(); reveal() } label: {
            Image(systemName: icon).font(.system(size: 26)).foregroundStyle(.white).frame(width: 60, height: 60)
        }
        .glass(Circle(), interactive: true)
        .accessibilityLabel(label)
    }

    /// Düğmeler dört saniye sonra kaybolur, dokununca geri gelir.
    private func reveal() {
        showControls = true
        hideTask?.cancel()
        guard !UIAccessibility.isVoiceOverRunning else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { showControls = false }
        }
    }

    private func rotate(_ orientation: UIInterfaceOrientationMask) {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        var top = scene.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in print("MGLOG döndürme", error.localizedDescription) }
    }
}

private struct FlowingLyrics: View {
    let lyrics: Lyrics
    @ObservedObject var progress: PlaybackProgress

    var body: some View {
        let now = lyrics.index(at: progress.time)
        let from = max(0, (now ?? 0) - 1)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(lyrics.lines[from..<min(lyrics.lines.count, from + 4)]) { line in
                let active = line.id == now.map { lyrics.lines[$0].id }
                Text(line.text.isEmpty ? "♪" : line.text)
                    .font(active ? .title.bold() : .title3.weight(.semibold))
                    .opacity(active ? 1 : 0.4)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.4), value: now)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Lyrics {
    /// Verilen anda söylenen satırın sırası.
    func index(at time: Double) -> Int? {
        lines.lastIndex { ($0.time ?? .infinity) <= time + 0.25 }
    }
}
