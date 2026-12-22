import SwiftUI

/// Aynı şarkının birden fazla kopyasını bulur; birini korur, diğerlerini siler.
struct DuplicatesView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var groups: [[Track]] = []
    @State private var keepers: [Int: UUID] = [:]
    @State private var scanned = false
    @State private var showConfirm = false

    private var removalCount: Int {
        var total = 0
        for (index, group) in groups.enumerated() where index < groups.count {
            let keeper = keepers[index]
            total += group.filter { $0.id != keeper }.count
        }
        return total
    }

    var body: some View {
        Group {
            if !scanned {
                ProgressView("Taranıyor…")
            } else if groups.isEmpty {
                EmptyStateView(
                    systemImage: "checkmark.circle",
                    title: "Çift kopya yok",
                    message: "Kitaplığında aynı şarkının birden fazla kopyası bulunmadı.",
                    buttonTitle: nil,
                    action: nil
                )
            } else {
                list
            }
        }
        .navigationTitle("Çift Kopyalar")
        .navigationBarTitleDisplayMode(.inline)
        .task { await scan() }
        .alert("\(removalCount) kopya silinsin mi?", isPresented: $showConfirm) {
            Button("Sil", role: .destructive) { cleanUp() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Seçili kopyalar Son Silinenler'e taşınır ve 30 gün sonra kaldırılır. Favori, çalma listesi ve dinleme bilgileri korunan şarkıya aktarılır.")
        }
    }

    private var list: some View {
        List {
            Section {
                Text("Her grupta işaretli şarkı korunur, diğerleri silinir. Korunacak olanı dokunarak değiştirebilirsin.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                Section(group.first?.title ?? "") {
                    ForEach(group) { track in
                        Button {
                            Haptics.tap()
                            keepers[index] = track.id
                        } label: {
                            row(track, kept: keepers[index] == track.id)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    showConfirm = true
                } label: {
                    Label("\(removalCount) Kopyayı Sil", systemImage: "trash")
                }
                .disabled(removalCount == 0)
            }
        }
    }

    private func row(_ track: Track, kept: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: kept ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(kept ? Theme.accent : Color.secondary)
                .font(.title3)
            ArtworkView(track: track, cornerRadius: 6)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.fileName)
                    .font(.subheadline)
                    .lineLimit(1)
                Text("\(track.artist) • \(track.duration.clockString) • \(sizeText(track))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func sizeText(_ track: Track) -> String {
        let size = (try? track.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private func scan() async {
        let found = library.findDuplicates()
        groups = found
        var chosen: [Int: UUID] = [:]
        for (index, group) in found.enumerated() {
            chosen[index] = library.suggestedKeeper(in: group)?.id
        }
        keepers = chosen
        scanned = true
    }

    private func cleanUp() {
        for (index, group) in groups.enumerated() {
            guard let keeperID = keepers[index],
                  let keeper = library.tracks.first(where: { $0.id == keeperID }) else { continue }
            let extras = group.filter { $0.id != keeperID }
            for extra in extras { player.trackRemoved(extra) }
            library.mergeDuplicates(keeper: keeper, removing: extras)
        }
        Haptics.success()
        groups = library.findDuplicates()
        var chosen: [Int: UUID] = [:]
        for (index, group) in groups.enumerated() {
            chosen[index] = library.suggestedKeeper(in: group)?.id
        }
        keepers = chosen
    }
}
