import SwiftUI

struct SongsView: View {
    @ObservedObject var appSettings = AppSettings.shared
    enum Scope {
        case all
        case favorites
    }

    enum Sort: String, CaseIterable, Identifiable {
        case added = "Eklenme Tarihi"
        case title = "Şarkı Adı"
        case artist = "Sanatçı"
        var id: String { rawValue }
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var ui: UIState

    let scope: Scope

    @State private var searchText = ""
    @State private var sort: Sort = .title

    private var base: [Track] {
        scope == .favorites ? library.favorites : library.tracks
    }

    private var filteredTracks: [Track] {
        var list = base
        if !searchText.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.artist.localizedCaseInsensitiveContains(searchText)
                || $0.album.localizedCaseInsensitiveContains(searchText)
            }
        }
        switch sort {
        case .added:
            list.sort { $0.addedAt > $1.addedAt }
        case .title:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            list.sort { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        }
        return list
    }

    var body: some View {
        let tracks = filteredTracks
        Group {
            if base.isEmpty {
                EmptyStateView(
                    systemImage: scope == .favorites ? "heart" : "music.note.list",
                    title: scope == .favorites ? "Henüz favori yok" : "Kitaplığın boş",
                    message: scope == .favorites
                        ? "Bir şarkıyı sağa kaydırarak ya da oynatıcıdaki kalbe dokunarak favorile."
                        : "Sağ üstteki + ile müzik ekleyebilirsin.",
                    buttonTitle: scope == .all ? "Müzik Ekle" : nil,
                    action: { ui.showImporter = true }
                )
            } else if tracks.isEmpty {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "Sonuç bulunamadı",
                    message: "Farklı bir arama dene."
                )
            } else {
                List {
                    Section {
                        HStack(spacing: 12) {
                            playButton("Çal", icon: "play.fill", shuffled: false, filled: true, tracks: tracks)
                            playButton("Karıştır", icon: "shuffle", shuffled: true, filled: false, tracks: tracks)
                        }
                        .listRowSeparator(.hidden)
                    }

                    Section {
                        ForEach(tracks) { track in
                            TrackCell(track: track, context: tracks)
                        }
                    } footer: {
                        Text("\(tracks.count) şarkı")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await library.scanMusicFolder()
                }
            }
        }
        .navigationTitle(scope == .favorites ? "Favoriler" : "Şarkılar")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Şarkı, sanatçı veya albüm ara")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Picker("Sırala", selection: $sort) {
                        ForEach(Sort.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sırala")
            }
        }
    }

    private func playButton(_ title: String, icon: String, shuffled: Bool, filled: Bool, tracks: [Track]) -> some View {
        Button {
            Haptics.tap()
            player.playAll(tracks, shuffled: shuffled)
        } label: {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(filled ? Color.white : Theme.accent)
                .background(
                    filled ? Theme.accent : Theme.accent.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
        .buttonStyle(.borderless)
    }
}
