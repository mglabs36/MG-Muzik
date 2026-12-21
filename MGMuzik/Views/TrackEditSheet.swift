import SwiftUI
import PhotosUI

struct TrackEditSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var genre: String
    @State private var year: String
    @State private var number: String
    @State private var canWriteFile = true
    @State private var pickerItem: PhotosPickerItem?
    @State private var pendingJPEG: Data?
    @State private var pendingImage: UIImage?
    @State private var removeArt = false
    @State private var writeToFile = true
    @State private var isSaving = false
    @State private var notice: String?

    init(track: Track) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.hasKnownArtist ? track.artist : "")
        _album = State(initialValue: track.hasKnownAlbum ? track.album : "")
        _genre = State(initialValue: track.genre)
        _year = State(initialValue: track.year)
        _number = State(initialValue: track.trackNumber)
    }

    private var current: Track {
        library.track(track.id) ?? track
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
                    field("Başlık", $title)
                    field("Sanatçı", $artist)
                    field("Albüm", $album)
                    field("Tür", $genre)
                    field("Yıl", $year).keyboardType(.numberPad)
                    field("Parça No", $number, prompt: "3 veya 3/12").keyboardType(.numbersAndPunctuation)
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
            .task {
                let url = current.fileURL
                canWriteFile = await Task.detached { TagIO.canWrite(url) }.value
            }
            .onChange(of: pickerItem) { _, item in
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

    private func field(_ label: String, _ text: Binding<String>, prompt: String = "Boş") -> some View {
        LabeledContent(label) {
            TextField(prompt, text: text).multilineTextAlignment(.trailing)
        }
    }

    private var footerText: String {
        if canWriteFile && writeToFile {
            return "Bilgiler ve kapak ses dosyasının içine yazılır; dosyayı başka uygulamada açınca da görünür. Dosya önce geçici bir kopyada yazılıp doğrulanır; sorun çıkarsa orijinal dosya korunur."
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

    private func save() async {
        func trimmed(_ t: String) -> String { t.trimmingCharacters(in: .whitespacesAndNewlines) }
        let base = current
        let values = TagValues(
            title: trimmed(title).isEmpty ? base.title : trimmed(title), artist: trimmed(artist), album: trimmed(album),
            genre: trimmed(genre), year: trimmed(year), trackNumber: trimmed(number),
            artwork: pendingJPEG, removeArtwork: removeArt && pendingJPEG == nil
        )
        isSaving = true
        let problem = await library.saveTags(base, values, toFile: canWriteFile && writeToFile)
        isSaving = false
        Haptics.success()
        if let problem {
            notice = "Ses dosyasına yazılamadı: \(problem) Değişiklikler yalnızca uygulamada kaydedildi."
        } else {
            dismiss()
        }
    }
}
