import WidgetKit
import SwiftUI
import AppIntents

@main
struct OpenLeafWidgets: WidgetBundle {
    var body: some Widget {
        RecentNotebooksWidget()
        QuickNoteControl()
    }
}

// MARK: - Son defterler

struct RecentEntry: TimelineEntry {
    var date = Date()
    var notebooks: [WidgetSnapshot.Item]
}

struct RecentProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecentEntry { RecentEntry(notebooks: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (RecentEntry) -> Void) {
        let items = WidgetSnapshot.load()?.notebooks ?? []
        completion(RecentEntry(notebooks: context.isPreview && items.isEmpty ? Self.sample : items))
    }

    /// Uygulama değişiklikte widget'ı kendisi yeniler; burada yeniden sormak gerekmez
    func getTimeline(in context: Context, completion: @escaping (Timeline<RecentEntry>) -> Void) {
        completion(Timeline(entries: [RecentEntry(notebooks: WidgetSnapshot.load()?.notebooks ?? [])], policy: .never))
    }

    private static let sample: [WidgetSnapshot.Item] = [
        .init(id: UUID(), title: String(localized: "Biyoloji"), top: 0x2F5A4E, bottom: 0x203F37, locked: false, pages: 12, modified: Date()),
        .init(id: UUID(), title: String(localized: "Matematik"), top: 0x6B4A33, bottom: 0x4A3122, locked: false, pages: 8, modified: Date()),
        .init(id: UUID(), title: String(localized: "Tarih"), top: 0x8C8B84, bottom: 0x6E6D66, locked: false, pages: 5, modified: Date()),
    ]
}

struct RecentNotebooksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.recentKind, provider: RecentProvider()) { entry in
            RecentView(entry: entry)
                .containerBackground(Color(red: 0.96, green: 0.94, blue: 0.90), for: .widget)
        }
        .configurationDisplayName("Son defterler")
        .description("Son yazdığın defterlere ve hızlı nota tek dokunuşla ulaş.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private let ink = Color(red: 0.16, green: 0.16, blue: 0.14)
private let ink3 = Color(red: 0.45, green: 0.43, blue: 0.39)
private let accent = Color(red: 0.18, green: 0.35, blue: 0.30)

struct RecentView: View {
    var entry: RecentEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemSmall: small
        default: medium
        }
    }

    /// Küçük: son defter ve altta hızlı not
    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let nb = entry.notebooks.first {
                Link(destination: AppRoute.open(nb.id).url) {
                    HStack(spacing: 10) {
                        Cover(item: nb).frame(width: 34, height: 45)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(nb)).font(.system(.subheadline, design: .serif).weight(.semibold))
                                .foregroundStyle(ink).lineLimit(2)
                            Text("\(nb.pages) sayfa").font(.caption2).foregroundStyle(ink3)
                        }
                    }
                }
            } else {
                Text("Henüz defter yok").font(.subheadline).foregroundStyle(ink3)
            }
            Spacer(minLength: 0)
            quickNote
        }
    }

    /// Orta: üç defter yan yana ve hızlı not
    private var medium: some View {
        HStack(alignment: .top, spacing: 12) {
            if entry.notebooks.isEmpty {
                Text("Henüz defter yok").font(.subheadline).foregroundStyle(ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(entry.notebooks.prefix(3)) { nb in
                Link(destination: AppRoute.open(nb.id).url) {
                    VStack(alignment: .leading, spacing: 5) {
                        Cover(item: nb).frame(maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit)
                        Text(title(nb)).font(.caption.weight(.semibold)).foregroundStyle(ink).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            VStack {
                Spacer(minLength: 0)
                quickNote
            }
            .frame(width: 92)
        }
    }

    private var quickNote: some View {
        Link(destination: AppRoute.newNote.url) {
            Label("Hızlı not", systemImage: "square.and.pencil")
                .font(.caption.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(accent, in: Capsule())
        }
    }

    private func title(_ nb: WidgetSnapshot.Item) -> String {
        nb.locked ? String(localized: "Kilitli defter") : nb.title
    }
}

/// Defter kapağı: kapak renkleri, sırt bandı; kilitliyse kilit simgesi
private struct Cover: View {
    var item: WidgetSnapshot.Item

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(hex: item.top), Color(hex: item.bottom)], startPoint: .top, endPoint: .bottom)
            Rectangle().fill(.black.opacity(0.16)).frame(width: 5)
            if item.locked {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                          bottomTrailingRadius: 6, topTrailingRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Kontrol Merkezi

struct QuickNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.biggypanda.openleaf.hizli-not") {
            ControlWidgetButton(action: QuickNoteIntent()) {
                Label("Hızlı not", systemImage: "square.and.pencil")
            }
        }
        .displayName("Hızlı not")
        .description("OpenLeaf'te yeni bir hızlı not açar.")
    }
}
