import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

@main
struct MGWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        MusicLiveActivity()
    }
}

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private struct Cover: View {
    var color: Int
    var side: CGFloat
    /// Canlı Etkinlik anında güncellendiği için kapak dosyası her çizimde okunur.
    private var image: UIImage? { SharedStore.artworkURL.flatMap { UIImage(contentsOfFile: $0.path) } }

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
    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        completion(Timeline(entries: [NowPlayingEntry(date: Date(), state: SharedStore.load())], policy: .never))
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowPlaying", provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(state: entry.state)
        }
        .configurationDisplayName("Şimdi Çalıyor")
        .description("Çalan şarkıyı gösterir; oynat, duraklat ve atla.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

private struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: NowPlayingSnapshot

    var body: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: TogglePlaybackIntent()) {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            .buttonStyle(.plain)
            .containerBackground(for: .widget) { AccessoryWidgetBackground() }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(state.isPlaying ? "Çalıyor" : "MG Müzik", systemImage: "music.note").font(.caption2)
                Text(state.title).font(.headline).lineLimit(1)
                Text(state.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(for: .widget) { Color.clear }
        case .systemMedium:
            HStack(spacing: 14) {
                Cover(color: state.color, side: 104)
                VStack(alignment: .leading, spacing: 3) {
                    titles
                    Spacer(minLength: 0)
                    HStack(spacing: 22) {
                        control(PreviousTrackIntent(), "backward.fill", "Önceki")
                        control(TogglePlaybackIntent(), state.isPlaying ? "pause.fill" : "play.fill", state.isPlaying ? "Duraklat" : "Oynat")
                        control(NextTrackIntent(), "forward.fill", "Sonraki")
                        Spacer(minLength: 0)
                        control(FavoriteTrackIntent(), state.isFavorite ? "heart.fill" : "heart", "Beğen")
                    }
                }
                .frame(maxHeight: 104)
            }
            .containerBackground(for: .widget) { background }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Cover(color: state.color, side: 62)
                    Spacer()
                    control(TogglePlaybackIntent(), state.isPlaying ? "pause.circle.fill" : "play.circle.fill", state.isPlaying ? "Duraklat" : "Oynat", size: 34)
                }
                Spacer(minLength: 0)
                titles
            }
            .containerBackground(for: .widget) { background }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(2).foregroundStyle(.white)
            Text(state.artist).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.75))
        }
    }

    private var background: some View {
        ZStack {
            Color.black
            LinearGradient(colors: [Color(rgb: state.color).opacity(0.75), Color(rgb: state.color).opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func control<I: AppIntent>(_ intent: I, _ icon: String, _ label: String, size: CGFloat = 20) -> some View {
        Button(intent: intent) { Image(systemName: icon).font(.system(size: size)).foregroundStyle(.white) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

// MARK: - Canlı Etkinlik ve Dynamic Island

struct MusicLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MusicActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Cover(color: context.state.color, side: 60)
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
                DynamicIslandExpandedRegion(.leading) { Cover(color: context.state.color, side: 52) }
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
