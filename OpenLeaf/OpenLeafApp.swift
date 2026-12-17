import SwiftUI

@main
struct OpenLeafApp: App {
    @State private var library: Library
    @State private var backup: AutoBackup
    @State private var sync: SyncController
    @State private var appLock = AppLock()
    /// Ana ekran kısayolları sahne temsilcisinden gelir
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system

    init() {
        let library = Library()
        _library = State(initialValue: library)
        _backup = State(initialValue: AutoBackup(library: library))
        // İCloud eşitleme Library'den sonra kurulur; kapalıyken Library'ye hiçbir şey bağlamaz
        _sync = State(initialValue: SyncController(library: library,
                                                   state: SyncStateStore(root: SyncStateStore.varsayilanKok)))
        // Kısayollar, Siri ve Kontrol Merkezi'nden gelen niyetler ana ekran kısayollarıyla aynı yoldan açılır
        IntentInbox.handler = { QuickAction.deliver($0) }
    }

    /// Ana ekranda (kısayol, widget) adın gizlenip gizlenmeyeceğini belirleyen durum
    private var privacyKey: HomeScreenPrivacy {
        HomeScreenPrivacy(appLock: appLock.enabled, locked: library.notebooks.filter(\.locked).map(\.id),
                          shown: library.notebooks.filter { !$0.locked && !$0.trashed }.map(\.title))
    }

    private struct HomeScreenPrivacy: Equatable {
        var appLock: Bool
        var locked: [UUID]
        /// Kısayollar ve Siri'nin önerdiği defter adları (kilitsiz, çöpte olmayan)
        var shown: [String]
    }

    private func reloadLockSettings() {
        PinGate.shared.reloadIfNeeded()
        appLock.reloadIfNeeded()
    }

    private func refreshHomeScreen() {
        QuickAction.refresh(lastNotebook: LastOpened.notebook.flatMap { id in
            library.notebooks.first { $0.id == id && !$0.trashed }
        }, hideTitles: appLock.enabled)
        WidgetSnapshotWriter.write(library, hideTitles: appLock.enabled)
        // Siri ve Spotlight'ın önerdiği defter adları sistemde önbelleklenir: kilitlenen defterin adı orada kalmasın
        OpenLeafShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
                .environment(backup)
                .environment(sync)
                .environment(appLock)
                .task { backup.start() }
                // Açık bırakıldıysa eşitleme başlar (yeniden çağrı zararsız: motor varsa bir şey yapmaz)
                .task { sync.startIfEnabled() }
                // El yazısı arama dizini: eksik/eskimiş sayfalar açılıştan biraz sonra arka planda tanınır
                .task {
                    try? await Task.sleep(for: .seconds(5))
                    library.indexAllInk()
                }
                // Yeni açılan pencereler (iPad'de birden fazla olabilir) de seçili temayla başlasın
                .onAppear { theme.apply() }
                .onChange(of: theme) { _, new in new.apply() }
                .tint(Y.accent)
                // Başka uygulamadan gelen PDF yeni pencere açmasın, açık pencerede içe aktarılsın
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .modifier(WriteFailureAlert())
                // Dizin okunamadıysa (ör. kilit açılmadan başlatıldık) cihazın kilidi açılınca yeniden dene
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    reloadLockSettings()
                    library.reloadIfUnavailable()
                }
                // Dizin sonradan okununca bekleyen eşitleme ve yedek başlasın
                .onChange(of: library.indexUnavailable) { _, unavailable in
                    guard !unavailable else { return }
                    sync.startIfEnabled()
                    backup.refresh(thenBackUp: true)
                }
                // Bir defter kilitlenince ya da uygulama kilidi açılınca ana ekrandaki adlar hemen gizlensin
                // (eşitlemeyle başka iPad'den gelen kilit de dahil); yalnızca arka plana geçişi beklemesin
                .onChange(of: privacyKey) { refreshHomeScreen() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Kilit ayarları, ekran görünmeden (etkin olmadan önceki ara durumda da) okunmuş olsun
            if phase != .background { reloadLockSettings() }
            switch phase {
            case .background:
                // Arka plana geçerken bekleyen tüm kayıtları diske yaz, sonra yedeğe gönder
                library.flush()
                backup.backUpIfNeeded(inBackground: true)
                appLock.lock()
                refreshHomeScreen()
            case .active:
                library.reloadIfUnavailable()
                // iCloud oturumu bu arada açılmış ya da kapanmış olabilir
                backup.refresh()
            default:
                break
            }
        }
    }
}

/// Bir kayıt diske yazılamazsa (ör. depolama dolu) kullanıcıyı uyarır; her açılışta bir kez.
/// Yazma hatası (ör. disk dolu): yazmalar başarısız oldukça altta kalıcı bir şerit durur, ilk başarılı yazmada kalkar.
/// Uyarı penceresi sorun başladığında çıkar, en fazla 5 dakikada bir tekrarlar; şerite dokununca da açılır.
private struct WriteFailureAlert: ViewModifier {
    @State private var shown = false
    @State private var failing = false
    @State private var lastAlert: Date?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if failing {
                    Button { shown = true } label: {
                        Label("Değişiklikler kaydedilemiyor", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Y.danger, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 20)
                    .accessibilityHint("Ayrıntıları gösterir")
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Y.quick, value: failing)
            .onReceive(NotificationCenter.default.publisher(for: NotebookStore.writeFailed)
                .receive(on: DispatchQueue.main)) { note in
                if note.userInfo?[NotebookStore.lastingKey] as? Bool != false { failing = true }
                if let lastAlert, Date().timeIntervalSince(lastAlert) < 300 { return }
                lastAlert = Date()
                shown = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NotebookStore.writeRecovered)
                .receive(on: DispatchQueue.main)) { _ in
                // Uyarı penceresinin 5 dakikalık aralığı sıfırlanmaz: sorun gidip gelirse her kayıtta pencere açılmasın
                failing = false
            }
            .alert("Kaydedilemedi", isPresented: $shown) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text("Son değişiklikler kaydedilemedi. iPad'in depolama alanı dolmuş olabilir; biraz yer açıp tekrar dene.")
            }
    }
}
