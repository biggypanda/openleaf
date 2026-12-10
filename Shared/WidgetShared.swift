import Foundation
import AppIntents

// Uygulama ve widget eklentisinin ikisine de derlenen ortak parçalar.

enum WidgetShared {
    /// Uygulamanın widget'a yazdığı küçük özetin durduğu ortak klasör
    static let appGroup = "group.io.github.biggypanda.openleaf"
    static let recentKind = "OpenLeafRecent"
    static var snapshotURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widget.json")
    }
}

/// Widget'ta gösterilen son defterler. Yalnızca başlık, kapak renkleri ve sayfa sayısı; içerik yok.
/// Kilitli defterin başlığı da yazılmaz.
struct WidgetSnapshot: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var id: UUID
        var title: String
        var top: UInt32
        var bottom: UInt32
        var locked: Bool
        var pages: Int
        var modified: Date
    }
    var notebooks: [Item]

    static func load() -> WidgetSnapshot? {
        guard let url = WidgetShared.snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

/// Uygulamanın açılacağı yer: widget bağlantıları, Kontrol Merkezi ve Kısayollar buradan geçer
enum AppRoute: Equatable {
    case newNote
    case open(UUID)

    private static let scheme = "openleaf"

    var url: URL {
        switch self {
        case .newNote: URL(string: "\(Self.scheme)://hizli-not")!
        case .open(let id): URL(string: "\(Self.scheme)://defter/\(id.uuidString)")!
        }
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        switch url.host() {
        case "hizli-not": self = .newNote
        case "defter":
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            self = .open(id)
        default: return nil
        }
    }
}

/// Uygulamanın içinde çalışan niyetlerin teslim edildiği yer; uygulama açılışta `handler`'ı kurar.
/// Widget eklentisinde boş kalır (orada niyet uygulamayı açar, işi uygulama yapar).
@MainActor
enum IntentInbox {
    static var handler: ((AppRoute) -> Void)?
}

/// Yeni bir hızlı not açar (Kısayollar, Siri, Kontrol Merkezi, Eylem düğmesi)
struct QuickNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Hızlı not"
    static let description = IntentDescription("OpenLeaf'te yeni bir hızlı not açar.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.handler?(.newNote)
        return .result()
    }
}
