import SwiftUI

struct StatsView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore

    private struct StatRow: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let value: Double
        let label: String
    }

    private var totalSeconds: Double {
        library.tracks.reduce(0) { $0 + $1.listenedSeconds }
    }

    private var totalPlays: Int {
        library.tracks.reduce(0) { $0 + $1.playCount }
    }

    private var topSongs: [StatRow] {
        let played = library.tracks.filter { $0.playCount > 0 }
        let sorted = played.sorted { $0.playCount > $1.playCount }
        return sorted.prefix(5).map {
            StatRow(title: $0.title, subtitle: $0.artist, value: Double($0.playCount), label: "\($0.playCount) kez")
        }
    }

    private var topArtists: [StatRow] {
        let groups = Dictionary(grouping: library.tracks, by: { $0.artist })
        var rows: [StatRow] = []
        for (name, items) in groups {
            let plays = items.reduce(0) { $0 + $1.playCount }
            if plays > 0 {
                rows.append(StatRow(title: name, subtitle: "\(items.count) şarkı", value: Double(plays), label: "\(plays) kez"))
            }
        }
        return Array(rows.sorted { $0.value > $1.value }.prefix(5))
    }

    private var topAlbums: [StatRow] {
        let groups = Dictionary(grouping: library.tracks, by: { $0.album })
        var rows: [StatRow] = []
        for (name, items) in groups {
            let plays = items.reduce(0) { $0 + $1.playCount }
            if plays > 0 {
                rows.append(StatRow(title: name, subtitle: "\(items.count) şarkı", value: Double(plays), label: "\(plays) kez"))
            }
        }
        return Array(rows.sorted { $0.value > $1.value }.prefix(5))
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    summaryCard(title: "Dinleme Süresi", value: totalSeconds.durationText, icon: "clock.fill")
                    summaryCard(title: "Toplam Çalma", value: "\(totalPlays)", icon: "play.circle.fill")
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
            }

            Section {
                NavigationLink { BadgesView() } label: { Label("Rozetler", systemImage: "medal") }
                NavigationLink { YearRecapView() } label: { Label("Yıl Özeti", systemImage: "sparkles.rectangle.stack") }
            }

            if totalPlays == 0 {
                Section {
                    Text("Şarkı dinledikçe istatistiklerin burada görünür.")
                        .foregroundStyle(.secondary)
                }
            }

            rankSection("En Çok Çalınan Şarkılar", rows: topSongs)
            rankSection("En Çok Dinlenen Sanatçılar", rows: topArtists)
            rankSection("En Çok Dinlenen Albümler", rows: topAlbums)

            Section("Kitaplık") {
                infoRow("Şarkı", "\(library.tracks.count)")
                infoRow("Albüm", "\(library.albums.count)")
                infoRow("Sanatçı", "\(library.artists.count)")
                infoRow("Favori", "\(library.favorites.count)")
                infoRow("Toplam Müzik Süresi", library.tracks.reduce(0) { $0 + $1.duration }.durationText)
            }
        }
        .navigationTitle("İstatistikler")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func rankSection(_ title: String, rows: [StatRow]) -> some View {
        if !rows.isEmpty {
            let maxValue = rows.map { $0.value }.max() ?? 1
            Section(title) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.title).lineLimit(1)
                                Text(row.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(row.label)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: row.value, total: maxValue)
                            .tint(Theme.accent)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func summaryCard(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.title3)
            Text(value)
                .font(.title2.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption)
                .opacity(0.85)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.white)
        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }
}
