import SwiftUI

struct BadgesView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var history: HistoryStore
    @ObservedObject var appSettings = AppSettings.shared

    var body: some View {
        let badges = BadgeBook.badges(tracks: library.tracks, history: history.entries)
        ScrollView {
            Text("\(badges.filter(\.isEarned).count) / \(badges.count) rozet kazandın")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top])
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                ForEach(badges) { cell($0) }
            }
            .padding()
        }
        .navigationTitle("Rozetler")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func cell(_ badge: Badge) -> some View {
        VStack(spacing: 8) {
            Image(systemName: badge.icon)
                .font(.title2)
                .foregroundStyle(badge.isEarned ? Color.white : Color.secondary)
                .frame(width: 58, height: 58)
                .background(badge.isEarned ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary.opacity(0.15)), in: Circle())
            Text(badge.title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
            Text(badge.detail).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
            ProgressView(value: badge.fraction).tint(Theme.accent).opacity(badge.isEarned ? 0 : 1)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(badge.title), \(badge.detail)")
        .accessibilityValue(badge.isEarned ? "Kazanıldı" : "Yüzde \(Int(badge.fraction * 100))")
    }
}
