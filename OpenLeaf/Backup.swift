import SwiftUI
import UniformTypeIdentifiers

/// Tüm kütüphanenin tek dosyalık yedeği: defter dizini + her defterin klasöründeki dosyalar
/// (mürekkep, PDF, aranabilir metin). Küçük resimler alınmaz; geri yüklenince yeniden üretilir.
struct LibraryBackup: Codable {
    var version = 1
    var created = Date()
    var notebooks: [Notebook]
    /// Klasörler (eski yedeklerde yok)
    var folders: [Folder]? = nil
    /// "<defter-id>/<dosya-adı>" → içerik
    var files: [String: Data]

    static let fileExtension = "openleafyedek"

    enum CodingKeys: String, CodingKey { case version, created, notebooks, folders, files }

    init(notebooks: [Notebook], folders: [Folder]? = nil, files: [String: Data]) {
        self.notebooks = notebooks
        self.folders = folders
        self.files = files
    }

    /// Daha yeni sürümün yedeğindeki tanınmayan bir defter bütün yedeği okunamaz yapmasın; o defter atlanır.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        notebooks = try c.decode(LossyList<Notebook>.self, forKey: .notebooks).items
        folders = (try? c.decodeIfPresent(LossyList<Folder>.self, forKey: .folders))?.items
        files = try c.decode([String: Data].self, forKey: .files)
    }
}

extension Library {
    enum BackupError: LocalizedError {
        case unreadable
        var errorDescription: String? { String(localized: "Bu dosya bir OpenLeaf yedeği değil ya da bozuk.") }
    }

    /// Elle alınan yedeğin sonucu
    struct ManualBackup {
        var data: Data
        /// Dosyalarından en az biri okunamadığı için yedekte eksik kalan defterlerin adları
        var incomplete: [String]
    }

    struct ManualRestore {
        var added = 0
        var skipped = 0
        /// Dosyaları yazılamadığı için eklenmeyen defterler
        var failed = 0
        /// Eklenen ama PDF'i yedekte olmayan defterler (el yazıları geldi, PDF sayfaları boş görünür)
        var missingPDF = 0
    }

    /// Bekleyen kayıtları yazıp tüm kütüphaneyi tek bir veriye paketler. Dosyalar arka planda okunur (büyük
    /// kütüphanede arayüz donmasın); okunamayan dosya sessizce atlanmaz, o defter `incomplete` listesine girer.
    func makeBackup() async throws -> ManualBackup {
        flush()
        let list = notebooks
        let folders = folders
        let dirs = list.map { store.dir($0.id) }
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var files: [String: Data] = [:]
            var incomplete: [String] = []
            for (nb, dir) in zip(list, dirs) {
                let items: [URL]
                do {
                    items = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])
                } catch {
                    // Klasörü hiç olmayan defter (hiç yazılmamış boş defter) eksik sayılmaz
                    if fm.fileExists(atPath: dir.path) { incomplete.append(nb.title) }
                    continue
                }
                var missing = false
                for url in items {
                    let name = url.lastPathComponent
                    if name.hasPrefix(".") || BackupEngine.skipped.contains(name) { continue }
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
                    do { files["\(nb.id.uuidString)/\(name)"] = try Data(contentsOf: url) } catch { missing = true }
                }
                if let pdf = nb.pdfFile, files["\(nb.id.uuidString)/\(pdf)"] == nil { missing = true }
                if missing { incomplete.append(nb.title) }
            }
            let backup = LibraryBackup(notebooks: list, folders: folders, files: files)
            let enc = PropertyListEncoder()
            enc.outputFormat = .binary
            return ManualBackup(data: try enc.encode(backup), incomplete: incomplete)
        }.value
    }

    /// Yedekteki, bu iPad'de olmayan defterleri ekler. Aynı defter zaten varsa dokunulmaz. Dosyalar arka planda
    /// önce gizli bir ara klasöre yazılır; defter ancak hepsi yazılabildiyse ve o arada (ör. eşitlemeyle) bu iPad'e
    /// gelmediyse yerine taşınıp eklenir. Yazılamayan defter yarım eklenmez, `failed` sayılır.
    func restoreBackup(from url: URL) async throws -> ManualRestore {
        let decoded = await Task.detached(priority: .userInitiated) { () -> LibraryBackup? in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? PropertyListDecoder().decode(LibraryBackup.self, from: data)
        }.value
        guard let backup = decoded else { throw BackupError.unreadable }
        let existing = Set(notebooks.map(\.id))
        let fresh = backup.notebooks.filter { !existing.contains($0.id) }
        let parent = store.notebooksDir
        let staged = await Task.detached(priority: .userInitiated) { () -> [UUID: URL] in
            let fm = FileManager.default
            var ok: [UUID: URL] = [:]
            for nb in fresh {
                let temp = parent.appendingPathComponent(".\(UUID().uuidString).gelen", isDirectory: true)
                let prefix = nb.id.uuidString + "/"
                do {
                    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
                    for (path, content) in backup.files where path.hasPrefix(prefix) {
                        let name = String(path.dropFirst(prefix.count))
                        // Yalnızca düz dosya adlarına izin ver (klasör dışına yazılmasın)
                        guard !name.isEmpty, !name.contains("/"), !name.contains("..") else { continue }
                        try content.write(to: temp.appendingPathComponent(name), options: .atomic)
                    }
                    ok[nb.id] = temp
                } catch {
                    try? fm.removeItem(at: temp)
                }
            }
            return ok
        }.value

        // Yerine taşıma ana iş parçacığında: bu arada bu iPad'e gelen deftere dokunulmaz
        let fm = FileManager.default
        let now = Set(notebooks.map(\.id))
        var placed: [Notebook] = []
        var arrived = 0
        for nb in fresh {
            guard let temp = staged[nb.id] else { continue }
            defer { try? fm.removeItem(at: temp) }
            if now.contains(nb.id) { arrived += 1; continue }
            let dir = store.dir(nb.id)
            do {
                if fm.fileExists(atPath: dir.path) {
                    // Kütüphanede olmayan eski bir klasör: eksik dosyaları tamamla, var olanların üstüne yazma
                    for name in try fm.contentsOfDirectory(atPath: temp.path)
                    where !fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
                        try fm.moveItem(at: temp.appendingPathComponent(name), to: dir.appendingPathComponent(name))
                    }
                } else {
                    try fm.moveItem(at: temp, to: dir)
                }
                placed.append(nb)
            } catch {
                continue
            }
        }
        let added = addMissing(placed, folders: backup.folders ?? [])
        let missingPDF = placed.filter { nb in nb.pdfFile.map { backup.files[nb.id.uuidString + "/" + $0] == nil } ?? false }.count
        return ManualRestore(added: added, skipped: backup.notebooks.count - fresh.count + arrived,
                             failed: fresh.count - placed.count - arrived, missingPDF: missingPDF)
    }

    /// Bu iPad'de olmayan defterleri ve klasörleri kütüphaneye ekler; var olanlara dokunmaz.
    /// Defterlerin dosyaları önceden klasörlerine konmuş olmalı. Eklenen defter sayısını döner.
    @discardableResult
    func addMissing(_ list: [Notebook], folders incoming: [Folder]) -> Int {
        let knownFolders = Set(folders.map(\.id))
        let newFolders = incoming.filter { !knownFolders.contains($0.id) }
        if !newFolders.isEmpty {
            folders.append(contentsOf: newFolders)
            saveFolders()
        }
        let existing = Set(notebooks.map(\.id))
        let fresh = list.filter { !existing.contains($0.id) }
        guard !fresh.isEmpty else { return 0 }
        for nb in fresh {
            store.createDir(nb.id)
            notebooks.append(nb)
        }
        // Geri gelen defter artık "silinmiş" sayılmaz
        DeletedNotebooks.remove(fresh.map(\.id))
        save()
        fresh.forEach { scheduleThumbnail($0.id, delay: 0.3) }
        return fresh.count
    }
}

/// Dosyalar'a kaydedilecek yedek dosyası
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    static func defaultName() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return String(localized: "OpenLeaf Yedek \(f.string(from: Date()))") + ".\(LibraryBackup.fileExtension)"
    }
}
