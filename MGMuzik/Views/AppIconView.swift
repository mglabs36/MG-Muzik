import SwiftUI

enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard = "", fire = "AppIcon-Ates", emerald = "AppIcon-Zumrut", silver = "AppIcon-Gumus",
         plain = "AppIcon-Sade", dark = "AppIcon-Koyu", light = "AppIcon-Acik"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Orijinal"
        case .fire: return "Ateş"
        case .emerald: return "Zümrüt"
        case .silver: return "Gümüş"
        case .plain: return "Sade Mor"
        case .dark: return "Sade Koyu"
        case .light: return "Sade Açık"
        }
    }

    var preview: String { self == .standard ? "Logo" : rawValue.replacingOccurrences(of: "AppIcon", with: "Simge") }
}

struct AppIconView: View {
    @State private var current = UIApplication.shared.alternateIconName ?? ""
    @State private var failed = false

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 18)], spacing: 22) {
                ForEach(AppIconChoice.allCases) { choice in
                    Button { select(choice) } label: {
                        VStack(spacing: 8) {
                            Image(choice.preview)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .padding(4)
                                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(Theme.accent, lineWidth: current == choice.rawValue ? 3 : 0))
                            Text(choice.title).font(.footnote).foregroundStyle(Color.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.title)
                    .accessibilityAddTraits(current == choice.rawValue ? .isSelected : [])
                }
            }
            .padding(20)
        }
        .navigationTitle("Uygulama Simgesi")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Simge değiştirilemedi", isPresented: $failed) { Button("Tamam", role: .cancel) {} }
    }

    private func select(_ choice: AppIconChoice) {
        guard choice.rawValue != current else { return }
        Haptics.tap()
        UIApplication.shared.setAlternateIconName(choice == .standard ? nil : choice.rawValue) { error in
            DispatchQueue.main.async {
                if error == nil { current = choice.rawValue } else { failed = true }
            }
        }
    }
}
