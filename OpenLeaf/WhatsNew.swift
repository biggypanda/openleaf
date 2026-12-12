import SwiftUI

/// Güncelleyen kullanıcıya bir kez gösterilen "Yenilikler" penceresi.
/// Yeni sürümde yeni özellik tanıtılacaksa `version` ile `items` değiştirilir; aynı sürüm bir daha gösterilmez.
/// Yeni kuranlar bunu görmez: onlara ilk açılış tanıtımı çıkar.
struct WhatsNew: View {
    /// Bu pencerenin tanıttığı sürüm (uygulama sürümüyle aynı olmak zorunda değil; yamada değişmez)
    static let version = "1.1.5"

    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let text: String
    }

    private var items: [Item] {
        [
            Item(symbol: "widget.small",
                 title: String(localized: "Widget ve Kontrol Merkezi"),
                 text: String(localized: "Son defterlerini ana ekrandan aç. Kontrol Merkezi'nden ya da Kısayollar'dan tek dokunuşla hızlı not başlat.")),
            Item(symbol: "text.viewfinder",
                 title: String(localized: "El yazısını metin olarak kopyala"),
                 text: String(localized: "Paylaş menüsünden sayfadaki yazıyı metne çevirip kopyala. iPadOS 27'de kementle seçtiğin kısmı da.")),
            Item(symbol: "doc.text.below.ecg",
                 title: String(localized: "Kendi şablonların"),
                 text: String(localized: "Bir PDF sayfasını ya da görseli şablon yap. Diğer seçeneklerden kâğıdı bütün deftere uygula.")),
            Item(symbol: "list.bullet.indent",
                 title: String(localized: "PDF içindekiler"),
                 text: String(localized: "Sayfa görünümünde PDF'in içindekiler tablosu var. Bir başlığa dokun, o sayfaya git.")),
            Item(symbol: "link",
                 title: String(localized: "PDF bağlantıları çalışır"),
                 text: String(localized: "Bağlantıya parmakla dokun: sayfa bağlantısı o sayfaya gider, web bağlantısı sorup açılır.")),
            Item(symbol: "arrow.uturn.backward",
                 title: String(localized: "İki parmakla geri al"),
                 text: String(localized: "İki parmakla dokun geri alsın, üç parmakla yinelesin. Yakınlaştırırken yüzde görünür.")),
            Item(symbol: "paintbrush.pointed",
                 title: String(localized: "Keçeli ve pastel boya"),
                 text: String(localized: "İki yeni kalem türü. Her defter son kullandığın kalemi hatırlar.")),
            Item(symbol: "calendar",
                 title: String(localized: "Bugünün tarihi"),
                 text: String(localized: "Resim menüsünden sayfaya tek dokunuşla bugünün tarihini ekle.")),
            Item(symbol: "hand.raised",
                 title: String(localized: "Gizlilik ve verilerin"),
                 text: String(localized: "Notlarının nerede durduğunu ve son yedeğin ne zaman alındığını yedek menüsünde gör.")),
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
