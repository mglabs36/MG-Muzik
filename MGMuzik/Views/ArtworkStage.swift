import SwiftUI

/// Oynatıcıdaki büyük kapak: hareketlerle kontrol, geçiş efektleri ve canlandırma.
struct ArtworkStage: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let track: Track
    var cornerRadius: CGFloat = 22

    var body: some View {
        ZStack {
            AnimatedArtwork(track: track, cornerRadius: cornerRadius, style: reduceMotion ? .off : settings.artworkAnimation,
                            feed: player.graph.feed, isPlaying: player.isPlaying, hasFeed: !player.isDolby)
                .id(track.id)
                .transition(reduceMotion ? .opacity : settings.artworkTransition.transition(player.direction))
        }
        .animation(settings.artworkTransition == .flip ? .easeInOut(duration: 0.6) : .easeInOut(duration: 0.4), value: track.id)
        .shadow(color: Color.black.opacity(0.45), radius: 24, y: 14)
        .scaleEffect(player.isPlaying ? 1 : 0.88)
        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)
        .modifier(SwipeToSkip(travel: 320))
        .onTapGesture {
            Haptics.tap()
            player.togglePlayPause()
        }
        .accessibilityElement()
        .accessibilityLabel("Albüm kapağı, \(track.title)")
        .accessibilityHint("Dokununca oynatır veya duraklatır, kaydırınca şarkı değiştirir.")
        .accessibilityAddTraits(.isButton)
    }
}

extension ArtworkTransitionStyle {
    func transition(_ direction: Int) -> AnyTransition {
        let forward = direction >= 0
        switch self {
        case .standard: return .scale(scale: 0.92).combined(with: .opacity)
        case .fade: return .opacity
        case .slide:
            return .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                               removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
        case .flip:
            let angle: Double = forward ? 90 : -90
            return .asymmetric(
                insertion: .modifier(active: FlipEffect(angle: angle), identity: FlipEffect(angle: 0)).animation(.easeOut(duration: 0.3).delay(0.3)),
                removal: .modifier(active: FlipEffect(angle: -angle), identity: FlipEffect(angle: 0)).animation(.easeIn(duration: 0.3))
            )
        case .zoom:
            return .asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity), removal: .scale(scale: 1.6).combined(with: .opacity))
        case .blur: return .modifier(active: BlurEffect(amount: 1), identity: BlurEffect(amount: 0))
        }
    }
}

private struct FlipEffect: ViewModifier {
    let angle: Double
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .opacity(abs(angle) >= 89 ? 0 : 1)
    }
}

private struct BlurEffect: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View { content.blur(radius: 30 * amount).opacity(1 - amount) }
}

/// Müziğin seviyesine göre nabız atan veya parçalanan kapak.
private struct AnimatedArtwork: View {
    @ObservedObject var appSettings = AppSettings.shared
    let track: Track
    let cornerRadius: CGFloat
    let style: ArtworkAnimation
    let feed: VisualizerFeed
    let isPlaying: Bool
    let hasFeed: Bool

    @StateObject private var follower = LevelFollower()

    var body: some View {
        if style == .off {
            ArtworkView(track: track, cornerRadius: cornerRadius)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !isPlaying)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                // Dolby parçalarda ses verisi alınamadığı için yumuşak bir ritim kullanılır.
                let level = follower.follow(isPlaying ? (hasFeed ? Double(feed.current().level) : 0.45 + 0.25 * sin(t * 4)) : 0, at: t)
                if style == .pulse {
                    ArtworkView(track: track, cornerRadius: cornerRadius)
                        .scaleEffect(0.97 + 0.07 * level.beat)
                        .background(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(Theme.accent)
                                .blur(radius: 26)
                                .opacity(0.75 * level.beat)
                                .scaleEffect(1.02 + 0.08 * level.beat)
                        )
                } else {
                    ShatteredArtwork(track: track, cornerRadius: cornerRadius, amount: level.beat, time: t)
                }
            }
            .aspectRatio(1, contentMode: .fit)
        }
    }
}

/// Seviyeyi yumuşatır; ani yükselişleri "vuruş" olarak öne çıkarır.
private final class LevelFollower: ObservableObject {
    private var beat = 0.0
    private var average = 0.0
    private var last = 0.0
    private var peak = 0.0

    func follow(_ level: Double, at time: Double) -> (level: Double, beat: Double) {
        let dt = min(0.1, max(0, time - last))
        last = time
        average += (level - average) * min(1, dt * 1.5)
        // Şarkının kendi seviyesine göre ölçülür: kısık kayıtlarda da vuruşlar belirgin olur.
        peak = max(level, peak - dt * 0.05)
        let hit = level < 0.02 ? 0 : min(1, max(0.12, (level - average) / max(0.05, peak - average)))
        beat = hit > beat ? hit : max(level < 0.02 ? 0 : 0.12, beat - dt * 2.2)
        return (level, beat)
    }
}

private struct ShatteredArtwork: View {
    let track: Track
    let cornerRadius: CGFloat
    let amount: Double
    let time: Double
    private let grid = 7

    var body: some View {
        Canvas { context, size in
            guard let art = context.resolveSymbol(id: 0) else { return }
            let side = min(size.width, size.height), tile = side / CGFloat(grid)
            let full = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            for row in 0..<grid {
                for column in 0..<grid {
                    let seed = Double(row * 31 + column * 17)
                    let dx = Double(column) - Double(grid - 1) / 2, dy = Double(row) - Double(grid - 1) / 2
                    // Dıştaki parçalar daha çok uçar, her parça kendi yönünde hafifçe salınır.
                    let push = amount * (0.5 + 0.5 * sin(seed)) * Double(tile) * 0.42
                    var piece = context
                    piece.translateBy(x: dx * push + sin(time * 1.7 + seed) * amount * 3, y: dy * push + cos(time * 1.4 + seed) * amount * 3)
                    let rect = CGRect(x: full.minX + CGFloat(column) * tile, y: full.minY + CGFloat(row) * tile, width: tile, height: tile)
                    piece.translateBy(x: rect.midX, y: rect.midY)
                    piece.rotate(by: .degrees(sin(seed * 2 + time) * amount * 14))
                    piece.translateBy(x: -rect.midX, y: -rect.midY)
                    piece.clip(to: Path(rect.insetBy(dx: amount > 0.02 ? 0.4 : -0.3, dy: amount > 0.02 ? 0.4 : -0.3)))
                    piece.draw(art, in: full)
                }
            }
        } symbols: {
            ArtworkView(track: track, cornerRadius: cornerRadius).frame(width: 340, height: 340).tag(0)
        }
        .padding(-24)
        .scaleEffect(0.88)
    }
}

/// Gerçek zamanlı spektrum veya osiloskop.
struct VisualizerView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var player: AudioPlayerManager
    let style: VisualizerStyle

    var body: some View {
        if player.isDolby {
            Text("Dolby parçalarda görselleştirme kullanılamaz")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else {
            let feed = player.graph.feed
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.isPlaying)) { _ in
                let frame = player.isPlaying ? feed.current() : VisualizerFeed.silent
                Canvas { context, size in
                    style == .spectrum ? bars(context, size, frame) : wave(context, size, frame)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func bars(_ context: GraphicsContext, _ size: CGSize, _ frame: VisualizerFeed.Frame) {
        let step = size.width / CGFloat(frame.bands.count)
        var path = Path()
        for (i, value) in frame.bands.enumerated() {
            let h = max(2, CGFloat(value) * size.height)
            path.addRoundedRect(in: CGRect(x: CGFloat(i) * step + 1, y: size.height - h, width: max(1, step - 2), height: h), cornerSize: CGSize(width: 2, height: 2))
        }
        context.fill(path, with: .linearGradient(Gradient(colors: [.white, Theme.accent]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
    }

    private func wave(_ context: GraphicsContext, _ size: CGSize, _ frame: VisualizerFeed.Frame) {
        var path = Path()
        for (i, value) in frame.wave.enumerated() {
            let point = CGPoint(x: size.width * CGFloat(i) / CGFloat(max(1, frame.wave.count - 1)),
                                y: size.height / 2 - CGFloat(min(1, max(-1, value * 1.4))) * size.height / 2)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }
}
