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
    @State private var pendingJPEG: Data?
    @State private var pendingImage: UIImage?
    @State private var removeArt = false
    @State private var writeToFile = true
    @State private var isSaving = false
    @State private var notice: String?

    private static let unknownArtist = "Bilinmeyen Sanatçı"
    private static let unknownAlbum = "Bilinmeyen Albüm"

    init(track: Track) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _album = State(initialValue: track.album)
    }

    private var current: Track {
        library.tracks.first(where: { $0.id == track.id }) ?? track
    }

    private var canWriteFile: Bool {
        TagWriter.canWrite(fileName: current.fileName)
    }

    private var hasShownArtwork: Bool {
        if pendingImage != nil { return true }
        return current.hasArtwork && !removeArt
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kapak") {
                    HStack(spacing: 16) {
                        artworkPreview
                            .frame(width: 90, height: 90)
                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $pickerItem, matching: .images) {
                                Label("Fotoğraf Seç", systemImage: "photo")
                            }
                            if hasShownArtwork {
                                Button(role: .destructive) {
                                    pendingImage = nil
                                    pendingJPEG = nil
                                    removeArt = true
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
                    if canWriteFile {
                        Toggle("Ses dosyasına da yaz", isOn: $writeToFile)
                    } else {
                        Label("Bu dosya biçimi dosyaya yazmayı desteklemiyor", systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(footerText)
                }
            }
            .disabled(isSaving)
            .overlay {
                if isSaving {
                    ProgressView("Dosyaya yazılıyor…")
                        .padding(22)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .navigationTitle("Bilgileri Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("İptal") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Kaydet") {
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
            }
            .onChange(of: pickerItem) { item in
                guard let item = item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = LibraryStore.downsizedJPEG(from: data),
                       let image = UIImage(data: jpeg) {
                        pendingJPEG = jpeg
                        pendingImage = image
                        removeArt = false
                    }
                    pickerItem = nil
                }
            }
            .alert(
                "Bilgi",
                isPresented: Binding(
                    get: { notice != nil },
                    set: { if !$0 { notice = nil; dismiss() } }
                )
            ) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
        }
    }

    private var footerText: String {
        if canWriteFile && writeToFile {
            return "Değişiklikler hem MG Müzik'e hem de ses dosyasının kendisine yazılır. Dosya önce geçici bir kopyada yazılıp doğrulanır; sorun çıkarsa orijinal dosya korunur."
        }
        return "Değişiklikler yalnızca MG Müzik içinde saklanır; ses dosyasının kendisi değişmez."
    }

    @ViewBuilder
    private var artworkPreview: some View {
        if let image = pendingImage {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay(Image(uiImage: image).resizable().scaledToFill())
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if removeArt {
            ArtworkView(track: nil, cornerRadius: 12)
        } else {
            ArtworkView(track: current, cornerRadius: 12)
        }
    }

    private func clean(_ text: String, fallback: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : t
    }

    private func save() async {
        let base = current
        let newTitle = clean(title, fallback: base.title)
        let newArtist = clean(artist, fallback: Self.unknownArtist)
        let newAlbum = clean(album, fallback: Self.unknownAlbum)

        var fileNote: String?
        var fileWritten = false

        if canWriteFile && writeToFile {
            isSaving = true
            let values = TagValues(
                title: newTitle,
                artist: newArtist == Self.unknownArtist ? "" : newArtist,
                album: newAlbum == Self.unknownAlbum ? "" : newAlbum,
                artwork: pendingJPEG,
                removeArtwork: removeArt
            )
            do {
                try await TagWriter.write(values, to: base.fileURL)
                fileWritten = true
            } catch {
                fileNote = "Ses dosyasına yazılamadı: \(error.localizedDescription) Değişiklikler yalnızca uygulamada kaydedildi."
            }
            isSaving = false
        }

        library.updateTrack(base, title: newTitle, artist: newArtist, album: newAlbum)
        if let jpeg = pendingJPEG {
            library.setArtwork(for: base, imageData: jpeg)
        } else if removeArt {
            library.removeArtwork(for: base)
        }

        if let updated = library.tracks.first(where: { $0.id == base.id }) {
            player.refreshCurrent(updated)
            if fileWritten { player.reloadCurrentFile(updated) }
        }
        Haptics.success()

        if let note = fileNote {
            notice = note
        } else {
            dismiss()
        }
    }
}
