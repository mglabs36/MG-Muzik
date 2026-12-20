import SwiftUI

struct ArtistsView: View {
    @EnvironmentObject private var library: LibraryStore

    @State private var searchText = ""

    private var artists: [Artist] {
        let all = library.artists
        if searchText.isEmpty { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        let list = artists
        Group {
            if library.tracks.isEmpty {
                EmptyStateView(
                    systemImage: "music.mic",
                    title: "Sanatçı yok",
                    message: "Müzik ekledikçe sanatçıların burada görünür."
                )
            } else {
                List(list) { artist in
                    NavigationLink {
                        ArtistDetailView(artistID: artist.id)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(track: artist.artworkTrack, cornerRadius: 25, systemImage: "music.mic")
                                .frame(width: 50, height: 50)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artist.name)
                                    .font(.body)
                                    .lineLimit(1)
                                Text("\(artist.tracks.count) şarkı")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Sanatçılar")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Sanatçı ara")
    }
}

struct ArtistDetailView: View {
    @EnvironmentObject private var library: LibraryStore

    let artistID: String

    private var artist: Artist? {
        library.artists.first { $0.id == artistID }
    }

    var body: some View {
        if let artist = artist {
            List {
                Section {
                    CollectionHeader(
                        title: artist.name,
                        subtitle: "\(artist.tracks.count) şarkı",
                        artworkTrack: artist.artworkTrack,
                        tracks: artist.tracks,
                        systemImage: "music.mic"
                    )
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(artist.tracks) { track in
                        TrackCell(track: track, context: artist.tracks)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(artist.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            EmptyStateView(
                systemImage: "music.mic",
                title: "Sanatçı bulunamadı",
                message: "Bu sanatçının şarkıları silinmiş olabilir."
            )
        }
    }
}
