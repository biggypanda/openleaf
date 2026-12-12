import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - Kullanıcı şablonları
//
// Kullanıcının kendi PDF sayfası ya da görselinden yaptığı kâğıtlar. Her şablon tek sayfalık bir PDF olarak
// `OpenLeaf/Sablonlar/<id>.pdf` dosyasında durur; liste aynı klasörde `index.json`. Şablon bir deftere
// uygulanınca sayfası defterin kendi PDF'ine (source.pdf) eklenir: böylece eşitleme, yedek ve PDF dışa aktarma
// ek iş gerektirmeden şablonu da taşır. Şablon kitaplığının kendisi yalnızca bu iPad'de durur.

struct UserTemplate: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var created = Date()
}

@MainActor @Observable
final class TemplateShelf {
    static let shared = TemplateShelf()

    private(set) var items: [UserTemplate] = []
    private let dir: URL
    private var thumbs: [UUID: UIImage] = [:]

    enum AddError: LocalizedError {
        case unreadable
        var errorDescription: String? { String(localized: "Bu dosyadan şablon yapılamadı. PDF ya da görsel seçin.") }
    }

    init(root: URL = NotebookStore().root) {
        dir = root.appendingPathComponent("Sablonlar", isDirectory: true)
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode([UserTemplate].self, from: data) {
            items = list.filter { FileManager.default.fileExists(atPath: url($0.id).path) }
        }
    }

    private var indexURL: URL { dir.appendingPathComponent("index.json") }
    func url(_ id: UUID) -> URL { dir.appendingPathComponent(id.uuidString + ".pdf") }

    private func save() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: indexURL, options: .atomic) }
    }

    /// PDF'in ilk sayfasından ya da bir görselden şablon yapar
    @discardableResult
    func add(from source: URL) throws -> UserTemplate {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: source.pathExtension.lowercased())
        let pdf: Data?
        if type?.conforms(to: .pdf) == true {
            pdf = Self.firstPage(of: source)
        } else if let image = UIImage(contentsOfFile: source.path) {
            pdf = Self.pdf(from: image)
        } else {
            pdf = nil
        }
        guard let pdf else { throw AddError.unreadable }
        return try add(pdf: pdf, name: source.deletingPathExtension().lastPathComponent)
    }

    /// Fotoğraflar'dan gelen görselden şablon yapar
    @discardableResult
    func add(image: UIImage, name: String) throws -> UserTemplate {
        guard let pdf = Self.pdf(from: image) else { throw AddError.unreadable }
        return try add(pdf: pdf, name: name)
    }

    private func add(pdf: Data, name: String) throws -> UserTemplate {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let t = UserTemplate(name: name.isEmpty ? String(localized: "Şablon") : name)
        try pdf.write(to: url(t.id), options: .atomic)
        items.append(t)
        save()
        return t
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].name = name
        save()
    }

    /// Şablonu kitaplıktan siler; onu kullanan defterler etkilenmez (sayfası defterin kendi PDF'inde)
    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        thumbs[id] = nil
        try? FileManager.default.removeItem(at: url(id))
        save()
    }

    /// Küçük resim (ilk istekte çizilir, sonra bellekte tutulur)
    func thumbnail(_ id: UUID) -> UIImage? {
        if let t = thumbs[id] { return t }
        guard let page = PDFDocument(url: url(id))?.page(at: 0) else { return nil }
        let size = PDFRender.displaySize(of: page)
        let w: CGFloat = 116
        let image = PDFRender.image(page, size: CGSize(width: w, height: w * size.height / max(size.width, 1)), scale: 2)
        thumbs[id] = image
        return image
    }

    // MARK: Dönüştürme

    private nonisolated static func firstPage(of url: URL) -> Data? {
        guard let doc = PDFDocument(url: url), !doc.isLocked, let page = doc.page(at: 0)?.copy() as? PDFPage else { return nil }
        let out = PDFDocument()
        out.insert(page, at: 0)
        return out.dataRepresentation()
    }

    /// Görseli, görselin oranında tek sayfalık bir PDF'e koyar (genişlik 612 pt; sayfaya oranı bozulmadan sığar)
    private nonisolated static func pdf(from image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let w: CGFloat = 612
        let rect = CGRect(x: 0, y: 0, width: w, height: w * image.size.height / image.size.width)
        return UIGraphicsPDFRenderer(bounds: rect).pdfData { ctx in
            ctx.beginPage()
            image.draw(in: rect)
        }
    }
}

// MARK: - Deftere uygulama

extension Library {
    /// Şablonlu yeni sayfa ekler
    func addTemplatePage(_ id: UUID, template: URL, at index: Int) async throws {
        guard let added = try await appendPDF(id, from: template) else { return }
        update(id) { nb in
            nb.templatePages = (nb.templatePages ?? []).union([added.base])
            nb.pages.insert(Page(pdfPage: added.base), at: min(max(index, 0), nb.pages.count))
            nb.modified = Date()
        }
        scheduleThumbnail(id)
    }

    /// Şablonu defterin düz kâğıtlı ve şablonlu bütün sayfalarına uygular (içe aktarılmış PDF sayfaları kalır)
    func applyTemplate(_ id: UUID, template: URL) async throws {
        guard let added = try await appendPDF(id, from: template) else { return }
        update(id) { nb in
            let old = nb.templatePages ?? []
            for i in nb.pages.indices where nb.pages[i].pdfPage == nil || old.contains(nb.pages[i].pdfPage!) {
                nb.pages[i].pdfPage = added.base
            }
            nb.templatePages = old.union([added.base])
            nb.modified = Date()
        }
        scheduleThumbnail(id)
    }

    /// Hazır kâğıdı tüm deftere uygular: şablonlu sayfalar da bu kâğıda döner
    func applyPaper(_ id: UUID, _ style: PaperStyle) {
        update(id) { nb in
            let old = nb.templatePages ?? []
            for i in nb.pages.indices {
                if let p = nb.pages[i].pdfPage, old.contains(p) { nb.pages[i].pdfPage = nil }
            }
            nb.paper = style
            nb.modified = Date()
        }
        scheduleThumbnail(id)
    }
}

// MARK: - Arayüz

/// Şablon kitaplığından küçük resim
struct TemplateSwatch: View {
    var template: UserTemplate
    var selected = false

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let image = TemplateShelf.shared.thumbnail(template.id) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color(uiColor: Y.paperUI)
                }
            }
            .frame(width: 58, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Y.accent : Y.line, lineWidth: selected ? 2.5 : 1)
            }
            Text(template.name).font(.caption).foregroundStyle(selected ? Y.accent : Y.ink2)
                .lineLimit(1).frame(maxWidth: 72)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(template.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// "Şablon ekle" düğmesi ve dosya/fotoğraf seçicisi. Eklenen şablonu `onAdded` ile bildirir.
struct AddTemplateButton: View {
    var onAdded: (UserTemplate) -> Void = { _ in }
    @State private var showFiles = false
    @State private var showPhotos = false
    @State private var error: String?

    var body: some View {
        Menu {
            Button("Dosyalar'dan (PDF ya da görsel)", systemImage: "folder") { showFiles = true }
            Button("Fotoğraflar'dan", systemImage: "photo") { showPhotos = true }
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Y.line, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    .frame(width: 58, height: 76)
                    .overlay { Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(Y.ink3) }
                Text("Şablon ekle").font(.caption).foregroundStyle(Y.ink2).lineLimit(1).fixedSize()
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Şablon ekle")
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .image]) { result in
            guard case .success(let url) = result else { return }
            do { onAdded(try TemplateShelf.shared.add(from: url)) } catch { self.error = error.localizedDescription }
        }
        .modifier(PhotoTemplatePicker(isPresented: $showPhotos) { image in
            do { onAdded(try TemplateShelf.shared.add(image: image, name: String(localized: "Şablon"))) }
            catch { self.error = error.localizedDescription }
        })
        .alert("Şablon eklenemedi", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}

/// Fotoğraflar'dan tek görsel seçtirir
private struct PhotoTemplatePicker: ViewModifier {
    @Binding var isPresented: Bool
    var onImage: (UIImage) -> Void
    @State private var item: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $item, matching: .images)
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    if let data = try? await new.loadTransferable(type: Data.self), let ui = UIImage(data: data) {
                        onImage(ui)
                    }
                    item = nil
                }
            }
    }
}

/// Defterin kâğıdını (hazır ya da kullanıcı şablonu) bütün sayfalarda değiştirir.
/// İçe aktarılmış PDF sayfaları ve mürekkep olduğu gibi kalır.
struct PaperChangeSheet: View {
    enum Choice: Equatable { case builtin(PaperStyle), custom(UUID) }

    var current: PaperStyle
    var onApply: (Choice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var shelf = TemplateShelf.shared
    @State private var choice: Choice?

    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Seçtiğin kâğıt defterin bütün sayfalarına uygulanır. Yazdıkların ve içe aktarılmış PDF sayfaları değişmez.")
                        .font(.subheadline).foregroundStyle(Y.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    section("HAZIR KÂĞITLAR") {
                        ForEach(PaperStyle.allCases) { p in
                            let on = choice == .builtin(p)
                            VStack(spacing: 6) {
                                PaperSwatch(style: p).frame(width: 58, height: 76)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(on ? Y.accent : Y.line, lineWidth: on ? 2.5 : 1)
                                    }
                                Text(p.name).font(.caption).foregroundStyle(on ? Y.accent : Y.ink2).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { choice = .builtin(p) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(p.name)
                            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    section("ŞABLONLARIM") {
                        ForEach(shelf.items) { t in
                            TemplateSwatch(template: t, selected: choice == .custom(t.id))
                                .contentShape(Rectangle())
                                .onTapGesture { choice = .custom(t.id) }
                                .contextMenu {
                                    Button("Şablonu sil", systemImage: "trash", role: .destructive) {
                                        if choice == .custom(t.id) { choice = nil }
                                        shelf.remove(t.id)
                                    }
                                }
                        }
                        AddTemplateButton { choice = .custom($0.id) }
                    }
                }
                .padding(24)
            }
            .background(Y.surface2)
            .navigationTitle("Kâğıdı değiştir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tüm sayfalara uygula") { if let choice { onApply(choice) } }
                        .fontWeight(.semibold)
                        .disabled(choice == nil)
                }
            }
        }
        .onAppear { choice = .builtin(current) }
    }

    private func section<C: View>(_ label: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) { content() }
        }
    }
}
