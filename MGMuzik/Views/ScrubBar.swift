import SwiftUI

/// Sürüklenebilir ilerleme çubuğu. Parmağın hareketi kadar ilerler; dokunur dokunmaz zıplamaz.
struct ScrubBar: View {
    @ObservedObject var progress: PlaybackProgress
    let duration: Double
    var tint: Color = .white
    var track: Color = .white.opacity(0.25)
    var thickness: CGFloat = 5
    var showsTimes = true
    /// Boş değilse çizgi yerine dalga formu çizilir (0...1).
    var bars: [Float] = []
    var loop: LoopRange?
    /// Sürüklerken geçerli süreyi bildirir (nil = sürükleme yok).
    var onScrub: (Double?) -> Void = { _ in }
    let onSeek: (Double) -> Void

    @State private var origin: Double?
    @State private var value: Double = 0

    private var shown: Double { origin == nil ? progress.time : value }
    private var fraction: CGFloat { duration > 0 ? CGFloat(min(1, max(0, shown / duration))) : 0 }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    if bars.isEmpty {
                        Capsule().fill(track)
                        Capsule().fill(tint).frame(width: max(0, geo.size.width * fraction))
                    } else {
                        WaveformShape(bars: bars).fill(track)
                        WaveformShape(bars: bars).fill(tint)
                            .mask(alignment: .leading) { Rectangle().frame(width: max(0, geo.size.width * fraction)) }
                    }
                    if let loop, duration > 0 { LoopMarks(loop: loop, duration: duration, width: geo.size.width) }
                }
                .frame(height: bars.isEmpty ? (origin == nil ? thickness : thickness * 2) : (origin == nil ? 32 : 40))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { drag in
                            let start = origin ?? progress.time
                            if origin == nil { origin = start }
                            value = min(duration, max(0, start + Double(drag.translation.width / max(1, geo.size.width)) * duration))
                            onScrub(value)
                        }
                        .onEnded { _ in
                            onSeek(value)
                            origin = nil
                            onScrub(nil)
                        }
                )
                .animation(.easeOut(duration: 0.15), value: origin == nil)
            }
            .frame(height: bars.isEmpty ? (showsTimes ? 24 : 20) : 42)

            if showsTimes {
                HStack {
                    Text(shown.clockString)
                    Spacer()
                    Text("-" + max(duration - shown, 0).clockString)
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Şarkı konumu")
        .accessibilityValue("\(shown.clockString), toplam \(duration.clockString)")
        .accessibilityAdjustableAction { direction in
            onSeek(progress.time + (direction == .increment ? 10 : -10))
        }
    }
}

/// A–B tekrarının uçları ve arası
private struct LoopMarks: View {
    let loop: LoopRange
    let duration: Double
    let width: CGFloat

    private func x(_ time: Double) -> CGFloat { width * CGFloat(min(1, max(0, time / duration))) }

    var body: some View {
        ZStack(alignment: .leading) {
            if let end = loop.end {
                RoundedRectangle(cornerRadius: 4).fill(Theme.accent.opacity(0.3)).frame(width: max(2, x(end) - x(loop.start)), height: 38).offset(x: x(loop.start))
                mark("B").offset(x: x(end) - 9)
            }
            mark("A").offset(x: x(loop.start) - 9)
        }
        .allowsHitTesting(false)
    }

    private func mark(_ name: String) -> some View {
        VStack(spacing: 1) {
            Text(name).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white).frame(width: 18, height: 16).background(Theme.accent, in: RoundedRectangle(cornerRadius: 5))
            Rectangle().fill(Theme.accent).frame(width: 2, height: 32)
        }
        .offset(y: -9)
    }
}

private struct WaveformShape: Shape {
    let bars: [Float]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.width / CGFloat(bars.count), width = max(1, step * 0.6)
        for (i, bar) in bars.enumerated() {
            let height = max(width, rect.height * CGFloat(bar))
            path.addRoundedRect(in: CGRect(x: CGFloat(i) * step + (step - width) / 2, y: rect.midY - height / 2, width: width, height: height),
                                cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return path
    }
}

/// Yatay kaydırmayla şarkı değiştirme (mini oynatıcı ve kapak).
struct SwipeToSkip: ViewModifier {
    @EnvironmentObject private var player: AudioPlayerManager
    @State private var offset: CGFloat = 0
    @State private var horizontal: Bool?
    var travel: CGFloat = 240

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .opacity(1 - min(0.8, Double(abs(offset) / travel)))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { drag in
                        // Yön ilk harekette belirlenir; dikey harekette sayfa kapatma çalışmaya devam eder.
                        if horizontal == nil { horizontal = abs(drag.translation.width) > abs(drag.translation.height) }
                        if horizontal == true { offset = drag.translation.width }
                    }
                    .onEnded { drag in
                        defer { horizontal = nil }
                        guard horizontal == true else { return }
                        let x = drag.translation.width, throwX = drag.predictedEndTranslation.width
                        guard abs(x) > 60 || abs(throwX) > 180, x * throwX > 0 else {
                            withAnimation(.spring(response: 0.3)) { offset = 0 }
                            return
                        }
                        Haptics.tap()
                        let sign: CGFloat = x < 0 ? -1 : 1
                        withAnimation(.easeIn(duration: 0.12)) { offset = sign * travel }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            if sign < 0 { player.next() } else { player.previous(force: true) }
                            offset = -sign * travel * 0.6
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { offset = 0 }
                        }
                    }
            )
    }
}
