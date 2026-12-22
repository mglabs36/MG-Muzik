import SwiftUI

struct TrashView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject var trash: TrashStore
    @State private var confirm = false

    var body: some View {
        Group {
            if trash.items.isEmpty {
                EmptyStateView(systemImage: "trash", title: "Son silinen yok",
                               message: "Sildiğin şarkılar \(TrashStore.keepDays) gün burada kalır, sonra kendiliğinden kaldırılır.")
            } else {
                List {
                    Section {
                        ForEach(trash.items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.track.title).lineLimit(1)
                                    Text("\(item.track.artist) • \(item.daysLeft) gün kaldı").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Button("Geri Yükle") { restore([item]) }.buttonStyle(.bordered).controlSize(.small)
                            }
                            .swipeActions { Button("Sil", role: .destructive) { trash.erase([item]) } }
                        }
                    } footer: {
                        Text("Bu dosyalar \(ByteCountFormatter.string(fromByteCount: trash.size, countStyle: .file)) yer kaplıyor.")
                    }
                    Section {
                        Button("Tümünü Geri Yükle") { restore(trash.items) }
                        Button("Tümünü Kalıcı Olarak Sil", role: .destructive) { confirm = true }
                    }
                }
            }
        }
        .navigationTitle("Son Silinenler")
        .navigationBarTitleDisplayMode(.inline)
        .alert("\(trash.items.count) şarkı kalıcı olarak silinsin mi?", isPresented: $confirm) {
            Button("Sil", role: .destructive) { trash.erase(trash.items) }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Bu işlem geri alınamaz.") }
    }

    private func restore(_ items: [TrashItem]) {
        items.forEach { library.restore($0) }
        Haptics.success()
    }
}
