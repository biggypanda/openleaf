import SwiftUI

/// Güncelleyen kullanıcıya bir kez gösterilen "Yenilikler" penceresi.
/// Yeni sürümde yeni özellik tanıtılacaksa `version` ile `items` değiştirilir; aynı sürüm bir daha gösterilmez.
/// Yeni kuranlar bunu görmez: onlara ilk açılış tanıtımı çıkar.
struct WhatsNew: View {
    /// Bu pencerenin tanıttığı sürüm (uygulama sürümüyle aynı olmak zorunda değil; yamada değişmez)
    static let version = "1.1.4"

    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let text: String
    }

    private var items: [Item] {
        [
            Item(symbol: "arrow.triangle.2.circlepath.icloud",
                 title: String(localized: "iPad'ler arasında eşitle"),
                 text: String(localized: "Defterlerin iCloud ile iPad'lerinde aynı kalır. Menüden açabilirsin.")),
            Item(symbol: "text.magnifyingglass",
                 title: String(localized: "El yazısında ara"),
                 text: String(localized: "Arama artık elle yazdıklarını da bulur. Yazı iPad'de okunur, hiçbir yere gönderilmez.")),
            Item(symbol: "lock.doc",
                 title: String(localized: "Defter kilidi"),
                 text: String(localized: "Tek bir defteri Face ID, Touch ID ya da iPad parolasıyla kilitle.")),
            Item(symbol: "circle.grid.3x3",
                 title: String(localized: "OpenLeaf PIN"),
                 text: String(localized: "İstersen kilitler iPad parolası yerine yalnızca sana ait 6 haneli bir PIN ile açılır.")),
            Item(symbol: "arrow.up.arrow.down",
                 title: String(localized: "Dikey sayfa geçişi"),
                 text: String(localized: "Sayfaları yukarı aşağı kaydırarak çevir. Defterin ⋯ menüsünden açılır.")),
            Item(symbol: "squareshape.split.3x3",
                 title: String(localized: "Seyès şablonu"),
                 text: String(localized: "Fransız okul defterlerindeki büyük ızgaralı sayfa.")),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    Text("OpenLeaf'te yenilikler")
                        .font(Y.serif(.title, .semibold))
                        .foregroundStyle(Y.ink)
                        .multilineTextAlignment(.center)
                        .padding(.top, 44)
                        .padding(.bottom, 32)
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(items) { item in
                            HStack(alignment: .top, spacing: 16) {
                                Image(systemName: item.symbol)
                                    .font(.title2)
                                    .foregroundStyle(Y.accent)
                                    .frame(width: 40)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.headline)
                                        .foregroundStyle(Y.ink)
                                    Text(item.text)
                                        .font(.body)
                                        .foregroundStyle(Y.ink2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: 460, alignment: .leading)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
            }

            VStack(spacing: 6) {
                Button { dismiss() } label: {
                    Text("Devam")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Y.accent, in: Capsule())
                        .foregroundStyle(Y.accentInk)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 22)
        }
        .tint(Y.accent)
        .background(Y.surface)
    }
}
