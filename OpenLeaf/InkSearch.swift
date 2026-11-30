import UIKit
import PencilKit
import Vision

/// Sayfa mürekkebini Vision ile metne çevirir. Arka plan kuyruğunda çalışır; ağ kullanmaz, her şey cihazda kalır.
enum InkRecognizer {
    /// Tanınabilen dillerden kullanıcının tercih ettikleri (yoksa Vision dili kendisi seçer)
    private static let languages: [String] = {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        var list: [String] = []
        for pref in Locale.preferredLanguages {
            let base = Locale(identifier: pref).language.languageCode?.identifier ?? pref
            if let match = supported.first(where: { $0 == pref })
                ?? supported.first(where: { Locale(identifier: $0).language.languageCode?.identifier == base }),
               !list.contains(match) {
                list.append(match)
            }
        }
        return list
    }()

    static func text(_ data: Data) -> String {
        guard !data.isEmpty, let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty,
              let image = render(drawing) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = languages.isEmpty
        if !languages.isEmpty { request.recognitionLanguages = languages }
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return ""
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Mürekkebi beyaz zemine açık renk düzeninde çizer (koyu modda siyah mürekkep beyaza dönmesin)
    private static func render(_ drawing: PKDrawing) -> CGImage? {
        let bounds = drawing.bounds.insetBy(dx: -16, dy: -16)
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        // Yazı okunacak kadar büyük, bellek için sınırlı
        let scale = min(2, 3000 / max(bounds.width, bounds.height))
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: bounds, scale: scale)
        }
        guard let ink else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ink.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}

extension Library {
    /// Defterin el yazısından okunan metin (dizin yoksa boş; arka planda üretilir)
    func inkText(_ id: UUID) -> String {
        _ = inkIndexVersion
        if let t = inkTextCache[id] { return t }
        guard let nb = notebooks.first(where: { $0.id == id }) else { return "" }
        let t = store.readInkIndex(id).text(order: nb.pages.map(\.id))
        inkTextCache[id] = t
        return t
    }

    /// Mürekkep değişince kısa bir süre sonra defterin el yazısı dizinini günceller (yazarken her çizgide değil)
    func scheduleInkIndex(_ id: UUID, delay: TimeInterval = 4) {
        inkWork[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.indexInk(id) } }
        inkWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Açılışta: dizini eksik ya da eskimiş defterleri sırayla tamamlar (değişmemiş sayfalar yeniden tanınmaz)
    func indexAllInk() {
        for nb in notebooks where !nb.trashed { indexInk(nb.id) }
    }

    private func indexInk(_ id: UUID) {
        inkWork[id] = nil
        guard let nb = notebooks.first(where: { $0.id == id }), !nb.trashed else { return }
        let pages = nb.pages.map(\.id)
        let store = self.store
        Self.inkQueue.async { [weak self] in
            var index = store.readInkIndex(id)
            let keys = pages.map { ($0, store.inkKey(id, $0)) }
            let before = index
            let todo = index.update(keys)
            let known = Dictionary(uniqueKeysWithValues: keys)
            for page in todo {
                let text = autoreleasepool { InkRecognizer.text(store.readDrawing(id, page)) }
                index.set(page, key: known[page] ?? "", text: text)
            }
            if index != before { store.writeInkIndex(index, id) }
            let text = index.text(order: pages)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.inkTextCache[id] != text else { return }
                    self.inkTextCache[id] = text
                    self.inkIndexVersion += 1
                }
            }
        }
    }

    /// Tanıma sırayla ve düşük öncelikle yapılır; yazmayı ve çizimi yavaşlatmasın
    private nonisolated static let inkQueue = DispatchQueue(label: "openleaf.el-yazisi", qos: .utility)
}
