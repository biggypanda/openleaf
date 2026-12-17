import SwiftUI

/// "Gizlilik ve verilerin" penceresi: notların nerede durduğu, nereye gittiği ve OpenLeaf'in neyi görmediği.
/// Buradaki her cümle koda dayanır; davranış değişirse metin de değişmeli.
struct PrivacySheet: View {
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let text: String
    }

    private var items: [Item] {
        [
            Item(symbol: "hand.raised",
                 title: String(localized: "Hiçbir veri toplamıyoruz"),
                 text: String(localized: "OpenLeaf'te reklam, analiz aracı, hesap ya da izleme yok. Ne yazdığını da uygulamayı nasıl kullandığını da bilmiyoruz.")),
            Item(symbol: "ipad",
                 title: String(localized: "Notların bu iPad'de"),
                 text: String(localized: "Defterlerin uygulamanın içinde, bu iPad'de durur. Otomatik yedek ve eşitleme kapalıyken OpenLeaf onları hiçbir yere göndermez. iPad'in kendi iCloud yedeği açıksa iPadOS onları diğer uygulamalarla birlikte yedekler.")),
            Item(symbol: "icloud",
                 title: String(localized: "Yedek ve eşitleme senin hesabında"),
                 text: String(localized: "Otomatik yedek ya da iPad eşitleme açıksa notların yalnızca kendi iCloud hesabına ya da seçtiğin klasöre gider. Biz onlara erişemeyiz.")),
            Item(symbol: "text.magnifyingglass",
                 title: String(localized: "El yazın iPad'de okunur"),
                 text: String(localized: "Arama için el yazın bu iPad'de, internet kullanılmadan tanınır. Okunan metin eşitlenmez ve yedeğe girmez.")),
            Item(symbol: "lock",
                 title: String(localized: "Kilitler"),
                 text: String(localized: "Face ID ve Touch ID verini OpenLeaf hiç görmez; doğrulamayı iPadOS yapar. OpenLeaf PIN'inin kendisi saklanmaz: yalnızca kolayca geri çevrilemeyen bir özeti bu iPad'in anahtar zincirinde durur ve iCloud'a gitmez. Kilit, defteri uygulamanın içinde gizler; dosyaları şifrelemez. Kilitli defterler de yedeğe ve eşitlemeye girer; yedeği bir dosyaya ya da klasöre kaydetmek için önce kilidi açman istenir.")),
            Item(symbol: "server.rack",
                 title: String(localized: "Kendi sunucun"),
                 text: String(localized: "Nextcloud gibi kendi sunucunu kullanıyorsan ve uygulaması Dosyalar'da görünüyorsa, Otomatik yedek > Klasör ile oradaki bir klasörü seçebilirsin. Her sağlayıcı kalıcı erişime izin vermez; çalışmazsa “Yedeği Dosyalar'a kaydet” ile elle yedekle.")),
            Item(symbol: "chevron.left.forwardslash.chevron.right",
                 title: String(localized: "Kontrol edebilirsin"),
                 text: String(localized: "OpenLeaf açık kaynaktır. Buradaki her söz, GitHub'daki kodda herkesin görebileceği biçimde durur.")),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.symbol)
                                .font(.title2)
                                .foregroundStyle(Y.accent)
                                .frame(width: 40)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline).foregroundStyle(Y.ink)
                                Text(item.text).font(.subheadline).foregroundStyle(Y.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Link(destination: URL(string: "https://github.com/biggypanda/openleaf")!) {
                        Label("Kaynak kodunu gör", systemImage: "arrow.up.right.square")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.leading, 56)
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
            .background(Y.surface2)
            .navigationTitle("Gizlilik ve verilerin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
    }
}
