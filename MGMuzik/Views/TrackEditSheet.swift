import SwiftUI
import PhotosUI

struct TrackEditSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var pickerItem: PhotosPickerItem?

    init(track: Track) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _album = State(initialValue: track.album)
    }

    private var current: Track {
        library.tracks.first(where: { $0.id == track.id }) ?? track
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kapak") {
                    HStack(spacing: 16) {
                        ArtworkView(track: current, cornerRadius: 12)
                            .frame(width: 90, height: 90)
                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $pickerItem, matching: .images) {
                                Label("Fotoğraf Seç", systemImage: "photo")
                            }
                            if current.hasArtwork {
                                Button(role: .destructive) {
                                    library.removeArtwork(for: current)
                                    player.refreshCurrent(current)
                                } label: {
                                    Label("Kapağı Kaldır", systemImage: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Section("Bilgiler") {
                    TextField("Şarkı adı", text: $title)
                    TextField("Sanatçı", text: $artist)
                    TextField("Albüm", text: $album)
                }

                Section {
                    EmptyView()
                } footer: {
                    Text("Değişiklikler yalnızca MG Müzik içinde saklanır; ses dosyasının kendisi değişmez.")
                }
            }
            .navigationTitle("Bilgileri Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Kaydet") {
                        library.updateTrack(track, title: title, artist: artist, album: album)
                        if let updated = library.tracks.first(where: { $0.id == track.id }) {
                            player.refreshCurrent(updated)
                        }
                        Haptics.success()
                        dismiss()
                    }
                }
            }
            .onChange(of: pickerItem) { item in
                guard let item = item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        library.setArtwork(for: current, imageData: data)
                        player.refreshCurrent(current)
                    }
                    pickerItem = nil
                }
            }
        }
    }
}
