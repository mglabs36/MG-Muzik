import SwiftUI

/// Aynı adlı şarkının başka yorumcularca söylenmiş hâllerini gösterir; kullanıcı doğru olanın sözünü seçer.
struct OtherVersionsView: View {
    @Environment(\.dismiss) private var dismiss
    let track: Track
    let onUse: () -> Void
    @State private var versions: [LyricsService.Version]?

    var body: some View {
        NavigationStack {
            Group {
                if let versions {
                    if versions.isEmpty {
                        EmptyStateView(systemImage: "person.2.slash", title: "Başka yorum bulunamadı", message: "Bu adla kayıtlı sözü olan bir şarkı yok.")
                    } else {
                        List {
                            Section {
                                ForEach(versions) { version in
                                    NavigationLink { detail(version) } label: { row(version) }
                                }
                            } footer: {
                                Text("Adı aynı olan başka bir şarkı da çıkabilir; kullanmadan önce sözüne bak.")
                            }
                        }
                    }
                } else {
                    ProgressView("Aranıyor…")
                }
            }
            .navigationTitle("Diğer Yorumcular")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("Kapat") { dismiss() } } }
            .task { versions = await LyricsService.otherVersions(of: track) }
        }
        .presentationDragIndicator(.visible)
    }

    private func row(_ version: LyricsService.Version) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(version.artist).font(.headline)
            Text(version.title).font(.subheadline).foregroundStyle(.secondary)
            Text(version.preview).font(.footnote).foregroundStyle(.secondary).lineLimit(2).italic()
        }
        .padding(.vertical, 2)
    }

    private func detail(_ version: LyricsService.Version) -> some View {
        ScrollView {
            Text(version.text).frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
        }
        .navigationTitle(version.artist)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Bunu Kullan") {
                    Task {
                        await LyricsService.use(version.text, for: track)
                        Haptics.success()
                        onUse()
                        dismiss()
                    }
                }
            }
        }
    }
}
