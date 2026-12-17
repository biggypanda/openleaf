import AppIntents
import WidgetKit
import UIKit

// MARK: - Kısayollar ve Siri

/// Kısayollar'da seçilebilen defter. Çöpteki ve kilitli defterler listelenmez.
struct NotebookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Defter"
    static let defaultQuery = NotebookQuery()

    var id: UUID
    var title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct NotebookQuery: EntityStringQuery {
    /// Kütüphane listesi doğrudan diskten okunur (niyet uygulama açılmadan da çalışabilir)
    private func all() -> [NotebookEntity] {
        // Uygulama kilidi açıkken Kısayollar, Siri ve Spotlight'a hiçbir defter adı verilmez
        guard !UserDefaults.standard.bool(forKey: AppLock.storageKey) else { return [] }
        guard let data = try? Data(contentsOf: NotebookStore().indexURL),
              let list = try? JSONDecoder().decode([Notebook].self, from: data) else { return [] }
        return list.filter { !$0.trashed && !$0.locked }
            .sorted { $0.modified > $1.modified }
            .map { NotebookEntity(id: $0.id, title: $0.title) }
    }

    func entities(for identifiers: [UUID]) async throws -> [NotebookEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [NotebookEntity] {
        all().filter { $0.title.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [NotebookEntity] {
        Array(all().prefix(20))
    }
}

struct OpenNotebookIntent: AppIntent {
    static let title: LocalizedStringResource = "Defteri aç"
    static let description = IntentDescription("Seçtiğin defteri OpenLeaf'te açar.")
    static let openAppWhenRun = true

    @Parameter(title: "Defter")
    var notebook: NotebookEntity

    static var parameterSummary: some ParameterSummary { Summary("\(\.$notebook) defterini aç") }

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.handler?(.open(notebook.id))
        return .result()
    }
}

struct OpenLeafShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: QuickNoteIntent(),
                    phrases: ["\(.applicationName) ile hızlı not al",
                              "\(.applicationName) hızlı not"],
                    shortTitle: "Hızlı not",
                    systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenNotebookIntent(),
                    phrases: ["\(.applicationName) ile \(\.$notebook) defterini aç",
                              "\(.applicationName) defter aç"],
                    shortTitle: "Defteri aç",
                    systemImageName: "book.closed")
    }
}

// MARK: - Widget özeti

enum WidgetSnapshotWriter {
    /// Son değişen dört defteri ortak klasöre yazar ve widget'ı yeniler (yalnızca değiştiyse).
    /// Uygulama kilidi açıksa (`hideTitles`) hiçbir defterin adı yazılmaz; widget hepsini kilitli gösterir.
    @MainActor
    static func write(_ library: Library, hideTitles: Bool) {
        guard let url = WidgetShared.snapshotURL else { return }
        let items = library.notebooks.filter { !$0.trashed }
            .sorted { $0.modified > $1.modified }
            .prefix(4)
            .map { nb in
                let (top, bottom) = nb.cover.colors
                let hidden = nb.locked || hideTitles
                return WidgetSnapshot.Item(id: nb.id, title: hidden ? "" : nb.title, top: top, bottom: bottom,
                                           locked: hidden, pages: nb.pages.count, modified: nb.modified)
            }
        let snapshot = WidgetSnapshot(notebooks: Array(items))
        guard snapshot != WidgetSnapshot.load(), let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.recentKind)
    }
}
