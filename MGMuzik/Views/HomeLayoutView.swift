import SwiftUI

enum HomeSection: String, CaseIterable, Identifiable {
    case shuffle, mixes, recent, most, added, albums
    var id: String { rawValue }

    var title: String {
        switch self {
        case .shuffle: return "Karışık Çal"
        case .mixes: return "Sana Özel"
        case .recent: return "Son Çalınanlar"
        case .most: return "En Çok Çalınanlar"
        case .added: return "Yeni Eklenenler"
        case .albums: return "Albümler"
        }
    }
}

struct HomeLayoutView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section {
                ForEach(settings.homeOrder) { section in
                    Toggle(section.title, isOn: Binding(
                        get: { !settings.homeHidden.contains(section) },
                        set: { on in if on { settings.homeHidden.remove(section) } else { settings.homeHidden.insert(section) } }
                    ))
                }
                .onMove { settings.homeOrder.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                Text("Sırayı değiştirmek için sağdaki çizgilerden tutup sürükle.")
            }
            Section {
                Button("Varsayılana Dön") {
                    settings.homeOrder = HomeSection.allCases
                    settings.homeHidden = []
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Ana Sayfa Düzeni")
        .navigationBarTitleDisplayMode(.inline)
    }
}
