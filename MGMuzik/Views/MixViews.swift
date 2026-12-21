import SwiftUI

struct MixCard: View {
    let mix: Mix

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MixCover(tracks: mix.tracks, icon: mix.icon)
                .frame(width: 160, height: 160)
                .shadow(color: Color.black.opacity(0.15), radius: 6, y: 3)
            Text(mix.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(mix.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 160, alignment: .leading)
    }
}

/// Mix içindeki dört kapaktan oluşan görsel; kapak yoksa simge.
struct MixCover: View {
    let tracks: [Track]
    let icon: String

    var body: some View {
        let covers = Array(tracks.filter(\.hasArtwork).prefix(4))
        ZStack(alignment: .bottomLeading) {
            if covers.count >= 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { ArtworkView(track: covers[0], cornerRadius: 0); ArtworkView(track: covers[1], cornerRadius: 0) }
                    GridRow { ArtworkView(track: covers[2], cornerRadius: 0); ArtworkView(track: covers[3], cornerRadius: 0) }
                }
            } else {
                ArtworkView(track: covers.first, cornerRadius: 0, systemImage: icon)
            }
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .padding(8)
                .background(Color.black.opacity(0.55), in: Circle())
                .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct MixDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    let mix: Mix
    @State private var saved = false

    var body: some View {
        let tracks = mix.tracks.compactMap { library.track($0.id) }
        List {
            Section {
                CollectionHeader(title: mix.title, subtitle: "\(mix.subtitle) • \(tracks.count) şarkı",
                                 artworkTrack: tracks.first(where: \.hasArtwork) ?? tracks.first, tracks: tracks, systemImage: mix.icon)
                    .listRowSeparator(.hidden)
            }
            Section { ForEach(tracks) { TrackCell(track: $0, context: tracks) } }
        }
        .listStyle(.plain)
        .navigationTitle(mix.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    library.createPlaylist(named: mix.title, trackIDs: tracks.map(\.id))
                    saved = true
                    Haptics.success()
                } label: {
                    Image(systemName: saved ? "checkmark" : "text.badge.plus")
                }
                .disabled(saved)
                .accessibilityLabel("Çalma listesi olarak kaydet")
            }
        }
    }
}

/// Tür veya ruh hali gibi hazır bir şarkı grubu.
struct TrackGroupView: View {
    let title: String
    let icon: String
    let tracks: [Track]

    var body: some View {
        List {
            Section {
                CollectionHeader(title: title, subtitle: "\(tracks.count) şarkı", artworkTrack: tracks.first(where: \.hasArtwork) ?? tracks.first,
                                 tracks: tracks, systemImage: icon)
                    .listRowSeparator(.hidden)
            }
            Section { ForEach(tracks) { TrackCell(track: $0, context: tracks) } }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
