import SwiftUI

enum PlayerSheet: String, Identifiable {
    case queue, lyrics, edit, fixTags, playlist, equalizer, chapters

    var id: String { rawValue }
}

struct PlayerView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var sheet: PlayerSheet?
    @State private var bars: [Float] = []
    @State private var immersive = false

    /// Favori durumu ve düzenlemeler kitaplıktaki güncel kayıttan okunur.
    private var track: Track? {
        player.currentTrack.map { library.track($0.id) ?? $0 }
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if let track = track {
                    if geo.size.width > geo.size.height {
                        landscapeLayout(track, height: geo.size.height)
                    } else {
                        portraitLayout(track)
                    }
                } else {
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(backgroundView)
        .sheet(item: $sheet) { item in
            // Oynatıcı hep koyudur; açık temada sayfanın zemini beyaz, yazısı açık renk kalmasın.
            sheetContent(item).preferredColorScheme(.dark)
        }
        .onChange(of: player.currentTrack?.id) { _, id in
            if id == nil { dismiss() }
        }
        .fullScreenCover(isPresented: $immersive) { ImmersiveView() }
        .task(id: track?.id) {
            bars = []
            if let track { bars = await Waveform.load(track) }
        }
        .onAppear { player.graph.setVisualizer(needsFeed) }
        .onDisappear { player.graph.setVisualizer(false) }
        .onChange(of: needsFeed) { _, on in player.graph.setVisualizer(on) }
    }

    private var needsFeed: Bool { settings.visualizer != .off || settings.artworkAnimation != .off }

    private func portraitLayout(_ track: Track) -> some View {
        VStack(spacing: 22) {
            header(compact: false)

            ArtworkStage(track: track)
                .frame(maxWidth: 360, maxHeight: 360)
                .padding(.horizontal, 30)

            if settings.visualizer != .off {
                VisualizerView(style: settings.visualizer)
                    .frame(height: 44)
                    .padding(.horizontal, 28)
            }

            titleRow(track)

            ScrubBar(progress: player.progress, duration: player.duration, bars: settings.waveformBar ? bars : [], loop: player.loop) { value in
                player.seek(to: value)
            }
            .padding(.horizontal, 28)

            controls
                .padding(.horizontal, 12)

            VStack(spacing: 12) {
                bottomBar
                tools
            }
            .padding(.horizontal, 28)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    /// Yatay ekran: kapak solda, kontroller sağda.
    private func landscapeLayout(_ track: Track, height: CGFloat) -> some View {
        let side = max(120, height - 48)
        return HStack(spacing: 20) {
            ArtworkStage(track: track, cornerRadius: 18)
                .frame(width: side, height: side)
                .padding(.leading, 24)

            VStack(spacing: 6) {
                header(compact: true)
                titleRow(track)
                ScrubBar(progress: player.progress, duration: player.duration, bars: settings.waveformBar ? bars : [], loop: player.loop) { value in
                    player.seek(to: value)
                }
                .padding(.horizontal, 28)
                controls
                    .padding(.horizontal, 12)
                bottomBar
                    .padding(.horizontal, 28)
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: Sayfalar

    @ViewBuilder
    private func sheetContent(_ item: PlayerSheet) -> some View {
        switch item {
        case .queue:
            QueueView()
        case .lyrics:
            if let t = track {
                LyricsView(track: t)
            }
        case .edit:
            if let t = track {
                TrackEditSheet(track: t)
            }
        case .fixTags:
            if let t = track {
                TagLookupSheet(track: t)
            }
        case .playlist:
            if let t = track {
                AddToPlaylistSheet(track: t)
            }
        case .equalizer:
            EqualizerSheet()
        case .chapters:
            ChaptersView()
        }
    }

    // MARK: Parçalar

    /// Sık kullanılan ses araçları; menüye girmeden tek dokunuşla açılır.
    private var tools: some View {
        HStack(spacing: 8) {
            Button { sheet = .equalizer } label: { tool("Ekolayzer", "slider.vertical.3", on: false) }
            Menu { CutPicker(title: "Vokal Kısma", value: $settings.vocalCut) } label: { tool("Vokal", "music.mic", on: settings.vocalCut > 0) }
                .accessibilityLabel("Vokal kısma")
            Menu { CutPicker(title: "Müzik Kısma", value: $settings.musicCut) } label: { tool("Müzik", "pianokeys", on: settings.musicCut > 0) }
                .accessibilityLabel("Müzik kısma")
            Button(action: markLoop) { tool(loopTitle, "repeat", on: player.loop != nil) }
                .accessibilityLabel(loopLabel)
            Button { immersive = true } label: { tool("Tam Ekran", "arrow.up.left.and.arrow.down.right", on: false) }
        }
        .buttonStyle(.plain)
        // Yazı çıkıp kaybolurken ekranın geri kalanı oynamasın diye düğmelerin altına bindirilir.
        .overlay(alignment: .bottom) { SeparationNote(stems: player.stems).fixedSize().offset(y: 22) }
    }

    private func markLoop() {
        Haptics.tap()
        player.markLoop()
    }

    private var loopTitle: String {
        guard let loop = player.loop else { return "A–B" }
        return loop.end == nil ? "B Seç" : "A–B"
    }

    private var loopLabel: String {
        guard let loop = player.loop else { return "A–B tekrarı: başlangıcı işaretle" }
        return loop.end == nil ? "A–B tekrarı: bitişi işaretle" : "A–B tekrarını kapat"
    }

    private func tool(_ title: String, _ icon: String, on: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(height: 20)
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(on ? Theme.accent : Color.primary)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
    }

    private func header(compact: Bool) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
            }
            .glass(Circle(), interactive: true)
            .accessibilityLabel("Kapat")
            Spacer()
            VStack(spacing: 0) {
                Text("ÇALIYOR")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let track, track.hasKnownAlbum {
                    let album = track.album
                    Text(album)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
            }
            Spacer()
            Menu {
                Button {
                    sheet = .edit
                } label: {
                    Label("Bilgileri Düzenle", systemImage: "pencil")
                }
                Button {
                    sheet = .fixTags
                } label: {
                    Label("Etiketleri Otomatik Düzelt", systemImage: "wand.and.stars")
                }
                Button {
                    sheet = .playlist
                } label: {
                    Label("Çalma Listesine Ekle", systemImage: "music.note.list")
                }
                if compact {
                    Button { sheet = .equalizer } label: { Label("Ekolayzer", systemImage: "slider.vertical.3") }
                    CutPicker(title: "Vokal Kısma", value: $settings.vocalCut).pickerStyle(.menu)
                    CutPicker(title: "Müzik Kısma", value: $settings.musicCut).pickerStyle(.menu)
                    Button(action: markLoop) { Label(loopLabel, systemImage: "repeat") }
                    Button { immersive = true } label: { Label("Tam Ekran", systemImage: "arrow.up.left.and.arrow.down.right") }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
            }
            .glass(Circle(), interactive: true)
            .accessibilityLabel("Diğer işlemler")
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
                if !player.chapters.isEmpty {
                    ChapterButton(progress: player.progress, chapters: player.chapters) { sheet = .chapters }
                }
                if player.isDolby {
                    Label("Dolby", systemImage: "hifispeaker.2.fill")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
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
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.title3)
                    .foregroundStyle(player.isShuffled ? Theme.accent : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Karışık çal")

            if player.isLongForm {
                Button {
                    Haptics.tap()
                    player.skip(by: -15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.primary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel("15 saniye geri")
            } else {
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
            }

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

            if player.isLongForm {
                Button {
                    Haptics.tap()
                    player.skip(by: 15)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.primary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel("15 saniye ileri")
            } else {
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
            }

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
            Button {
                sheet = .lyrics
            } label: {
                Image(systemName: "quote.bubble")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Şarkı sözleri")
            AirPlayButton()
                .frame(width: 44, height: 44)
                .frame(maxWidth: .infinity)
            Button {
                sheet = .queue
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Sıradaki şarkılar")
        }
        .padding(.vertical, 4)
        .glass(Capsule())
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

    private var sleeps: Bool { player.sleepTimerEnd != nil || player.stopsAfterTrack }

    private var sleepMenu: some View {
        Menu {
            Button("15 dakika") { player.setSleepTimer(minutes: 15) }
            Button("30 dakika") { player.setSleepTimer(minutes: 30) }
            Button("60 dakika") { player.setSleepTimer(minutes: 60) }
            Button { player.stopAfterTrack() } label: {
                if player.stopsAfterTrack { Label("Şarkı Bitince Dur", systemImage: "checkmark") } else { Text("Şarkı Bitince Dur") }
            }
            if sleeps {
                Button("Zamanlayıcıyı Kapat", role: .destructive) {
                    player.setSleepTimer(minutes: nil)
                }
            }
        } label: {
            Image(systemName: sleeps ? "moon.zzz.fill" : "moon.zzz")
                .font(.title3)
                .foregroundStyle(sleeps ? Theme.accent : Color.primary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Uyku zamanlayıcısı")
    }

    private func rateLabel(_ rate: Float) -> String {
        String(format: "%g×", Double(rate))
    }

    private var backgroundTint: Color {
        if settings.playerBackground == .artwork,
           let t = track,
           let color = ArtworkCache.tint(for: t) {
            return Color(color)
        }
        return settings.tint
    }

    /// Seçilen stile göre koyu gradyan (albüm rengi, vurgu rengi veya siyah).
    private var backgroundView: some View {
        ZStack {
            Color.black
            if settings.playerBackground != .black {
                LinearGradient(
                    colors: [backgroundTint.opacity(0.95), backgroundTint.opacity(0.5), Color.black],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: track?.id)
    }
}

/// Kısma düzeyi seçici (vokal ve müzik için ortak).
struct CutPicker: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        Picker(title, selection: $value) {
            Text("Kapalı").tag(0.0)
            Text("Hafif").tag(0.5)
            Text("Orta").tag(0.8)
            Text("Tamamen").tag(1.0)
        }
    }
}

/// Şarkı ayrılırken ilerlemeyi, ayrılamıyorsa nedenini gösterir.
struct SeparationNote: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var stems: StemService

    private var text: String? {
        guard settings.vocalCut > 0 || settings.musicCut > 0, let id = player.currentTrack?.id else { return nil }
        guard player.canSeparate else { return "Dolby ve çok kanallı dosyalarda vokal ayrılamaz." }
        switch stems.states[id] {
        case .working(let part): return "Vokal ve müzik ayrılıyor… %\(Int(part * 100))"
        case .failed(let reason): return reason
        default: return nil
        }
    }

    var body: some View {
        if let text { Text(text).font(.caption).monospacedDigit().foregroundStyle(.secondary).accessibilityIdentifier("ayirma-durumu") }
    }
}
