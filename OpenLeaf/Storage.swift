import Foundation
import os

/// OpenLeaf'in yerel dosya deposu.
///
///     Belgeler/OpenLeaf/
///       index.json                 kütüphane dizini (defter bilgileri ve sayfa listeleri; çizim yok)
///       Defterler/<defter-id>/
///         <sayfa-id>.drawing       her sayfanın mürekkebi (PencilKit verisi, kanonik koordinatlarda)
///         source.pdf               içe aktarılan PDF (varsa)
///         text.txt                 PDF'ten çıkarılmış aranabilir metin (varsa)
///         thumb.png                kütüphane küçük resmi (mürekkepli ilk sayfa)
///         ink.json                 el yazısı arama dizini (yalnızca bu cihazda; eşitlenmez, yedeklenmez)
///
/// Tüm yazmalar tek sıralı kuyrukta ve atomik yapılır; okumalar aynı kuyruktan geçer,
/// böylece yarım yazılmış bir dosya hiç okunmaz.
///
/// Kök klasör ve kuyruk sabittir; tek değişen durum (yazma hatası sayacı) yalnızca kuyrukta değişir,
/// bu yüzden iş parçacıkları arasında paylaşılabilir.
final class NotebookStore: @unchecked Sendable {
    let root: URL
    // Okumalar ana iş parçacığından eşzamanlı bekleniyor; düşük öncelik takılmaya yol açmasın
    private let queue = DispatchQueue(label: "openleaf.depo", qos: .userInitiated)
    private let fm = FileManager.default
    /// Başarısız yazma sayısı (yalnızca kuyrukta değişir)
    private var failures = 0
    /// Dizin ve klasör listesinin son istenen yazımının sırası (kilitle korunur). Kuyrukta sırası gelen
    /// yazım, arkasında daha yenisi bekliyorsa atlanır: ara durumlar boşuna kodlanmaz, en yenisi yine
    /// aynı sırada (önceki dosya yazmalarından sonra) yazılır.
    private let generationLock = NSLock()
    private var indexGeneration = 0
    private var foldersGeneration = 0

    init(root: URL? = nil) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let defaultRoot = docs.appendingPathComponent("OpenLeaf", isDirectory: true)
        // Uygulamanın eski adı Yaprak'tı: eski klasör varsa yeni adına taşı
        let oldRoot = docs.appendingPathComponent("Yaprak", isDirectory: true)
        if root == nil, !fm.fileExists(atPath: defaultRoot.path), fm.fileExists(atPath: oldRoot.path) {
            try? fm.moveItem(at: oldRoot, to: defaultRoot)
        }
        self.root = root ?? defaultRoot
        try? fm.createDirectory(at: notebooksDir, withIntermediateDirectories: true)
    }

    // MARK: Yollar

    var indexURL: URL { root.appendingPathComponent("index.json") }
    var foldersURL: URL { root.appendingPathComponent("folders.json") }
    /// Son tam okunan dizinin kopyası (yalnızca bu cihazda; yedeklenmez, eşitlenmez)
    var previousIndexURL: URL { root.appendingPathComponent("index-onceki.json") }
    var notebooksDir: URL { root.appendingPathComponent("Defterler", isDirectory: true) }
    func dir(_ id: UUID) -> URL { notebooksDir.appendingPathComponent(id.uuidString, isDirectory: true) }
    func drawingURL(_ id: UUID, _ page: UUID) -> URL { dir(id).appendingPathComponent(page.uuidString + ".drawing") }
    func pdfURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("source.pdf") }
    func textURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("text.txt") }
    func thumbURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("thumb.png") }
    func inkIndexURL(_ id: UUID) -> URL { dir(id).appendingPathComponent(Self.inkIndexName) }
    static let inkIndexName = BackupEngine.inkIndexName

    // MARK: Dizin

    /// Dizini okur (bkz. `IndexFile`). Dosya var ama okunamıyorsa `.unreadable` döner: çağıran boş kütüphane
    /// sanıp üstüne yazmamalıdır. Bozuk ya da eksik çözülen dizin kenara kopyalanır; tam okunan dizinin kopyası
    /// `index-onceki.json` olarak saklanır ve dizin bozulursa ondan açılır.
    func loadIndex() -> IndexFile.Outcome<[Notebook]> {
        queue.sync {
            IndexFile.load(index: indexURL, previous: previousIndexURL, keepAside: keepAside) { data in
                (try? JSONDecoder().decode(LossyList<Notebook>.self, from: data)).map { ($0.items, $0.skipped) }
            }
        }
    }

    /// Okunamayan dizinin kopyası: index-kurtarma-<zaman>.json
    private func keepAside(_ data: Data) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = root.appendingPathComponent("index-kurtarma-\(f.string(from: Date())).json")
        attempt(url, lasting: false) { try data.write(to: url, options: .atomic) }
    }

    func writeIndex(_ list: [Notebook]) {
        let url = indexURL
        let gen = generationLock.withLock { indexGeneration += 1; return indexGeneration }
        queue.async {
            guard self.generationLock.withLock({ self.indexGeneration == gen }) else { return }
            let span = perf.beginInterval("Index.write", id: perf.makeSignpostID(), "\(list.count) notebooks")
            defer { perf.endInterval("Index.write", span) }
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            self.attempt(url) { try enc.encode(list).write(to: url, options: .atomic) }
        }
    }

    // MARK: Yazma hatası

    /// Bir dosya yazılamadığında (ör. disk dolu) yayınlanır; arayüz kullanıcıyı uyarır.
    static let writeFailed = Notification.Name("openleaf.yazmaHatasi")

    /// Yazma yeniden başarılı olunca (ör. yer açıldı) yayınlanır; uyarı şeridi kalkar
    static let writeRecovered = Notification.Name("openleaf.yazmaDuzeldi")
    /// `writeFailed` bildiriminde: dosya yeniden yazılana kadar sorun sürüyor mu (Bool)
    static let lastingKey = "kalici"

    /// Son yazması başarısız olan dosyalar (yalnızca kuyrukta okunur/yazılır). Uyarı, hepsi yeniden yazılabilene
    /// kadar kalkmaz: büyük bir mürekkep dosyası yazılamazken küçük dizin dosyasının yazılması "düzeldi" sayılmaz.
    private var failingPaths: Set<String> = []

    /// `lasting: false`: bir daha yazılmayacak tek seferlik dosya (ör. kurtarma kopyası); uyarı verir ama şerit kalıcı olmaz
    private func attempt(_ url: URL, lasting: Bool = true, _ work: () throws -> Void) {
        do {
            try work()
            cleared([url.path])
        } catch {
            markFailed(url, lasting: lasting)
        }
    }

    /// Kuyrukta çağrılır
    private func markFailed(_ url: URL, lasting: Bool = true) {
        failures += 1
        if lasting { failingPaths.insert(url.path) }
        NotificationCenter.default.post(name: Self.writeFailed, object: nil, userInfo: [Self.lastingKey: lasting])
    }

    /// Kuyrukta çağrılır: bu dosyalar artık sorunlu değil; sorunlu dosya kalmadıysa uyarı kalkar
    private func cleared(_ paths: [String]) {
        guard !failingPaths.isEmpty else { return }
        let before = failingPaths.count
        failingPaths.subtract(paths)
        if failingPaths.count < before, failingPaths.isEmpty {
            NotificationCenter.default.post(name: Self.writeRecovered, object: nil)
        }
    }

    /// Şimdiye kadarki başarısız yazma sayısı (sıradaki yazmalar bittikten sonra okunur). Eşitleme, uyguladığı
    /// değişiklik diske yazılamadıysa tabanı ve motor durumunu ilerletmemek için bakar.
    var failureCount: Int { queue.sync { failures } }

    // MARK: Klasörler (kullanıcının defter grupları)

    /// Klasör listesi. Dosya yoksa boş liste; dosya var ama okunamıyorsa nil (üstüne yazılmasın).
    func loadFolders() -> [Folder]? {
        queue.sync {
            let data: Data
            do { data = try Data(contentsOf: foldersURL) } catch { return IndexFile.isMissing(error) ? [] : nil }
            return (try? JSONDecoder().decode(LossyList<Folder>.self, from: data))?.items ?? []
        }
    }

    func writeFolders(_ list: [Folder]) {
        let url = foldersURL
        let gen = generationLock.withLock { foldersGeneration += 1; return foldersGeneration }
        queue.async {
            guard self.generationLock.withLock({ self.foldersGeneration == gen }) else { return }
            self.attempt(url) { try JSONEncoder().encode(list).write(to: url, options: .atomic) }
        }
    }

    // MARK: Defter klasörü

    func createDir(_ id: UUID) {
        try? fm.createDirectory(at: dir(id), withIntermediateDirectories: true)
    }

    func deleteDir(_ id: UUID) {
        let url = dir(id)
        queue.async {
            try? FileManager.default.removeItem(at: url)
            // Silinen defterin yazılamayan dosyaları artık uyarı sebebi değil
            let prefix = url.path.hasSuffix("/") ? url.path : url.path + "/"
            self.cleared(self.failingPaths.filter { $0.hasPrefix(prefix) })
        }
    }

    /// Bekleyen yazmalar bittikten sonra klasörü kopyalar.
    func copyDir(_ from: UUID, to: UUID) {
        let src = dir(from), dst = dir(to)
        queue.sync {
            try? fm.removeItem(at: dst)
            if (try? fm.copyItem(at: src, to: dst)) == nil {
                try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
            }
        }
    }

    // MARK: Sayfalar

    func readDrawing(_ id: UUID, _ page: UUID) -> Data {
        readDrawingIfReadable(id, page) ?? Data()
    }

    /// Sayfanın mürekkebi. Dosya yoksa boş veri (henüz çizilmemiş sayfa); dosya var ama okunamıyorsa nil.
    func readDrawingIfReadable(_ id: UUID, _ page: UUID) -> Data? {
        let url = drawingURL(id, page)
        return queue.sync {
            do { return try Data(contentsOf: url) } catch { return IndexFile.isMissing(error) ? Data() : nil }
        }
    }

    /// Okunamayan ya da çözülemeyen mürekkep dosyasını, üstüne yazılmadan önce kenara taşır:
    /// `<sayfa>.drawing.okunamadi-<zaman>`. Bekleyen yazmalardan sonra, eşzamanlı çalışır.
    /// Dosya yoksa ya da taşındıysa `true`; taşınamadıysa `false` (o zaman üstüne yazılmamalı).
    func keepDrawingAside(_ id: UUID, _ page: UUID) -> Bool {
        let url = drawingURL(id, page)
        return queue.sync {
            guard fm.fileExists(atPath: url.path) else { return true }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            let aside = url.deletingLastPathComponent()
                .appendingPathComponent("\(page.uuidString).drawing.okunamadi-\(f.string(from: Date()))")
            do {
                try fm.moveItem(at: url, to: aside)
                return true
            } catch {
                // Sayfa yazılamadı sayılır: aynı dosya sonra yazılabilince uyarı kalkar
                markFailed(url)
                return false
            }
        }
    }

    func writeDrawing(_ id: UUID, _ page: UUID, _ data: Data) {
        let url = drawingURL(id, page)
        let folder = dir(id)
        queue.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if data.isEmpty {
                // Silinemeyen eski mürekkep de bir yazma hatasıdır (eşitleme tabanı ilerlemesin)
                if FileManager.default.fileExists(atPath: url.path) { self.attempt(url) { try FileManager.default.removeItem(at: url) } }
            }
            else { self.attempt(url) { try data.write(to: url, options: .atomic) } }
        }
    }

    /// Defter klasöründeki mürekkep dosyasını yeni sayfa kimliğine taşır (bekleyen yazmalardan sonra)
    func moveDrawing(_ id: UUID, from: UUID, to: UUID) {
        let src = drawingURL(id, from), dst = drawingURL(id, to)
        queue.sync {
            guard fm.fileExists(atPath: src.path) else { return }
            try? fm.removeItem(at: dst)
            attempt(dst) { try fm.moveItem(at: src, to: dst) }
        }
    }

    func deleteDrawing(_ id: UUID, _ page: UUID) {
        let url = drawingURL(id, page)
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Ek dosyalar

    func writeFile(_ data: Data, to url: URL) {
        queue.async {
            // Defter bu arada silindiyse (klasörü yok) yazma; bu bir kayıt hatası değil
            guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else { return }
            self.attempt(url) { try data.write(to: url, options: .atomic) }
        }
    }

    func readText(_ id: UUID) -> String {
        let url = textURL(id)
        return queue.sync { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    }

    // MARK: El yazısı dizini

    /// Sayfa mürekkebinin anahtarı (boyut + değişiklik anı); bekleyen yazmalardan sonra okunur
    func inkKey(_ id: UUID, _ page: UUID) -> String {
        let url = drawingURL(id, page)
        return queue.sync {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return InkIndex.key(size: (attrs?[.size] as? NSNumber)?.intValue ?? 0, modified: attrs?[.modificationDate] as? Date)
        }
    }

    func readInkIndex(_ id: UUID) -> InkIndex {
        let url = inkIndexURL(id)
        return queue.sync { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(InkIndex.self, from: $0) } ?? InkIndex() }
    }

    func writeInkIndex(_ index: InkIndex, _ id: UUID) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        let url = inkIndexURL(id)
        // Arama dizini kayıt sayılmaz: yazılamazsa eşitleme/yedek hata sayacı artmasın, sonra yeniden üretilir
        queue.async {
            guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else { return }
            guard (try? data.write(to: url, options: .atomic)) != nil else { return }
            // iPad'in kendi iCloud yedeğine de girmesin (gizlilik sayfasındaki söz); atomik yazım dosyayı
            // değiştirdiği için her yazımda yeniden işaretlenir
            var u = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? u.setResourceValues(values)
        }
    }

    /// Bekleyen tüm yazmaların bitmesini bekler (uygulama arka plana giderken).
    func flush() { queue.sync {} }
}

// MARK: - Eski biçimden taşıma

/// İlk sürümde her şey Belgeler/yaprak-kutuphane.json içindeydi (sayfa çizimleri dahil),
/// PDF'ler Belgeler/PDF/ klasöründeydi. Bunları yeni yapıya taşır; eski dosyayı yedek olarak bırakır.
enum LegacyMigration {
    private struct LegacyNotebook: Decodable {
        var pages: [LegacyPage]
    }

    /// Sayfa ya düz base64 Data ya da {id, data, pdfPage} nesnesiydi.
    private struct LegacyPage: Decodable {
        var data: Data
        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let d = try? single.decode(Data.self) {
                data = d
            } else {
                let c = try decoder.container(keyedBy: Key.self)
                data = try c.decodeIfPresent(Data.self, forKey: .data) ?? Data()
            }
        }
        enum Key: String, CodingKey { case data }
    }

    static var legacyURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("yaprak-kutuphane.json")
    }

    static func migrate(into store: NotebookStore) -> [Notebook]? {
        let fm = FileManager.default
        guard let raw = try? Data(contentsOf: legacyURL),
              var notebooks = try? JSONDecoder().decode([Notebook].self, from: raw),
              let legacy = try? JSONDecoder().decode([LegacyNotebook].self, from: raw),
              legacy.count == notebooks.count else { return nil }

        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for i in notebooks.indices {
            let id = notebooks[i].id
            store.createDir(id)
            // Sayfa verisini sıraya göre eşle (eski [Data] biçiminde kimlikler yeni üretildi)
            for (j, page) in notebooks[i].pages.enumerated() where j < legacy[i].pages.count {
                let data = legacy[i].pages[j].data
                if !data.isEmpty { try? data.write(to: store.drawingURL(id, page.id), options: .atomic) }
            }
            // PDF'i defter klasörüne taşı
            if let file = notebooks[i].pdfFile, file != "source.pdf" {
                let old = docs.appendingPathComponent("PDF").appendingPathComponent(file)
                if (try? fm.moveItem(at: old, to: store.pdfURL(id))) != nil || fm.fileExists(atPath: store.pdfURL(id).path) {
                    notebooks[i].pdfFile = "source.pdf"
                } else {
                    notebooks[i].pdfFile = nil
                }
            }
        }
        // Eski dosyayı silme, yedek olarak yeniden adlandır
        let backup = legacyURL.deletingPathExtension().appendingPathExtension("eski.json")
        try? fm.removeItem(at: backup)
        try? fm.moveItem(at: legacyURL, to: backup)
        // Eski PDF klasörünü yalnızca tamamen boşaldıysa kaldır
        let oldPDFDir = docs.appendingPathComponent("PDF")
        if let left = try? fm.contentsOfDirectory(atPath: oldPDFDir.path), left.isEmpty {
            try? fm.removeItem(at: oldPDFDir)
        }
        return notebooks
    }
}
