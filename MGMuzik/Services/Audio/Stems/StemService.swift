import Foundation

/// Çalan ve sıradaki şarkıyı arka planda vokal / müzik olarak ayırır.
@MainActor
final class StemService: ObservableObject {
    enum State: Equatable {
        case working(Double)
        case ready
        case failed(String)
    }

    @Published private(set) var states: [UUID: State] = [:]
    let levels = StemLevels()
    /// Şarkı çözülünce veya tamamen ayrılınca çağrılır.
    var changed: () -> Void = {}
    /// Çalınan saniye; ayırma önce buradan ileri gider.
    var playhead = 0.0

    static let longest = 15.0 * 60
    private nonisolated static let cacheLimit = 800_000_000
    private(set) var wantedTracks: [Track] = []
    private var wanted: [Track] { get { wantedTracks } set { wantedTracks = newValue } }
    private var songs: [UUID: StemSong] = [:]
    private var separator: VocalSeparator?
    private var busy = false

    func song(_ id: UUID) -> StemSong? { songs[id] }

    /// İlk sıradaki şarkı çalan, sonrakiler hazırlanacak olanlardır.
    func want(_ tracks: [Track]) {
        wanted = tracks
        let ids = Set(tracks.map(\.id))
        songs = songs.filter { ids.contains($0.key) }
        states = states.filter { ids.contains($0.key) }
        for track in tracks where songs[track.id] == nil && states[track.id] == nil {
            if let ready = StemSong.cached(track.id) {
                songs[track.id] = ready
                states[track.id] = .ready
            }
        }
        if tracks.isEmpty { separator = nil }
        pump()
    }

    func clearCache() {
        StemSong.trim(limit: 0, keep: Set(wanted.map(\.id)))
        objectWillChange.send()
    }

    private func isPending(_ track: Track) -> Bool {
        switch states[track.id] {
        case .ready, .failed: return false
        default: return true
        }
    }

    private func pump() {
        guard !busy, let track = wanted.first(where: isPending) else { return }
        guard track.duration <= Self.longest else {
            states[track.id] = .failed("15 dakikadan uzun kayıtlar ayrılamıyor.")
            return pump()
        }
        busy = true
        if states[track.id] == nil { states[track.id] = .working(0) }
        let id = track.id, url = track.fileURL, known = songs[id], near = id == wanted.first?.id ? playhead : 0
        let keep = Set(wanted.map(\.id)), engine = separator
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(StemSong, VocalSeparator?), Error> in
                Result {
                    guard let song = known else {
                        StemSong.trim(limit: Self.cacheLimit, keep: keep)
                        return (try StemSong.decode(id, from: AudioAlias.url(for: url)), engine)
                    }
                    let engine = try engine ?? VocalSeparator()
                    if let piece = song.nextPiece(near: near) { try autoreleasepool { try song.separate(piece, with: engine) } }
                    return (song, engine)
                }
            }.value
            guard let self else { return }
            self.busy = false
            self.finish(id, result, isNew: known == nil)
            self.pump()
        }
    }

    private func finish(_ id: UUID, _ result: Result<(StemSong, VocalSeparator?), Error>, isNew: Bool) {
        // Bu arada başka şarkıya geçilmiş ya da özellik kapatılmış olabilir.
        guard wanted.contains(where: { $0.id == id }) else { return }
        switch result {
        case .success(let (song, engine)):
            songs[id] = song
            separator = engine
            states[id] = song.isComplete ? .ready : .working(song.progress)
            if isNew || song.isComplete { changed() }
        case .failure(let error):
            if case StemSong.Problem.noSpace = error { states[id] = .failed("Telefonda yeterli boş yer yok.") }
            else { states[id] = .failed("Bu şarkı ayrılamadı.") }
        }
    }
}
