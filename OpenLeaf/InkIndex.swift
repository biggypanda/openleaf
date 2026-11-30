import Foundation

/// Bir defterin el yazısı arama dizini: sayfa başına mürekkep anahtarı ve Vision'ın o mürekkepten okuduğu metin.
/// Defter klasöründe `ink.json` olarak yalnızca bu cihazda durur (eşitlenmez, yedeğe girmez; gerekirse yeniden üretilir).
struct InkIndex: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var key: String
        var text: String
    }

    /// Sayfa kimliği → son tanınan mürekkep
    private var pages: [String: Entry] = [:]
    /// Sayfa kimliği → sayfanın şu anki mürekkep anahtarı (tanıma sonucu yalnızca buna uyarsa yazılır)
    private var current: [String: String] = [:]

    /// Mürekkep dosyasının kimliği: boyut ve değişiklik anı. Dosyayı okumadan eskiyip eskimediği anlaşılır
    /// (açılışta tüm kütüphaneyi okumak gerekmez). Dosya yoksa ya da boşsa boş metin.
    static func key(size: Int, modified: Date?) -> String {
        guard size > 0 else { return "" }
        return "\(size)-\(modified?.timeIntervalSinceReferenceDate ?? 0)"
    }

    /// Sayfaların şu anki mürekkep anahtarlarıyla dizini günceller; silinen sayfaları atar, aynı mürekkebin metnini
    /// (ör. çoğaltılan sayfa) yeniden kullanır. Yeniden tanınması gereken sayfaları sırayla döner.
    /// Mürekkebi değişen sayfanın eski metni yenisi gelene kadar aranabilir kalır.
    mutating func update(_ list: [(UUID, String)]) -> [UUID] {
        let old = pages
        var byKey: [String: String] = [:]
        for e in old.values where !e.key.isEmpty { byKey[e.key] = e.text }
        var next: [String: Entry] = [:]
        var now: [String: String] = [:]
        var todo: [UUID] = []
        for (id, h) in list {
            let k = id.uuidString
            now[k] = h
            if h.isEmpty {
                next[k] = Entry(key: "", text: "")
            } else if let e = old[k], e.key == h {
                next[k] = e
            } else if let t = byKey[h] {
                next[k] = Entry(key: h, text: t)
            } else {
                if let e = old[k] { next[k] = e }
                todo.append(id)
            }
        }
        pages = next
        current = now
        return todo
    }

    /// Tanıma sonucunu yazar; mürekkep bu arada değiştiyse (anahtar uymuyorsa) yok sayar
    mutating func set(_ page: UUID, key: String, text: String) {
        let k = page.uuidString
        guard current[k] == key else { return }
        pages[k] = Entry(key: key, text: text)
    }

    /// Aranacak metin, sayfa sırasıyla
    func text(order: [UUID]) -> String {
        order.compactMap { pages[$0.uuidString]?.text }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
