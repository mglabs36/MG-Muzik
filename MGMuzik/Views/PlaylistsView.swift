import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Çalma listeleri ekranı

struct PlaylistsView: View {
    @EnvironmentObject private var library: LibraryStore

    @EnvironmentObject private var smart: SmartPlaylistStore
    @EnvironmentObject private var analysis: AnalysisStore

    @State private var newSmart: SmartPlaylist?
    @State private var showImport = false
    @State private var showNew = false
    @State private var newName = ""
    @State private var showRename = false
    @State private var renamingID: UUID?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            Group {
                if library.playlists.isEmpty && smart.lists.isEmpty {
                    EmptyStateView(
                        systemImage: "music.note.list",
                        title: "Çalma listesi yok",
                        message: "Sevdiğin şarkıları bir araya getirmek için ilk listeni oluştur.",
                        buttonTitle: "Liste Oluştur",
                        action: {
                            newName = ""
                            showNew = true
                        }
                    )
                } else {
                    List {
                        ForEach(smart.lists) { list in
                            let items = list.tracks(from: library.tracks, analysis: analysis.results)
                            NavigationLink { SmartPlaylistDetailView(id: list.id) } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(track: items.first(where: \.hasArtwork), cornerRadius: 10, systemImage: "gearshape.fill").frame(width: 56, height: 56)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(list.name).font(.body.weight(.medium)).lineLimit(1)
                                        Text("Akıllı liste • \(items.count) şarkı").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { smart.delete(list) } label: { Label("Sil", systemImage: "trash") }
                                Button { newSmart = list } label: { Label("Düzenle", systemImage: "slider.horizontal.3") }
                            }
                        }
                        ForEach(library.playlists) { playlist in
                            NavigationLink {
                                PlaylistDetailView(playlistID: playlist.id)
                            } label: {
                                PlaylistRow(playlist: playlist)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    library.deletePlaylist(playlist)
                                } label: {
                                    Label("Sil", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    renamingID = playlist.id
                                    renameText = playlist.name
                                    showRename = true
                                } label: {
                                    Label("Adı Değiştir", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    library.deletePlaylist(playlist)
                                } label: {
                                    Label("Sil", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Çalma Listeleri")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            newName = ""
                            showNew = true
                        } label: { Label("Yeni Çalma Listesi", systemImage: "music.note.list") }
                        Button { newSmart = SmartPlaylist() } label: { Label("Yeni Akıllı Liste", systemImage: "gearshape") }
                        Button { showImport = true } label: { Label("M3U Listesi İçe Aktar", systemImage: "square.and.arrow.down") }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Yeni çalma listesi")
                }
            }
            .sheet(item: $newSmart) { SmartPlaylistEditor(list: $0) }
            .fileImporter(isPresented: $showImport, allowedContentTypes: [.m3uPlaylist] + ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }) { result in
                if case .success(let url) = result { library.importM3U(from: url) }
            }
            .alert("Yeni Çalma Listesi", isPresented: $showNew) {
                TextField("Liste adı", text: $newName)
                Button("İptal", role: .cancel) {}
                Button("Oluştur") {
                    _ = library.createPlaylist(named: newName)
                }
            }
            .alert("Adı Değiştir", isPresented: $showRename) {
                TextField("Liste adı", text: $renameText)
                Button("İptal", role: .cancel) {}
                Button("Kaydet") {
                    if let id = renamingID,
                       let playlist = library.playlists.first(where: { $0.id == id }) {
                        library.renamePlaylist(playlist, to: renameText)
                    }
                }
            }
        }
        .miniPlayerInset()
    }
}

struct PlaylistRow: View {
    @EnvironmentObject private var library: LibraryStore

    let playlist: Playlist

    var body: some View {
        let items = library.tracks(in: playlist)
        let cover = items.first(where: { $0.hasArtwork }) ?? items.first
        HStack(spacing: 12) {
            Group {
                if let image = PlaylistCovers.image(playlist) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ArtworkView(track: cover, cornerRadius: 10, systemImage: "music.note.list")
                }
            }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text("\(items.count) şarkı")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Liste detayı

struct PlaylistDetailView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore

    let playlistID: UUID

    @State private var showPicker = false
    @State private var showPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var editMode = EditMode.inactive
    @State private var exported: ExportedList?

    private struct ExportedList: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var playlist: Playlist? {
        library.playlists.first { $0.id == playlistID }
    }

    var body: some View {
        if let playlist = playlist {
            let items = library.tracks(in: playlist)
            List {
                Section {
                    CollectionHeader(
                        title: playlist.name,
                        subtitle: "\(items.count) şarkı",
                        artworkTrack: items.first(where: { $0.hasArtwork }) ?? items.first,
                        tracks: items,
                        systemImage: "music.note.list",
                        cover: PlaylistCovers.image(playlist)
                    )
                    .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(items) { track in
                        TrackCell(track: track, context: items, playlist: playlist)
                    }
                    .onMove { source, destination in
                        library.moveTracks(in: playlist, from: source, to: destination)
                    }

                    Button {
                        showPicker = true
                    } label: {
                        Label("Şarkı Ekle", systemImage: "plus.circle.fill")
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(playlist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if editMode.isEditing {
                        Button("Bitti") { withAnimation { editMode = .inactive } }
                    } else {
                        Menu {
                            Button { withAnimation { editMode = .active } } label: { Label("Sırayı Düzenle", systemImage: "arrow.up.arrow.down") }
                            Button { showPhotos = true } label: { Label("Kapak Seç", systemImage: "photo") }
                            if playlist.coverStamp != nil {
                                Button(role: .destructive) { library.setCover(nil, for: playlist) } label: { Label("Kapağı Kaldır", systemImage: "trash") }
                            }
                            Button { exported = library.exportM3U(playlist).map(ExportedList.init) } label: { Label("M3U Olarak Dışa Aktar", systemImage: "square.and.arrow.up") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Liste işlemleri")
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self) { library.setCover(data, for: playlist) }
                    photo = nil
                }
            }
            .sheet(item: $exported) { ShareSheet(items: [$0.url]) }
            .sheet(isPresented: $showPicker) {
                SongPickerSheet(playlistID: playlistID)
            }
        } else {
            EmptyStateView(
                systemImage: "music.note.list",
                title: "Liste bulunamadı",
                message: "Bu çalma listesi silinmiş olabilir."
            )
        }
    }
}

// MARK: - Bir şarkıyı listeye ekleme

struct AddToPlaylistSheet: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Button {
                    newName = ""
                    showNew = true
                } label: {
                    Label("Yeni Çalma Listesi", systemImage: "plus.circle.fill")
                        .foregroundStyle(Theme.accent)
                }

                ForEach(library.playlists) { playlist in
                    Button {
                        library.add(track, to: playlist)
                        Haptics.success()
                        dismiss()
                    } label: {
                        HStack {
                            Text(playlist.name)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if playlist.trackIDs.contains(track.id) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Listeye Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Kapat") { dismiss() }
                }
            }
            .alert("Yeni Çalma Listesi", isPresented: $showNew) {
                TextField("Liste adı", text: $newName)
                Button("İptal", role: .cancel) {}
                Button("Oluştur") {
                    if let created = library.createPlaylist(named: newName) {
                        library.add(track, to: created)
                        Haptics.success()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Listeye toplu şarkı ekleme

struct SongPickerSheet: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let playlistID: UUID

    private var playlist: Playlist? {
        library.playlists.first { $0.id == playlistID }
    }

    var body: some View {
        NavigationStack {
            List(library.tracks) { track in
                Button {
                    toggle(track)
                } label: {
                    HStack {
                        TrackRow(track: track, isCurrent: false, isPlaying: false)
                        Image(systemName: isMember(track) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isMember(track) ? Theme.accent : Color.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .navigationTitle("Şarkı Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
    }

    private func isMember(_ track: Track) -> Bool {
        playlist?.trackIDs.contains(track.id) ?? false
    }

    private func toggle(_ track: Track) {
        guard let playlist = playlist else { return }
        Haptics.tap()
        if isMember(track) {
            library.remove(track, from: playlist)
        } else {
            library.add(track, to: playlist)
        }
    }
}

/// Sistem paylaşma penceresi.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
