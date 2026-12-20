import Foundation

/// Uygulama genelindeki ekran durumları (oynatıcı, ayarlar, dosya seçici).
final class UIState: ObservableObject {
    @Published var showPlayer = false
    @Published var showSettings = false
    @Published var showImporter = false
}
