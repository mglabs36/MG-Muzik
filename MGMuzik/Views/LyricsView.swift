import SwiftUI

struct LyricsView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var lyrics = Lyrics.empty
    @State private var loaded = false
    @State private var showEditor = false
    @State private var card: LyricCardContent?
    @State private var showVersions = false
    @Environment(\.colorScheme) private var scheme
    @State private var isFetching = false
    @State private var fetchMessage: String?
    @State private var offset = 0.0
    @State private var offsetChanged = false
    @State private var showOffset = false
    @State private var readings: [Int: String] = [:]
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationStack {
            Group {
                if lyrics.lines.isEmpty {
                    if loaded {
                        VStack(spacing: 0) {
                            EmptyStateView(
                                systemImage: "quote.bubble",
                                title: "Söz bulunamadı",
                                message: "İnternetten arayabilir, şarkıyla aynı adlı bir .lrc dosyasını “MG Müzik > Music” klasörüne atabilir ya da sözleri kendin yapıştırabilirsin.",
                                buttonTitle: "Söz Ekle",
                                action: { showEditor = true }
                            )
                            VStack(spacing: 8) {
                                Button {
                                    Task { await downloadLyrics() }
                                } label: {
                                    HStack(spacing: 8) {
                                        if isFetching {
                                            ProgressView()
                                        } else {
                                            Image(systemName: "arrow.down.circle")
                                        }
                                        Text(isFetching ? "Aranıyor…" : "Çevrimiçi Ara")
                                    }
                                    .font(.headline)
                                }
                                .disabled(isFetching)
                                Button { showVersions = true } label: { Label("Diğer Yorumculardan Seç", systemImage: "person.2") }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.top, 6)
                                if let message = fetchMessage {
                                    Text(message)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 24)
                                }
                            }
                            .padding(.bottom, 48)
                        }
                    } else {
                        Color.clear
                    }
                } else {
                    LyricsScroll(lyrics: lyrics, readings: settings.pronunciation ? readings : [:], large: settings.largeLyrics, progress: player.progress) { time in
                        player.seek(to: time)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if showOffset, lyrics.isSynced { offsetBar }
            }
            .navigationTitle(track.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Toggle("Büyük Metin", isOn: $settings.largeLyrics)
                        Toggle("Telaffuz", isOn: $settings.pronunciation)
                        if lyrics.isSynced {
                            Button { withAnimation { showOffset.toggle() } } label: { Label("Zamanlamayı Ayarla", systemImage: "timer") }
                        }
                        if !lyrics.lines.isEmpty {
                            Button { card = LyricCardContent(track: track, lyrics: lyrics, time: player.progress.time) } label: { Label("Söz Kartı Oluştur", systemImage: "photo.on.rectangle.angled") }
                        }
                        Divider()
                        Button { showEditor = true } label: { Label("Sözleri Düzenle", systemImage: "pencil") }
                        Button { Task { await downloadLyrics() } } label: { Label("Çevrimiçi Yeniden Ara", systemImage: "arrow.down.circle") }
                    } label: {
                        Image(systemName: "textformat.size")
                    }
                    .accessibilityLabel("Söz seçenekleri")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Bitti") { dismiss() }
                }
            }
            .task(id: track.id) {
                saveOffset()
                offset = LyricOffsets.value(track.id)
                lyrics = LyricsStore.load(for: track)
                loaded = true
            }
            .onDisappear { saveOffset() }
            .onReceive(NotificationCenter.default.publisher(for: .mgLyricsUpdated)) { note in
                if (note.object as? UUID) == track.id {
                    offset = LyricOffsets.value(track.id)
                    lyrics = LyricsStore.load(for: track)
                    loaded = true
                }
            }
            .task(id: lyrics.lines) {
                let lines = lyrics.lines
                readings = await Task.detached {
                    Dictionary(uniqueKeysWithValues: lines.compactMap { line in Romanizer.romanize(line.text).map { (line.id, $0) } })
                }.value
            }
            .sheet(isPresented: $showVersions) {
                OtherVersionsView(track: track) {
                    lyrics = LyricsStore.load(for: track)
                    loaded = true
                }
                .preferredColorScheme(scheme)
            }
            .sheet(item: $card) { LyricCardView(content: $0).preferredColorScheme(scheme) }
            .sheet(isPresented: $showEditor) {
                LyricsEditor(track: track) {
                    if settings.embedLyrics {
                        Task { _ = await LyricsEmbedder.embed(track, allowRemoval: true) }
                    }
                    lyrics = LyricsStore.load(for: track)
                    loaded = true
                }
                .preferredColorScheme(scheme)
            }
        }
        .presentationDragIndicator(.visible)
    }
}

extension LyricsView {
    private var offsetBar: some View {
        VStack(spacing: 6) {
            HStack {
                Button { shift(-0.5) } label: { Label("Öne Al", systemImage: "minus.circle.fill") }
                Spacer()
                Text(String(format: "%+.1f sn", offset)).font(.headline).monospacedDigit()
                Spacer()
                Button { shift(0.5) } label: { Label("Geciktir", systemImage: "plus.circle.fill") }
            }
            .buttonStyle(.borderless)
            HStack {
                Text("Sözler geç geliyorsa öne al, erken geliyorsa geciktir.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Sıfırla") { shift(-offset) }.font(.caption).disabled(offset == 0)
            }
        }
        .padding(14)
        .background(.bar)
    }

    private func shift(_ seconds: Double) {
        Haptics.tap()
        offset = min(30, max(-30, offset + seconds))
        LyricOffsets.set(offset, for: track.id)
        offsetChanged = true
        lyrics = LyricsStore.load(for: track)
    }

    /// Ekran kapanırken düzeltilmiş süreler dosyadaki söze de yazılır.
    private func saveOffset() {
        guard offsetChanged else { return }
        offsetChanged = false
        if settings.embedLyrics { Task { _ = await LyricsEmbedder.embed(track) } }
    }

    fileprivate func downloadLyrics() async {
        isFetching = true
        fetchMessage = nil
        let outcome = await LyricsService.fetchAndStore(track)
        isFetching = false
        switch outcome {
        case .found:
            lyrics = LyricsStore.load(for: track)
            loaded = true
            Haptics.success()
        case .notFound:
            fetchMessage = "Bu şarkı için çevrimiçi söz bulunamadı. Aynı şarkıyı başkası da söylediyse “Diğer Yorumculardan Seç”i dene."
        case .failed:
            fetchMessage = "İnternete bağlanılamadı. Bağlantını kontrol edip tekrar dene."
        }
    }
}

struct LyricsScroll: View {
    let lyrics: Lyrics
    var readings: [Int: String] = [:]
    var large = false
    @ObservedObject var progress: PlaybackProgress
    let onSeek: (Double) -> Void

    private var currentIndex: Int? {
        guard lyrics.isSynced else { return nil }
        var result: Int?
        for line in lyrics.lines {
            if let t = line.time, t <= progress.time + 0.25 {
                result = line.id
            } else {
                break
            }
        }
        return result
    }

    var body: some View {
        let current = currentIndex
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: lyrics.isSynced ? 20 : 8) {
                    ForEach(lyrics.lines) { line in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(large ? .largeTitle.bold() : (lyrics.isSynced ? .title2.bold() : .body))
                            if let reading = readings[line.id] {
                                Text(reading)
                                    .font(large ? .title3 : .subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                            .foregroundStyle(Color.primary)
                            .opacity(!lyrics.isSynced || line.id == current ? 1.0 : 0.35)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let t = line.time { onSeek(t) }
                            }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
            }
            .onChange(of: current) { _, index in
                if let index = index {
                    withAnimation(.easeInOut(duration: 0.4)) {
                        proxy.scrollTo(index, anchor: .center)
                    }
                }
            }
        }
    }
}

struct LyricsEditor: View {
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let onSave: () -> Void

    @State private var text: String

    init(track: Track, onSave: @escaping () -> Void) {
        self.track = track
        self.onSave = onSave
        _text = State(initialValue: LyricsStore.raw(for: track))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("Düz metin ya da [dk:sn.ss] zaman etiketli LRC yapıştırabilirsin. Zaman etiketliyse sözler şarkıyla birlikte akar.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                TextEditor(text: $text)
                    .font(.body)
                    .padding(.horizontal, 12)
            }
            .navigationTitle("Şarkı Sözleri")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Kaydet") {
                        LyricsStore.save(text, for: track)
                        onSave()
                        dismiss()
                    }
                }
            }
        }
    }
}
