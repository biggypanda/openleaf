import Foundation
import PDFKit

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failed += 1 }
}

/// Builds an n-page PDF in memory
func makePDF(pages n: Int) -> PDFDocument {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 200, height: 300)
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    for _ in 0..<n { ctx.beginPDFPage(nil); ctx.endPDFPage() }
    ctx.closePDF()
    return PDFDocument(data: data as Data)!
}

func node(_ label: String?, _ doc: PDFDocument, page: Int?) -> PDFOutline {
    let o = PDFOutline()
    o.label = label
    if let page { o.destination = PDFDestination(page: doc.page(at: page)!, at: .zero) }
    return o
}

check(PDFContents.entries(nil).isEmpty, "no document gives no entries")
let plain = makePDF(pages: 3)
check(PDFContents.entries(plain).isEmpty, "document without outline gives no entries")

let doc = makePDF(pages: 5)
let root = PDFOutline()
let ch1 = node("Chapter 1", doc, page: 0)
ch1.insertChild(node("1.1 Cells", doc, page: 1), at: 0)
ch1.insertChild(node("  ", doc, page: 2), at: 1)          // blank label: skipped
root.insertChild(ch1, at: 0)
let ch2 = node("Chapter 2", doc, page: 3)
let action = PDFOutline()
action.label = "Via action"
action.action = PDFActionGoTo(destination: PDFDestination(page: doc.page(at: 4)!, at: .zero))
ch2.insertChild(action, at: 0)
root.insertChild(ch2, at: 1)
root.insertChild(node("No target", doc, page: nil), at: 2)
doc.outlineRoot = root

/// A hand-written PDF file with an outline, the way other apps save one (PDFKit does not write outlines it builds)
func rawPDFWithOutline() -> PDFDocument {
    // 1 catalog, 2 pages, 3 outline root, 4-8 outline items, 10-14 pages
    var objects: [Int: String] = [
        1: "<< /Type /Catalog /Pages 2 0 R /Outlines 3 0 R >>",
        2: "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /Count 5 >>",
        3: "<< /Type /Outlines /First 4 0 R /Last 8 0 R /Count 3 >>",
        4: "<< /Title (Chapter 1) /Parent 3 0 R /Next 6 0 R /First 5 0 R /Last 5 0 R /Count 1 /Dest [10 0 R /Fit] >>",
        5: "<< /Title (1.1 Cells) /Parent 4 0 R /Dest [11 0 R /Fit] >>",
        6: "<< /Title (Chapter 2) /Parent 3 0 R /Prev 4 0 R /Next 8 0 R /First 7 0 R /Last 7 0 R /Count 1 /Dest [13 0 R /Fit] >>",
        7: "<< /Title (Via action) /Parent 6 0 R /A << /S /GoTo /D [14 0 R /Fit] >> >>",
        8: "<< /Title (No target) /Parent 3 0 R /Prev 6 0 R >>",
    ]
    for p in 10...14 { objects[p] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] >>" }
    var out = "%PDF-1.4\n"
    var offsets: [Int: Int] = [:]
    for n in objects.keys.sorted() {
        offsets[n] = out.utf8.count
        out += "\(n) 0 obj\n\(objects[n]!)\nendobj\n"
    }
    let xref = out.utf8.count
    out += "xref\n0 15\n0000000000 65535 f \n"
    for n in 1...14 {
        if let o = offsets[n] { out += String(format: "%010d 00000 n \n", o) } else { out += "0000000000 65535 f \n" }
    }
    out += "trailer\n<< /Size 15 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return PDFDocument(data: Data(out.utf8))!
}

let file = rawPDFWithOutline()
check(file.pageCount == 5, "hand-written PDF opens")
for (name, d) in [("in memory", doc), ("from file", file)] {
    let e = PDFContents.entries(d)
    check(e.map(\.title) == ["Chapter 1", "1.1 Cells", "Chapter 2", "Via action", "No target"], "\(name): titles in order, blank skipped")
    check(e.map(\.depth) == [0, 1, 0, 1, 0], "\(name): depths")
    check(e.map(\.pdfPage) == [0, 1, 3, 4, nil], "\(name): target pages incl. GoTo action and missing target")
    check(e.map(\.id) == Array(0..<e.count), "\(name): ids are unique and sequential")
}

// Deep outline is cut at maxDepth
let deep = makePDF(pages: 1)
let droot = PDFOutline()
var parent = droot
for level in 0..<10 {
    let n = node("L\(level)", deep, page: 0)
    parent.insertChild(n, at: 0)
    parent = n
}
deep.outlineRoot = droot
check(PDFContents.entries(deep).count == PDFContents.maxDepth, "depth is capped")

// Mapping PDF pages to notebook pages
let pages: [Int?] = [nil, 0, 2, 1, nil]   // blank page first, PDF page 1 moved after page 2
check(PDFContents.notebookIndex(pdfPage: 0, in: pages) == 1, "maps through a blank page")
check(PDFContents.notebookIndex(pdfPage: 1, in: pages) == 3, "follows a moved page")
check(PDFContents.notebookIndex(pdfPage: 4, in: pages) == nil, "deleted page has no place")
check(PDFContents.notebookIndex(pdfPage: nil, in: pages) == nil, "entry without target has no place")

// MARK: Links

/// One-page-per-entry PDF; each page has a black box exactly where its link annotation is
func rawPDFWithLinks(rotate: Int) -> PDFDocument {
    let content = "0 g 20 20 60 20 re f 120 200 40 40 re f"
    var objects: [Int: String] = [
        1: "<< /Type /Catalog /Pages 2 0 R >>",
        2: "<< /Type /Pages /Kids [10 0 R 11 0 R] /Count 2 >>",
        5: "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
        6: "<< /Type /Annot /Subtype /Link /Rect [20 20 80 40] /A << /S /URI /URI (https://example.com/a) >> >>",
        7: "<< /Type /Annot /Subtype /Link /Rect [120 200 160 240] /Dest [11 0 R /Fit] >>",
        8: "<< /Type /Annot /Subtype /Link /Rect [0 280 10 290] /A << /S /URI /URI (file:///etc/passwd) >> >>",
        10: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Rotate \(rotate) /Contents 5 0 R /Annots [6 0 R 7 0 R 8 0 R] >>",
        11: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] >>",
    ]
    var out = "%PDF-1.4\n"
    var offsets: [Int: Int] = [:]
    for n in objects.keys.sorted() {
        offsets[n] = out.utf8.count
        out += "\(n) 0 obj\n\(objects[n]!)\nendobj\n"
    }
    let xref = out.utf8.count
    out += "xref\n0 12\n0000000000 65535 f \n"
    for n in 1...11 {
        if let o = offsets[n] { out += String(format: "%010d 00000 n \n", o) } else { out += "0000000000 65535 f \n" }
    }
    out += "trailer\n<< /Size 12 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return PDFDocument(data: Data(out.utf8))!
}

/// Draws the page exactly like the app (PDFRender.draw in a y-down context) and returns the centers of the
/// black boxes, top to bottom, in that y-down space
func blackBoxCenters(_ page: PDFPage, in rect: CGRect) -> [CGPoint] {
    let w = Int(rect.width), h = Int(rect.height)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)           // UIKit-style y-down
    let b = page.bounds(for: .mediaBox)
    let size = page.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
    let s = min(rect.width / size.width, rect.height / size.height)
    let target = CGRect(x: rect.midX - size.width * s / 2, y: rect.midY - size.height * s / 2, width: size.width * s, height: size.height * s)
    ctx.translateBy(x: target.minX, y: target.maxY); ctx.scaleBy(x: s, y: -s)
    page.draw(with: .mediaBox, to: ctx)
    let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    var dark: [(Int, Int)] = []
    for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4] < 60 { dark.append((x, y)) } }
    // Split into connected boxes by flood fill
    var seen = Set<Int>(), boxes: [CGPoint] = []
    let set = Set(dark.map { $0.1 * w + $0.0 })
    for (x, y) in dark where !seen.contains(y * w + x) {
        var stack = [(x, y)], sx = 0, sy = 0, n = 0
        seen.insert(y * w + x)
        while let (cx, cy) = stack.popLast() {
            sx += cx; sy += cy; n += 1
            for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)] where set.contains(ny * w + nx) && !seen.contains(ny * w + nx) {
                seen.insert(ny * w + nx); stack.append((nx, ny))
            }
        }
        if n > 20 { boxes.append(CGPoint(x: CGFloat(sx) / CGFloat(n) + 0.5, y: CGFloat(sy) / CGFloat(n) + 0.5)) }
    }
    return boxes
}

for rotate in [0, 90, 180, 270] {
    let d = rawPDFWithLinks(rotate: rotate)
    let page = d.page(at: 0)!
    for rect in [CGRect(x: 0, y: 0, width: 400, height: 600), CGRect(x: 0, y: 0, width: 500, height: 300)] {
        let name = "rotate \(rotate), \(Int(rect.width))x\(Int(rect.height))"
        let centers = blackBoxCenters(page, in: rect)
        check(centers.count == 2, "\(name): both boxes drawn")
        let found = centers.compactMap { PDFContents.link(at: $0, on: page, drawnIn: rect) }
        check(found.count == 2 && found.contains(.url(URL(string: "https://example.com/a")!)) && found.contains(.page(1)),
              "\(name): tapping each drawn box finds its link")
    }
}

let linkDoc = rawPDFWithLinks(rotate: 0)   // keep the document alive: a page holds it weakly
let lp = linkDoc.page(at: 0)!
let r = CGRect(x: 0, y: 0, width: 200, height: 300)
check(PDFContents.link(at: CGPoint(x: 50, y: 270), on: lp, drawnIn: r) == .url(URL(string: "https://example.com/a")!), "tap inside url link")
check(PDFContents.link(at: CGPoint(x: 50, y: 250), on: lp, drawnIn: r) == nil, "tap outside finds nothing")
check(PDFContents.link(at: CGPoint(x: 50, y: 250), on: lp, drawnIn: r, tolerance: 12) == .url(URL(string: "https://example.com/a")!), "tolerance catches a near miss")
check(PDFContents.link(at: CGPoint(x: 5, y: 15), on: lp, drawnIn: r, tolerance: 4) == nil, "file:// link is ignored")
check(PDFContents.link(at: CGPoint(x: 140, y: 80), on: lp, drawnIn: r) == .page(1), "internal link gives target page")

// MARK: Appending another PDF (Library.insertPDF): internal links keep pointing inside the appended block

func mergedLinkTarget(base n: Int, repoint: Bool) -> PDFContents.LinkTarget? {
    let incoming = rawPDFWithLinks(rotate: 0)
    let merged = n > 0 ? makePDF(pages: n) : PDFDocument()
    let base = merged.pageCount
    var copied: [(source: PDFPage, copy: PDFPage)] = []
    for i in 0..<incoming.pageCount {
        if let source = incoming.page(at: i), let page = source.copy() as? PDFPage {
            merged.insert(page, at: merged.pageCount)
            copied.append((source, page))
        }
    }
    if repoint { PDFContents.repointLinks(copied, from: incoming, into: merged, base: base) }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(n)-\(repoint).pdf")
    guard merged.write(to: url), let reread = PDFDocument(url: url), let page = reread.page(at: base) else { return nil }
    let link = page.annotations.compactMap { PDFContents.target(of: $0, in: reread) }.first { if case .page = $0 { return true } else { return false } }
    _ = incoming
    return link
}
print("without repoint (base 3):", String(describing: mergedLinkTarget(base: 3, repoint: false)))
check(mergedLinkTarget(base: 3, repoint: true) == .page(4), "appended after 3 pages: link goes to its own page 1 (index 4)")
check(mergedLinkTarget(base: 0, repoint: true) == .page(1), "appended to empty notebook: link goes to index 1")

print(failed == 0 ? "all passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
