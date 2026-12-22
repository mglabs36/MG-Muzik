import SwiftUI

struct LibraryRootView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SongsView(scope: .all)
                    } label: {
                        row("Şarkılar", icon: "music.note", count: library.tracks.count)
                    }
                    NavigationLink {
                        AlbumsView()
                    } label: {
                        row("Albümler", icon: "square.stack.fill", count: library.albums.count)
                    }
                    NavigationLink {
                        ArtistsView()
                    } label: {
                        row("Sanatçılar", icon: "music.mic", count: library.artists.count)
                    }
                    if !library.genres.isEmpty {
                        NavigationLink {
                            GenresView()
                        } label: {
                            row("Türler", icon: "guitars.fill", count: library.genres.count)
                        }
                    }
                    NavigationLink {
                        FolderView()
                    } label: {
                        row("Klasörler", icon: "folder.fill", count: library.folder("").folders.count)
                    }
                    NavigationLink {
                        SongsView(scope: .favorites)
                    } label: {
                        row("Favoriler", icon: "heart.fill", count: library.favorites.count)
                    }
                    NavigationLink {
                        StatsView()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "chart.bar.fill")
                                .font(.title3)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 28)
                            Text("İstatistikler")
                                .font(.body)
                        }
                        .padding(.vertical, 4)
                    }
                }

                let recent = Array(library.recentlyAdded.prefix(6))
                if !recent.isEmpty {
                    Section("Son Eklenenler") {
                        ForEach(recent) { track in
                            TrackCell(track: track, context: recent)
                        }
                    }
                }
            }
            .navigationTitle("Kitaplık")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        ui.showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Müzik ekle")
                }
            }
        }
        .miniPlayerInset()
    }

    private func row(_ title: String, icon: String, count: Int) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            Text(title)
                .font(.body)
            Spacer()
            Text("\(count)")
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct GenresView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        List(library.genres, id: \.self) { genre in
            let tracks = library.tracks(genre: genre)
            NavigationLink { TrackGroupView(title: genre, icon: "guitars.fill", tracks: tracks) } label: {
                HStack {
                    Text(genre)
                    Spacer()
                    Text("\(tracks.count)").foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Türler")
        .navigationBarTitleDisplayMode(.inline)
    }
}
