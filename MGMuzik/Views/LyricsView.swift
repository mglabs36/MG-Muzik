import SwiftUI

struct LyricsView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var lyrics = Lyrics.empty
    @State private var loaded = false
    @State private var showEditor = false
    @State private var isFetching = false
    @State private var fetchMessage: String?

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
                    LyricsScroll(lyrics: lyrics, progress: player.progress) { time in
                        player.seek(to: time)
                    }
                }
            }
            .navigationTitle(track.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Düzenle") { showEditor = true }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Bitti") { dismiss() }
                }
            }
            .task(id: track.id) {
                lyrics = LyricsStore.load(for: track)
                loaded = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .mgLyricsUpdated)) { note in
                if (note.object as? UUID) == track.id {
                    lyrics = LyricsStore.load(for: track)
                    loaded = true
                }
            }
            .sheet(isPresented: $showEditor) {
                LyricsEditor(track: track) {
                    lyrics = LyricsStore.load(for: track)
                    loaded = true
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

extension LyricsView {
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
            fetchMessage = "Bu şarkı için çevrimiçi söz bulunamadı. Şarkı adı ve sanatçıyı düzenleyip tekrar deneyebilirsin."
        case .failed:
            fetchMessage = "İnternete bağlanılamadı. Bağlantını kontrol edip tekrar dene."
        }
    }
}

struct LyricsScroll: View {
    let lyrics: Lyrics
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
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(lyrics.isSynced ? .title2.bold() : .body)
                            .foregroundStyle(Color.primary)
                            .opacity(!lyrics.isSynced || line.id == current ? 1.0 : 0.35)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                            .onTapGesture {
                                if let t = line.time { onSeek(t) }
                            }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
            }
            .onChange(of: current) { index in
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
