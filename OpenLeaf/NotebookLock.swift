import SwiftUI
import LocalAuthentication

/// Tek defter kilidi. Kilitli defteri açmak, PDF olarak paylaşmak, çoğaltmak ya da kilidini kaldırmak
/// Face ID, Touch ID veya iPad parolası ister (OpenLeaf PIN'i açıksa yalnızca PIN). Açık kalma süresi yoktur: defterden çıkınca ya da
/// uygulama arka plana geçince yeniden sorulur.
enum NotebookLock {
    /// Kilit kurulabilir mi: OpenLeaf PIN'i açık ya da cihazda bir parola ayarlı
    @MainActor static var available: Bool {
        PinGate.shared.usesPIN || LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static let unavailableMessage = String(localized: "Defter kilidi için iPad'de bir parola ayarlı olmalı. iPad Ayarları'ndan bir parola ekleyebilirsin.")

    /// Doğrulama başarılı olursa `done` ana iş parçacığında çalışır; vazgeçilirse hiçbir şey olmaz.
    /// OpenLeaf PIN'i açıksa yalnızca PIN sorulur.
    @MainActor static func authenticate(_ reason: String, _ done: @escaping @MainActor () -> Void) {
        PinGate.shared.authenticate(reason, done)
    }
}

/// Açık kilitli defterin üstünü kapatan ekran: uygulama arka plana geçip döndüğünde yeniden doğrulama ister.
/// Uygulama değiştiricide sayfa görünmesin diye uygulama ön planda değilken de gösterilir.
struct NotebookLockCover: View {
    var title: String
    var unlock: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(Y.accent)
            Text(title)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Y.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Text("Bu defter kilitli")
                .font(.subheadline)
                .foregroundStyle(Y.ink3)
            HStack(spacing: 12) {
                Button(action: close) {
                    Label("Kütüphane", systemImage: "chevron.backward")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.bordered)
                Button(action: unlock) {
                    Label("Kilidi aç", systemImage: "lock.open")
                        .padding(.horizontal, 8)
                        // Beyaz yazı koyu moddaki açık mint üstünde soluk kalıyor; zemin rengi her iki modda da okunur
                        .foregroundStyle(Y.bg)
                }
                .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Y.bg)
        .ignoresSafeArea()
        .transition(.opacity)
    }
}
