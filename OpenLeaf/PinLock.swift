import SwiftUI
import LocalAuthentication
import Security

/// PIN özetinin Keychain kaydı. Yalnızca bu cihazda, cihaz kilidi açıkken okunur; iCloud'a gitmez.
enum PinKeychain {
    private static let service = "io.github.biggypanda.openleaf.pin"
    private static let account = "pin"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> PinHash? {
        if case .found(let hash) = lookup() { hash } else { nil }
    }

    enum Lookup { case found(PinHash), missing, unavailable }

    /// Kayıt hiç yoksa (ör. iPad yedekten geri yüklendi; kayıt yalnızca bu cihazdadır) `missing`,
    /// o an okunamıyorsa (cihaz kilitli vb.) `unavailable` döner.
    static func lookup() -> Lookup {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let data = out as? Data else { return .unavailable }
        guard let hash = try? JSONDecoder().decode(PinHash.self, from: data) else { return .missing }
        return .found(hash)
    }

    @discardableResult
    static func write(_ hash: PinHash) -> Bool {
        guard let data = try? JSONEncoder().encode(hash) else { return false }
        delete()
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// Yalnızca iPad parolasını (biyometri olmadan) soran doğrulama. LocalAuthentication'da parolaya özel
/// bir ilke yok; bu yüzden `.devicePasscode` erişim kuralıyla korunan geçici bir Keychain kaydı okunur.
enum DevicePasscode {
    enum Result { case ok, noPasscode, cancelled }

    private static let service = "io.github.biggypanda.openleaf.passcode-check"

    /// Sistem parola ekranını gösterir; ana iş parçacığında çağrılmamalı (yanıt gelene kadar bekler).
    static func verify(_ reason: String) -> Result {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: "check"]
        SecItemDelete(base as CFDictionary)
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           .devicePasscode, nil) else { return .noPasscode }
        var add = base
        add[kSecValueData as String] = Data([1])
        add[kSecAttrAccessControl as String] = access
        // Cihazda parola yoksa bu erişim kuralıyla kayıt eklenemez
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return .noPasscode }
        defer { SecItemDelete(base as CFDictionary) }

        let ctx = LAContext()
        ctx.localizedReason = reason
        var read = base
        read[kSecReturnData as String] = true
        read[kSecUseAuthenticationContext as String] = ctx
        var out: AnyObject?
        return SecItemCopyMatching(read as CFDictionary, &out) == errSecSuccess ? .ok : .cancelled
    }
}

/// Kilitlerin (uygulama kilidi ve defter kilitleri) nasıl açılacağına karar verir.
/// PIN açıksa yalnızca OpenLeaf PIN'i açar; Face ID ve iPad parolası açamaz.
/// PIN unutulursa yalnızca iPad parolasıyla sıfırlanır ve kilitler yeniden Face ID / iPad parolasıyla açılır.
@MainActor
@Observable
final class PinGate {
    static let shared = PinGate()

    private static let enabledKey = "kilit.pin"
    private static let attemptsKey = "kilit.pin.denemeler"

    /// Kilitler OpenLeaf PIN'iyle mi açılıyor
    private(set) var usesPIN: Bool
    /// Açık PIN ekranı
    private(set) var session: Session? {
        didSet { if session?.id != oldValue?.id { sessionScene = session == nil ? nil : SceneActivation.frontSceneID() } }
    }
    /// PIN sıfırlandıktan sonra gösterilen bilgi
    var notice: String? {
        didSet { if (notice == nil) != (oldValue == nil) { noticeScene = notice == nil ? nil : SceneActivation.frontSceneID() } }
    }
    /// PIN ekranını ya da bilgiyi isteyen pencere: birden fazla pencere varken yalnızca orada gösterilir,
    /// öbür pencereler kullanılabilir kalır
    private(set) var sessionScene: String?
    private(set) var noticeScene: String?

    /// Sahibi bu pencere mi (sahibi bilinmiyorsa ya da kapanmışsa her pencere gösterir: iptal edilebilsin)
    func belongs(_ owner: String?, to scene: String?) -> Bool {
        guard let owner, let scene else { return true }
        // İsteyen pencere kapandıysa ya da arka plana geçtiyse öndeki pencere de gösterir: kilit açılabilsin, vazgeçilebilsin
        return owner == scene || !SceneActivation.isForeground(owner)
    }

    struct Session: Identifiable {
        let id = UUID()
        var title: String
        var subtitle: String
        var step: Step
        var entered = ""
        var message: String?
        /// Bekleme süresinde de görünmesi gereken bilgi (ör. PIN sıfırlanamadı)
        var info: String?
        /// Yanlış girişte titreme animasyonu için sayaç
        var shakes = 0
        var busy = false
        var canForget: Bool { if case .verify = step { true } else { false } }
    }

    enum Step {
        case verify(then: AfterVerify)
        case choose(done: () -> Void)
        case confirm(first: String, done: () -> Void)
    }

    enum AfterVerify {
        case run(() -> Void)
        case change
        case disable
    }

    /// Ayarlar okunamadan kuruldu (iPad yeniden başlayıp kilidi henüz açılmamışken arka planda başlatıldık)
    private var pendingLoad = false

    private init() {
        usesPIN = false
        if UIApplication.shared.isProtectedDataAvailable { load() } else { pendingLoad = true }
    }

    /// iPad'in kilidi ilk kez açılmadan ayarlar dosyası okunamaz ve "PIN kapalı" gibi görünür. O sırada PIN
    /// silinmemeli ve kilitler Face ID'ye düşmemeli: okuma kilit açılınca yapılır (`reloadIfNeeded`).
    private func load() {
        let on = UserDefaults.standard.bool(forKey: Self.enabledKey)
        // Uygulama silinip yeniden kurulunca Keychain kaydı kalır; ayar yoksa eski PIN'i temizle
        if !on { PinKeychain.delete() }
        // Ayar açıksa PIN açıktır; Keychain o an okunamasa da kilitler Face ID'ye düşmez (PIN girilince yeniden okunur)
        usesPIN = on
    }

    /// Kurulurken okunamayan ayarları, iPad'in kilidi açılınca okur
    func reloadIfNeeded() {
        guard pendingLoad, UIApplication.shared.isProtectedDataAvailable else { return }
        pendingLoad = false
        load()
    }

    private var attempts: PinAttempts {
        get {
            UserDefaults.standard.data(forKey: Self.attemptsKey)
                .flatMap { try? JSONDecoder().decode(PinAttempts.self, from: $0) } ?? PinAttempts()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.attemptsKey) }
    }

    /// Yanlış denemeler yüzünden kaç saniye beklenmeli
    func wait(now: Date = Date()) -> TimeInterval { attempts.wait(now: now) }

    // MARK: Doğrulama

    /// Kilitli bir şeyi açmadan önce çağrılır. PIN açıksa PIN ekranı, değilse Face ID / Touch ID / iPad parolası ister.
    /// Vazgeçilirse hiçbir şey olmaz.
    func authenticate(_ reason: String, _ done: @escaping @MainActor () -> Void) {
        if usesPIN {
            guard session == nil else { return }
            session = Session(title: String(localized: "OpenLeaf PIN'ini gir"), subtitle: reason, step: .verify(then: .run(done)))
        } else {
            let ctx = LAContext()
            guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
                notice = String(localized: "Bunun için iPad'de bir parola ayarlı olmalı. iPad Ayarları'ndan bir parola ekleyebilirsin.")
                return
            }
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
                guard ok else { return }
                Task { @MainActor in done() }
            }
        }
    }

    // MARK: Ayarlar

    /// Yeni PIN belirletir (iki kez girilir). Kaydedilince kilitler PIN'le açılır.
    /// PIN kilitli defterleri ve uygulama kilidini açtığı için önce iPad sahibi doğrulanır (Face ID, Touch ID
    /// ya da iPad parolası); yoksa iPad'i eline alan biri kendi PIN'ini belirleyip kilitli defterleri açabilirdi.
    /// iPad'de parola yoksa doğrulama yapılamaz: korunacak bir şey varsa (`protecting`) PIN belirlenmez ve
    /// `failed` çağrılır; yoksa PIN doğrudan belirlenir.
    func enable(protecting: Bool, failed: @escaping @MainActor (String) -> Void, _ done: @escaping () -> Void = {}) {
        guard !usesPIN, session == nil else { return }
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            if protecting { failed(String(localized: "Kilitli defterlerin ya da uygulama kilidin varken PIN belirlemek için iPad'de bir parola ayarlı olmalı. iPad Ayarları'ndan bir parola ekleyebilirsin.")) }
            else { startChoosing(done) }
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "OpenLeaf PIN'i belirlemek için")) { ok, _ in
            guard ok else { return }
            Task { @MainActor in self.startChoosing(done) }
        }
    }

    private func startChoosing(_ done: @escaping () -> Void) {
        guard !usesPIN, session == nil else { return }
        session = Session(title: String(localized: "Yeni PIN belirle"),
                          subtitle: String(localized: "6 haneli bir PIN seç"), step: .choose(done: done))
    }

    func change() {
        guard usesPIN, session == nil else { return }
        session = Session(title: String(localized: "Şu anki PIN'i gir"),
                          subtitle: String(localized: "PIN'i değiştirmek için"), step: .verify(then: .change))
    }

    func disable() {
        guard usesPIN, session == nil else { return }
        session = Session(title: String(localized: "Şu anki PIN'i gir"),
                          subtitle: String(localized: "PIN'i kapatmak için"), step: .verify(then: .disable))
    }

    func cancel() {
        withAnimation(Y.quick) { session = nil }
    }

    /// PIN'i unutan kullanıcı: yalnızca iPad parolasıyla (Face ID / Touch ID değil) doğrulanırsa PIN silinir,
    /// kilitler iPad parolasına döner ve bekleyen iş (ör. defteri açmak) yapılır.
    func forgot() {
        guard let s = session, case .verify(let then) = s.step, !s.busy else { return }
        session?.busy = true
        let reason = String(localized: "OpenLeaf PIN'ini sıfırlamak için")
        Task.detached(priority: .userInitiated) {
            let result = DevicePasscode.verify(reason)
            await MainActor.run {
                self.session?.busy = false
                switch result {
                case .ok:
                    self.turnOff()
                    withAnimation(Y.quick) { self.session = nil }
                    self.notice = String(localized: "PIN sıfırlandı. Kilitler artık Face ID, Touch ID ya da iPad parolasıyla açılıyor.")
                    if case .run(let work) = then { work() }
                case .noPasscode:
                    self.session?.info = String(localized: "iPad'de parola olmadığı için PIN sıfırlanamaz.")
                case .cancelled:
                    break
                }
            }
        }
    }

    private func turnOff() {
        PinKeychain.delete()
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        attempts = PinAttempts()
        usesPIN = false
    }

    // MARK: Tuşlar

    func type(_ digit: Character) {
        guard var s = session, !s.busy, wait() == 0, s.entered.count < PinCode.length else { return }
        s.entered.append(digit)
        s.message = nil
        s.info = nil
        session = s
        if s.entered.count == PinCode.length { submit() }
    }

    func deleteBackward() {
        guard var s = session, !s.busy, !s.entered.isEmpty else { return }
        s.entered.removeLast()
        session = s
    }

    private func submit() {
        guard let s = session else { return }
        let pin = s.entered
        switch s.step {
        case .verify(let then):
            // Keychain okunamadı: PIN'i kapatma (kilitler başka yolla açılmasın); unutulduysa iPad parolasıyla sıfırlanır
            let hash: PinHash
            switch PinKeychain.lookup() {
            case .found(let h): hash = h
            case .unavailable:
                session?.entered = ""
                session?.info = String(localized: "PIN şu an okunamadı. Biraz sonra tekrar dene ya da “PIN'i unuttum” ile iPad parolanla sıfırla.")
                return
            case .missing:
                // Bu iPad'de PIN kaydı yok (yedekten geri yükleme): PIN hiçbir zaman doğrulanamaz.
                // Kilitler cihaz doğrulamasına döner; bekleyen iş yine doğrulamadan geçer.
                turnOff()
                withAnimation(Y.quick) { session = nil }
                notice = String(localized: "Bu iPad'de kayıtlı bir PIN bulunamadı. Kilitler artık Face ID, Touch ID ya da iPad parolasıyla açılıyor.")
                if case .run(let work) = then { authenticate(s.subtitle, work) }
                return
            }
            session?.busy = true
            // PBKDF2 kasıtlı olarak yavaş: ana iş parçacığını bekletmesin
            Task.detached(priority: .userInitiated) {
                let ok = hash.matches(pin)
                await MainActor.run { self.finishVerify(ok, then: then) }
            }
        case .choose(let done):
            session?.step = .confirm(first: pin, done: done)
            session?.title = String(localized: "PIN'i tekrar gir")
            session?.subtitle = String(localized: "Onaylamak için aynı PIN'i gir")
            session?.entered = ""
        case .confirm(let first, let done):
            guard pin == first else {
                session?.step = .choose(done: done)
                session?.title = String(localized: "Yeni PIN belirle")
                session?.subtitle = String(localized: "6 haneli bir PIN seç")
                reject(String(localized: "PIN'ler eşleşmedi. Baştan dene."))
                return
            }
            guard PinKeychain.write(PinHash.make(pin)) else {
                reject(String(localized: "PIN kaydedilemedi. Tekrar dene."))
                return
            }
            UserDefaults.standard.set(true, forKey: Self.enabledKey)
            attempts = PinAttempts()
            usesPIN = true
            cancel()
            done()
        }
    }

    private func finishVerify(_ ok: Bool, then: AfterVerify) {
        guard session != nil else { return }
        session?.busy = false
        guard ok else {
            var a = attempts
            a.recordFailure()
            attempts = a
            let w = a.wait()
            // Bekleme süresi ekranda kendisi geri sayar; sabit metin bırakılırsa süre bitince eskir
            reject(w > 0 ? nil : String(localized: "Yanlış PIN"))
            return
        }
        attempts = PinAttempts()
        switch then {
        case .run(let work):
            cancel()
            work()
        case .change:
            session = Session(title: String(localized: "Yeni PIN belirle"),
                              subtitle: String(localized: "6 haneli bir PIN seç"), step: .choose(done: {}))
        case .disable:
            turnOff()
            cancel()
        }
    }

    private func reject(_ message: String?) {
        session?.entered = ""
        session?.message = message
        session?.shakes += 1
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    static func lockoutMessage(_ seconds: TimeInterval) -> String {
        let t = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        return String(localized: "Çok fazla yanlış deneme. \(t) sonra tekrar dene.")
    }
}

/// Her şeyin üstünde duran PIN ekranı (uygulama kilidi ekranının da üstünde). Ayrı bir pencerede durur (CoverWindow.swift).
struct PinPadHost: View {
    @State private var gate = PinGate.shared

    /// Bu pencere (sahne)
    var scene: String?

    /// Bu pencerede PIN ekranı ya da PIN bilgisi gösteriliyor mu
    @MainActor static func isShown(in scene: String?) -> Bool {
        let g = PinGate.shared
        return (g.session != nil && g.belongs(g.sessionScene, to: scene)) || (g.notice != nil && g.belongs(g.noticeScene, to: scene))
    }

    var body: some View {
        ZStack {
            if let s = gate.session, gate.belongs(gate.sessionScene, to: scene) {
                PinPad(session: s, gate: gate)
                    .id(s.id)
                    .transition(.opacity)
            }
        }
        .animation(Y.quick, value: gate.session?.id)
        .alert(Text(verbatim: "OpenLeaf PIN"), isPresented: Binding(
            get: { gate.notice != nil && gate.belongs(gate.noticeScene, to: scene) },
            set: { if !$0 { gate.notice = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(gate.notice ?? "")
        }
    }
}

private struct PinPad: View {
    let session: PinGate.Session
    let gate: PinGate
    @FocusState private var focused: Bool

    private let keys: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = gate.wait(now: context.date)
            content(wait: wait)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Y.bg)
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            Button("Vazgeç") { gate.cancel() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .padding(24)
        }
        // Donanım klavyesiyle de girilebilsin
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(characters: .decimalDigits) { press in
            guard let c = press.characters.first, c.isASCII else { return .ignored }
            gate.type(c)
            return .handled
        }
        .onKeyPress(.delete) { gate.deleteBackward(); return .handled }
        .onKeyPress(.escape) { gate.cancel(); return .handled }
        .onAppear { focused = true }
    }

    @ViewBuilder
    private func content(wait: TimeInterval) -> some View {
        let locked = wait > 0
        VStack(spacing: 0) {
            Image(systemName: "lock.fill")
                .font(.system(size: 36))
                .foregroundStyle(Y.accent)
                .padding(.bottom, 16)
            Text(session.title)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Y.ink)
            Text(session.subtitle)
                .font(.subheadline)
                .foregroundStyle(Y.ink3)
                .padding(.top, 4)

            HStack(spacing: 18) {
                ForEach(0..<PinCode.length, id: \.self) { i in
                    Circle()
                        .strokeBorder(Y.ink, lineWidth: 1.5)
                        .background(Circle().fill(i < session.entered.count ? Y.ink : .clear))
                        .frame(width: 16, height: 16)
                }
            }
            .padding(.top, 32)
            .modifier(Shake(amount: CGFloat(session.shakes)))
            .animation(.linear(duration: 0.4), value: session.shakes)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "PIN"))
            .accessibilityValue(Text(verbatim: "\(session.entered.count) / \(PinCode.length)"))

            let line = session.info ?? (locked ? PinGate.lockoutMessage(wait) : session.message)
            Text(line ?? " ")
                .font(.footnote)
                .foregroundStyle(line != nil ? Color.red : .clear)
                .multilineTextAlignment(.center)
                .frame(minHeight: 40)
                .padding(.top, 14)
                .padding(.horizontal, 32)

            VStack(spacing: 16) {
                ForEach(keys, id: \.self) { row in
                    HStack(spacing: 24) {
                        ForEach(row, id: \.self) { key in digit(key, disabled: locked) }
                    }
                }
                HStack(spacing: 24) {
                    Color.clear.frame(width: 76, height: 76)
                    digit("0", disabled: locked)
                    Button { gate.deleteBackward() } label: {
                        Image(systemName: "delete.backward")
                            .font(.title2)
                            .frame(width: 76, height: 76)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Y.ink)
                    .disabled(session.entered.isEmpty)
                    .opacity(session.entered.isEmpty ? 0.3 : 1)
                    .accessibilityLabel("Sil")
                }
            }
            .padding(.top, 8)

            if session.canForget {
                Button("PIN'i unuttum") { gate.forgot() }
                    .font(.subheadline)
                    .padding(.top, 24)
            }
        }
    }

    private func digit(_ key: String, disabled: Bool) -> some View {
        Button { gate.type(Character(key)) } label: {
            Text(key)
                .font(.system(size: 32, weight: .regular, design: .rounded))
                .frame(width: 76, height: 76)
                .background(Circle().fill(Y.surface))
                .overlay(Circle().strokeBorder(Y.ink.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Y.ink)
        .disabled(disabled || session.busy)
        .opacity(disabled ? 0.35 : 1)
    }
}

/// Yanlış PIN'de noktaları sağa sola sallar
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 10 * sin(amount * .pi * 4), y: 0))
    }
}
