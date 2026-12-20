import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var library: LibraryStore

    @State private var text = ""

    private var query: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Ara")
                .searchable(text: $text, prompt: "Şarkı, albüm veya sanatçı")
        }
        .miniPlayerInset()
    }

    @ViewBuilder
    private var content: some View {
        if query.isEmpty {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "Kitaplığında ara",
                message: "Şarkı, albüm veya sanatçı adı yaz."
            )
        } else {
            let songs = library.tracks.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.album.localizedCaseInsensitiveContains(query)
            }
            let albums = library.albums.filter {
                $0.name.localizedCaseInsensitiveContains(query)
            }
            let artists = library.artists.filter {
                $0.name.localizedCaseInsensitiveContains(query)
            }

            if songs.isEmpty && albums.isEmpty && artists.isEmpty {
                EmptyStateView(
                    systemImage: "questionmark.circle",
                    title: "Sonuç yok",
                    message: "“\(query)” için eşleşme bulunamadı."
                )
            } else {
                List {
                    if !artists.isEmpty {
                        Section("Sanatçılar") {
                            ForEach(artists) { artist in
                                NavigationLink {
                                    ArtistDetailView(artistID: artist.id)
                                } label: {
                                    Label(artist.name, systemImage: "music.mic")
                                }
                            }
                        }
                    }
                    if !albums.isEmpty {
                        Section("Albümler") {
                            ForEach(albums) { album in
                                NavigationLink {
                                    AlbumDetailView(albumID: album.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        ArtworkView(track: album.artworkTrack, systemImage: "square.stack.fill")
                                            .frame(width: 44, height: 44)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(album.name).lineLimit(1)
                                            Text(album.artist)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if !songs.isEmpty {
                        Section("Şarkılar") {
                            ForEach(songs) { track in
                                TrackCell(track: track, context: songs)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
