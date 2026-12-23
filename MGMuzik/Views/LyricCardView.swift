import SwiftUI

enum LyricCardStyle: String, CaseIterable, Identifiable {
    case color, cover, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .color: return "Renk"
        case .cover: return "Kapak"
        case .dark: return "Koyu"
        }
    }
}

/// Seçilen satırlar her zaman bitişiktir: aralığın dışındaki satıra dokunmak aralığı büyütür, ucundakine dokunmak kısaltır.
struct LyricSelection: Equatable {
    static let limit = 6
    private(set) var range: ClosedRange<Int>?

    init(_ first: Int? = nil) { range = first.map { $0...$0 } }

    func contains(_ index: Int) -> Bool { range?.contains(index) ?? false }

    mutating func toggle(_ index: Int) {
        guard let old = range else { range = index...index; return }
        if old.contains(index) {
            if old.count == 1 { range = nil }
            else if index == old.lowerBound { range = (index + 1)...old.upperBound }
            else if index == old.upperBound { range = old.lowerBound...(index - 1) }
            else { range = index...index }
            return
        }
        let wider = min(old.lowerBound, index)...max(old.upperBound, index)
        range = wider.count <= Self.limit ? wider : index...index
    }
}

/// Kart açıldığı andaki şarkı ve sözleri tutar; çalan şarkı değişse de kart değişmez.
struct LyricCardContent: Identifiable {
    let id = UUID()
    let track: Track
    let lyrics: Lyrics
    let time: Double
}

/// Seçilen sözleri kapakla birlikte paylaşılabilir bir resme dönüştürür.
struct LyricCardView: View {
    @Environment(\.dismiss) private var dismiss
    let track: Track
    let lines: [LyricLine]
    @State private var selection: LyricSelection
    @State private var style = LyricCardStyle.color
    @State private var picture: Image?

    init(content: LyricCardContent) {
        let lyrics = content.lyrics, time = content.time
        track = content.track
        let lines = lyrics.lines.filter { !$0.text.isBlank }
        self.lines = lines
        let now = lyrics.isSynced ? lines.lastIndex { ($0.time ?? 0) <= time + 0.25 } : nil
        _selection = State(initialValue: LyricSelection(lines.isEmpty ? nil : now ?? 0))
    }

    private var text: [String] { lines.indices.filter(selection.contains).map { lines[$0].text } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                LyricCard(track: track, lines: text, style: style)
                    .frame(width: 360, height: 450)
                    .scaleEffect(0.72)
                    .frame(width: 260, height: 324)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Kart önizlemesi: " + text.joined(separator: ", "))
                Picker("Görünüm", selection: $style) { ForEach(LyricCardStyle.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 24)
                ScrollViewReader { proxy in
                    List(Array(lines.enumerated()), id: \.offset) { index, line in
                        Button {
                            Haptics.tap()
                            selection.toggle(index)
                        } label: {
                            HStack {
                                Text(line.text).foregroundStyle(Color.primary)
                                Spacer()
                                if selection.contains(index) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selection.contains(index) ? .isSelected : [])
                    }
                    .listStyle(.plain)
                    .onAppear { if let first = selection.range?.lowerBound { proxy.scrollTo(first, anchor: .center) } }
                }
            }
            .padding(.top, 12)
            .navigationTitle("Söz Kartı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Kapat") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if let picture, !text.isEmpty {
                        ShareLink(item: picture, preview: SharePreview("\(track.title) – \(track.artist)", image: picture)) {
                            Label("Paylaş", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .onAppear(perform: draw)
            .onChange(of: selection) { draw() }
            .onChange(of: style) { draw() }
        }
        .presentationDragIndicator(.visible)
    }

    private func draw() { picture = LyricCard.image(track: track, lines: text, style: style).map(Image.init(uiImage:)) }
}

struct LyricCard: View {
    let track: Track
    let lines: [String]
    let style: LyricCardStyle

    /// Paylaşılan resim: 1080 × 1350 (sosyal medya gönderisi oranı).
    @MainActor
    static func image(track: Track, lines: [String], style: LyricCardStyle) -> UIImage? {
        guard !lines.isEmpty else { return nil }
        let renderer = ImageRenderer(content: LyricCard(track: track, lines: lines, style: style).frame(width: 360, height: 450))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private var cover: UIImage { ArtworkCache.image(for: track) ?? CoverArt.image(for: track) }
    private var tint: Color { ArtworkCache.tint(for: track).map { Color($0) } ?? Color(CoverArt.look(for: track).bottom) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 14, weight: .medium)).opacity(0.75).lineLimit(1)
                }
            }
            Spacer(minLength: 18)
            Text(lines.joined(separator: "\n"))
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .lineSpacing(6)
                .minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 18)
            Label("MG Müzik", systemImage: "music.note").font(.system(size: 13, weight: .semibold)).opacity(0.7)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: 360, height: 450)
        .background { backdrop }
        .clipped()
        .environment(\.dynamicTypeSize, .large)
    }

    @ViewBuilder
    private var backdrop: some View {
        switch style {
        case .color:
            LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .top, endPoint: .bottom).background(Color.black)
        case .cover:
            // Yazı açık renkli kapaklarda da okunsun diye üstüne koyu bir katman gelir.
            Image(uiImage: cover).resizable().scaledToFill().frame(width: 360, height: 450).blur(radius: 26, opaque: true)
                .overlay(Color.black.opacity(0.5))
        case .dark:
            LinearGradient(colors: [Color(white: 0.16), .black], startPoint: .top, endPoint: .bottom)
        }
    }
}
