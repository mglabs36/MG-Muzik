import AppIntents
import Foundation

struct PlaylistEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Çalma Listesi"
    static var defaultQuery = PlaylistQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PlaylistQuery: EntityStringQuery {
    @MainActor
    private var all: [PlaylistEntity] {
        AppModel.shared.library.playlists.map { PlaylistEntity(id: $0.id, name: $0.name) }
    }

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [PlaylistEntity] { all.filter { identifiers.contains($0.id) } }

    @MainActor
    func entities(matching string: String) async throws -> [PlaylistEntity] {
        all.filter { $0.name.searchKey.contains(string.searchKey) }
    }

    @MainActor
    func suggestedEntities() async throws -> [PlaylistEntity] { all }
}

enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case emptyList, notFound, nothingPlaying

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .emptyList: return "Bu listede şarkı yok."
        case .notFound: return "Kitaplığında buna uyan bir şarkı bulamadım."
        case .nothingPlaying: return "Şu an çalan bir şarkı yok."
        }
    }
}

struct PlayPlaylistIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Çalma Listesini Çal"
    static var description = IntentDescription("Seçtiğin çalma listesini başlatır.")

    @Parameter(title: "Çalma Listesi") var playlist: PlaylistEntity
    @Parameter(title: "Karıştır", default: false) var shuffle: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$playlist) listesini çal") { \.$shuffle }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppModel.shared
        guard let list = app.library.playlists.first(where: { $0.id == playlist.id }) else { throw IntentProblem.notFound }
        let tracks = app.library.tracks(in: list)
        guard !tracks.isEmpty else { throw IntentProblem.emptyList }
        app.player.playAll(tracks, shuffled: shuffle)
        return .result(dialog: "\(list.name) çalıyor.")
    }
}

struct PlayMusicIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Müzik Çal"
    static var description = IntentDescription("Şarkı, sanatçı, albüm, tür veya ruh haline göre arayıp çalar.")

    @Parameter(title: "Ne çalınsın?", requestValueDialog: "Ne çalmamı istersin?") var query: String

    static var parameterSummary: some ParameterSummary { Summary("\(\.$query) çal") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppModel.shared
        let songs = app.search.search(query, library: app.library, analysis: app.analysis.results).songs
        guard let first = songs.first else { throw IntentProblem.notFound }
        app.player.play(first, in: songs)
        return .result(dialog: "\(first.title), \(first.artist) çalıyor.")
    }
}

struct ShuffleLibraryIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Kitaplığı Karıştır"

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = AppModel.shared
        let tracks = app.library.tracks.filter { !$0.isLongForm }
        guard !tracks.isEmpty else { throw IntentProblem.emptyList }
        app.player.playAll(tracks, shuffled: true)
        return .result()
    }
}

struct PlayForYouIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Senin İçin Mix'ini Çal"

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = AppModel.shared
        let tracks = app.mixes().first?.tracks ?? app.library.tracks
        guard !tracks.isEmpty else { throw IntentProblem.emptyList }
        app.player.playAll(tracks, shuffled: false)
        return .result()
    }
}

struct LikeSongIntent: AppIntent {
    static var title: LocalizedStringResource = "Çalan Şarkıyı Beğen"
    static var description = IntentDescription("Çalan şarkıyı favorilere ekler.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppModel.shared
        guard let id = app.player.currentTrack?.id, let track = app.library.track(id) else { throw IntentProblem.nothingPlaying }
        if !track.isFavorite { app.library.toggleFavorite(track) }
        return .result(dialog: "\(track.title) favorilerinde.")
    }
}

struct MusicShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayPlaylistIntent(), phrases: [
            "\(.applicationName) ile \(\.$playlist) listesini çal",
            "\(.applicationName) \(\.$playlist) çal",
            "\(.applicationName) ile çalma listesi çal"
        ], shortTitle: "Listeyi Çal", systemImageName: "music.note.list")
        AppShortcut(intent: LikeSongIntent(), phrases: [
            "\(.applicationName) ile bu şarkıyı beğen",
            "\(.applicationName) bu şarkıyı favorilere ekle"
        ], shortTitle: "Şarkıyı Beğen", systemImageName: "heart.fill")
        AppShortcut(intent: PlayMusicIntent(), phrases: [
            "\(.applicationName) ile müzik çal",
            "\(.applicationName) ile şarkı ara"
        ], shortTitle: "Müzik Çal", systemImageName: "magnifyingglass")
        AppShortcut(intent: ShuffleLibraryIntent(), phrases: [
            "\(.applicationName) ile karışık çal",
            "\(.applicationName) kitaplığımı karıştır"
        ], shortTitle: "Karışık Çal", systemImageName: "shuffle")
        AppShortcut(intent: PlayForYouIntent(), phrases: [
            "\(.applicationName) ile benim için çal"
        ], shortTitle: "Senin İçin", systemImageName: "sparkles")
        AppShortcut(intent: TogglePlaybackIntent(), phrases: [
            "\(.applicationName) oynat veya duraklat"
        ], shortTitle: "Oynat/Duraklat", systemImageName: "playpause.fill")
        AppShortcut(intent: NextTrackIntent(), phrases: [
            "\(.applicationName) sonraki şarkı"
        ], shortTitle: "Sonraki", systemImageName: "forward.fill")
    }
}
