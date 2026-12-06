import Foundation
import PDFKit

/// İçe aktarılan PDF'in içindekiler tablosu (PDF anahattı), düz bir liste olarak.
/// Yalnızca Foundation ve PDFKit kullanır; Mac'te ayrı bir denetimle çalıştırılabilir.
enum PDFContents {
    struct Entry: Identifiable, Equatable {
        /// Listede sıra numarası (başlıklar tekrar edebilir)
        let id: Int
        let title: String
        /// 0: en üst başlık
        let depth: Int
        /// Başlığın gösterdiği PDF sayfası (0'dan); hedefi olmayan başlıkta nil
        let pdfPage: Int?
    }

    /// Çok derin ya da çok uzun anahatlar listeyi kullanılmaz kılmasın
    static let maxDepth = 6
    static let maxEntries = 3000

    static func entries(_ pdf: PDFDocument?) -> [Entry] {
        guard let pdf, let root = pdf.outlineRoot else { return [] }
        var out: [Entry] = []
        func walk(_ node: PDFOutline, depth: Int) {
            for i in 0..<node.numberOfChildren {
                guard out.count < maxEntries, let child = node.child(at: i) else { return }
                let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let dest = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                let page = dest?.page.map { pdf.index(for: $0) }.flatMap { $0 == NSNotFound ? nil : $0 }
                if !title.isEmpty {
                    out.append(Entry(id: out.count, title: title, depth: depth, pdfPage: page))
                }
                if depth + 1 < maxDepth { walk(child, depth: title.isEmpty ? depth : depth + 1) }
            }
        }
        walk(root, depth: 0)
        return out
    }

    // MARK: Bağlantılar

    enum LinkTarget: Equatable {
        /// Web ya da e-posta adresi (yalnızca http, https, mailto; diğerleri yok sayılır)
        case url(URL)
        /// Aynı PDF'teki bir sayfa (0'dan)
        case page(Int)
    }

    /// `rect` içine oranı korunarak sığdırılmış sayfada (UIKit koordinatları, y aşağı) `point`'teki bağlantı.
    /// `tolerance` ekran noktası cinsinden: parmak dokunuşu kutunun biraz dışına düşse de bulunur; üst üste
    /// binen bağlantılarda dokunulan noktaya en yakını seçilir.
    static func link(at point: CGPoint, on page: PDFPage, drawnIn rect: CGRect, tolerance: CGFloat = 0) -> LinkTarget? {
        let box = page.bounds(for: .mediaBox)
        let size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return nil }
        // PDFRender.fit ile aynı yerleşim
        let s = min(rect.width / size.width, rect.height / size.height)
        let drawn = CGRect(x: rect.midX - size.width * s / 2, y: rect.midY - size.height * s / 2,
                           width: size.width * s, height: size.height * s)
        let shown = CGPoint(x: (point.x - drawn.minX) / s, y: (drawn.maxY - point.y) / s)
        let p = shown.applying(page.transform(for: .mediaBox).inverted())
        let slack = max(0, tolerance) / s
        var best: (distance: CGFloat, target: LinkTarget)?
        for a in page.annotations {
            let r = a.bounds
            guard r.insetBy(dx: -slack, dy: -slack).contains(p), let t = target(of: a, in: page.document) else { continue }
            let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
            let d = (dx * dx + dy * dy).squareRoot()
            if best == nil || d < best!.distance { best = (d, t) }
        }
        return best?.target
    }

    static func target(of a: PDFAnnotation, in doc: PDFDocument?) -> LinkTarget? {
        if let url = a.url ?? (a.action as? PDFActionURL)?.url {
            guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
            return .url(url)
        }
        if let page = (a.destination ?? (a.action as? PDFActionGoTo)?.destination)?.page, let doc {
            let i = doc.index(for: page)
            return i == NSNotFound ? nil : .page(i)
        }
        return nil
    }

    /// Başka bir PDF'ten kopyalanıp `merged`'in sonuna (`base`'den başlayarak) eklenen sayfalardaki iç bağlantılar
    /// PDFKit'te hâlâ kaynak belgedeki sayfa numarasını gösterir; birleşik dosyada başka bir sayfaya gider.
    /// Her kopyadaki bağlantı, kaynağındaki hedefin birleşik dosyadaki karşılığına yöneltilir; hedef
    /// eklenmemişse bağlantı kaldırılır. `copied` eklenme sırasıyla kaynak ve kopya sayfa çiftleridir.
    static func repointLinks(_ copied: [(source: PDFPage, copy: PDFPage)], from incoming: PDFDocument,
                             into merged: PDFDocument, base: Int) {
        for (source, copy) in copied {
            let originals = source.annotations
            let copies = copy.annotations
            guard originals.count == copies.count else { continue }
            for (a, c) in zip(originals, copies) {
                guard let dest = a.destination ?? (a.action as? PDFActionGoTo)?.destination,
                      let target = dest.page else { continue }
                let i = incoming.index(for: target)
                guard i != NSNotFound, let page = merged.page(at: base + i) else {
                    copy.removeAnnotation(c)
                    continue
                }
                let moved = PDFDestination(page: page, at: dest.point)
                c.action = nil
                c.destination = moved
            }
        }
    }

    /// PDF sayfasının defterdeki yeri (sayfa silinmiş ya da taşınmışsa da doğru yeri bulur)
    static func notebookIndex(pdfPage: Int?, in pages: [Int?]) -> Int? {
        guard let pdfPage else { return nil }
        return pages.firstIndex(of: pdfPage)
    }
}
