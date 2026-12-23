import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

@main
struct MGWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        MusicLiveActivity()
        if #available(iOS 18.0, *) {
            PlayControl()
            NextControl()
            ShuffleControl()
            FavoriteControl()
        }
    }
}

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private struct Cover: View {
    var id: String?
    var color: Int
    var side: CGFloat
    /// Sistem her görünümü resimleriyle birlikte saklar; küçük resim widget'ın daha çabuk yenilenmesini sağlar.
    private var image: UIImage? {
        id.flatMap(SharedStore.artworkURL).flatMap { UIImage(contentsOfFile: $0.path) }?
            .preparingThumbnail(of: CGSize(width: side * 2.5, height: side * 2.5))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Color(rgb: color), Color(rgb: color).opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: side * 0.42, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.18, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Ana ekran ve kilit ekranı widget'ı

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let state: NowPlayingSnapshot
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry { NowPlayingEntry(date: Date(), state: .empty) }
    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(NowPlayingEntry(date: Date(), state: SharedStore.load()))
    }
    /// Sıradaki şarkıların başlangıç anları önceden verilir; geçişte widget uygulamayı beklemez.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        PressLog.mark(.drawn)
        let entries = SharedStore.load().timeline(from: Date()).prefix(2).map { NowPlayingEntry(date: $0.date, state: $0.state) }
        completion(Timeline(entries: entries, policy: entries.count > 1 ? .atEnd : .never))
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedStore.widgetKind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(state: entry.state)
        }
        .configurationDisplayName("Şimdi Çalıyor")
        .description("Çalan şarkıyı ve sıradakileri gösterir; oynat, duraklat ve atla.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
    }
}

/// Dokunur dokunmaz simge değişir; uygulamanın yanıtı beklenmez.
private struct IconToggle: ToggleStyle {
    let on: String
    let off: String
    var size: CGFloat = 20

    func makeBody(configuration: Configuration) -> some View {
        Image(systemName: configuration.isOn ? on : off).font(.system(size: size)).foregroundStyle(.white)
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
    }
}

/// Sonraki düğmesi. Sistem açık/kapalı iki görüntüyü de önceden çizip sakladığından, basılır basılmaz
/// sıradaki şarkının görünümü bütün widget'ı kaplar; gerçek yenileme arkadan gelir.
private struct NextStyle: ToggleStyle {
    let preview: NowPlayingSnapshot?
    let size: CGSize
    let margins: EdgeInsets

    func makeBody(configuration: Configuration) -> some View {
        Image(systemName: "forward.fill").font(.system(size: 20)).foregroundStyle(.white)
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
            .overlay {
                if configuration.isOn, let preview {
                    GeometryReader { geo in
                        let at = geo.frame(in: .named("widget")).origin
                        let full = CGSize(width: size.width + margins.leading + margins.trailing, height: size.height + margins.top + margins.bottom)
                        NowPlayingWidgetView(state: preview, isPreview: true)
                            .padding(margins)
                            .frame(width: full.width, height: full.height)
                            .background { WidgetBackdrop(color: preview.color) }
                            .offset(x: -at.x - margins.leading, y: -at.y - margins.top)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}

private struct WidgetBackdrop: View {
    let color: Int
    var body: some View {
        ZStack {
            Color.black
            LinearGradient(colors: [Color(rgb: color).opacity(0.75), Color(rgb: color).opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

private struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetContentMargins) private var margins
    @Environment(\.widgetRenderingMode) private var rendering
    let state: NowPlayingSnapshot
    /// Yalnızca görüntü: düğmeleri çalışmaz.
    var isPreview = false

    var body: some View {
        if isPreview {
            content(size: .zero)
        } else {
            GeometryReader { geo in
                content(size: geo.size).frame(width: geo.size.width, height: geo.size.height)
            }
            .coordinateSpace(name: "widget")
            // Yeni bilgi solup belirmeden, doğrudan görünsün.
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
            .containerBackground(for: .widget) {
                switch family {
                case .accessoryCircular: AccessoryWidgetBackground()
                case .accessoryRectangular: Color.clear
                default: WidgetBackdrop(color: state.color)
                }
            }
        }
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        switch family {
        case .accessoryCircular:
            Group {
                if state.isPlaying {
                    Button(intent: QuickCommandIntent(.pause)) { Image(systemName: "pause.fill").font(.title2) }
                } else if state.isAwake {
                    Button(intent: QuickCommandIntent(.play)) { Image(systemName: "play.fill").font(.title2) }
                } else {
                    Button(intent: TogglePlaybackIntent()) { Image(systemName: "play.fill").font(.title2) }
                }
            }
            .buttonStyle(.plain)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("MG Müzik", systemImage: "music.note").font(.caption2)
                Text(state.title).font(.headline).lineLimit(1)
                Text(state.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            HStack(spacing: 14) {
                Cover(id: state.track?.id, color: state.color, side: 112)
                VStack(alignment: .leading, spacing: 3) {
                    brand
                    titles
                    Spacer(minLength: 0)
                    controls(size)
                }
                .frame(maxHeight: 116)
            }
        case .systemLarge:
            large(size)
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Cover(id: state.track?.id, color: state.color, side: 58)
                    Spacer()
                    play(size: 34, circle: true)
                }
                Spacer(minLength: 0)
                brand
                titles
            }
        }
    }

    private func large(_ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Cover(id: state.track?.id, color: state.color, side: 104)
                VStack(alignment: .leading, spacing: 3) {
                    brand
                    titles
                    Spacer(minLength: 0)
                    controls(size)
                }
                .frame(maxHeight: 104)
            }
            Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
            if state.next.isEmpty {
                Text("Sırada şarkı yok").font(.caption).foregroundStyle(.white.opacity(0.6))
            } else {
                Text("SIRADAKİ").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                ForEach(Array(state.next.prefix(3).enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 10) {
                        Cover(id: item.id, color: item.color, side: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.footnote.weight(.medium)).foregroundStyle(.white).lineLimit(1)
                            Text(item.artist).font(.caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if !state.lists.isEmpty {
                HStack(spacing: 8) {
                    ForEach(state.lists.prefix(3), id: \.id) { list in
                        Button(intent: PlayListButtonIntent(list: list.id)) {
                            Label(list.name, systemImage: "play.fill")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 6)
                                .background(.white.opacity(0.14), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var brand: some View {
        Label("MG Müzik", systemImage: "music.note")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.65))
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(family == .systemSmall ? 1 : 2).foregroundStyle(.white)
            Text(state.artist).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.75))
        }
    }

    private func controls(_ size: CGSize) -> some View {
        HStack(spacing: 18) {
            if state.isAwake {
                control(QuickCommandIntent(.previous), "backward.fill", "Önceki")
            } else {
                control(PreviousTrackIntent(), "backward.fill", "Önceki")
            }
            play(size: 24, circle: false)
            if isPreview {
                icon("forward.fill", 20)
            } else {
                Group {
                    if state.isAwake {
                        Toggle(isOn: false, intent: QuickCommandIntent(.next)) { Text("Sonraki") }
                    } else {
                        Toggle(isOn: false, intent: NextTrackIntent()) { Text("Sonraki") }
                    }
                }
                .toggleStyle(NextStyle(preview: rendering == .fullColor ? state.advanced : nil, size: size, margins: margins))
                .accessibilityLabel("Sonraki")
            }
            Spacer(minLength: 0)
            if isPreview {
                icon(state.track?.isFavorite == true ? "heart.fill" : "heart", 20)
            } else {
                Group {
                    if state.isAwake {
                        Toggle(isOn: state.track?.isFavorite ?? false, intent: QuickCommandIntent(.favorite)) { Text("Beğen") }
                    } else {
                        Toggle(isOn: state.track?.isFavorite ?? false, intent: FavoriteTrackIntent()) { Text("Beğen") }
                    }
                }
                    .toggleStyle(IconToggle(on: "heart.fill", off: "heart"))
                    .accessibilityLabel("Beğen")
            }
        }
    }

    private func icon(_ name: String, _ size: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: size)).foregroundStyle(.white).frame(minWidth: 28, minHeight: 28)
    }

    @ViewBuilder
    private func play(size: CGFloat, circle: Bool) -> some View {
        if isPreview {
            icon(circle ? "pause.circle.fill" : "pause.fill", size)
        } else {
            livePlay(size: size, circle: circle)
        }
    }

    private func livePlay(size: CGFloat, circle: Bool) -> some View {
        Group {
            if state.isPlaying {
                Toggle(isOn: true, intent: QuickCommandIntent(.pause)) { Text("Oynat") }
            } else if state.isAwake {
                Toggle(isOn: false, intent: QuickCommandIntent(.play)) { Text("Oynat") }
            } else {
                Toggle(isOn: false, intent: TogglePlaybackIntent()) { Text("Oynat") }
            }
        }
            .toggleStyle(IconToggle(on: circle ? "pause.circle.fill" : "pause.fill", off: circle ? "play.circle.fill" : "play.fill", size: size))
            .accessibilityLabel(state.isPlaying ? "Duraklat" : "Oynat")
    }

    @ViewBuilder
    private func control<I: AppIntent>(_ intent: I, _ name: String, _ label: String) -> some View {
        if isPreview {
            icon(name, 20)
        } else {
            Button(intent: intent) { icon(name, 20).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
        }
    }
}

// MARK: - Denetim Merkezi, kilit ekranı ve Eylem Düğmesi (iOS 18+)

@available(iOS 18.0, *)
struct PlayStateProvider: ControlValueProvider {
    let previewValue = false
    func currentValue() async throws -> Bool { SharedStore.load().isPlaying }
}

@available(iOS 18.0, *)
struct PlayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PlayControl", provider: PlayStateProvider()) { playing in
            ControlWidgetToggle("MG Müzik", isOn: playing, action: SetPlayingIntent()) { on in
                Label(on ? "Çalıyor" : "Duraklatıldı", systemImage: on ? "pause.fill" : "play.fill")
            }
            .tint(.purple)
        }
        .displayName("Oynat / Duraklat")
    }
}

@available(iOS 18.0, *)
struct NextControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NextControl") {
            ControlWidgetButton(action: NextTrackIntent()) { Label("Sonraki Şarkı", systemImage: "forward.fill") }
        }
        .displayName("Sonraki Şarkı")
    }
}

@available(iOS 18.0, *)
struct ShuffleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ShuffleControl") {
            ControlWidgetButton(action: ShuffleAllIntent()) { Label("Karışık Çal", systemImage: "shuffle") }
        }
        .displayName("Karışık Çal")
    }
}

@available(iOS 18.0, *)
struct FavoriteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "FavoriteControl") {
            ControlWidgetButton(action: FavoriteTrackIntent()) { Label("Şarkıyı Beğen", systemImage: "heart.fill") }
        }
        .displayName("Şarkıyı Beğen")
    }
}

// MARK: - Canlı Etkinlik ve Dynamic Island

struct MusicLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MusicActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Cover(id: context.state.trackID, color: context.state.color, side: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.title).font(.headline).lineLimit(1)
                    Text(context.state.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    ActivityProgress(state: context.state)
                }
                ActivityButton(intent: TogglePlaybackIntent(), icon: context.state.isPlaying ? "pause.fill" : "play.fill", label: "Oynat veya duraklat")
                ActivityButton(intent: NextTrackIntent(), icon: "forward.fill", label: "Sonraki")
            }
            .padding(14)
            .activityBackgroundTint(Color.black.opacity(0.65))
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Cover(id: context.state.trackID, color: context.state.color, side: 52) }
                DynamicIslandExpandedRegion(.trailing) {
                    ActivityButton(intent: FavoriteTrackIntent(), icon: context.state.isFavorite ? "heart.fill" : "heart", label: "Beğen")
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title).font(.headline).lineLimit(1)
                        Text(context.state.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        ActivityProgress(state: context.state)
                        HStack(spacing: 44) {
                            ActivityButton(intent: PreviousTrackIntent(), icon: "backward.fill", label: "Önceki")
                            ActivityButton(intent: TogglePlaybackIntent(), icon: context.state.isPlaying ? "pause.fill" : "play.fill", label: "Oynat veya duraklat")
                            ActivityButton(intent: NextTrackIntent(), icon: "forward.fill", label: "Sonraki")
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "music.note").foregroundStyle(Color(rgb: context.state.color))
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill").foregroundStyle(Color(rgb: context.state.color))
            } minimal: {
                Image(systemName: "music.note").foregroundStyle(Color(rgb: context.state.color))
            }
            .keylineTint(Color(rgb: context.state.color))
        }
    }
}

private struct ActivityProgress: View {
    let state: MusicActivityAttributes.ContentState

    var body: some View {
        if state.isPlaying, state.end > state.start {
            ProgressView(timerInterval: state.start...state.end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .tint(Color(rgb: state.color))
        } else {
            ProgressView(value: min(1, max(0, state.fraction))).tint(Color(rgb: state.color))
        }
    }
}

private struct ActivityButton<I: AppIntent>: View {
    let intent: I
    let icon: String
    let label: String

    var body: some View {
        Button(intent: intent) { Image(systemName: icon).font(.title3).frame(width: 34, height: 34) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}
