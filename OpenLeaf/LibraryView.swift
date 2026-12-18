import SwiftUI
import StoreKit
import UniformTypeIdentifiers

struct OpenDoc: Identifiable, Hashable { let id: UUID }

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(AutoBackup.self) private var backup
    @Environment(AppLock.self) private var appLock
    @Environment(SyncController.self) private var sync
    /// İCloud'daki eşitleme verisini silme onayı (menünün dışında gösterilir)
    @State private var confirmSyncDelete = false
    @State private var lockError: String?
    /// OpenLeaf PIN'i açılmadan önce ne yaptığını anlatan pencere
    @State private var showPinInfo = false
    @Environment(\.scenePhase) private var scenePhase
    /// Açık kilitli defter, uygulama arka plana geçtiği için yeniden kilitlendi
    @State private var docRelocked = false
    /// Arka plandan dönüşte bir kez otomatik doğrulama sor; doğrulama ekranı da scenePhase'i değiştirdiği için
    /// vazgeçilince yeniden sormasın (yoksa sonsuz döngü)
    @State private var promptOnReturn = false
    @Environment(\.requestReview) private var requestReview
    @State private var selection: SidebarItem? = .section(.belgeler)
    /// Klasör adı penceresi: yeni klasör, yeniden adlandır ya da defteri yeni klasöre taşı
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""
    @State private var deletingFolder: Folder?
    /// Çöpte kalıcı olarak silinmesi onay bekleyen defter
    @State private var deletingForever: Notebook?
    /// Adı değiştirilen defter
    @State private var renamingNotebook: Notebook?
    @State private var notebookName = ""

    enum FolderPrompt: Identifiable {
        case create
        case rename(Folder)
        case createAndMove(UUID)
        var id: String {
            switch self {
            case .create: "create"
            case .rename(let f): "rename-\(f.id)"
            case .createAndMove(let n): "move-\(n)"
            }
        }
    }

    /// Seçili klasör (bölüm seçiliyse nil)
    private var currentFolder: UUID? {
        if case .folder(let id) = selection { return id }
        return nil
    }
    @State private var search = ""
    @State private var openDoc: OpenDoc?
    /// Menüden "PDF olarak paylaş" seçilince hazırlanan dosya
    @State private var sharing: SharedFile?
    @State private var showNew = false
    @State private var showImporter = false
    /// Başka not uygulamasından taşıma rehberi
    @State private var showGuide = false
    /// Tanıtımın son sayfasında "defterlerini taşı" seçildi: tanıtım kapanınca rehber açılır
    @State private var guideAfterOnboarding = false
    @State private var importError: String?
    /// Toplu içe aktarma: ilerleme (toplam 0 = hazırlanıyor), iptal edilebilen iş ve bitince özet
    @State private var importProgress: (done: Int, total: Int)?
    @State private var importTask: Task<ImportSummary, Never>?
    @State private var importSummary: ImportSummary?
    /// Paylaş menüsünden art arda gelen dosyalar (Notability çoklu paylaşım) kısa bir süre toplanır
    @State private var pendingIncoming: [URL] = []
    @State private var incomingTask: Task<Void, Never>?
    /// Yedekleme: dışa aktarılacak dosya, geri yükleme seçici ve sonuç mesajı
    @State private var backupDoc: BackupDocument?
    /// Elle yedeğin hazırlanması ya da geri yüklenmesi sürerken görünen yazı
    @State private var backupWork: String?
    /// Elle yedekte dosyası eksik kalan defterler
    @State private var backupIncomplete: [String] = []
    @State private var showBackupExport = false
    @State private var showRestore = false
    @State private var backupMessage: (title: String, text: String)?
    /// Otomatik yedek: ayar penceresi, bir kerelik soru ve boş kütüphanede geri yükleme teklifi
    @State private var showAutoBackup = false
    @State private var showBackupAsk = false
    @State private var restoreOffer: AutoBackup.Found?
    @State private var restoreOnOpen: AutoBackup.Found?
    @State private var restoreOffered = false
    /// İlk açılış tanıtımı: yalnızca yeni kuranlara bir kez gösterilir, menüden yeniden açılabilir
    @AppStorage("tanitim.goruldu") private var onboardingSeen = false
    /// Güncelleyenlere bir kez çıkan "Yenilikler" penceresinin en son gösterildiği sürüm
    @AppStorage("yenilikler.gorulen") private var whatsNewSeen = ""
    @State private var showWhatsNew = false
    @State private var showOnboarding = false
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system
    @State private var showAbout = false
    @State private var showPrivacy = false
    @AppStorage("siralama") private var sort: SortOrder = .modified
    @State private var columns = NavigationSplitViewVisibility.all
    /// Bu pencerenin (sahnenin) kimliği: aynı defter iki pencerede açılmasın diye
    @State private var sceneID: String?

    var body: some View {
        ZStack {
            SceneIDReader { sceneID = $0?.session.persistentIdentifier }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            NavigationSplitView(columnVisibility: $columns) {
                sidebar
            } detail: {
                NavigationStack {
                    detail
                }
            }

            // Belge kütüphanenin üstünde açılır. Sistem geçişleri (yakınlaştırma, tam ekran) iki parmak
            // hareketlerini "kapat" sayıp yazarken belgeyi kapatabiliyordu; burada çıkış yalnızca düğmeyle.
            if let doc = openDoc {
                DocumentView(id: doc.id, sceneID: sceneID, onClose: {
                    // Kayıt hemen silinsin: kapanış animasyonu sürerken başka pencere bu defteri açabilsin
                    library.editorClosed(doc.id, scene: sceneID ?? "")
                    openDoc = nil
                    askForReviewIfDue()
                    considerBackupPrompts()
                }, onLeave: {
                    // Kullanıcı kapatmadı (defter başka pencerede açık ya da çöpe atıldı): değerlendirme/yedek istemi yok
                    library.editorClosed(doc.id, scene: sceneID ?? "")
                    openDoc = nil
                })
                    .id(doc.id)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.92).combined(with: .opacity),
                        removal: .scale(scale: 0.96).combined(with: .opacity)))
                    .zIndex(1)
            }

            // Dizin okunamadı: boş kütüphane gösterme (defterler silinmiş sanılmasın), yeniden denet
            if library.indexUnavailable {
                LibraryUnavailableView { library.reloadIfUnavailable() }
                    .zIndex(3)
            }
        }
        .animation(Y.springSoft, value: openDoc)
        .overlay {
            if let backupWork {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(backupWork).font(.subheadline)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.12))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        // Kilit ekranları ayrı pencerelerde, açık sayfaların (paylaşım, ayarlar) da üstünde durur. Sıra: kilitli defter,
        // uygulama kilidi, en üstte PIN.
        // Kilitli defter açıkken uygulama arka plana geçtiyse dönüşte yeniden doğrulama ister
        .coverWindow(level: 0, visible: relockedNotebook != nil) {
            if let nb = relockedNotebook {
                NotebookLockCover(title: nb.title, unlock: unlockOpenDoc, close: {
                    docRelocked = false
                    openDoc = nil
                })
            }
        }
        .coverWindow(level: 1, visible: LockCover.isShown(appLock, scenePhase: scenePhase)) {
            LockCover(lock: appLock, scenePhase: scenePhase)
        }
        .coverWindow(level: 2, visible: PinPadHost.isShown(in: sceneID)) {
            PinPadHost(scene: sceneID)
        }
        .onChange(of: openDoc) { docRelocked = false }
        // Açık defter başka pencereden ya da eşitlemeyle kilitlendi: bu pencerede de hemen kapansın
        .onChange(of: openDocLock) { was, now in
            if let now, now.locked, was?.id == now.id, was?.locked == false {
                withAnimation(Y.quick) { docRelocked = true }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard let doc = openDoc, notebook(doc.id)?.locked == true else { return }
            if phase == .background { docRelocked = true; promptOnReturn = true }
            if phase == .active && promptOnReturn {
                promptOnReturn = false
                unlockOpenDoc()
            }
        }
        .syncNotices(sync, confirmDelete: $confirmSyncDelete)
        .overlay(alignment: .bottom) {
            if let p = importProgress { importCard(p) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .zip, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                if urls.count == 1, let url = urls.first, url.pathExtension.lowercased() == "pdf" {
                    // Tek PDF: eskisi gibi hemen aç
                    do {
                        let id = try library.importPDF(from: url)
                        if let f = currentFolder { library.move(id, toFolder: f) }
                        openDoc = OpenDoc(id: id)
                    }
                    catch { importError = error.localizedDescription }
                } else if !urls.isEmpty {
                    let folder = currentFolder
                    Task { await runBatch(urls, into: folder) }
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        // Başka uygulamadan "OpenLeaf'te aç" / Paylaş > OpenLeaf ile gelen PDF
        .onOpenURL { url in
            if let route = AppRoute(url: url) { QuickAction.deliver(route, scene: sceneID) } else { openIncoming(url) }
        }
        // Ana ekran kısayolu: uygulama açıkken gelen ya da uygulamayı başlatan
        .onReceive(NotificationCenter.default.publisher(for: QuickAction.received)) { _ in handleQuickAction() }
        .task { handleQuickAction() }
        .onChange(of: sceneID) { handleQuickAction() }
        .alert(Text(verbatim: "OpenLeaf PIN"), isPresented: $showPinInfo) {
            Button("PIN belirle") {
                let protecting = appLock.enabled || library.notebooks.contains { $0.locked }
                PinGate.shared.enable(protecting: protecting) { lockError = $0 }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Uygulama kilidi ve kilitli defterler 6 haneli bir PIN ile açılır. Face ID ve iPad parolası bu kilitleri açamaz. PIN'i unutursan iPad parolanla sıfırlayabilirsin; o zaman kilitler yeniden iPad parolasıyla açılır.")
        }
        .alert("Kilit kurulamadı", isPresented: Binding(get: { lockError != nil }, set: { if !$0 { lockError = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(lockError ?? "")
        }
        .alert(summaryTitle, isPresented: Binding(get: { importSummary != nil }, set: { if !$0 { importSummary = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(summaryMessage)
        }
        .alert("PDF içe aktarılamadı", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .alert(folderPromptTitle, isPresented: Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } })) {
            TextField("Klasör adı", text: $folderName)
            Button(folderPromptAction) { commitFolderName() }
            Button("Vazgeç", role: .cancel) { folderPrompt = nil }
        }
        .alert("Defteri yeniden adlandır", isPresented: Binding(get: { renamingNotebook != nil }, set: { if !$0 { renamingNotebook = nil } })) {
            TextField("Defter adı", text: $notebookName)
            Button("Kaydet") {
                if let nb = renamingNotebook { library.renameNotebook(nb.id, notebookName) }
                renamingNotebook = nil
            }
            Button("Vazgeç", role: .cancel) { renamingNotebook = nil }
        }
        .confirmationDialog("“\(deletingFolder?.name ?? "")” klasörü silinsin mi?",
                            isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }),
                            titleVisibility: .visible) {
            Button("Klasörü sil", role: .destructive) {
                if let f = deletingFolder {
                    if currentFolder == f.id { selection = .section(.belgeler) }
                    library.deleteFolder(f.id)
                }
                deletingFolder = nil
            }
            Button("Vazgeç", role: .cancel) { deletingFolder = nil }
        } message: {
            Text("İçindeki defterler silinmez, Belgeler'de kalır.")
        }
        .confirmationDialog("“\(deletingForever?.title ?? "")” kalıcı olarak silinsin mi?",
                            isPresented: Binding(get: { deletingForever != nil }, set: { if !$0 { deletingForever = nil } }),
                            titleVisibility: .visible, presenting: deletingForever) { nb in
            Button("Kalıcı olarak sil", role: .destructive) {
                whenUnlocked(nb, reason: String(localized: "Defteri kalıcı olarak silmek için")) { library.deleteForever(nb.id) }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in
            Text(sync.isOn
                 ? String(localized: "Defter bu iPad'den, iCloud'dan ve eşitlenen diğer iPad'lerinden silinir. Bu geri alınamaz.")
                 : backup.enabled
                 ? String(localized: "Defter bu iPad'den ve otomatik yedekten silinir. Bu geri alınamaz.")
                 : String(localized: "Defter bu iPad'den silinir. Bu geri alınamaz."))
        }
        .sheet(isPresented: $showOnboarding, onDismiss: {
            onboardingSeen = true
            OncePerLaunch.release("tanitim")
            if guideAfterOnboarding {
                guideAfterOnboarding = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showGuide = true }
            } else {
                considerBackupPrompts()
            }
        }) {
            OnboardingView { guideAfterOnboarding = true }
        }
        .onAppear {
            // Kütüphane okunamadıysa boş görünür: yeni kurulum sanılıp tanıtım açılmasın
            guard !library.indexUnavailable else { return }
            if !onboardingSeen {
                if library.notebooks.isEmpty {
                    // Yeni kurulum: tanıtım çıkar, yenilikler penceresi gerekmez
                    // (birden fazla pencere varsa yalnızca birinde)
                    guard OncePerLaunch.claim("tanitim", scene: sceneID) else { return }
                    showOnboarding = true
                    whatsNewSeen = WhatsNew.version
                    return
                }
                // Kütüphanesinde defter olan kişi uygulamayı tanıyor: güncellemede tanıtım çıkmasın
                onboardingSeen = true
            }
            if whatsNewSeen != WhatsNew.version, OncePerLaunch.claim("yenilikler", scene: sceneID) { showWhatsNew = true }
        }
        .sheet(isPresented: $showWhatsNew, onDismiss: {
            whatsNewSeen = WhatsNew.version
            OncePerLaunch.release("yenilikler")
            considerBackupPrompts()
        }) {
            WhatsNew()
        }
        .sheet(isPresented: $showGuide) {
            MigrationGuide {
                // Pencere kapanırken dosya seçici açılamıyor: bir an bekle
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showImporter = true }
            }
        }
        .sheet(isPresented: $showAutoBackup, onDismiss: { restoreOnOpen = nil }) {
            AutoBackupSheet(restoreOnAppear: restoreOnOpen)
        }
        // Yanıtlanınca kalıcı "soruldu" bayrağı tutulur; tutma bırakılsın
        .onChange(of: showBackupAsk) { _, shown in if !shown { OncePerLaunch.release("yedek-sorusu") } }
        .alert("Notların otomatik yedeklensin mi?", isPresented: $showBackupAsk) {
            Button("Aç") { backup.setEnabled(true) }
            Button("Şimdi değil", role: .cancel) { backup.markAsked() }
        } message: {
            Text("Açarsan defterlerin kendi iCloud hesabına kendiliğinden yedeklenir; iPad'in bozulsa bile notların kaybolmaz. Notların yalnızca senin iCloud'unda durur, biz göremeyiz. İstediğin zaman kapatabilir ya da başka bir yedek yeri seçebilirsin.")
        }
        .alert(backup.destination == .icloud ? String(localized: "iCloud'da yedek bulundu") : String(localized: "Yedek klasöründe yedek bulundu"), isPresented: Binding(get: { restoreOffer != nil }, set: { if !$0 { restoreOffer = nil } }),
               presenting: restoreOffer) { item in
            Button("Geri yükle") {
                restoreOnOpen = item
                // Uyarı kapanırken pencere açılamıyor: bir an bekle
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showAutoBackup = true }
            }
            Button("Şimdi değil", role: .cancel) {}
        } message: { item in
            Text(verbatim: item.summary + "\n\n" + String(localized: "Defterlerin bu iPad'e geri yüklensin mi?"))
        }
        .onChange(of: backup.searched) { considerBackupPrompts() }
        .onChange(of: backup.found) { considerBackupPrompts() }
        .onChange(of: backup.iCloudAvailable) { considerBackupPrompts() }
        .sheet(item: $sharing) { file in
            ActivityView(items: [file.url]).ignoresSafeArea()
        }
        .sheet(isPresented: $showNew) {
            NewNotebookSheet { nb, template in
                var nb = nb
                nb.folder = currentFolder
                let id = library.create(nb)
                showNew = false
                Task {
                    // Kullanıcı şablonu defterin PDF'ine eklenir; defter şablon hazır olunca açılır
                    if let template {
                        try? await library.applyTemplate(id, template: TemplateShelf.shared.url(template))
                    }
                    try? await Task.sleep(for: .seconds(0.45))
                    openDoc = OpenDoc(id: id)
                }
            }
        }
    }

    private var folderPromptTitle: String {
        if case .rename = folderPrompt { return String(localized: "Klasörü yeniden adlandır") }
        return String(localized: "Yeni klasör")
    }
    private var folderPromptAction: String {
        switch folderPrompt {
        case .rename: String(localized: "Kaydet")
        case .createAndMove: String(localized: "Oluştur ve taşı")
        default: String(localized: "Oluştur")
        }
    }

    private func askFolderName(_ p: FolderPrompt) {
        if case .rename(let f) = p { folderName = f.name } else { folderName = "" }
        folderPrompt = p
    }

    private func commitFolderName() {
        guard let p = folderPrompt else { return }
        switch p {
        case .create:
            let id = library.createFolder(folderName)
            selection = .folder(id)
        case .rename(let f):
            library.renameFolder(f.id, folderName)
        case .createAndMove(let nb):
            let id = library.createFolder(folderName)
            library.move(nb, toFolder: id)
        }
        folderPrompt = nil
    }

    // MARK: Kenar çubuğu

    private var sidebar: some View {
        List(selection: $selection) {
            HStack(spacing: 10) {
                LogoMark(size: 30)
                Text("OpenLeaf").font(.system(.title2, design: .serif, weight: .semibold))
            }
            .padding(.vertical, 6)
            .listRowBackground(Color.clear)
            .selectionDisabled()

            Section {
                ForEach(SidebarSection.visible) { s in
                    NavigationLink(value: SidebarItem.section(s)) {
                        HStack {
                            Label(s.title, systemImage: s.icon)
                            Spacer()
                            if let n = library.count(s), n > 0 {
                                Text("\(n)").font(.subheadline).foregroundStyle(Y.ink3).monospacedDigit()
                            }
                        }
                    }
                }
            }

            Section("Klasörler") {
                ForEach(library.folders) { f in
                    NavigationLink(value: SidebarItem.folder(f.id)) {
                        HStack {
                            Label(f.name, systemImage: "folder")
                            Spacer()
                            let n = library.items(inFolder: f.id).count
                            if n > 0 {
                                Text("\(n)").font(.subheadline).foregroundStyle(Y.ink3).monospacedDigit()
                            }
                        }
                    }
                    .contextMenu {
                        Button("Yeniden adlandır", systemImage: "pencil") { afterMenu { askFolderName(.rename(f)) } }
                        Button("Klasörü sil", systemImage: "trash", role: .destructive) { afterMenu { deletingFolder = f } }
                    }
                }
                Button { askFolderName(.create) } label: {
                    Label("Yeni klasör", systemImage: "folder.badge.plus").foregroundStyle(Y.accent)
                }
                .buttonStyle(.plain)
                .selectionDisabled()
            }
        }
        .scrollContentBackground(.hidden)
        .background(Y.surface2)
        .navigationSplitViewColumnWidth(272)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Image(systemName: "ipad").font(.system(size: 16)).foregroundStyle(Y.ink3)
                    .frame(width: 34, height: 34)
                    .background(Y.surface3, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(!backup.enabled ? String(localized: "Bu iPad'de kayıtlı")
                         : backup.destination == .icloud ? String(localized: "iPad ve iCloud'da")
                         : String(localized: "iPad ve klasörde"))
                        .font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.9)
                        // Uzun çevirilerde (fr/it/es) kesilmek yerine ikinci satıra insin
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(library.items(for: .belgeler).count) belge").font(.caption).foregroundStyle(Y.ink3)
                }
                // Boş alanın tamamını yazı alsın; sığıyorsa tek satırda kalsın
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Button { showAutoBackup = true } label: {
                        Label("Otomatik yedek…", systemImage: "arrow.triangle.2.circlepath")
                        Text(backupSummary)
                    }
                    Button { showPrivacy = true } label: {
                        Label("Gizlilik ve verilerin", systemImage: "hand.raised")
                    }
                    Divider()
                    Button { exportBackup() } label: {
                        Label("Yedeği Dosyalar'a kaydet", systemImage: "square.and.arrow.down")
                    }
                    Button { showRestore = true } label: {
                        Label("Yedekten geri yükle", systemImage: "arrow.counterclockwise")
                    }
                    Divider()
                    SyncMenuSection(confirmDelete: $confirmSyncDelete)
                    Divider()
                    Toggle(isOn: Binding(get: { appLock.enabled },
                                         set: { on in appLock.setEnabled(on) { lockError = $0 } })) {
                        Label("\(AppLock.methodName) ile kilitle", systemImage: "lock")
                    }
                    Toggle(isOn: Binding(get: { PinGate.shared.usesPIN },
                                         set: { on in if on { showPinInfo = true } else { PinGate.shared.disable() } })) {
                        Label("OpenLeaf PIN kullan", systemImage: "circle.grid.3x3")
                        Text("Face ID ve iPad parolası yerine")
                    }
                    if PinGate.shared.usesPIN {
                        Button { PinGate.shared.change() } label: {
                            Label("PIN'i değiştir…", systemImage: "key")
                        }
                    }
                    Divider()
                    Button { showOnboarding = true } label: {
                        Label("Tanıtımı göster", systemImage: "sparkles")
                    }
                    Menu {
                        Link(destination: URL(string: "https://www.reddit.com/r/openleafnotes")!) {
                            Label("Reddit topluluğu", systemImage: "bubble.left.and.bubble.right")
                        }
                        Link(destination: URL(string: "https://github.com/biggypanda/openleaf/issues/new")!) {
                            Label("GitHub'da hata bildir", systemImage: "ladybug")
                        }
                        Link(destination: URL(string: "https://apps.apple.com/app/id6832556915?action=write-review")!) {
                            Label("App Store'da puan ver", systemImage: "star")
                        }
                    } label: {
                        Label("Geri bildirim gönder", systemImage: "envelope")
                    }
                    Button { showAbout = true } label: {
                        Label("OpenLeaf hakkında", systemImage: "info.circle")
                    }
                } label: {
                    Image(systemName: backupNeedsAttention ? "externaldrive.badge.exclamationmark" : "externaldrive.badge.icloud")
                        .font(.system(size: 17))
                        .foregroundStyle(backupNeedsAttention ? Y.danger : Y.accent)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Yedekleme")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .fileExporter(isPresented: $showBackupExport, document: backupDoc, contentType: .data,
                          defaultFilename: BackupDocument.defaultName()) { result in
                switch result {
                case .success where !backupIncomplete.isEmpty:
                    backupMessage = (String(localized: "Yedek eksik kaydedildi"),
                                     String(localized: "Şu defterlerin bazı dosyaları okunamadı ve yedekte yok: \(backupIncomplete.formatted(.list(type: .and))). Diğer defterlerin tamamı yedekte."))
                case .success:
                    backupMessage = (String(localized: "Yedek kaydedildi"), String(localized: "Tüm defterlerin tek dosyada. Uygulamayı silsen bile bu dosyadan geri yükleyebilirsin."))
                case .failure(let error):
                    backupMessage = (String(localized: "Yedek kaydedilemedi"), error.localizedDescription)
                }
                backupDoc = nil
                backupIncomplete = []
            }
            .fileImporter(isPresented: $showRestore, allowedContentTypes: [.data, .item]) { result in
                guard case .success(let url) = result, backupWork == nil else { return }
                backupWork = String(localized: "Geri yükleniyor…")
                Task {
                    defer { backupWork = nil }
                    do {
                        let r = try await library.restoreBackup(from: url)
                        var text = r.added == 0 && r.failed == 0 ? String(localized: "Yedekteki defterlerin hepsi zaten bu iPad'de var.")
                                 : String(localized: "\(r.added) defter geri yüklendi.")
                        if r.skipped > 0, r.added + r.failed > 0 { text += " " + String(localized: "\(r.skipped) defter zaten vardı, dokunulmadı.") }
                        if r.missingPDF > 0 { text += " " + String(localized: "\(r.missingPDF) defterin PDF'i yedekte yoktu: el yazıları geri geldi, PDF sayfaları boş görünür.") }
                        if r.failed > 0 { text += " " + String(localized: "\(r.failed) defter geri yüklenemedi: dosyaları yazılamadı. iPad'de yer olduğundan emin olup yeniden dene.") }
                        backupMessage = (r.failed + r.missingPDF > 0 ? String(localized: "Geri yükleme eksik kaldı") : String(localized: "Geri yükleme tamam"), text)
                    } catch {
                        backupMessage = (String(localized: "Geri yüklenemedi"), error.localizedDescription)
                    }
                }
            }
            .sheet(isPresented: $showPrivacy) { PrivacySheet() }
            .alert("OpenLeaf \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")", isPresented: $showAbout) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text("Öğrenciler için ücretsiz ve açık kaynak not uygulaması.\n\nCopyright © 2026 biggypanda\nGNU GPL sürüm 3 ile lisanslanmıştır. Bu program HİÇBİR GARANTİ olmaksızın dağıtılır. Kaynak kodu ve lisansın tam metni projenin deposundadır.")
            }
            .alert(backupMessage?.title ?? "", isPresented: Binding(get: { backupMessage != nil }, set: { if !$0 { backupMessage = nil } })) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(backupMessage?.text ?? "")
            }
        }
    }

    /// Menüde "Otomatik yedek" altında görünen kısa durum: yedeğin en son ne zaman alındığı ya da neden alınamadığı
    private var backupSummary: String {
        guard backup.enabled else { return String(localized: "Yedek kapalı") }
        switch backup.status {
        case .unavailable: return String(localized: "Yedek yerine ulaşılamıyor")
        case .failed: return String(localized: "Son deneme başarısız")
        case .running: return String(localized: "Yedekleniyor…")
        case .off, .idle:
            guard let date = backup.lastBackup else { return String(localized: "Henüz yedeklenmedi") }
            // Göreli süre ("1 dk önce") menü açıkken yenilenmez ve eskir; tarih-saat hep doğru kalır
            return String(localized: "Son yedek: \(date.formatted(date: .abbreviated, time: .shortened))")
        }
    }

    /// Otomatik yedek açık ama çalışmıyor (yere ulaşılamıyor ya da hata verdi)
    private var backupNeedsAttention: Bool {
        guard backup.enabled else { return false }
        switch backup.status {
        case .unavailable, .failed: return true
        default: return false
        }
    }

    /// Kütüphane boşsa ve iCloud'da yedek varsa geri yüklemeyi teklif eder (oturum başına bir kez);
    /// kütüphanede defter varsa otomatik yedeği açmayı bir kez sorar.
    private func considerBackupPrompts() {
        guard openDoc == nil, !showOnboarding, !showWhatsNew, !showAutoBackup, !showBackupAsk, restoreOffer == nil else { return }
        // Tanıtım birazdan açılacaksa (ilk açılış) sırayı ona bırak
        if !onboardingSeen, library.notebooks.isEmpty { return }
        if library.notebooks.isEmpty {
            // Bu cihazın kendi yedeği yalnızca kullanıcı defterlerini kendisi silmediyse teklif edilir
            let nothingDeleted = DeletedNotebooks.all.isEmpty
            guard !restoreOffered,
                  let item = backup.found.first(where: { $0.info.notebookCount > 0 && (!$0.isThisDevice || nothingDeleted) }),
                  OncePerLaunch.claim("geri-yukleme-teklifi", scene: sceneID)
            else { return }
            restoreOffered = true
            restoreOffer = item
        } else if !backup.asked, !backup.enabled, backup.iCloudAvailable, backup.destination == .icloud,
                  OncePerLaunch.claim("yedek-sorusu", scene: sceneID) {
            showBackupAsk = true
        }
    }

    /// Yedek dosyası kilitli defterleri de içerir ve uygulamanın dışına çıkar: kilitli defter varsa önce kilidi açmayı ister.
    private func exportBackup() {
        if library.notebooks.contains(where: \.locked) {
            NotebookLock.authenticate(String(localized: "Kilitli defterleri de içeren yedeği kaydetmek için")) { makeBackupFile() }
        } else {
            makeBackupFile()
        }
    }

    private func makeBackupFile() {
        guard backupWork == nil else { return }
        backupWork = String(localized: "Yedek hazırlanıyor…")
        Task {
            defer { backupWork = nil }
            do {
                let made = try await library.makeBackup()
                backupIncomplete = made.incomplete
                backupDoc = BackupDocument(data: made.data)
                showBackupExport = true
            } catch {
                backupMessage = (String(localized: "Yedek oluşturulamadı"), error.localizedDescription)
            }
        }
    }

    // MARK: Ana alan

    @ViewBuilder
    private var detail: some View {
        let folder = currentFolder.flatMap { id in library.folders.first { $0.id == id } }
        let s: SidebarSection = if case .section(let sec) = selection { sec } else { .belgeler }
        let base = folder.map { library.items(inFolder: $0.id, sort: sort) } ?? library.items(for: s, sort: sort)
        let items = base.filter { library.matches($0, search) }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if folder == nil && s == .belgeler && search.isEmpty && !items.isEmpty {
                    Text(sort == .modified ? String(localized: "SON DÜZENLENENLER") : String(localized: "ADA GÖRE")).font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
                        .padding(.top, 4)
                }
                if items.isEmpty {
                    if folder != nil {
                        ContentUnavailableView(search.isEmpty ? String(localized: "Klasör boş") : String(localized: "Sonuç yok"), systemImage: "folder",
                                               description: Text(search.isEmpty ? String(localized: "Bir belgeye basılı tutup “Klasöre taşı”yı seçin ya da Yeni ile burada oluşturun.") : String(localized: "“\(search)” için eşleşme bulunamadı.")))
                            .frame(maxWidth: .infinity, minHeight: 420)
                    } else {
                        empty(s)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 28, alignment: .top)],
                              alignment: .leading, spacing: 30) {
                        ForEach(items) { nb in
                            DocCard(nb: nb)
                                .onTapGesture { if !nb.trashed { open(nb) } }
                                .contextMenu { menu(for: nb) }
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
        }
        .background(Y.bg)
        .navigationTitle(folder?.name ?? s.title)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Notlarda ara")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Tema", selection: $theme) {
                        ForEach(AppTheme.allCases) { t in
                            Label(t.title, systemImage: t.symbol).tag(t)
                        }
                    }
                } label: { Image(systemName: theme.symbol) }
                .accessibilityLabel("Tema")
                Menu {
                    Picker("Sıralama", selection: $sort) {
                        Label("Son düzenlenen", systemImage: "clock").tag(SortOrder.modified)
                        Label("Ada göre", systemImage: "textformat").tag(SortOrder.title)
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                .accessibilityLabel("Sıralama")
                Menu {
                    Button("Defter", systemImage: "book.closed") { showNew = true }
                    Button("Hızlı not", systemImage: "bolt") { quick(kind: .defter) }
                    Button("Whiteboard", systemImage: "rectangle.on.rectangle.angled") { quick(kind: .whiteboard) }
                    Divider()
                    Button("Klasör", systemImage: "folder.badge.plus") { askFolderName(.create) }
                    Button("İçe aktar", systemImage: "square.and.arrow.down") { showImporter = true }
                        .disabled(importProgress != nil)
                    Button("Başka uygulamadan taşı", systemImage: "arrow.right.doc.on.clipboard") { showGuide = true }
                        .disabled(importProgress != nil)
                } label: {
                    Label("Yeni", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
        }
    }

    @ViewBuilder
    private func empty(_ s: SidebarSection) -> some View {
        let (icon, title, text): (String, String, String) = switch s {
        case .favoriler: ("star", String(localized: "Favori yok"), String(localized: "Bir belgeye basılı tutup Favorilere ekleyin."))
        case .paylasilanlar: ("person.2", String(localized: "Paylaşılan belge yok"), String(localized: "Sizinle paylaşılan belgeler burada görünür."))
        case .magaza: ("square.grid.2x2", String(localized: "Galeri yakında"), String(localized: "Ücretsiz şablon, kapak ve çıkartma paketleri burada olacak."))
        case .cop: ("trash", String(localized: "Çöp boş"), String(localized: "Silinen belgeler burada kalır; geri yükleyebilir ya da kalıcı olarak silebilirsin."))
        case .belgeler: ("doc.on.doc", String(localized: "Sonuç yok"), String(localized: "“\(search)” için eşleşme bulunamadı."))
        }
        if s == .belgeler && search.isEmpty {
            ContentUnavailableView {
                Label("İlk defterini oluştur", systemImage: "book.closed")
            } description: {
                Text("Not almaya başla ya da bir PDF'i içe aktarıp üstüne yaz.")
            } actions: {
                Button("Yeni defter oluştur", systemImage: "plus") { showNew = true }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                Button("İçe aktar", systemImage: "square.and.arrow.down") { showImporter = true }
                    .disabled(importProgress != nil)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
            switcherCard
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
        } else {
            ContentUnavailableView(title, systemImage: icon, description: Text(text))
                .frame(maxWidth: .infinity, minHeight: 420)
        }
    }

    /// Boş kütüphanede: başka uygulamadan gelenlere tüm defterlerini tek seferde getirmeyi önerir
    private var switcherCard: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "arrow.right.doc.on.clipboard")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Y.accent)
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Başka uygulamadan mı geliyorsun?")
                    .font(.headline).foregroundStyle(Y.ink)
                Text("GoodNotes, Notability ya da başka bir uygulamadaki defterlerini PDF olarak dışa aktar, hepsini tek seferde buraya getir. Klasörlerin korunur.")
                    .font(.subheadline).foregroundStyle(Y.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Defterlerini taşı") { showGuide = true }
                    .disabled(importProgress != nil)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 6)
            }
        }
        .padding(20)
        .background(Y.surface, in: RoundedRectangle(cornerRadius: Y.rL, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Y.rL, style: .continuous).strokeBorder(Y.line))
    }

    /// Bağlam menüsü kapanırken kütüphane değişirse kart, yerine dönemeden birkaç saniye havada asılı kalıyor.
    /// Seçilen işi menünün kapanma animasyonu bittikten sonra yap.
    private func afterMenu(_ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    @ViewBuilder
    private func menu(for nb: Notebook) -> some View {
        if nb.trashed {
            Button("Geri yükle", systemImage: "arrow.uturn.backward") { afterMenu { library.update(nb.id) { $0.trashed = false } } }
            Button("Kalıcı olarak sil", systemImage: "trash", role: .destructive) {
                afterMenu { deletingForever = nb }
            }
        } else {
            Button(nb.favorite ? String(localized: "Favorilerden çıkar") : String(localized: "Favorilere ekle"), systemImage: nb.favorite ? "star.slash" : "star") {
                afterMenu { library.update(nb.id) { $0.favorite.toggle() } }
            }
            Button("Yeniden adlandır", systemImage: "pencil") {
                afterMenu {
                    whenUnlocked(nb, reason: String(localized: "Defteri yeniden adlandırmak için")) {
                        notebookName = nb.title
                        renamingNotebook = nb
                    }
                }
            }
            Button("Çoğalt", systemImage: "plus.square.on.square") {
                afterMenu { whenUnlocked(nb, reason: String(localized: "Defteri çoğaltmak için")) { library.duplicate(nb) } }
            }
            Menu("Klasöre taşı", systemImage: "folder") {
                ForEach(library.folders) { f in
                    Button(f.name, systemImage: nb.folder == f.id ? "checkmark" : "folder") {
                        afterMenu { withAnimation(Y.spring) { library.move(nb.id, toFolder: f.id) } }
                    }
                }
                if nb.folder != nil {
                    Button("Klasörden çıkar", systemImage: "folder.badge.minus") {
                        afterMenu { withAnimation(Y.spring) { library.move(nb.id, toFolder: nil) } }
                    }
                }
                Divider()
                Button("Yeni klasör…", systemImage: "folder.badge.plus") { afterMenu { askFolderName(.createAndMove(nb.id)) } }
            }
            Button("PDF olarak paylaş", systemImage: "square.and.arrow.up") {
                afterMenu {
                    whenUnlocked(nb, reason: String(localized: "Defteri paylaşmak için")) {
                        sharing = SharedFile(url: PDFExporter.render(nb, library: library))
                    }
                }
            }
            if nb.locked {
                Button("Kilidi kaldır", systemImage: "lock.open") {
                    afterMenu {
                        NotebookLock.authenticate(String(localized: "Defterin kilidini kaldırmak için")) {
                            library.update(nb.id) { $0.locked = false }
                        }
                    }
                }
            } else {
                Button("Defteri kilitle", systemImage: "lock") {
                    afterMenu {
                        guard NotebookLock.available else { lockError = NotebookLock.unavailableMessage; return }
                        withAnimation(Y.quick) { library.update(nb.id) { $0.locked = true } }
                    }
                }
            }
            Divider()
            Button("Çöpe taşı", systemImage: "trash", role: .destructive) {
                afterMenu {
                    whenUnlocked(nb, reason: String(localized: "Defteri çöpe taşımak için")) {
                        withAnimation(Y.spring) { library.update(nb.id) { $0.trashed = true } }
                    }
                }
            }
        }
    }

    private func notebook(_ id: UUID) -> Notebook? {
        library.notebooks.first { $0.id == id }
    }

    /// Açık defter ve kilit durumu (yalnızca aynı defter açıkken kilitlenmesi izlenir)
    private struct DocLock: Equatable { let id: UUID; let locked: Bool }
    private var openDocLock: DocLock? {
        openDoc.flatMap { notebook($0.id) }.map { DocLock(id: $0.id, locked: $0.locked) }
    }

    /// Açık olan ve kilit ekranıyla kapatılması gereken kilitli defter
    private var relockedNotebook: Notebook? {
        guard let doc = openDoc, let nb = notebook(doc.id), nb.locked, docRelocked || scenePhase != .active else { return nil }
        return nb
    }

    /// Kilitli defter için önce Face ID / parola ister; kilitsizse işi hemen yapar
    /// Menü açıldıktan sonra defter değişmiş ya da kaybolmuş olabilir: güncel hâli bulunamazsa hiçbir şey yapılmaz,
    /// menüdeki ya da güncel hâlinden biri kilitliyse doğrulama istenir.
    private func whenUnlocked(_ nb: Notebook, reason: String, _ work: @escaping @MainActor () -> Void) {
        guard let current = notebook(nb.id) else { return }
        if current.locked || nb.locked { NotebookLock.authenticate(reason, work) } else { work() }
    }

    private func open(_ nb: Notebook) {
        whenUnlocked(nb, reason: String(localized: "Defteri açmak için")) { show(nb.id) }
    }

    /// Defteri bu pencerede açar. Başka bir pencerede zaten açıksa o pencereyi öne getirir: iki pencerede açık
    /// defterde eski hâli gösteren tuval, öbürünün yazdıklarını ezerdi.
    private func show(_ id: UUID) {
        if let other = library.scene(showing: id, except: sceneID), SceneActivation.activate(other) { return }
        openDoc = OpenDoc(id: id)
    }

    private func unlockOpenDoc() {
        NotebookLock.authenticate(String(localized: "Defteri açmak için")) {
            withAnimation(Y.quick) { docRelocked = false }
        }
    }

    /// App Store puanı ister: en az bir defteri olan ve üç kez not almış kullanıcıya,
    /// belgeyi kapatıp kütüphaneye döndüğü anda, sürüm başına en fazla bir kez.
    /// (Pencereyi gösterip göstermemeye sistem karar verir; yılda en çok üç kez çıkar.)
    private func askForReviewIfDue() {
        let defaults = UserDefaults.standard
        let closes = defaults.integer(forKey: "puan.kapanis") + 1
        defaults.set(closes, forKey: "puan.kapanis")
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        guard closes >= 3,
              library.notebooks.contains(where: { !$0.trashed }),
              defaults.string(forKey: "puan.sorulanSurum") != version else { return }
        defaults.set(version, forKey: "puan.sorulanSurum")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { requestReview() }
    }

    /// Paylaş menüsü / "OpenLeaf'te aç": PDF ya da ZIP. Art arda gelenler 1 sn toplanıp birlikte aktarılır.
    private func openIncoming(_ url: URL) {
        guard url.isFileURL else { return }
        pendingIncoming.append(url)
        incomingTask?.cancel()
        incomingTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            // Önceki toplu aktarım sürüyorsa bitmesini bekle. Bu arada yeni dosya gelirse bu görev iptal
            // edilir ve yerine kurulan görev bekleyen dosyaları da alır: o zaman burada dur.
            while importProgress != nil {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            let urls = pendingIncoming
            pendingIncoming = []
            incomingTask = nil
            if urls.count == 1, let one = urls.first, one.pathExtension.lowercased() == "pdf" {
                openSingleIncoming(one)
            } else if !urls.isEmpty {
                await runBatch(urls, into: nil)
            }
            // Sistem dosyayı Inbox klasörüne kopyalar; içe aktardıktan sonra o kopyayı sil
            for u in urls where u.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: u) }
        }
    }

    /// Toplu içe aktarma: ilerleme kartını gösterir, bitince özet verir.
    private func runBatch(_ urls: [URL], into folder: UUID?) async {
        // Aynı anda tek aktarım: düğmeler kapalı, paylaş menüsü bekliyor; yine de koru
        guard importProgress == nil else { return }
        importProgress = (0, 0)
        let task = Task { [library] in
            await library.importBatch(urls, into: folder) { done, total in importProgress = (done, total) }
        }
        importTask = task
        let summary = await task.value
        importTask = nil
        importProgress = nil
        if folder == nil, !summary.imported.isEmpty, currentFolder == nil { selection = .section(.belgeler) }
        importSummary = summary
    }

    private func importCard(_ p: (done: Int, total: Int)) -> some View {
        VStack(spacing: 12) {
            if p.total == 0 {
                Text("Hazırlanıyor…").font(.headline)
                ProgressView()
            } else {
                Text("İçe aktarılıyor… \(p.done) / \(p.total)").font(.headline).monospacedDigit()
                ProgressView(value: Double(p.done), total: Double(p.total))
            }
            Button("Vazgeç", role: .cancel) { importTask?.cancel() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(20)
        .frame(width: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .padding(.bottom, 32)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var summaryTitle: String {
        let n = importSummary?.imported.count ?? 0
        return n == 0 ? String(localized: "Hiçbir defter aktarılamadı") : String(localized: "\(n) defter aktarıldı")
    }

    private var summaryMessage: String {
        guard let skipped = importSummary?.skipped, !skipped.isEmpty else { return "" }
        let shown = skipped.prefix(10).joined(separator: ", ")
        var text = String(localized: "Atlanan dosyalar: \(shown)")
        if skipped.count > 10 { text += " " + String(localized: "ve \(skipped.count - 10) dosya daha") }
        return text
    }

    private func openSingleIncoming(_ url: URL) {
        do {
            let id = try library.importPDF(from: url)
            selection = .section(.belgeler)
            if openDoc != nil {
                // Açık bir belge varsa önce kapat, sonra yenisini aç
                openDoc = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { openDoc = OpenDoc(id: id) }
            } else {
                openDoc = OpenDoc(id: id)
            }
        } catch {
            importError = error.localizedDescription
        }
    }

    private func handleQuickAction() {
        guard let action = QuickAction.pending else { return }
        // Başka pencereye gelen istek o pencerede işlenir (pencere kapanmışsa burada)
        if let target = QuickAction.pendingScene, target != sceneID, SceneActivation.isConnected(target) { return }
        // Pencere kimliği henüz bilinmiyorsa bekle; öğrenilince yeniden denenir
        if QuickAction.pendingScene != nil, sceneID == nil { return }
        QuickAction.pending = nil
        QuickAction.pendingScene = nil
        let show: (UUID) -> Void = { id in
            if let other = library.scene(showing: id, except: sceneID), SceneActivation.activate(other) { return }
            if openDoc != nil {
                // Açık bir belge varsa önce kapat, sonra yenisini aç
                openDoc = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { openDoc = OpenDoc(id: id) }
            } else {
                openDoc = OpenDoc(id: id)
            }
        }
        switch action {
        case .newNote:
            let nb = Notebook(title: String(localized: "Hızlı not"), subtitle: Date().formatted(.dateTime.day().month(.wide)),
                              cover: .tas, paper: .cizgili)
            show(library.create(nb))
        case .open(let id):
            guard openDoc?.id != id, let nb = notebook(id), !nb.trashed else { return }
            whenUnlocked(nb, reason: String(localized: "Defteri açmak için")) { show(id) }
        }
    }

    private func quick(kind: DocKind) {
        let nb = kind == .whiteboard
            ? Notebook(title: String(localized: "Adsız Whiteboard"), kind: .whiteboard, cover: .kagit, paper: .bos)
            : Notebook(title: String(localized: "Hızlı not"), subtitle: Date().formatted(.dateTime.day().month(.wide)),
                       cover: .tas, paper: .cizgili)
        var placed = nb
        placed.folder = currentFolder
        openDoc = OpenDoc(id: library.create(placed))
    }
}

struct DocCard: View {
    var nb: Notebook
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                // Kilitli whiteboard ve PDF'in küçük resmi içeriği gösterir; yerine kapak çizilir
                if (nb.kind == .whiteboard || nb.kind == .pdf) && !nb.locked { NotebookThumb(nb: nb) }
                else { CoverView(style: nb.cover, title: nb.title, subtitle: nb.subtitle) }
            }
            .overlay(alignment: .topLeading) {
                if nb.locked {
                    Image(systemName: "lock.fill").font(.caption2)
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.35), in: Circle())
                        .padding(8)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay(alignment: .topTrailing) {
                if nb.favorite {
                    Image(systemName: "star.fill").font(.caption2)
                        .foregroundStyle(Y.hl)
                        .padding(6)
                        .background(.black.opacity(0.25), in: Circle())
                        .padding(8)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(nb.title).font(.subheadline.weight(.semibold)).foregroundStyle(Y.ink).lineLimit(1)
                Text(meta).font(.caption).foregroundStyle(Y.ink3).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(nb.locked ? "\(nb.title), \(String(localized: "kilitli")), \(meta)" : "\(nb.title), \(meta)")
        .accessibilityAddTraits(.isButton)
    }

    private var meta: String {
        nb.kind == .whiteboard ? String(localized: "Whiteboard") + " · \(nb.modified.relativeText)"
            : nb.kind == .pdf ? "PDF · " + String(localized: "\(nb.pages.count) sayfa") + " · \(nb.modified.relativeText)"
            : String(localized: "\(nb.pages.count) sayfa") + " · \(nb.modified.relativeText)"
    }
}

/// Paylaşılacak hazır dosya
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// Sistem paylaşım sayfası
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Kütüphane dizini okunamadığında (ör. iPad yeniden başladıktan sonra kilidi açılmadan) boş kütüphane yerine
/// gösterilir. Bu sırada hiçbir şey kaydedilmez; defterler yerinde durur.
private struct LibraryUnavailableView: View {
    let retry: () -> Void

    var body: some View {
        ZStack {
            Y.bg.ignoresSafeArea()
            ContentUnavailableView {
                Label("Kütüphane şu an açılamıyor", systemImage: "lock.doc")
            } description: {
                Text("Defterlerin silinmedi. iPad'in kilidini yeni açtıysan biraz bekleyip tekrar dene. Sorun sürerse uygulamayı kapatıp yeniden aç.")
            } actions: {
                Button("Tekrar dene", action: retry)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
