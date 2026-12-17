import SwiftUI
import LocalAuthentication

/// Uygulama kilidi: açıksa uygulama her açılışta ve arka plandan dönüşte Face ID, Touch ID ya da iPad parolası ister
/// (OpenLeaf PIN'i açıksa yalnızca PIN).
@MainActor
@Observable
final class AppLock {
    static let storageKey = "kilit.acik"

    private(set) var enabled = UserDefaults.standard.bool(forKey: AppLock.storageKey)
    /// Kilit ekranı gösteriliyor mu
    private(set) var locked = UserDefaults.standard.bool(forKey: AppLock.storageKey)
    /// Ayar, iPad'in kilidi ilk kez açılmadan (arka planda başlatılınca) okunamaz ve "kapalı" görünür
    private var pendingLoad = !UIApplication.shared.isProtectedDataAvailable

    /// Kurulurken okunamayan ayarı iPad'in kilidi açılınca okur; kilit açıksa uygulama kilitli başlar
    func reloadIfNeeded() {
        guard pendingLoad, UIApplication.shared.isProtectedDataAvailable else { return }
        pendingLoad = false
        enabled = UserDefaults.standard.bool(forKey: Self.storageKey)
        if enabled {
            locked = true
            autoPrompted = false
        }
    }
    private var authenticating = false
    /// Kilit ekranında doğrulama kendiliğinden bir kez açılır; vazgeçilirse düğmeyle tekrar denenir
    private var autoPrompted = false

    /// Menüde gösterilecek ad: cihazda hangi doğrulama varsa
    static var methodName: String {
        if PinGate.shared.usesPIN { return "PIN" }
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return String(localized: "Parola")
        }
    }

    func lock() {
        guard enabled else { return }
        locked = true
        autoPrompted = false
    }

    func autoUnlock() {
        guard locked, !autoPrompted else { return }
        autoPrompted = true
        unlock()
    }

    func unlock() {
        guard locked, !authenticating else { return }
        if PinGate.shared.usesPIN {
            PinGate.shared.authenticate(String(localized: "Notlarını açmak için")) {
                withAnimation(Y.quick) { self.locked = false }
            }
            return
        }
        authenticating = true
        LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                   localizedReason: String(localized: "Notlarını açmak için")) { ok, _ in
            Task { @MainActor in
                self.authenticating = false
                if ok { withAnimation(Y.quick) { self.locked = false } }
            }
        }
    }

    /// Kilidi açmak ya da kapatmak için önce bir kez doğrulama ister; cihazda parola yoksa açarken hata metnini döndürür.
    /// Kapatmak da doğrulama ister: yoksa açık bırakılmış iPad'i alan biri kilidi kapatabilirdi.
    func setEnabled(_ on: Bool, failed: @escaping (String) -> Void) {
        guard on else {
            guard enabled else { return }
            let turnOff = { @MainActor in
                self.enabled = false
                self.locked = false
                UserDefaults.standard.set(false, forKey: Self.storageKey)
            }
            let reason = String(localized: "Uygulama kilidini kapatmak için")
            if PinGate.shared.usesPIN {
                PinGate.shared.authenticate(reason, turnOff)
                return
            }
            let ctx = LAContext()
            // Parola sonradan kaldırıldıysa doğrulama yapılamaz; kilit zaten açılamayacağı için kapatmaya izin ver
            guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { turnOff(); return }
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
                guard ok else { return }
                Task { @MainActor in turnOff() }
            }
            return
        }
        if PinGate.shared.usesPIN {
            PinGate.shared.authenticate(String(localized: "Uygulama kilidini etkinleştirmek için")) {
                self.enabled = true
                UserDefaults.standard.set(true, forKey: Self.storageKey)
            }
            return
        }
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            failed(String(localized: "Uygulama kilidi için iPad'de bir parola ayarlı olmalı. iPad Ayarları'ndan bir parola ekleyebilirsin."))
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication,
                           localizedReason: String(localized: "Uygulama kilidini etkinleştirmek için")) { ok, _ in
            Task { @MainActor in
                guard ok else { return }
                self.enabled = true
                UserDefaults.standard.set(true, forKey: Self.storageKey)
            }
        }
    }
}

/// Kilitliyken her şeyin üstünü kapatan ekran. Uygulama değiştiricide de notlar görünmesin diye
/// uygulama ön planda değilken de gösterilir. Ayrı bir pencerede durur (CoverWindow.swift); sahnenin
/// durumu oraya ortamdan gelmediği için dışarıdan verilir.
struct LockCover: View {
    var lock: AppLock
    var scenePhase: ScenePhase

    static func isShown(_ lock: AppLock, scenePhase: ScenePhase) -> Bool {
        lock.locked || (lock.enabled && scenePhase != .active)
    }

    var body: some View {
        if Self.isShown(lock, scenePhase: scenePhase) {
            VStack(spacing: 18) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(Y.accent)
                Text("OpenLeaf kilitli")
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .foregroundStyle(Y.ink)
                if lock.locked {
                    Button { lock.unlock() } label: {
                        Label("Kilidi aç", systemImage: "lock.open")
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Y.bg)
            .ignoresSafeArea()
            .transition(.opacity)
            .task(id: scenePhase) {
                // Uygulama öne gelince doğrulamayı kendiliğinden başlat
                if scenePhase == .active { lock.autoUnlock() }
            }
        }
    }
}
