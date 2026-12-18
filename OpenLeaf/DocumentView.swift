import SwiftUI
import PencilKit
import PDFKit
import PhotosUI
import UniformTypeIdentifiers

enum ToolKind: String, CaseIterable {
    case pen, highlighter, tape, eraser, lasso
    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .tape: "bandage"
        case .eraser: "eraser"
        case .lasso: "lasso"
        }
    }
    var name: String {
        switch self {
        case .pen: String(localized: "Kalem")
        case .highlighter: String(localized: "Vurgulayıcı")
        case .tape: String(localized: "Bant")
        case .eraser: String(localized: "Silgi")
        case .lasso: String(localized: "Kement")
        }
    }
    var key: KeyEquivalent {
        switch self {
        case .pen: "p"
        case .highlighter: "h"
        case .tape: "t"
        case .eraser: "e"
        case .lasso: "l"
        }
    }
}

enum PenType: String, CaseIterable, Identifiable {
    case tukenmez, dolma, kececi, kursun, pastel, firca
    var id: String { rawValue }
    var name: String {
        switch self {
        case .tukenmez: String(localized: "Tükenmez")
        case .dolma: String(localized: "Dolma")
        case .kececi: String(localized: "Keçeli")
        case .kursun: String(localized: "Kurşun")
        case .pastel: String(localized: "Pastel boya")
        case .firca: String(localized: "Fırça")
        }
    }
    var ink: PKInk.InkType {
        switch self {
        case .tukenmez: .pen
        case .dolma: .fountainPen
        case .kececi: .monoline
        case .kursun: .pencil
        case .pastel: .crayon
        case .firca: .watercolor
        }
    }
    /// Aynı "0,4" seçimi her kalemde benzer kalınlıkta görünsün: kurşun, pastel ve fırça doğal olarak daha ince çizer
    var widthScale: CGFloat {
        switch self {
        case .tukenmez, .dolma, .kececi: 1
        case .kursun, .pastel: 2.4
        case .firca: 2
        }
    }
}

/// Silgi: kısmi (gerçek silgi gibi, dairenin değdiği yer) ya da bütün çizgi.
enum EraserMode: String, CaseIterable, Identifiable {
    case kismi, butun
    var id: String { rawValue }
    var name: String { self == .kismi ? String(localized: "Kısmi") : String(localized: "Bütün çizgi") }
}

struct EraserSettings: Equatable {
    var mode: EraserMode = .kismi
    /// Silgi çapı (ekran noktası); kaydırma çubuğuyla serbestçe ayarlanır
    var size: Double = 22
    /// Boyutu ayarlanabilen kısmi silgi. Düz `.bitmap` genişlik kabul etmiyor (geçerli aralığı 0…0),
    /// verilen değer en küçük boyuta düşüyordu.
    static let eraserType = PKEraserTool.EraserType.fixedWidthBitmap
    /// Kaydırma çubuğu aralığı: PencilKit'in izin verdiği aralık (yaklaşık 16…80)
    static let range: ClosedRange<Double> = {
        let v = eraserType.validWidthRange
        let lo = Double(v.lowerBound.rounded(.up)), hi = Double(v.upperBound.rounded(.down))
        return lo < hi ? lo...hi : 16...80
    }()
    var width: CGFloat {
        CGFloat(min(max(size, Self.range.lowerBound), Self.range.upperBound))
    }
}

struct DocumentView: View {
    let id: UUID
    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// PDF'te dokunulan web bağlantısı; açmadan önce adresi gösterip sorulur
    @State private var pendingLink: URL?
    /// Belgeyi kapatıp kütüphaneye döner
    var onClose: () -> Void = {}
    private func dismiss() { onClose() }

    /// Belgenin açık olduğu pencere; aynı defter başka pencerede açılmasın diye kaydedilir
    let sceneID: String?

    /// Belge kullanıcı kapatmadan kapanır (defter başka pencerede açık ya da çöpe atıldı)
    var onLeave: () -> Void = {}

    init(id: UUID, sceneID: String? = nil, onClose: @escaping () -> Void = {}, onLeave: (() -> Void)? = nil) {
        self.id = id
        self.sceneID = sceneID
        self.onClose = onClose
        self.onLeave = onLeave ?? onClose
        // Defter, en son kalınan sayfadan açılır
        _page = State(initialValue: LastOpened.page(id))
    }

    @State private var page = 0
    @State private var forward = true
    @State private var tool: ToolKind = .pen
    @State private var lastInkTool: ToolKind = .pen
    @AppStorage("kalem.renk.rgb") private var color: PenColor = .initial
    @AppStorage(PenPalette.favoritesKey) private var favoritesRaw = ""
    @AppStorage("kalem.tur") private var penType: PenType = .tukenmez
    @AppStorage("kalem.kalinlik.pt") private var penWidth: Double = 3
    @AppStorage("silgi.tur") private var eraserMode: EraserMode = .kismi
    @AppStorage("silgi.boyut") private var eraserSize: Double = 22
    private var eraser: EraserSettings { EraserSettings(mode: eraserMode, size: eraserSize) }
    private var eraserBinding: Binding<EraserSettings> {
        Binding(get: { EraserSettings(mode: eraserMode, size: eraserSize) },
                set: { eraserMode = $0.mode; eraserSize = $0.size })
    }
    @AppStorage("bant.renk") private var tapeColor: TapeColor = .sari
    @AppStorage("bant.kalinlik") private var tapeSize: TapeSize = .orta
    @AppStorage("vurgu.renk") private var highlightColor: HighlighterColor = .sari
    /// PencilKit cetveli (düz çizgi çekmek için); belge kapanınca kapanır
    @State private var ruler = false
    @State private var showToolMenu = false
    @State private var focus = false
    /// Tam ekrana girince birkaç saniye görünen "Tam ekrandan çık" düğmesi
    @State private var exitHint = false
    @State private var exitHintID = 0
    /// Varsayılan: parmak çizmez (sayfayı kaydırır ve tek parmakla sayfa çevirir), yalnızca Pencil çizer
    @AppStorage("kalem.sadecePencil") private var pencilOnly = true
    @AppStorage("parmak.geriAl") private var fingerUndo = true
    /// Sayfalar kitap gibi yana değil, sayfanın sonundan çekilerek dikey geçilir
    @AppStorage("sayfa.dikeyGecis") private var verticalPaging = false
    /// Araç çubuğu varsayılan olarak açık; üst çubuktaki düğmeyle gizlenip geri açılır ve tercih hatırlanır
    // @AppStorage değişikliği withAnimation'ı taşımadığı için görünürlük @State'te tutulur, tercih ayrıca kaydedilir
    @State private var toolbarHidden = UserDefaults.standard.bool(forKey: "aracCubugu.gizli")
    /// Gizle/göster düğmesinin ve araç çubuğu şeridinin konumu: çubuk düğmeden çıkıp düğmeye girer gibi görünsün
    @State private var toolbarButtonFrame: CGRect = .zero
    @State private var topBarFrame: CGRect = .zero
    @State private var controller = CanvasController()
    @State private var tapRipple = false
    @State private var confirmDelete = false
    @State private var showMore = false
    @State private var pdfDoc: PDFDocument?
    /// Kalem sıkılınca açılan hızlı menü ve açıldığı nokta (pencere koordinatı; nil ise ekran ortası)
    @State private var quickShown = false
    /// Sayfa genel görünümü açık mı; açıkken sıralama değişse de açık sayfa aynı kalsın diye kimliği tutulur
    @State private var showPages = false
    /// Resim ekleme: kamera ve fotoğraf arşivi
    @State private var showCamera = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var sharing: SharedFile?
    @State private var dropTargeted = false
    @State private var pasteboardHasImage = UIPasteboard.general.hasImages
    @State private var pinnedPage: UUID?
    /// "Sayfaya git" kutusu
    @State private var goToShown = false
    /// PDF'den sayfa ekleme
    @State private var showPDFPicker = false
    /// "Metin olarak kopyala" sonrası kısa bilgi
    @State private var textNotice: String?
    @State private var recognizing = false
    /// Kullanıcı şablonları ve "kâğıdı değiştir" sayfası
    @State private var shelf = TemplateShelf.shared
    @State private var showPaperSheet = false
    @State private var insertingPDF = false
    @State private var pdfError: String?
    @State private var goToText = ""
    @State private var quickPoint: CGPoint?

    /// Kalem kalınlığı aralığı (nokta); çubukla serbestçe ayarlanır
    static let penWidthRange: ClosedRange<Double> = 0.8...14

    var body: some View {
        if let nb = library.notebooks.first(where: { $0.id == id }) {
            if nb.pdfFile != nil && pdfDoc == nil {
                // PDF açılmadan tuvali kurma; yoksa ilk sayfa boş görünür
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Y.bg)
                    .task { pdfDoc = library.pdfURL(nb).flatMap { PDFDocument(url: $0) } ?? PDFDocument() }
            } else {
                content(nb)
            }
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    /// Açık sayfanın indeksi: sayfa kimliğiyle tutulur; eşitlemeyle sıra değişse de açık sayfa kaymaz
    private func openIndex(_ nb: Notebook) -> Int {
        if let pin = pinnedPage {
            if let i = nb.pages.firstIndex(where: { $0.id == pin }) { return i }
            // Açık sayfa silindi: bir önceki sayfaya düşülür
            return max(0, min(page - 1, nb.pages.count - 1))
        }
        return min(page, nb.pages.count - 1)
    }

    /// Açık sayfayı değiştirir; indeks ve kimlik birlikte güncellenir (kütüphanenin güncel hâlinden)
    private func setPage(_ target: Int) {
        guard let nb = library.notebooks.first(where: { $0.id == id }), !nb.pages.isEmpty else { return }
        let i = min(max(target, 0), nb.pages.count - 1)
        page = i
        pinnedPage = nb.pages[i].id
    }

    private func content(_ nb: Notebook) -> some View {
        let p = openIndex(nb)
        let pageID = nb.pages[p].id
        return ZStack(alignment: .bottom) {
            Y.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                if !focus {
                    topBar(nb, page: p)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("belge")) } action: { topBarFrame = $0 }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if !focus && !toolbarHidden {
                    // Araç çubuğu üstte: yazarken avuç içi alttaki düğmelere değmesin
                    ToolbarCapsule(tool: $tool, color: $color, showToolMenu: $showToolMenu,
                                   penType: $penType, penWidth: $penWidth, eraser: eraserBinding,
                                   tapeColor: $tapeColor, tapeSize: $tapeSize,
                                   highlightColor: $highlightColor, ruler: $ruler,
                                   revealTapes: controller.revealTapes,
                                   canUndo: controller.canUndo, canRedo: controller.canRedo,
                                   undo: controller.undo, redo: controller.redo,
                                   addNote: controller.addNote,
                                   takePhoto: { showCamera = true },
                                   pickPhoto: { showPhotos = true },
                                   pastePhoto: pasteImage,
                                   stampDate: stampDate,
                                   select: select)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Y.bg)
                        .overlay(alignment: .bottom) { Rectangle().fill(Y.line2).frame(height: 1) }
                        .zIndex(1)
                        .transition(focus ? .move(edge: .top).combined(with: .opacity)
                                    : .scale(scale: 0.03, anchor: toolbarAnchor).combined(with: .opacity))
                }
                ZStack {
                    canvas(nb, page: p)
                }
                // Dosyalar'dan, Safari'den ya da Fotoğraflar'dan sürüklenen resim sayfaya eklenir
                .onDrop(of: [.image], isTargeted: $dropTargeted) { providers in
                    dropImages(providers)
                }
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Y.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .clipped()
                .ignoresSafeArea(edges: .bottom)
                // iPadOS 27: kementle yazı seçilince metin olarak kopyalama düğmesi çıkar
                .overlay(alignment: .top) {
                    if controller.selectedStrokes > 0 || textNotice != nil {
                        textCopyBar
                            .padding(.top, 12)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(Y.quick, value: controller.selectedStrokes > 0)
                .animation(Y.quick, value: textNotice)
            }
            .coordinateSpace(.named("belge"))

            if focus {
                focusHandle
            }

            if tapRipple {
                Text(tool.name)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .foregroundStyle(Color(hex: 0xF1ECDF))
                    .background(Color(hex: 0x2A2824).opacity(0.92), in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 140)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .overlay {
            if showPages {
                PageOverview(notebook: nb, current: p, pdf: pdfDoc,
                             onOpen: { i in
                                 forward = i >= p
                                 setPage(i)
                                 withAnimation(Y.springSoft) { showPages = false }
                             },
                             onClose: {
                                 withAnimation(Y.springSoft) { showPages = false }
                             })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .sheet(isPresented: $showPaperSheet) {
            if let nb = library.notebooks.first(where: { $0.id == id }) {
                PaperChangeSheet(current: nb.paper) { choice in
                    showPaperSheet = false
                    switch choice {
                    case .builtin(let style): library.applyPaper(id, style)
                    case .custom(let t):
                        Task {
                            do {
                                try await library.applyTemplate(id, template: shelf.url(t))
                                reloadPDF()
                            } catch { pdfError = error.localizedDescription }
                        }
                    }
                }
            }
        }
        .sheet(item: $sharing) { file in ActivityView(items: [file.url]).ignoresSafeArea() }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { insertImage($0) }.ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: data) {
                    insertImage(ui)
                }
                photoItem = nil
            }
        }
        .fileImporter(isPresented: $showPDFPicker, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url): insertPDF(url, after: p)
            case .failure(let error): pdfError = error.localizedDescription
            }
        }
        .alert("PDF eklenemedi", isPresented: Binding(get: { pdfError != nil }, set: { if !$0 { pdfError = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(pdfError ?? "")
        }
        .overlay {
            if insertingPDF {
                ProgressView("PDF ekleniyor…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Y.rM, style: .continuous))
                    .transition(.opacity)
            }
        }
        .onAppear {
            LastOpened.notebook = id
            registerEditor()
            // Kayıtlı sayfa artık yoksa (sayfalar silinmiş) son sayfaya düş; açık sayfa kimliğiyle tutulur
            setPage(page)
        }
        // Defter başka pencereden ya da eşitlemeyle çöpe atıldı: bekleyen çizgi kaydedilsin, belge kapansın
        // (çöpteki deftere habersiz yazmaya devam edilmesin; çöpten geri yüklenince yazılanlar yerinde)
        .onChange(of: nb.trashed) { _, trashed in
            if trashed {
                controller.flush()
                onLeave()
            }
        }
        // Pencere kimliği belge açıldıktan sonra öğrenildiyse (ör. açılışta hızlı eylemle) şimdi kaydol
        .onChange(of: sceneID) { _, _ in registerEditor() }
        .onDisappear {
            if let sceneID { library.editorClosed(id, scene: sceneID) }
        }
        .onChange(of: page) { _, new in LastOpened.setPage(new, for: id) }
        .alert("Sayfaya git", isPresented: $goToShown) {
            TextField("Sayfa numarası", text: $goToText)
                .keyboardType(.numberPad)
            Button("Git") { goTo(goToText, nb) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("1 ile \(nb.pages.count) arasında bir sayfa numarası yaz.")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            pasteboardHasImage = UIPasteboard.general.hasImages
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { pasteboardHasImage = UIPasteboard.general.hasImages }
            // Uygulama arka plana giderken bekleyen son çizgi diske yazılsın
            if phase != .active { controller.flush() }
        }
        .onChange(of: nb.pages.map(\.id)) { _, ids in
            // Sıralama/ekleme/silme (genel görünümde ya da eşitlemeyle) olunca açık sayfa kaymasın.
            // Kalem ekrandayken tuval geçişi kalem kalkınca yapar (Canvas); burada yalnızca indeks izlenir.
            guard !ids.isEmpty else { return }
            guard let pin = pinnedPage else { setPage(page); return }
            if let i = ids.firstIndex(of: pin) {
                if page != i { page = i }
            } else {
                // Açık sayfa silindi: bir önceki sayfaya düş
                let i = max(0, min(page - 1, ids.count - 1))
                page = i
                pinnedPage = ids[i]
            }
        }
        .overlay {
            if quickShown {
                GeometryReader { g in
                    let o = g.frame(in: .global).origin
                    let c = quickPoint.map { CGPoint(x: $0.x - o.x, y: $0.y - o.y) }
                        ?? CGPoint(x: g.size.width / 2, y: g.size.height / 2)
                    QuickPalette(
                        center: c, tool: tool, color: color, colors: PenPalette.favorites(favoritesRaw),
                        canUndo: controller.canUndo, canRedo: controller.canRedo,
                        onTool: { t in
                            withAnimation(Y.quick) { tool = t }
                            if t != .eraser { lastInkTool = t }
                        },
                        onColor: { c in
                            color = c
                            withAnimation(Y.quick) { tool = .pen }
                            lastInkTool = .pen
                        },
                        onNote: controller.addNote,
                        onUndo: controller.undo,
                        onRedo: controller.redo,
                        onClose: { withAnimation(Y.quick) { quickShown = false } }
                    )
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .confirmationDialog("Sayfa \(p + 1) silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Sayfayı sil", role: .destructive) { deletePage(p) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Bu sayfadaki notlar kalıcı olarak silinir.")
        }
        .confirmationDialog("Bağlantı açılsın mı?",
                            isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }),
                            titleVisibility: .visible, presenting: pendingLink) { url in
            Button("Bağlantıyı aç") { openURL(url) }
            Button("Vazgeç", role: .cancel) {}
        } message: { url in
            Text(verbatim: url.absoluteString)
        }
        .statusBarHidden(focus)
        .persistentSystemOverlays(focus ? .hidden : .automatic)
        .background(shortcuts(nb))
        .onAppear(perform: restorePen)
        .onChange(of: penMemory) { _, value in
            // Kalem ayarları tüm pencerelerde ortak: başka pencerede açılan defterin kalemi bu defterin
            // hafızasına yazılmasın. Yalnızca kullanıcının şu an kullandığı pencere kaydeder.
            guard controller.canvas?.window?.isKeyWindow ?? true else { return }
            UserDefaults.standard.set(value, forKey: penMemoryKey)
        }
    }

    // MARK: Üst çubuk

    private func topBar(_ nb: Notebook, page p: Int) -> some View {
        HStack(spacing: 6) {
            Button { dismiss() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").fontWeight(.semibold)
                    Text("Kütüphane")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Y.accent)
            .padding(.horizontal, 10).frame(height: 40)

            Spacer(minLength: 12)

            // Sayfa numarasına dokununca "Sayfaya git" açılır
            Button { askGoTo() } label: {
                VStack(spacing: 1) {
                    Text(nb.title).font(.system(.headline, design: .serif, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(Y.ink)
                    HStack(spacing: 3) {
                        Text(nb.kind == .whiteboard ? String(localized: "Whiteboard") : (nb.subtitle.isEmpty ? "" : nb.subtitle + " · ") + String(localized: "Sayfa \(p + 1) / \(nb.pages.count)"))
                            .contentTransition(.numericText())
                        if nb.isPaged && nb.pages.count > 1 {
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .font(.caption).foregroundStyle(Y.ink3).monospacedDigit()
                }
            }
            .buttonStyle(.plain)
            .allowsHitTesting(nb.isPaged && nb.pages.count > 1)
            .accessibilityHint(nb.isPaged && nb.pages.count > 1 ? Text("Sayfaya git") : Text(""))

            Spacer(minLength: 12)

            HStack(spacing: 2) {
                if nb.isPaged {
                    iconButton("square.grid.2x2", "Tüm sayfalar") { openPages(nb, current: p) }
                    iconButton("chevron.up", "Önceki sayfa") { go(p - 1, nb) }.disabled(p == 0)
                    iconButton("chevron.down", "Sonraki sayfa") { go(p + 1, nb) }.disabled(p >= nb.pages.count - 1)
                    Menu {
                        Button("Boş sayfa", systemImage: "doc") { addPage(after: p) }
                        // Şablonlu sayfadayken aynı şablonla devam etmek en sık istenen şey
                        if let tp = nb.pages[p].pdfPage, nb.templatePages?.contains(tp) == true {
                            Button("Aynı şablonla sayfa", systemImage: "doc.on.doc") {
                                library.insertPage(id, at: p + 1, pdfPage: tp)
                                forward = true
                                turn(to: p + 1)
                            }
                        }
                        if !shelf.items.isEmpty {
                            Menu("Şablondan sayfa", systemImage: "rectangle.stack") {
                                ForEach(shelf.items) { t in
                                    Button(t.name) { addTemplatePage(t.id, after: p) }
                                }
                            }
                        }
                        Button("PDF'den sayfa ekle…", systemImage: "doc.richtext") { showPDFPicker = true }
                    } label: {
                        Image(systemName: "doc.badge.plus").font(.system(size: 17)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Y.ink2)
                    .accessibilityLabel("Sayfa ekle")
                    .help("Sayfa ekle")
                    let marked = nb.pages[p].isBookmarked
                    Button { library.toggleBookmark(id, nb.pages[p].id) } label: {
                        Image(systemName: marked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 17)).frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(marked ? Y.accent : Y.ink2)
                    .accessibilityLabel(marked ? "Yer imini kaldır" : "Yer imi koy")
                    .help(marked ? "Yer imini kaldır" : "Yer imi koy")
                }
                shareMenu(nb, page: nb.pages[p])
                ThemeMenuButton()
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { toolbarHidden.toggle() }
                    UserDefaults.standard.set(toolbarHidden, forKey: "aracCubugu.gizli")
                } label: {
                    Image(systemName: toolbarHidden ? "rectangle" : "rectangle.topthird.inset.filled")
                        .font(.system(size: 17)).frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("belge")) } action: { toolbarButtonFrame = $0 }
                .buttonStyle(.plain)
                .foregroundStyle(toolbarHidden ? Y.ink2 : Y.accent)
                .accessibilityLabel(toolbarHidden ? "Araç çubuğunu göster" : "Araç çubuğunu gizle")
                .help(toolbarHidden ? "Araç çubuğunu göster" : "Araç çubuğunu gizle")
                iconButton("arrow.up.left.and.arrow.down.right", "Tam ekran") {
                    setFullScreen(true)
                }
                Button { showMore = true } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 19))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Y.ink2)
                .accessibilityLabel("Diğer seçenekler")
                .popover(isPresented: $showMore, arrowEdge: .top) {
                    MoreMenu(pencilOnly: $pencilOnly,
                             fingerUndo: $fingerUndo,
                             verticalPaging: $verticalPaging,
                             showsPaging: nb.isPaged,
                             favorite: nb.favorite,
                             canDeletePage: nb.isPaged && nb.pages.count > 1,
                             canChangePaper: nb.kind == .defter,
                             toggleFavorite: { library.update(id) { $0.favorite.toggle() } },
                             changePaper: {
                                 showMore = false
                                 DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showPaperSheet = true }
                             },
                             deletePage: {
                                 showMore = false
                                 DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { confirmDelete = true }
                             })
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background(Y.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(Y.line2).frame(height: 1) }
    }

    /// Araç çubuğunun büyüyüp küçüldüğü nokta: gizle/göster düğmesinin ortası, şeride göre (şeridin üstünde kalır).
    /// Şerit animasyon sırasında ölçülmez; ölçülürse her kare başlangıç noktası değişip geçiş yeniden başlar.
    /// Şerit üst çubuğun hemen altında, onunla aynı genişlikte ve yaklaşık 72 pt yüksekliğinde.
    private var toolbarAnchor: UnitPoint {
        let b = toolbarButtonFrame, bar = topBarFrame
        let stripHeight: CGFloat = 72
        guard bar.width > 0, b != .zero else { return .topTrailing }
        return UnitPoint(x: (b.midX - bar.minX) / bar.width, y: (b.midY - bar.maxY) / stripHeight)
    }

    private func iconButton(_ icon: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17)).frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Y.ink2)
        .accessibilityLabel(label)
        .help(label)
    }

    private func setFullScreen(_ on: Bool) {
        withAnimation(Y.springSoft) {
            focus = on
            exitHint = on
        }
        guard on else { return }
        // Çıkış yolu ilk anda görünsün, sonra sayfayı kapatmasın.
        // Hızlıca çıkıp yeniden girilirse eski zamanlayıcı yeni ipucunu kapatmasın diye sayaç tutulur.
        exitHintID += 1
        let id = exitHintID
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard id == exitHintID else { return }
            withAnimation(.easeOut(duration: 0.4)) { exitHint = false }
        }
    }

    private var focusHandle: some View {
        ZStack {
            // Sol kenardaki kalıcı çıkış tutamacı
            HStack {
                Button { setFullScreen(false) } label: {
                    Capsule().fill(Y.ink2.opacity(0.55)).frame(width: 6, height: 72)
                        .padding(.horizontal, 5).padding(.vertical, 8)
                        .background(Y.surface.opacity(0.85), in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                        .padding(.horizontal, 6).padding(.vertical, 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tam ekrandan çık")
                .help("Tam ekrandan çık")
                Spacer()
            }
            .frame(maxHeight: .infinity)

            if exitHint {
                VStack {
                    Button { setFullScreen(false) } label: {
                        Label("Tam ekrandan çık", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .foregroundStyle(Color(hex: 0xF1ECDF))
                            .background(Color(hex: 0x2A2824).opacity(0.92), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    // MARK: Eylemler

    private var pkTool: PKTool {
        switch tool {
        case .pen, .tape:
            // Bantı tuval kendisi çeker, PencilKit çizimi o sırada kapalıdır. Araç yine de kalem kalır:
            // silgi olsaydı ve bir dokunuş kaçsaydı bantın altındaki yazı görünmeden silinirdi.
            return PKInkingTool(penType.ink, color: color.ui, width: CGFloat(penWidth) * penType.widthScale)
        case .highlighter:
            return PKInkingTool(.marker, color: highlightColor.ink, width: 22)
        case .eraser:
            return eraser.mode == .kismi ? PKEraserTool(EraserSettings.eraserType, width: eraser.width) : PKEraserTool(.vector)
        case .lasso:
            return PKLassoTool()
        }
    }

    private func select(_ t: ToolKind) {
        if t == tool, t != .lasso {
            showToolMenu.toggle()
        } else {
            withAnimation(Y.quick) { tool = t }
            showToolMenu = false
        }
        if t != .eraser { lastInkTool = t }
    }

    private func pencilDoubleTap() {
        withAnimation(Y.spring) {
            tool = tool == .eraser ? lastInkTool : .eraser
            tapRipple = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { withAnimation(Y.quick) { tapRipple = false } }
    }

    private func canvas(_ nb: Notebook, page p: Int) -> CanvasRepresentable {
        let pageID = nb.pages[p].id
        let pdf: PDFPage? = nb.pages[p].pdfPage.flatMap { pdfDoc?.page(at: $0) }
        // Defterdeki sonraki ve önceki sayfanın PDF sayfası (sıra PDF dosyasındakinden farklı olabilir)
        let neighborPDF: [PDFPage] = [p + 1, p - 1].compactMap { i in
            guard nb.pages.indices.contains(i), let n = nb.pages[i].pdfPage else { return nil }
            return pdfDoc?.page(at: n)
        }
        let cursor: CGFloat? = tool == .eraser && eraser.mode == .kismi ? eraser.width : nil
        let swipe: ((Int) -> Void)? = nb.isPaged ? { step in go(p + step, nb) } : nil
        let notebookID = id
        return CanvasRepresentable(
            pageID: pageID,
            data: library.drawing(notebookID, pageID),
            notes: nb.pages[p].stickyNotes,
            turnForward: forward,
            pdfPage: pdf,
            paper: nb.paper,
            canonical: nb.canonicalSize,
            isWhiteboard: nb.kind == .whiteboard,
            isPDF: nb.kind == .pdf,
            tool: pkTool,
            eraserCursor: cursor,
            pencilOnly: pencilOnly,
            controller: controller,
            onChange: { pid, data in
                // Sayfa kimliğiyle yaz: araya sayfa eklenip silinse de doğru dosyaya gider
                library.saveDrawing(notebookID, pid, data)
            },
            onPencilTap: pencilDoubleTap,
            onPageSwipe: swipe,
            onNotesChange: { pid, list, seen in library.setNotes(notebookID, pid, list, seenRemote: seen) },
            notebookID: notebookID,
            images: nb.pages[p].pageImages,
            onImagesChange: { pid, list, seen in library.setImages(notebookID, pid, list, seenRemote: seen) },
            onPencilSqueeze: { point in squeezed(at: point) },
            tapes: nb.pages[p].pageTapes,
            onTapesChange: { pid, list, seen in library.setTapes(notebookID, pid, list, seenRemote: seen) },
            tapeMode: tool == .tape,
            erasesTapes: tool == .eraser,
            tapeColor: tapeColor,
            tapeThickness: tapeSize.thickness,
            ruler: ruler,
            remoteVersion: library.remoteInkVersion[pageID] ?? 0,
            remoteItemsVersion: library.remoteItemsVersion[pageID] ?? 0,
            latestData: { pid in library.drawing(notebookID, pid) },
            fingerUndo: fingerUndo,
            onPDFLink: { link in
                switch link {
                case .url(let url):
                    pendingLink = url
                case .page(let i):
                    if let target = PDFContents.notebookIndex(pdfPage: i, in: nb.pages.map(\.pdfPage)) { go(target, nb) }
                }
            },
            onRemoteConflict: { pid, data in
                // Uzak mürekkep sayfada kalır; bu iPad'de o sırada çizilenler yanındaki kopyaya.
                // Sayfa bu arada silindiyse kopyanın kaynağı yok: kurtarılmış yeni sayfaya yazılır
                let exists = library.notebooks.first { $0.id == notebookID }?.pages.contains { $0.id == pid } ?? false
                if exists {
                    _ = library.insertConflictCopy(of: pid, ink: data)
                } else {
                    savePageGone(notebookID, pid, data)
                }
            },
            onPageGoneSave: { pid, data in savePageGone(notebookID, pid, data) },
            verticalPaging: verticalPaging && nb.isPaged,
            hasNextPage: p < nb.pages.count - 1,
            hasPreviousPage: p > 0,
            neighborPDFPages: neighborPDF
        )
    }

    /// Kalem ekrandayken açık sayfa değişti (başka iPad'de silindi). Sayfa duruyorsa normal kayıt; silinmişse
    /// tuvaldeki mürekkep yeni bir sayfaya yazılır ve "Kurtarıldı" + yer imiyle işaretlenir (çizgi kaybolmasın).
    /// Silinen sayfaya kopya bağlanamadığı için `insertConflictCopy` değil, mevcut `insertPage` + `markRescued`.
    private func savePageGone(_ notebookID: UUID, _ pid: UUID, _ data: Data) {
        guard let nb = library.notebooks.first(where: { $0.id == notebookID }) else { return }
        if nb.pages.contains(where: { $0.id == pid }) {
            library.saveDrawing(notebookID, pid, data)
            return
        }
        guard !((try? PKDrawing(data: data))?.strokes.isEmpty ?? true) else { return }
        // Silinen sayfanın yerine: düşülen (önceki) sayfanın arkasına
        let at = min(openIndex(nb) + 1, nb.pages.count)
        library.insertPage(notebookID, at: at)
        guard let fresh = library.notebooks.first(where: { $0.id == notebookID }), at < fresh.pages.count else { return }
        let newID = fresh.pages[at].id
        library.saveDrawing(notebookID, newID, data)
        library.markRescued(page: newID)
    }

    private func squeezed(at point: CGPoint?) {
        if quickShown {
            withAnimation(Y.quick) { quickShown = false }
        } else {
            quickPoint = point
            showToolMenu = false
            quickShown = true
        }
    }

    // MARK: Defterin kalemi

    /// Her defter en son kullanılan kalemini (tür, renk, kalınlık) hatırlar; açılınca o kalemle başlar.
    /// Hiç yazılmamış defter genel son kalemle açılır.
    private var penMemoryKey: String { "kalem.defter." + id.uuidString }
    private var penMemory: String { "\(penType.rawValue)|\(color.rawValue)|\(penWidth)" }

    private func restorePen() {
        guard let saved = UserDefaults.standard.string(forKey: penMemoryKey) else { return }
        let parts = saved.split(separator: "|").map(String.init)
        guard parts.count == 3 else { return }
        if let t = PenType(rawValue: parts[0]) { penType = t }
        if let rgb = Int(parts[1]), let c = PenColor(rawValue: rgb) { color = c }
        if let w = Double(parts[2]), DocumentView.penWidthRange.contains(w) { penWidth = w }
    }

    /// Bugünün tarihini kalemin renginde, saydam bir resim olarak görünen alanın ortasına koyar.
    /// Dosya adı eşitlemenin beklediği "img-….jpg" kalıbında kalır; içerik saydamlık için PNG (resim içeriğe göre açılır).
    private func stampDate() {
        guard let stamp = DateStamp.image(DateStamp.text(), color: color.ui), let data = stamp.image.pngData() else { return }
        guard let file = library.saveImageFile(id, data: data) else { return }
        ImageStore.remember(id, file, stamp.image)
        controller.addImage(file: file, pixelSize: stamp.image.size.applying(.init(scaleX: stamp.image.scale, y: stamp.image.scale)),
                            width: stamp.size.width)
    }

    /// Resmi küçültüp defter klasörüne kaydeder ve açık sayfanın ortasına koyar
    private func insertImage(_ ui: UIImage) {
        guard let prepared = ImageStore.prepare(ui) else { return }
        guard let file = library.saveImageFile(id, data: prepared.data) else { return }
        if let img = UIImage(data: prepared.data) { ImageStore.remember(id, file, img) }
        controller.addImage(file: file, pixelSize: prepared.size)
    }

    // MARK: Paylaş ve yazdır

    private func shareMenu(_ nb: Notebook, page: Page) -> some View {
        Menu {
            Section(nb.isPaged ? String(localized: "Bu sayfa") : "") {
                Button { share { PDFExporter.renderImage(nb, page: page, library: library) } } label: {
                    Label("Resim olarak paylaş", systemImage: "photo")
                }
                if nb.isPaged {
                    Button { share { PDFExporter.render(nb, library: library, only: page) } } label: {
                        Label("PDF olarak paylaş", systemImage: "doc")
                    }
                }
                Button { printPDF(nb) { PDFExporter.render(nb, library: library, only: page) } } label: {
                    Label(nb.isPaged ? "Bu sayfayı yazdır" : "Yazdır", systemImage: "printer")
                }
                Button { copyText() } label: {
                    Label("Yazıyı metin olarak kopyala", systemImage: "text.viewfinder")
                }
                .disabled(recognizing)
            }
            if nb.isPaged {
                Section("Tüm defter") {
                    Button { share { PDFExporter.render(nb, library: library) } } label: {
                        Label("Defteri PDF olarak paylaş", systemImage: "doc.richtext")
                    }
                    Button { printPDF(nb) { PDFExporter.render(nb, library: library) } } label: {
                        Label("Defteri yazdır", systemImage: "printer.fill")
                    }
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 17)).frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .foregroundStyle(Y.ink2)
        .accessibilityLabel("Paylaş ve yazdır")
    }

    /// Bu pencerede açık belge olarak kaydolur. Eşitleme, gelen değişiklikleri uygulamadan önce bekleyen çizgiyi
    /// kaydettirir (zayıf tutulur: belge kapanınca etkisiz kalır). Defter bu arada başka pencerede açılmışsa
    /// (ör. iki pencereden aynı anda) bu kopya kapanır, açık olan öne gelir.
    private func registerEditor() {
        guard let sceneID else { return }
        if let other = library.scene(showing: id, except: sceneID), SceneActivation.activate(other) {
            onLeave()
            return
        }
        let editor = controller
        library.editorOpened(id, scene: sceneID) { [weak editor] in editor?.flush() }
    }

    /// Son çizgiyi kaydeder, dosyayı üretir, menü kapandıktan sonra paylaşım sayfasını açar
    private func share(_ make: @escaping () -> URL) {
        controller.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sharing = SharedFile(url: make()) }
    }

    private func printPDF(_ nb: Notebook, _ make: @escaping () -> URL) {
        controller.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { PDFExporter.print(make(), title: nb.title) }
    }

    // MARK: Yapıştır ve sürükle-bırak

    private func pasteImage() {
        guard let img = UIPasteboard.general.image else { return }
        insertImage(img)
    }

    private func dropImages(_ providers: [NSItemProvider]) -> Bool {
        let items = providers.filter { $0.canLoadObject(ofClass: UIImage.self) }
        guard !items.isEmpty else { return false }
        for provider in items {
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let img = object as? UIImage else { return }
                DispatchQueue.main.async { insertImage(img) }
            }
        }
        return true
    }

    private func openPages(_ nb: Notebook, current p: Int) {
        controller.flush()
        withAnimation(Y.springSoft) { showPages = true }
    }

    private func go(_ target: Int, _ nb: Notebook) {
        guard target >= 0, target < nb.pages.count else { return }
        forward = target > page
        turn(to: target)
    }

    /// Seçilen PDF'in sayfalarını açık sayfanın arkasına ekler ve ilk eklenen sayfaya gider
    private func insertPDF(_ url: URL, after p: Int) {
        controller.flush()
        withAnimation(Y.quick) { insertingPDF = true }
        Task {
            defer { withAnimation(Y.quick) { insertingPDF = false } }
            do {
                let count = try await library.insertPDF(id, from: url, at: p + 1)
                guard count > 0, let nb = library.notebooks.first(where: { $0.id == id }) else { return }
                // Defterin PDF'i değişti: yeni sayfaları görmek için yeniden aç
                pdfDoc = library.pdfURL(nb).flatMap { PDFDocument(url: $0) }
                forward = true
                turn(to: p + 1)
            } catch {
                pdfError = error.localizedDescription
            }
        }
    }

    private func askGoTo() {
        goToText = ""
        goToShown = true
    }

    /// Yazılan numaraya gider; aralık dışıysa ilk ya da son sayfaya
    private func goTo(_ text: String, _ nb: Notebook) {
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)) else { return }
        go(min(max(n, 1), nb.pages.count) - 1, nb)
    }

    /// Kementle seçilen (yoksa sayfadaki) el yazısını metne çevirip panoya koyar
    private func copyText() {
        guard !recognizing else { return }
        recognizing = true
        Task {
            let text = await controller.recognizedText().trimmingCharacters(in: .whitespacesAndNewlines)
            recognizing = false
            if text.isEmpty {
                textNotice = String(localized: "Okunacak el yazısı bulunamadı")
            } else {
                if library.notebooks.first(where: { $0.id == id })?.locked == true {
                    // Kilitli defterin metni diğer cihazlara (Evrensel Pano) gitmesin ve panoda kalıcı durmasın
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                } else {
                    UIPasteboard.general.string = text
                }
                textNotice = String(localized: "Metin kopyalandı")
            }
            let shown = textNotice
            try? await Task.sleep(for: .seconds(2))
            if textNotice == shown { textNotice = nil }
        }
    }

    private var textCopyBar: some View {
        Group {
            if let textNotice {
                Label(textNotice, systemImage: "checkmark.circle.fill")
                    .padding(.horizontal, 16).padding(.vertical, 10)
            } else {
                Button { copyText() } label: {
                    HStack(spacing: 8) {
                        if recognizing { ProgressView().controlSize(.small) } else { Image(systemName: "text.viewfinder") }
                        Text("Metin olarak kopyala")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(recognizing)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color(hex: 0xF1ECDF))
        .background(Color(hex: 0x2A2824).opacity(0.92), in: Capsule())
    }

    private func addTemplatePage(_ template: UUID, after p: Int) {
        Task {
            do {
                try await library.addTemplatePage(id, template: shelf.url(template), at: p + 1)
                reloadPDF()
                forward = true
                turn(to: p + 1)
            } catch {
                pdfError = error.localizedDescription
            }
        }
    }

    /// Defterin PDF'i değişti (şablon eklendi): yeni sayfaları görmek için yeniden aç
    private func reloadPDF() {
        guard let nb = library.notebooks.first(where: { $0.id == id }) else { return }
        pdfDoc = library.pdfURL(nb).flatMap { PDFDocument(url: $0) }
    }

    private func addPage(after p: Int) {
        library.insertPage(id, at: p + 1)
        forward = true
        turn(to: p + 1)
    }

    /// Sayfa değiştir; kitap sayfası animasyonunu tuval yapar (yönü `forward`)
    private func turn(to target: Int) {
        setPage(target)
    }

    private func deletePage(_ p: Int) {
        guard let nb = library.notebooks.first(where: { $0.id == id }), p < nb.pages.count else { return }
        forward = false
        withAnimation(Y.quick) {
            library.deletePage(id, nb.pages[p].id)
            setPage(max(0, p - 1))
        }
    }

    // ⌘ kısayolları (harici klavye)
    private func shortcuts(_ nb: Notebook) -> some View {
        Group {
            ForEach(ToolKind.allCases, id: \.self) { t in
                Button(t.name) { select(t) }.keyboardShortcut(t.key, modifiers: [])
            }
            Button("Yeni sayfa") { addPage(after: min(page, nb.pages.count - 1)) }.keyboardShortcut("n")
            if nb.isPaged && nb.pages.count > 1 {
                Button("Sayfaya git") { askGoTo() }.keyboardShortcut("g")
            }
            Button("Tam ekran") { setFullScreen(!focus) }.keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Geri al") { controller.undo() }.keyboardShortcut("z")
            Button("Yinele") { controller.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            // ⌘V: panoda resim varsa sayfaya yapıştırır (yazı yapıştırmayı engellememek için yalnızca resimde)
            if pasteboardHasImage {
                Button("Resmi yapıştır") { pasteImage() }.keyboardShortcut("v")
            }
            Button("Kütüphane") { dismiss() }.keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Cam araç çubuğu

struct ToolbarCapsule: View {
    @Binding var tool: ToolKind
    @Binding var color: PenColor
    @Binding var showToolMenu: Bool
    @Binding var penType: PenType
    @Binding var penWidth: Double
    @Binding var eraser: EraserSettings
    @Binding var tapeColor: TapeColor
    @Binding var tapeSize: TapeSize
    @Binding var highlightColor: HighlighterColor
    @Binding var ruler: Bool
    var revealTapes: (Bool) -> Void
    var canUndo: Bool
    var canRedo: Bool
    var undo: () -> Void
    var redo: () -> Void
    var addNote: () -> Void
    var takePhoto: () -> Void
    var pickPhoto: () -> Void
    var pastePhoto: () -> Void
    var stampDate: () -> Void
    var select: (ToolKind) -> Void

    @AppStorage(PenPalette.favoritesKey) private var favoritesRaw = ""
    /// Kalem menüsünde renk paneli açık mı; `editSlot` doluysa o sık kullanılan renk değiştiriliyor
    @State private var colorPanel = false
    @State private var editSlot: Int?

    var body: some View {
        // Dar ekranda (iPad mini dikey, Split View) "Diğer renkler" düğmesi çubuktan çıkar; kalem menüsünde durur
        ViewThatFits(in: .horizontal) {
            bar(moreColors: true)
            bar(moreColors: false)
        }
    }

    private func bar(moreColors: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach([ToolKind.pen, .highlighter, .tape, .eraser], id: \.self) { toolButton($0) }

            // Silginin sağında: yapışkan not ekle
            Button(action: addNote) {
                Image(systemName: "note.text.badge.plus")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(Y.ink2)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Yapışkan not ekle")

            // Resim ekle: kamera ya da fotoğraf arşivi
            Menu {
                Button(action: takePhoto) { Label("Fotoğraf çek", systemImage: "camera") }
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                Button(action: pickPhoto) { Label("Fotoğraflardan seç", systemImage: "photo.on.rectangle") }
                Button(action: pastePhoto) { Label("Kopyalanan resmi yapıştır", systemImage: "doc.on.clipboard") }
                Divider()
                Button(action: stampDate) { Label("Bugünün tarihini ekle", systemImage: "calendar") }
            } label: {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(Y.ink2)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Resim ekle")

            toolButton(.lasso)

            // Cetvel: açıkken çizgiler cetvelin kenarına yapışır; iki parmakla taşınır ve döndürülür
            Button { ruler.toggle() } label: {
                Image(systemName: "ruler")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(ruler ? Y.accent : Y.ink2)
                    .background(Circle().fill(ruler ? Y.accentSoft : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cetvel")
            .accessibilityAddTraits(ruler ? .isSelected : [])

            sep

            colorButtons(more: moreColors)

            sep

            undoRedo
        }
        .font(.system(size: 17))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .glass(Capsule())
        .animation(Y.quick, value: tool)
        .animation(Y.quick, value: color)
        .animation(Y.quick, value: ruler)
    }

    /// Kalem menüsünü renk panelinde açar
    private func openColorPanel(slot: Int? = nil) {
        if tool != .pen { select(.pen) }
        editSlot = slot
        colorPanel = true
        showToolMenu = true
    }

    private func toolButton(_ t: ToolKind) -> some View {
                Button {
                    // Araç düğmesinden açılan menü her zaman ana sayfasıyla açılır
                    colorPanel = false
                    editSlot = nil
                    select(t)
                } label: {
                    Image(systemName: t.icon)
                        .font(.system(size: 19, weight: .regular))
                        .frame(width: 46, height: 46)
                        .foregroundStyle(tool == t ? Y.accent : Y.ink2)
                        .background(Circle().fill(tool == t ? Y.accentSoft : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.name)
                .accessibilityAddTraits(tool == t ? .isSelected : [])
                .popover(isPresented: Binding(get: { showToolMenu && tool == t }, set: { if !$0 { showToolMenu = false } }),
                         arrowEdge: .top) {
                    ToolMenu(tool: t, penType: $penType, penWidth: $penWidth, color: $color,
                             colorPanel: $colorPanel, editSlot: $editSlot, eraser: $eraser,
                             tapeColor: $tapeColor, tapeSize: $tapeSize,
                             highlightColor: $highlightColor, revealTapes: revealTapes)
                        .presentationCompactAdaptation(.popover)
                }
    }

    private func colorButtons(more: Bool) -> some View {
        let favorites = PenPalette.favorites(favoritesRaw)
        let custom = !favorites.contains(color)
        return Group {
            ForEach(Array(favorites.enumerated()), id: \.offset) { i, c in
                Button {
                    color = c
                    if tool != .pen { select(.pen) }
                } label: {
                    Circle().fill(c.swatch)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1))
                        .padding(4)
                        .overlay(Circle().strokeBorder(color == c && tool == .pen ? Y.accent : .clear, lineWidth: 2))
                        .frame(width: 38, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { openColorPanel(slot: i) } label: { Label("Bu rengi değiştir…", systemImage: "eyedropper") }
                    Button { favoritesRaw = "" } label: { Label("Varsayılan renklere dön", systemImage: "arrow.counterclockwise") }
                }
                .accessibilityLabel(c.name)
                .accessibilityAddTraits(color == c ? .isSelected : [])
            }
            // Diğer renkler: seçili renk sık kullanılanlarda değilse onu gösterir
            if more {
                Button { openColorPanel() } label: {
                    ZStack {
                        Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                            .frame(width: 24, height: 24)
                        if custom {
                            Circle().fill(color.swatch).frame(width: 15, height: 15)
                                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1))
                        }
                    }
                    .padding(4)
                    .overlay(Circle().strokeBorder(custom && tool == .pen ? Y.accent : .clear, lineWidth: 2))
                    .frame(width: 38, height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Diğer renkler")
                .accessibilityValue(custom ? color.name : "")
            }
        }
    }

    @ViewBuilder
    private var undoRedo: some View {
            Button(action: undo) { Image(systemName: "arrow.uturn.backward").frame(width: 42, height: 46).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .foregroundStyle(canUndo ? Y.ink2 : Y.ink3.opacity(0.45))
                .disabled(!canUndo)
                .accessibilityLabel("Geri al")
            Button(action: redo) { Image(systemName: "arrow.uturn.forward").frame(width: 42, height: 46).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .foregroundStyle(canRedo ? Y.ink2 : Y.ink3.opacity(0.45))
                .disabled(!canRedo)
                .accessibilityLabel("Yinele")
    }

    private var sep: some View {
        Rectangle().fill(Y.line).frame(width: 1, height: 26).padding(.horizontal, 6)
    }
}

/// Aktif araç menüsü: kalem türü, kalınlık, renk; silgi türü; bant ayarları
struct ToolMenu: View {
    var tool: ToolKind
    @Binding var penType: PenType
    @Binding var penWidth: Double
    @Binding var color: PenColor
    @Binding var colorPanel: Bool
    @Binding var editSlot: Int?
    @Binding var eraser: EraserSettings
    @Binding var tapeColor: TapeColor
    @Binding var tapeSize: TapeSize
    @Binding var highlightColor: HighlighterColor
    var revealTapes: (Bool) -> Void

    @AppStorage(PenPalette.favoritesKey) private var favoritesRaw = ""
    @AppStorage(PenPalette.recentsKey) private var recentsRaw = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if tool == .pen, colorPanel {
                ColorPanel(color: $color, slot: editSlot) {
                    withAnimation(Y.quick) { colorPanel = false; editSlot = nil }
                }
            } else if tool == .pen {
                // Altı kalem segmentli seçiciye sığmıyor (uzun çeviriler kesiliyordu): üçlü ızgara
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(PenType.allCases) { type in
                        let on = type == penType
                        Button { penType = type } label: {
                            Text(type.name)
                                .font(.subheadline.weight(on ? .semibold : .regular))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity).frame(height: 32)
                                .foregroundStyle(on ? Y.accent : Y.ink)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(on ? Y.accent.opacity(0.14) : Y.surface3.opacity(0.6)))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(on ? Y.accent : .clear, lineWidth: 1.5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Kalem türü")

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("KALINLIK").font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
                        Spacer()
                        Text(penWidth.formatted(.number.precision(.fractionLength(1))))
                            .font(.caption.monospacedDigit()).foregroundStyle(Y.ink2)
                    }
                    HStack(spacing: 12) {
                        Circle().fill(color.swatch).frame(width: 4, height: 4).frame(width: 14)
                        Slider(value: $penWidth, in: DocumentView.penWidthRange)
                            .tint(Y.accent)
                            .accessibilityLabel("Kalem kalınlığı")
                            .accessibilityValue(penWidth.formatted(.number.precision(.fractionLength(1))))
                        Circle().fill(color.swatch).frame(width: 14, height: 14)
                    }
                    // Seçilen kalınlıkta canlı çizgi önizlemesi
                    Canvas { ctx, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 18, y: size.height / 2 + 6))
                        path.addCurve(to: CGPoint(x: size.width - 18, y: size.height / 2 - 6),
                                      control1: CGPoint(x: size.width * 0.35, y: -6),
                                      control2: CGPoint(x: size.width * 0.65, y: size.height + 6))
                        ctx.stroke(path, with: .color(color.swatch),
                                   style: StrokeStyle(lineWidth: penWidth * penType.widthScale * 0.9, lineCap: .round))
                    }
                    .frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Y.surface3.opacity(0.6)))
                    .animation(.easeOut(duration: 0.12), value: penWidth)
                    .accessibilityHidden(true)
                }

                penColors
            } else if tool == .eraser {
                Picker("Silgi türü", selection: $eraser.mode) {
                    ForEach(EraserMode.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)

                if eraser.mode == .kismi {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("BOYUT").font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
                            Spacer()
                            Text("\(Int(eraser.width.rounded())) pt")
                                .font(.caption.monospacedDigit()).foregroundStyle(Y.ink2)
                        }
                        HStack(spacing: 12) {
                            Circle().strokeBorder(Y.ink3, lineWidth: 1.5).frame(width: 8, height: 8)
                            Slider(value: $eraser.size, in: EraserSettings.range)
                                .tint(Y.accent)
                                .accessibilityLabel("Silgi boyutu")
                                .accessibilityValue("\(Int(eraser.width.rounded())) nokta")
                            Circle().strokeBorder(Y.ink3, lineWidth: 1.5).frame(width: 22, height: 22)
                        }
                        // Silginin gerçek boyutta önizlemesi
                        Circle()
                            .fill(Y.surface)
                            .overlay(Circle().strokeBorder(Y.ink2, lineWidth: 1.5))
                            .frame(width: eraser.width, height: eraser.width)
                            .frame(maxWidth: .infinity, minHeight: 92)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Y.surface3.opacity(0.6)))
                            .animation(.easeOut(duration: 0.12), value: eraser.size)
                            .accessibilityHidden(true)
                    }
                    Text("Sadece dairenin değdiği yer silinir.")
                        .font(.footnote).foregroundStyle(Y.ink2)
                } else {
                    Text("Dokunulan çizginin tamamı silinir.")
                        .font(.footnote).foregroundStyle(Y.ink2)
                }
            } else if tool == .tape {
                Picker("Bant kalınlığı", selection: $tapeSize) {
                    ForEach(TapeSize.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 8) {
                    Text("RENKLER").font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
                    HStack(spacing: 10) {
                        ForEach(TapeColor.allCases) { c in
                            Button { tapeColor = c } label: {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(uiColor: c.ui))
                                    .frame(width: 52, height: 26)
                                    .padding(4)
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(c == tapeColor ? Y.accent : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c.name)
                            .accessibilityAddTraits(c == tapeColor ? .isSelected : [])
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button { revealTapes(false) } label: {
                        Label("Hepsini kapat", systemImage: "eye.slash").frame(maxWidth: .infinity)
                    }
                    Button { revealTapes(true) } label: {
                        Label("Hepsini aç", systemImage: "eye").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .tint(Y.accent)
                .font(.subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                Text("Kendini sınamak için yazının üstüne sürükleyerek bant çek. Banta dokununca altı görünür, yeniden dokununca kapanır. Silmek için silgiyle banta dokun.")
                    .font(.footnote).foregroundStyle(Y.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HighlighterMenu(color: $highlightColor)
            }
        }
        .padding(18)
        .frame(width: 350)
    }
}

extension ToolMenu {
    @ViewBuilder
    var penColors: some View {
        let favorites = PenPalette.favorites(favoritesRaw)
        let recents = PenPalette.decode(recentsRaw).filter { !favorites.contains($0) }
        VStack(alignment: .leading, spacing: 8) {
            Text("SIK KULLANILANLAR").font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
            HStack(spacing: 10) {
                ForEach(Array(favorites.enumerated()), id: \.offset) { i, c in
                    swatchButton(c, size: 30)
                        .contextMenu {
                            Button { editSlot = i; withAnimation(Y.quick) { colorPanel = true } } label: {
                                Label("Bu rengi değiştir…", systemImage: "eyedropper")
                            }
                            Button { favoritesRaw = "" } label: {
                                Label("Varsayılan renklere dön", systemImage: "arrow.counterclockwise")
                            }
                        }
                }
            }
            Text("Bir renge basılı tutarak yerine başka bir renk koyabilirsin.")
                .font(.caption).foregroundStyle(Y.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !recents.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("SON KULLANILANLAR").font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
                HStack(spacing: 6) {
                    ForEach(recents, id: \.self) { c in swatchButton(c, size: 26) }
                }
            }
        }
        Button { editSlot = nil; withAnimation(Y.quick) { colorPanel = true } } label: {
            HStack(spacing: 8) {
                Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                    .frame(width: 18, height: 18)
                Text("Diğer renkler…")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(Y.accent)
        .font(.subheadline)
    }

    private func swatchButton(_ c: PenColor, size: CGFloat) -> some View {
        Button { color = c } label: {
            Circle().fill(c.swatch).frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Y.line.opacity(0.6)))
                .padding(3)
                .overlay(Circle().strokeBorder(c == color ? Y.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(c.name)
        .accessibilityAddTraits(c == color ? .isSelected : [])
    }
}

/// Belge üst çubuğundaki "Diğer" paneli
struct MoreMenu: View {
    @Binding var pencilOnly: Bool
    @Binding var fingerUndo: Bool
    @Binding var verticalPaging: Bool
    var showsPaging: Bool
    var favorite: Bool
    var canDeletePage: Bool
    var canChangePaper: Bool
    var toggleFavorite: () -> Void
    var changePaper: () -> Void
    var deletePage: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $pencilOnly) {
                Label("Yalnızca Pencil ile çiz", systemImage: "applepencil")
            }
            .tint(Y.accent)
            .padding(.vertical, 10)
            Divider()
            Toggle(isOn: $fingerUndo) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("İki parmakla dokununca geri al", systemImage: "arrow.uturn.backward")
                    Text("Üç parmakla dokununca yinelenir")
                        .font(.caption)
                        .foregroundStyle(Y.ink3)
                        .padding(.leading, 30)
                }
            }
            .tint(Y.accent)
            .padding(.vertical, 10)
            if showsPaging {
                Divider()
                Toggle(isOn: $verticalPaging) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Dikey sayfa geçişi", systemImage: "arrow.up.arrow.down")
                        Text("Sayfanın sonundan yukarı çekince sonraki sayfa açılır")
                            .font(.caption)
                            .foregroundStyle(Y.ink3)
                            .padding(.leading, 30)
                    }
                }
                .tint(Y.accent)
                .padding(.vertical, 10)
            }
            Divider()
            Button(action: toggleFavorite) {
                Label(favorite ? String(localized: "Favorilerden çıkar") : String(localized: "Favorilere ekle"), systemImage: favorite ? "star.slash" : "star")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if canChangePaper {
                Divider()
                Button(action: changePaper) {
                    Label("Kâğıdı değiştir…", systemImage: "doc.text.below.ecg")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if canDeletePage {
                Divider()
                Button(role: .destructive, action: deletePage) {
                    Label("Bu sayfayı sil", systemImage: "trash")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Y.danger)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(width: 300)
    }
}
