import SwiftUI

struct HomeView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var history: HistoryStore
    @EnvironmentObject private var analysis: AnalysisStore
    @EnvironmentObject private var updater: UpdateService

    @State private var mixes: [Mix] = []

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Günaydın"
        case 12..<18: return "İyi günler"
        case 18..<23: return "İyi akşamlar"
        default: return "İyi geceler"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty {
                    EmptyStateView(
                        systemImage: "music.note.house",
                        title: "MG Müzik'e hoş geldin",
                        message: "Cihazındaki müzikleri ekleyerek başla. Dosyalar uygulamasında “MG Müzik > Music” klasörüne attığın şarkılar da otomatik eklenir.",
                        buttonTitle: "Müzik Ekle",
                        action: { ui.showImporter = true }
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if let release = updater.available { updateCard(release) }
                            ForEach(appSettings.homeOrder.filter { !appSettings.homeHidden.contains($0) }) { section($0) }
                            NavigationLink { HomeLayoutView() } label: {
                                Label("Ana Sayfayı Düzenle", systemImage: "slider.horizontal.3").font(.subheadline.weight(.medium))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .navigationTitle(greeting)
            .task(id: "\(library.tracks.count)-\(history.entries.count)-\(analysis.results.count / 20)") {
                mixes = AppModel.shared.mixes()
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        ui.showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Müzik ekle")
                    Button {
                        ui.showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Ayarlar")
                }
            }
        }
        .miniPlayerInset()
    }

    @ViewBuilder
    private func section(_ section: HomeSection) -> some View {
        switch section {
        case .shuffle: heroCard
        case .mixes: mixRail
        case .recent: trackRail(section.title, library.recentlyPlayed)
        case .most: trackRail(section.title, library.mostPlayed)
        case .added: trackRail(section.title, library.recentlyAdded)
        case .albums: albumRail
        }
    }

    private func updateCard(_ release: UpdateService.Release) -> some View {
        NavigationLink { UpdateView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.app.fill").font(.title2).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Yeni sürüm hazır").font(.headline)
                    Text("MG Müzik \(release.version)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    private var heroCard: some View {
        Button {
            Haptics.tap()
            player.playAll(library.tracks, shuffled: true)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Karışık Çal")
                        .font(.title2.bold())
                    Text("\(library.tracks.count) şarkı • \(library.albums.count) albüm")
                        .font(.subheadline)
                        .opacity(0.85)
                }
                Spacer()
                Image(systemName: "shuffle.circle.fill")
                    .font(.system(size: 44))
            }
            .padding(20)
            .foregroundStyle(Color.white)
            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Theme.accent.opacity(0.35), radius: 14, y: 8)
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    @ViewBuilder
    private var mixRail: some View {
        if !mixes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sana Özel")
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(mixes) { mix in
                            NavigationLink { MixDetailView(mix: mix) } label: { MixCard(mix: mix) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    @ViewBuilder
    private func trackRail(_ title: String, _ list: [Track]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(list) { track in
                            Button {
                                Haptics.tap()
                                player.play(track, in: list)
                            } label: {
                                TrackCard(track: track)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    @ViewBuilder
    private var albumRail: some View {
        let albums = library.albums
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Albümler")
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(albums) { album in
                            NavigationLink {
                                AlbumDetailView(albumID: album.id)
                            } label: {
                                AlbumCard(album: album)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}
