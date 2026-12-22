import SwiftUI
import AVKit

// MARK: - Şarkı satırı

struct TrackRow: View {
    @ObservedObject var appSettings = AppSettings.shared
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track)
                .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? Theme.accent : Color.primary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if track.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(.pink)
            }
            if isCurrent {
                Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
            }
            Text(track.duration.clockString)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Etkileşimli şarkı hücresi (List içinde kullanılır)

private enum CellSheet: String, Identifiable {
    case playlist, edit, fixTags

    var id: String { rawValue }
}

struct TrackCell: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager

    let track: Track
    /// Bu şarkıya dokunulduğunda çalınacak liste.
    let context: [Track]
    /// Bir çalma listesinin içindeysek: silme yerine "listeden çıkar".
    var playlist: Playlist? = nil

    @State private var sheet: CellSheet?

    var body: some View {
        Button {
            Haptics.tap()
            player.play(track, in: context)
        } label: {
            TrackRow(
                track: track,
                isCurrent: player.currentTrack?.id == track.id,
                isPlaying: player.isPlaying
            )
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                library.toggleFavorite(track)
            } label: {
                Label(track.isFavorite ? "Favoriden Çıkar" : "Favori",
                      systemImage: track.isFavorite ? "heart.slash" : "heart")
            }
            .tint(.pink)
        }
        .swipeActions(edge: .trailing) {
            if let playlist = playlist {
                Button(role: .destructive) {
                    library.remove(track, from: playlist)
                } label: {
                    Label("Çıkar", systemImage: "minus.circle")
                }
            } else {
                Button(role: .destructive) {
                    deleteTrack()
                } label: {
                    Label("Sil", systemImage: "trash")
                }
            }
        }
        .contextMenu {
            Button {
                player.playNext(track)
            } label: {
                Label("Sıradaki Olarak Çal", systemImage: "forward.end")
            }
            Button {
                player.addToQueue(track)
            } label: {
                Label("Sıraya Ekle", systemImage: "text.badge.plus")
            }
            Button {
                sheet = .playlist
            } label: {
                Label("Çalma Listesine Ekle", systemImage: "music.note.list")
            }
            Button {
                sheet = .edit
            } label: {
                Label("Bilgileri Düzenle", systemImage: "pencil")
            }
            Button {
                sheet = .fixTags
            } label: {
                Label("Etiketleri Otomatik Düzelt", systemImage: "wand.and.stars")
            }
            Button {
                library.toggleFavorite(track)
            } label: {
                Label(track.isFavorite ? "Favoriden Çıkar" : "Favorilere Ekle",
                      systemImage: track.isFavorite ? "heart.slash" : "heart")
            }
            Divider()
            Button(role: .destructive) {
                deleteTrack()
            } label: {
                Label("Kitaplıktan Sil", systemImage: "trash")
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .playlist:
                AddToPlaylistSheet(track: track)
            case .edit:
                TrackEditSheet(track: track)
            case .fixTags:
                TagLookupSheet(track: track)
            }
        }
    }

    private func deleteTrack() {
        player.trackRemoved(track)
        library.delete(track)
    }
}

// MARK: - Koleksiyon başlığı (albüm, sanatçı, çalma listesi)

struct CollectionHeader: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var player: AudioPlayerManager

    let title: String
    let subtitle: String
    let artworkTrack: Track?
    let tracks: [Track]
    var systemImage: String = "music.note"
    var cover: UIImage? = nil

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                } else {
                    ArtworkView(track: artworkTrack, cornerRadius: 16, systemImage: systemImage)
                }
            }
                .frame(width: 190, height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.black.opacity(0.25), radius: 14, y: 6)

            VStack(spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    Haptics.tap()
                    player.playAll(tracks, shuffled: false)
                } label: {
                    Label("Çal", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(Color.white)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.borderless)

                Button {
                    Haptics.tap()
                    player.playAll(tracks, shuffled: true)
                } label: {
                    Label("Karıştır", systemImage: "shuffle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(Theme.accent)
                        .background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.borderless)
            }
            .disabled(tracks.isEmpty)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

// MARK: - Yatay kartlar

struct TrackCard: View {
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(track: track, cornerRadius: 12)
                .frame(width: 140, height: 140)
                .shadow(color: Color.black.opacity(0.15), radius: 6, y: 3)
            Text(track.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(track.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 140, alignment: .leading)
    }
}

struct AlbumCard: View {
    let album: Album
    var width: CGFloat = 140

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(track: album.artworkTrack, cornerRadius: 12, systemImage: "square.stack.fill")
                .frame(width: width, height: width)
                .shadow(color: Color.black.opacity(0.15), radius: 6, y: 3)
            Text(album.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(album.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

// MARK: - Boş durum

struct EmptyStateView: View {
    @ObservedObject var appSettings = AppSettings.shared
    let systemImage: String
    let title: String
    let message: String
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 60))
                .foregroundStyle(Theme.gradient)
            Text(title)
                .font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let buttonTitle = buttonTitle, let action = action {
                Button(action: action) {
                    Text(buttonTitle)
                        .font(.headline)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - AirPlay

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white
        view.activeTintColor = UIColor.white
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
