import SwiftUI

struct SearchView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var analysis: AnalysisStore
    @EnvironmentObject private var index: SearchIndex

    @State private var text = ""
    @State private var results = SearchResults()

    var body: some View {
        NavigationStack {
            Group {
                if text.isBlank {
                    browse
                } else if results.isEmpty {
                    EmptyStateView(systemImage: "questionmark.circle", title: "Sonuç yok",
                                   message: "“\(text)” için şarkı, sanatçı, albüm, tür, ruh hali veya söz bulunamadı.")
                } else {
                    resultList
                }
            }
            .navigationTitle("Ara")
            .searchable(text: $text, prompt: "Şarkı, sanatçı, söz, tür, ruh hali")
            .autocorrectionDisabled()
            .task(id: text) {
                // Yazarken her harfte değil, kısa bir duraklamada aranır.
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                results = index.search(text, library: library, analysis: analysis.results)
            }
        }
        .miniPlayerInset()
    }

    private func tracks(_ mood: Mood) -> [Track] {
        library.tracks.filter { analysis.results[$0.id]?.mood == mood }
    }

    // MARK: Boş arama: türlere ve ruh haline göz atma

    @ViewBuilder
    private var browse: some View {
        let moods = Mood.allCases.filter { !tracks($0).isEmpty }
        let genres = Array(library.genres.prefix(20))
        if moods.isEmpty && genres.isEmpty {
            EmptyStateView(systemImage: "magnifyingglass", title: "Kitaplığında ara",
                           message: "Şarkı, sanatçı, albüm, söz, tür veya “hüzünlü” gibi bir ruh hali yaz.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !moods.isEmpty {
                        tiles("Ruh Hali", moods.map { ($0.title, $0.icon, tracks($0)) })
                    }
                    if !genres.isEmpty {
                        tiles("Türler", genres.map { ($0, "guitars.fill", library.tracks(genre: $0)) })
                    }
                }
                .padding()
            }
        }
    }

    private func tiles(_ title: String, _ items: [(String, String, [Track])]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(items, id: \.0) { item in
                    NavigationLink { TrackGroupView(title: item.0, icon: item.1, tracks: item.2) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.1).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text("\(item.2.count) şarkı").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Sonuçlar

    private var resultList: some View {
        List {
            if !results.moods.isEmpty || !results.genres.isEmpty {
                Section("Ruh Hali ve Tür") {
                    ForEach(results.moods) { mood in
                        NavigationLink { TrackGroupView(title: mood.title, icon: mood.icon, tracks: tracks(mood)) } label: { Label(mood.title, systemImage: mood.icon) }
                    }
                    ForEach(results.genres, id: \.self) { genre in
                        NavigationLink { TrackGroupView(title: genre, icon: "guitars.fill", tracks: library.tracks(genre: genre)) } label: { Label(genre, systemImage: "guitars.fill") }
                    }
                }
            }
            if !results.artists.isEmpty {
                Section("Sanatçılar") {
                    ForEach(results.artists.prefix(8)) { artist in
                        NavigationLink { ArtistDetailView(artistID: artist.id) } label: { Label(artist.name, systemImage: "music.mic") }
                    }
                }
            }
            if !results.albums.isEmpty {
                Section("Albümler") {
                    ForEach(results.albums.prefix(8)) { album in
                        NavigationLink { AlbumDetailView(albumID: album.id) } label: {
                            HStack(spacing: 12) {
                                ArtworkView(track: album.artworkTrack, systemImage: "square.stack.fill").frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.name).lineLimit(1)
                                    Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            if !results.songs.isEmpty {
                Section("Şarkılar") {
                    ForEach(results.songs) { TrackCell(track: $0, context: results.songs) }
                }
            }
            if !results.lyricMatches.isEmpty {
                Section("Sözlerinde Geçenler") {
                    ForEach(results.lyricMatches, id: \.track.id) { match in
                        VStack(alignment: .leading, spacing: 2) {
                            TrackCell(track: match.track, context: results.lyricMatches.map(\.track))
                            Text("“\(match.line)”").font(.caption).italic().foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}
