import Accelerate
import AVFoundation

/// Bir şarkının çözülmüş sesi ve ondan ayrılmış vokali. İkisi de önbellekte dosya olarak durur, belleğe sayfa sayfa alınır.
final class StemSong: @unchecked Sendable {
    enum Problem: Error { case unreadable, noSpace }

    let id: UUID
    let rate: Double
    let frames: Int
    /// Bir parçanın başından sonrakinin başına kadar geçen örnek sayısı ve komşu parçaların harmanlandığı bölge.
    let step: Int
    let overlap: Int
    let pieces: Int
    private let folder: URL
    private let source: UnsafeMutablePointer<Int16>
    private let vocals: UnsafeMutablePointer<Int16>
    private let bytes: Int
    private let lock = NSLock()
    private var done: [Bool]
    private lazy var toModel = Sinc(cutoff: min(1, VocalSeparator.rate / rate))
    private lazy var fromModel = Sinc(cutoff: min(1, rate / VocalSeparator.rate))

    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Ayirma", isDirectory: true)
    }
    private static func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private struct Info: Codable { var rate: Double; var frames: Int }

    private init(id: UUID, rate: Double, frames: Int, complete: Bool) throws {
        self.id = id
        self.rate = rate
        self.frames = frames
        let ratio = rate / VocalSeparator.rate, share = 48000
        overlap = Int(Double(share) * ratio)
        step = Int(Double(VocalSeparator.usable - share) * ratio)
        pieces = max(1, (frames - overlap + step - 1) / step)
        done = Array(repeating: complete, count: pieces)
        folder = Self.folder(id)
        bytes = frames * 4
        let first = try Self.map(Self.folder(id).appendingPathComponent("kaynak"), frames * 4)
        source = first
        do { vocals = try Self.map(Self.folder(id).appendingPathComponent("vokal"), frames * 4) } catch { munmap(first, frames * 4); throw error }
    }

    private static func map(_ url: URL, _ bytes: Int) throws -> UnsafeMutablePointer<Int16> {
        let file = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard file >= 0 else { throw Problem.unreadable }
        defer { close(file) }
        guard ftruncate(file, off_t(bytes)) == 0, let p = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), p != MAP_FAILED else { throw Problem.unreadable }
        return p.assumingMemoryBound(to: Int16.self)
    }

    deinit {
        munmap(source, bytes)
        munmap(vocals, bytes)
    }

    /// Daha önce tamamen ayrılmış şarkıyı açar.
    static func cached(_ id: UUID) -> StemSong? {
        let place = folder(id)
        guard let data = try? Data(contentsOf: place.appendingPathComponent("tamam")), let info = try? JSONDecoder().decode(Info.self, from: data),
              ["kaynak", "vokal"].allSatisfy({ ((try? FileManager.default.attributesOfItem(atPath: place.appendingPathComponent($0).path))?[.size] as? Int) == info.frames * 4 })
        else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: place.path)
        return try? StemSong(id: id, rate: info.rate, frames: info.frames, complete: true)
    }

    /// Şarkıyı baştan sona çözer. Vokal ayırma ayrıca `separate` ile parça parça yapılır.
    static func decode(_ id: UUID, from url: URL) throws -> StemSong {
        let file = try AVAudioFile(forReading: url), format = file.processingFormat
        let frames = Int(file.length)
        guard frames > 0, format.channelCount <= 2, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else { throw Problem.unreadable }
        let place = folder(id)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        // Disk dolarsa eşlenmiş dosyaya yazmak uygulamayı kapatır; yer önceden denetlenir.
        let free = (try? place.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? 0
        guard free > frames * 8 + 300_000_000 else { throw Problem.noSpace }
        let song = try StemSong(id: id, rate: format.sampleRate, frames: frames, complete: false)
        var at = 0
        while at < frames {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(65536, frames - at)))
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData else { break }
            for c in 0..<2 { write(data[format.channelCount == 1 ? 0 : c], count: n, to: song.source + at * 2 + c) }
            at += n
        }
        return song
    }

    private static func write(_ from: UnsafePointer<Float>, count: Int, to target: UnsafeMutablePointer<Int16>) {
        var scaled = [Float](repeating: 0, count: count), gain: Float = 32767, low: Float = -32767, high: Float = 32767
        vDSP_vsmul(from, 1, &gain, &scaled, 1, vDSP_Length(count))
        vDSP_vclip(scaled, 1, &low, &high, &scaled, 1, vDSP_Length(count))
        vDSP_vfixr16(scaled, 1, target, 2, vDSP_Length(count))
    }

    // MARK: Ayırma

    var progress: Double { lock.withLock { Double(done.lazy.filter { $0 }.count) / Double(pieces) } }
    var isComplete: Bool { lock.withLock { done.allSatisfy { $0 } } }

    /// Çalınan yere en yakın, henüz ayrılmamış parça.
    func nextPiece(near seconds: Double) -> Int? {
        let at = Int(max(0, seconds) * rate)
        var first = min(pieces - 1, at / step)
        if first > 0, at % step < overlap { first -= 1 }
        return lock.withLock { done[first...].firstIndex(of: false) ?? done[..<first].firstIndex(of: false) }
    }

    func isReady(_ from: Int, _ count: Int) -> Bool {
        lock.withLock {
            let first = min(pieces - 1, from / step), last = min(pieces - 1, (from + count - 1) / step)
            if from % step < overlap, first > 0, from / step == first, !done[first - 1] { return false }
            return done[first...last].allSatisfy { $0 }
        }
    }

    func separate(_ piece: Int, with separator: VocalSeparator) throws {
        let begin = piece * step, count = min(step + overlap, frames - begin), ratio = VocalSeparator.rate / rate
        let native = abs(ratio - 1) < 1e-9
        // Modelin göreceği aralık, çevresindeki gerçek sesle birlikte
        let lead = Int((Double(VocalSeparator.lead) / ratio).rounded(.up)) + Sinc.half + 2
        let span = Int((Double(VocalSeparator.inputLength) / ratio).rounded(.up)) + 2 * (Sinc.half + 2)
        func take(_ channel: Int) -> [Float] {
            let from = native ? begin - VocalSeparator.lead : begin - lead, size = native ? VocalSeparator.inputLength : span
            var out = [Float](repeating: 0, count: size)
            let a = max(0, from), b = min(frames, from + size)
            if b > a {
                out.withUnsafeMutableBufferPointer {
                    vDSP_vflt16(source + a * 2 + channel, 2, $0.baseAddress! + (a - from), 1, vDSP_Length(b - a))
                }
                var scale: Float = 1 / 32767
                vDSP_vsmul(out, 1, &scale, &out, 1, vDSP_Length(size))
            }
            guard !native else { return out }
            return toModel.read(out, start: Double(lead) - Double(VocalSeparator.lead) / ratio, step: 1 / ratio, count: VocalSeparator.inputLength)
        }
        let voice = try separator.run(take(0), take(1))
        for (channel, data) in [voice.left, voice.right].enumerated() {
            var part = native ? Array(data[VocalSeparator.lead..<(VocalSeparator.lead + count)])
                              : fromModel.read(data, start: Double(VocalSeparator.lead), step: ratio, count: count)
            for k in 0..<min(overlap, count) where piece > 0 { part[k] *= (Float(k) + 0.5) / Float(overlap) }
            if piece < pieces - 1 { for k in 0..<(count - step) { part[step + k] *= 1 - (Float(k) + 0.5) / Float(overlap) } }
            // Harmanlanan bölgede önceki parçanın üstüne eklenir.
            var old = [Float](repeating: 0, count: count)
            vDSP_vflt16(vocals + begin * 2 + channel, 2, &old, 1, vDSP_Length(count))
            var gain: Float = 1 / 32767
            vDSP_vsma(old, 1, &gain, part, 1, &part, 1, vDSP_Length(count))
            Self.write(part, count: count, to: vocals + begin * 2 + channel)
        }
        let finished = lock.withLock { done[piece] = true; return done.allSatisfy { $0 } }
        if finished, let data = try? JSONEncoder().encode(Info(rate: rate, frames: frames)) {
            try? data.write(to: folder.appendingPathComponent("tamam"), options: .atomic)
        }
    }

    // MARK: Okuma

    /// Karışımı verilen seviyelerle yazar: çıkış = müzik × müzik seviyesi + vokal × vokal seviyesi.
    func read(_ from: Int, _ count: Int, channel: Int, start: StemLevels.Value, end: StemLevels.Value, into out: UnsafeMutablePointer<Float>) {
        let n = vDSP_Length(count), unit: Float = 1 / 32767
        var voice = [Float](repeating: 0, count: count)
        vDSP_vflt16(source + from * 2 + channel, 2, out, 1, n)
        vDSP_vflt16(vocals + from * 2 + channel, 2, &voice, 1, n)
        func ramp(_ data: UnsafeMutablePointer<Float>, _ a: Float, _ b: Float) {
            var value = a * unit, delta = (b - a) * unit / Float(count)
            vDSP_vrampmul(data, 1, &value, &delta, data, 1, n)
        }
        ramp(out, start.music, end.music)
        ramp(&voice, start.vocal - start.music, end.vocal - end.music)
        vDSP_vadd(out, 1, voice, 1, out, 1, n)
    }

    // MARK: Önbellek

    static func cacheSize() -> Int {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
    }

    /// En eski şarkılardan başlayarak yer açar; yarım kalmış olanları da siler.
    static func trim(limit: Int, keep: Set<UUID>) {
        let manager = FileManager.default
        let folders = ((try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { place in !keep.contains { $0.uuidString == place.lastPathComponent } }
        for place in folders where !manager.fileExists(atPath: place.appendingPathComponent("tamam").path) { try? manager.removeItem(at: place) }
        func age(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for place in folders.sorted(by: { age($0) < age($1) }) {
            guard cacheSize() > limit else { return }
            try? manager.removeItem(at: place)
        }
    }
}

/// Çalan sese uygulanan seviyeler; ayar değişince akan ses birkaç yüz milisaniyede uyar.
final class StemLevels: @unchecked Sendable {
    struct Value: Equatable {
        var music: Float
        var vocal: Float
        static let original = Value(music: 1, vocal: 1)
    }
    private let lock = NSLock()
    private var stored = Value.original
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Ayrılmış şarkıyı kısa tamponlar hâlinde oynatıcıya verir. Henüz ayrılmamış yerlerde özgün ses çalar.
final class StemFeed: @unchecked Sendable {
    let song: StemSong
    private let levels: StemLevels
    private let queue = DispatchQueue(label: "mg.ayirma.besleme", qos: .userInteractive)
    private var run = 0
    private var at = 0
    private var end = 0
    private var last: StemLevels.Value?
    private static let size = 4096, ahead = 6

    init(song: StemSong, levels: StemLevels) {
        self.song = song
        self.levels = levels
    }

    func start(_ player: AVAudioPlayerNode, format: AVAudioFormat, from: Int, to: Int, finished: @escaping @Sendable () -> Void) {
        queue.sync {
            run += 1
            at = from
            end = min(to, song.frames)
            last = nil
            for _ in 0..<Self.ahead { fill(player, format, run, finished) }
        }
    }

    func cancel() { queue.sync { run += 1 } }

    private func fill(_ player: AVAudioPlayerNode, _ format: AVAudioFormat, _ mine: Int, _ finished: @escaping @Sendable () -> Void) {
        guard mine == run, at < end else { return }
        let count = min(Self.size, end - at)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let out = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        let target = song.isReady(at, count) ? levels.value : .original
        for c in 0..<Int(format.channelCount) { song.read(at, count, channel: c, start: last ?? target, end: target, into: out[c]) }
        last = target
        at += count
        if at >= end {
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in finished() }
        } else {
            player.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [weak self] _ in
                self?.queue.async { self?.fill(player, format, mine, finished) }
            }
        }
    }
}
