import SwiftUI

/// Tek şarkı için çevrimiçi etiket önerileri.
struct TagLookupSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let track: Track

    @State private var suggestions: [TagSuggestion] = []
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var message: String?
    @State private var replaceCover = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Kaynaklarda aranıyor…")
                } else if suggestions.isEmpty {
                    EmptyStateView(systemImage: "wand.and.stars", title: "Öneri bulunamadı",
                                   message: message ?? "Şarkı adını ve sanatçıyı elle düzeltip tekrar deneyebilirsin.")
                } else {
                    List {
                        Section("Şu Anki Bilgi") { summary(track.title, track.artist, track.album, track.genre, track.year) }
                        Section {
                            Toggle("Bulunan kapağı da kullan", isOn: $replaceCover)
                        }
                        Section {
                            ForEach(suggestions) { item in
                                Button { Task { await apply(item) } } label: { SuggestionRow(item: item) }
                                    .buttonStyle(.plain)
                            }
                        } header: { Text("Öneriler") } footer: {
                            Text("Seçtiğin bilgiler ses dosyasının içine yazılır; başka uygulamalarda da görünür.")
                        }
                    }
                }
            }
            .disabled(isSaving)
            .overlay { if isSaving { ProgressView("Dosyaya yazılıyor…").padding(22).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
            .navigationTitle("Etiketleri Düzelt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Kapat") { dismiss() } } }
            .task {
                do {
                    suggestions = try await MetadataLookup.suggestions(for: track)
                } catch {
                    message = "Kaynaklara ulaşılamadı. İnternet bağlantını kontrol et."
                }
                isLoading = false
            }
            .alert("Bilgi", isPresented: Binding(get: { message != nil && !suggestions.isEmpty }, set: { if !$0 { message = nil; dismiss() } })) {
                Button("Tamam", role: .cancel) {}
            } message: { Text(message ?? "") }
        }
    }

    private func summary(_ title: String, _ artist: String, _ album: String, _ genre: String, _ year: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body.weight(.medium))
            Text(artist).font(.subheadline).foregroundStyle(.secondary)
            Text([album, genre, year].filter { !$0.isEmpty }.joined(separator: " • ")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func apply(_ item: TagSuggestion) async {
        isSaving = true
        let cover = replaceCover ? await MetadataLookup.cover(item.coverURL) : nil
        let problem = await library.saveTags(track, item.values(for: track, cover: cover), toFile: true)
        isSaving = false
        Haptics.success()
        if let problem { message = "Uygulamada düzeltildi ama dosyaya yazılamadı: \(problem)" } else { dismiss() }
    }
}

struct SuggestionRow: View {
    let item: TagSuggestion

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.coverURL) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium)).lineLimit(1)
                Text(item.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Text([item.album, item.genre, item.year].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("%\(Int(item.confidence * 100))").font(.caption.weight(.semibold)).monospacedDigit()
                Text(item.source).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Tüm kitaplıkta eksik/dağınık etiketleri bulup toplu düzeltme.
struct TagFixView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var fixer: TagFixer

    private var acceptedCount: Int { fixer.proposals.filter(\.accepted).count }

    var body: some View {
        List {
            Section {
                if fixer.isScanning {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: Double(fixer.done), total: Double(max(1, fixer.total)))
                        Text("\(fixer.done) / \(fixer.total) şarkı bakıldı").font(.footnote).foregroundStyle(.secondary)
                        Button("Durdur", role: .destructive) { fixer.stop() }.buttonStyle(.borderless)
                    }
                } else {
                    Button { fixer.scan(library.tracks) } label: { Label("Kitaplığı Tara", systemImage: "wand.and.stars") }
                        .disabled(fixer.isApplying)
                }
                if let message = fixer.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Sanatçısı, albümü, kapağı, türü veya yılı eksik şarkılar iTunes ve MusicBrainz ile karşılaştırılır. Onaylamadığın hiçbir şey değişmez.")
            }

            if !fixer.proposals.isEmpty {
                Section("Öneriler") {
                    ForEach($fixer.proposals) { $proposal in
                        Button { proposal.accepted.toggle() } label: {
                            HStack(spacing: 10) {
                                Image(systemName: proposal.accepted ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(proposal.accepted ? Theme.accent : Color.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(proposal.track.title + " • " + proposal.track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    SuggestionRow(item: proposal.suggestion)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section {
                    Button { Task { await fixer.applyAccepted(library) } } label: {
                        if fixer.isApplying { ProgressView() } else { Text("Seçili \(acceptedCount) Öneriyi Dosyalara Yaz").bold() }
                    }
                    .disabled(acceptedCount == 0 || fixer.isApplying || fixer.isScanning)
                }
            }
        }
        .navigationTitle("Etiket Düzeltme")
        .navigationBarTitleDisplayMode(.inline)
    }
}
