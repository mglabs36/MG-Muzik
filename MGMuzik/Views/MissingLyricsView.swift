import SwiftUI

/// Sözü olmayan şarkılar: kaynaklarda bulunamayanlar ve henüz aranmamış olanlar ayrı ayrı.
struct MissingLyricsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var bulkLyrics: BulkLyricsDownloader
    @State private var absent: [Track] = []
    @State private var waiting: [Track] = []
    @State private var loaded = false
    @State private var query = ""
    @State private var opened: Track?

    var body: some View {
        Group {
            if !loaded {
                ProgressView("Taranıyor…")
            } else if absent.isEmpty, waiting.isEmpty {
                EmptyStateView(systemImage: "checkmark.circle", title: "Eksik söz yok", message: "Kitaplığındaki bütün şarkıların sözü var.")
            } else {
                list
            }
        }
        .navigationTitle("Sözü Olmayan Şarkılar")
        .navigationBarTitleDisplayMode(.inline)
        .task { await scan() }
        // Söz indikçe veya elle eklendikçe şarkı listeden düşer.
        .onReceive(NotificationCenter.default.publisher(for: .mgLyricsUpdated).receive(on: DispatchQueue.main)) { note in
            guard let id = note.object as? UUID else { return }
            absent.removeAll { $0.id == id }
            waiting.removeAll { $0.id == id }
        }
        .onChange(of: bulkLyrics.isRunning) { _, running in if !running { Task { await scan() } } }
        .sheet(item: $opened, onDismiss: { Task { await scan() } }) { LyricsView(track: $0) }
    }

    private var list: some View {
        List {
            Section {
                if bulkLyrics.isRunning {
                    ProgressView(value: Double(bulkLyrics.done), total: Double(max(1, bulkLyrics.total)))
                    Text("\(bulkLyrics.done) / \(bulkLyrics.total) tarandı, \(bulkLyrics.found) şarkının sözü bulundu").font(.footnote).foregroundStyle(.secondary)
                    Button("Durdur", role: .destructive) { bulkLyrics.cancel() }
                } else {
                    Button { bulkLyrics.start(tracks: waiting + absent) } label: { Label("Hepsini Yeniden Ara", systemImage: "arrow.clockwise") }
                }
            } footer: {
                Text("Şarkıya dokunup sözünü kendin yapıştırabilirsin.")
            }
            section("Kaynaklarda Yok", absent, "Arandı ama hiçbir söz servisinde bulunamadı.")
            section("Henüz Aranmadı", waiting, "Hiç aranmadı ya da arama sırasında bağlantı kesildi.")
        }
        .searchable(text: $query, prompt: "Şarkı veya sanatçı")
    }

    @ViewBuilder
    private func section(_ title: String, _ all: [Track], _ note: String) -> some View {
        let key = query.searchKey
        let shown = key.isEmpty ? all : all.filter { ($0.title + " " + $0.artist).searchKey.contains(key) }
        if !shown.isEmpty {
            Section {
                ForEach(shown) { track in
                    Button { opened = track } label: { TrackRow(track: track, isCurrent: false, isPlaying: false).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                }
            } header: {
                Text("\(title) (\(shown.count))")
            } footer: {
                Text(note)
            }
        }
    }

    private func scan() async {
        let tracks = library.tracks.filter { !$0.isLongForm }
        let missing = await Task.detached(priority: .userInitiated) { tracks.filter { !LyricsService.hasLyrics($0) } }.value
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        let searched = LyricsService.searchedWithoutLuck()
        absent = missing.filter { searched.contains($0.id.uuidString) }
        waiting = missing.filter { !searched.contains($0.id.uuidString) }
        loaded = true
    }
}
