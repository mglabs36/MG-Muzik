import SwiftUI

struct AlbumsView: View {
    @EnvironmentObject private var library: LibraryStore

    @State private var searchText = ""

    private var albums: [Album] {
        let all = library.albums
        if searchText.isEmpty { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
            || $0.artist.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        let list = albums
        Group {
            if library.tracks.isEmpty {
                EmptyStateView(
                    systemImage: "square.stack",
                    title: "Albüm yok",
                    message: "Müzik ekledikçe albümlerin burada görünür."
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                        ForEach(list) { album in
                            NavigationLink {
                                AlbumDetailView(albumID: album.id)
                            } label: {
                                AlbumCard(album: album, width: 160)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("Albümler")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Albüm veya sanatçı ara")
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject private var library: LibraryStore

    let albumID: String

    private var album: Album? {
        library.albums.first { $0.id == albumID }
    }

    var body: some View {
        if let album = album {
            List {
                Section {
                    CollectionHeader(
                        title: album.name,
                        subtitle: "\(album.artist) • \(album.tracks.count) şarkı",
                        artworkTrack: album.artworkTrack,
                        tracks: album.tracks,
                        systemImage: "square.stack.fill"
                    )
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(album.tracks) { track in
                        TrackCell(track: track, context: album.tracks)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(album.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            EmptyStateView(
                systemImage: "square.stack",
                title: "Albüm bulunamadı",
                message: "Bu albümdeki şarkılar silinmiş olabilir."
            )
        }
    }
}
