#if DEBUG && targetEnvironment(simulator)
import UIKit
import PDFKit
import PencilKit
import os

/// Yalnızca Debug derlemede ve simülatörde: başlatma argümanıyla çalışan ölçüm.
/// `-OLBenchSeed` boş bir simülatör kütüphanesine sentetik defterler ve üretilmiş bir PDF ekler,
/// `-OLBench` ölçümleri yapıp "OLBENCH ..." satırları yazar. Gerçek cihazda ve Release'te derlenmez.
@MainActor
enum Benchmark {
    private static let log = Logger(subsystem: "io.github.biggypanda.openleaf", category: "olcum")
    private static let seedTitle = "Ölçüm defteri"

    /// Kaydetmeden sonra bekleyen eşitleme farkını hemen alır (gecikmeli birleştirmenin bitişi)
    private static func settle(_ library: Library) { library.flushPendingSync() }

    static func runIfRequested(_ library: Library) async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-OLBench") || args.contains("-OLBenchSeed") else { return }
        // Açılış işleri (yedek, dizin) otursun
        try? await Task.sleep(for: .seconds(2))
        if args.contains("-OLBenchSeed") { seed(library) }
        if args.contains("-OLBench") { await run(library) }
    }

    // MARK: Veri

    private static func seed(_ library: Library) {
        guard !library.notebooks.contains(where: { $0.title.hasPrefix(seedTitle) }) else {
            emit("seed skipped (already seeded)")
            return
        }
        let ink = sampleInk()
        for n in 0..<40 {
            var nb = Notebook(title: "\(seedTitle) \(n + 1)", cover: .keten, paper: .cizgili)
            nb.pages = (0..<30).map { p in
                var page = Page()
                page.notes = [StickyNote(x: 80, y: 120, text: "not \(p) bir"), StickyNote(x: 400, y: 600, text: "not \(p) iki")]
                page.tapes = [Tape(x: 100, y: 300, w: 300, h: 30)]
                return page
            }
            let id = library.create(nb)
            for page in nb.pages { library.saveDrawing(id, page.id, ink) }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("olcum.pdf")
        try? makePDF().write(to: url)
        if let id = try? library.importPDF(from: url) {
            library.update(id) { $0.title = "\(seedTitle) PDF" }
        }
        library.store.flush()
        emit("seeded notebooks=\(library.notebooks.count) pages=\(library.notebooks.reduce(0) { $0 + $1.pages.count })")
    }

    private static func sampleInk() -> Data {
        let ink = PKInk(.pen, color: .black)
        var strokes: [PKStroke] = []
        for i in 0..<12 {
            var pts: [PKStrokePoint] = []
            for j in 0..<40 {
                let x: Double = 60 + Double(j) * 15
                let y: Double = 100 + Double(i) * 60 + sin(Double(j) / 3) * 10
                pts.append(PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(j) * 0.01,
                                         size: CGSize(width: 3, height: 3), opacity: 1, force: 1,
                                         azimuth: 0, altitude: .pi / 2))
            }
            strokes.append(PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date())))
        }
        return PKDrawing(strokes: strokes).dataRepresentation()
    }

    /// Metin, çizgi ve degrade içeren 30 sayfalık vektör PDF (ders slaytına benzer yük)
    private static func makePDF() -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            for p in 0..<30 {
                ctx.beginPage()
                let cg = ctx.cgContext
                let colors = [UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor] as CFArray
                if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: 612, y: 120), options: [])
                }
                ("Ders \(p + 1): Fotosentez" as NSString).draw(at: CGPoint(x: 40, y: 40),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28), .foregroundColor: UIColor.white])
                let body = String(repeating: "Işık tepkimeleri tilakoit zarında gerçekleşir; Calvin döngüsü stromada. ", count: 30)
                (body as NSString).draw(in: CGRect(x: 40, y: 150, width: 532, height: 420),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.darkGray])
                cg.setStrokeColor(UIColor.systemRed.cgColor)
                for k in 0..<200 {
                    let a = Double(k) / 200 * .pi * 2
                    cg.move(to: CGPoint(x: 306, y: 680))
                    cg.addLine(to: CGPoint(x: 306 + cos(a) * 90, y: 680 + sin(a) * 90))
                }
                cg.strokePath()
            }
        }
    }

    // MARK: Ölçüm

    private static func run(_ library: Library) async {
        let n = max(5, UserDefaults.standard.integer(forKey: "OLBenchN").nonZero ?? 30)
        let pages = library.notebooks.reduce(0) { $0 + $1.pages.count }
        emit("library notebooks=\(library.notebooks.count) pages=\(pages)")
        guard let target = library.notebooks.first(where: { $0.title.hasPrefix(seedTitle) && $0.pdfFile == nil }),
              let page = target.pages.first else {
            emit("no seeded notebook; run once with -OLBenchSeed")
            return
        }

        // 1. Eşitleme kapalıyken tek kayıt
        report("save.syncOff", n) { library.save() }

        // 2. Eşitleme açıkmış gibi: fark işleyicisi boş bir kapanış (CloudKit'e bir şey gitmez)
        library.onSyncChanges = { _ in }
        library.seedSyncBaseline()
        report("save.syncOn", n) { library.save() }
        report("save.syncOn+settle", n) { library.save(); settle(library) }

        // 3. Yapışkan notta 20 tuşluk yazma: her tuş bir setNotes, ardından bekleyen iş biter
        var notes = page.stickyNotes
        report("typing20.syncOn", max(5, n / 3)) {
            for k in 0..<20 {
                notes[0].text += "\(k % 10)"
                library.setNotes(target.id, page.id, notes)
            }
            settle(library)
        }
        // Not metnini eski haline getir
        library.setNotes(target.id, page.id, page.stickyNotes)
        settle(library)
        library.onSyncChanges = nil

        // 4. Dizin kodlama (kuyrukta yapılan iş, ana iş parçacığı dışı)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        var bytes = 0
        report("index.encode", n) { bytes = (try? enc.encode(library.notebooks).count) ?? 0 }
        emit("index.bytes \(bytes)")

        // 5. PDF sayfası çizimi, açık pencere boyutunda
        if let pdfNB = library.notebooks.first(where: { $0.pdfFile != nil && $0.title.hasPrefix(seedTitle) }),
           let doc = PDFDocument(url: library.store.pdfURL(pdfNB.id)) {
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            let scale = window?.traitCollection.displayScale ?? 2
            let box = window?.bounds.size ?? CGSize(width: 820, height: 1180)
            var i = 0
            let page0 = doc.page(at: 0)!
            let fitted = PDFRender.fit(PDFRender.displaySize(of: page0), in: CGRect(origin: .zero, size: box)).size
            let full = CGSize(width: (fitted.width * scale).rounded(), height: (fitted.height * scale).rounded())
            for (name, factor) in [("pdf.render.full", 1.0), ("pdf.render.preview", 0.3)] {
                let px = CGSize(width: (full.width * factor).rounded(), height: (full.height * factor).rounded())
                report("\(name) \(Int(px.width))x\(Int(px.height))", n) {
                    // Her turda başka sayfa: PDFKit'in sayfa önbelleği sonucu ucuzlatmasın
                    i = (i + 1) % doc.pageCount
                    _ = PDFRender.image(doc.page(at: i)!, size: px, scale: 1).cgImage
                }
            }
        }
        emit("done")
    }

    private static func report(_ name: String, _ n: Int, _ work: () -> Void) {
        work() // ısınma
        var ms: [Double] = []
        let clock = ContinuousClock()
        for _ in 0..<n {
            let d = clock.measure(work)
            ms.append(Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000)
        }
        ms.sort()
        let med = ms[ms.count / 2], p90 = ms[min(ms.count - 1, Int(Double(ms.count) * 0.9))]
        emit(String(format: "%@ n=%d median=%.2fms p90=%.2fms min=%.2fms", name, n, med, p90, ms[0]))
    }

    private static func emit(_ s: String) {
        log.notice("OLBENCH \(s, privacy: .public)")
        print("OLBENCH \(s)")
    }
}

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
#endif
