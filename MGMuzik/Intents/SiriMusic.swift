import Combine
import Intents
import UIKit

/// “Hey Siri, MG Müzik'te Tarkan çal” gibi tek cümlelik istekler.
/// Apple bunun için ücretli geliştirici hesabıyla verilen Siri yetkisini ister;
/// yetki yalnızca Ad Hoc derlemesinde bulunur (MG_ADHOC=YES), yetkisiz çağrı uygulamayı kapatır.
@MainActor
enum SiriMusic {
    static let isAvailable = Bundle.main.object(forInfoDictionaryKey: "MGAdHoc") as? String == "YES"
    private static var cancellable: AnyCancellable?

    static func prepare(_ app: AppModel) {
        guard cancellable == nil else { return }
        cancellable = app.library.$tracks.map { _ in () }.merge(with: app.library.$playlists.map { _ in () })
            .debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            // Her dinlemede değişen sayaçlar için değil, yalnızca adlar değişince; sık çağrılırsa düğmeler gecikir.
            .compactMap { [weak app] _ in app.map { a in
                Set(a.library.tracks.map(\.artist)).hashValue ^ a.library.playlists.map(\.name).hashValue
            } }
            .removeDuplicates()
            .sink { [weak app] _ in if let app { teach(app) } }
        guard isAvailable, INPreferences.siriAuthorizationStatus() == .notDetermined else { return }
        INPreferences.requestSiriAuthorization { _ in
            Task { @MainActor in teach(app) }
        }
    }

    /// Siri'nin liste ve sanatçı adlarını doğru anlaması için kitaplık adları bildirilir.
    private static func teach(_ app: AppModel) {
        MusicShortcuts.updateAppShortcutParameters()
        guard isAvailable, INPreferences.siriAuthorizationStatus() == .authorized else { return }
        let artists = app.library.artists.filter { $0.tracks[0].hasKnownArtist }.sorted { $0.tracks.count > $1.tracks.count }.map(\.name)
        INVocabulary.shared().setVocabularyStrings(NSOrderedSet(array: artists), of: .mediaMusicArtistName)
        INVocabulary.shared().setVocabularyStrings(NSOrderedSet(array: app.library.playlists.map(\.name) + app.smartLists.lists.map(\.name)),
                                                  of: .mediaPlaylistTitle)
    }
}

extension AppModel {
    var siriPicker: SiriPicker {
        SiriPicker(library: library, smartLists: smartLists.lists, search: search, analysis: analysis.results)
    }
}

extension SiriRequest {
    init(_ search: INMediaSearch?) {
        self.init()
        guard let search else { return }
        switch search.mediaType {
        case .song: kind = .song
        case .artist: kind = .artist
        case .album: kind = .album
        case .playlist: kind = .playlist
        case .genre: kind = .genre
        default: kind = .any
        }
        name = search.mediaName ?? ""
        artist = search.artistName ?? ""
        album = search.albumName ?? ""
        genres = search.genreNames ?? []
        moods = search.moodNames ?? []
    }
}

final class SiriPlayHandler: NSObject, INPlayMediaIntentHandling {
    func resolveMediaItems(for intent: INPlayMediaIntent, with completion: @escaping ([INPlayMediaMediaItemResolutionResult]) -> Void) {
        Task { @MainActor in
            if let items = intent.mediaItems, !items.isEmpty {
                completion(INPlayMediaMediaItemResolutionResult.successes(with: items))
                return
            }
            let picker = AppModel.shared.siriPicker
            guard let pick = picker.pick(SiriRequest(intent.mediaSearch)), let first = picker.tracks(pick).first else {
                completion([.unsupported()])
                return
            }
            var isSong = false
            if case .song = pick { isSong = true }
            let item = INMediaItem(identifier: pick.id, title: picker.title(pick), type: isSong ? .song : .music, artwork: nil,
                                   artist: isSong ? first.artist : nil)
            completion(INPlayMediaMediaItemResolutionResult.successes(with: [item]))
        }
    }

    func handle(intent: INPlayMediaIntent, completion: @escaping (INPlayMediaIntentResponse) -> Void) {
        Task { @MainActor in
            completion(INPlayMediaIntentResponse(code: await Self.play(intent) ? .success : .failure, userActivity: nil))
        }
    }

    @MainActor
    private static func play(_ intent: INPlayMediaIntent) async -> Bool {
        let app = AppModel.shared, player = app.player, picker = app.siriPicker
        let chosen = intent.mediaItems?.first?.identifier.flatMap(SiriPick.init(id:))
        if intent.resumePlayback == true, chosen == nil || chosen == .library, player.currentTrack != nil {
            player.play()
        } else {
            guard let pick = chosen ?? picker.pick(SiriRequest(intent.mediaSearch)) else { return false }
            let tracks = picker.tracks(pick)
            guard !tracks.isEmpty else { return false }
            switch intent.playbackQueueLocation {
            case .next where player.currentTrack != nil: tracks.reversed().forEach { player.playNext($0) }
            case .later where player.currentTrack != nil: tracks.forEach { player.addToQueue($0) }
            default: player.playAll(tracks, shuffled: intent.playShuffled ?? pick.shuffledByDefault)
            }
        }
        switch intent.playbackRepeatMode {
        case .all: player.setRepeat(.all)
        case .one: player.setRepeat(.one)
        case .none: player.setRepeat(.off)
        default: break
        }
        app.system.refresh()
        // Sesin gerçekten başlaması için sürecin biraz ayakta kalması gerekir.
        try? await Task.sleep(nanoseconds: 400_000_000)
        return true
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is INPlayMediaIntent ? SiriPlayHandler() : nil
    }
}
