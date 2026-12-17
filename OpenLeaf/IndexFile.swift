import Foundation

/// Kütüphane dizinini (index.json) okur ve son sağlam kopyasını tutar.
///
/// Yalnızca Foundation'a bağlıdır; Mac'te denetlenir:
///
///     swiftc OpenLeaf/IndexFile.swift Tests/IndexFileCheck/main.swift -o "$TMPDIR/dizin-test" && "$TMPDIR/dizin-test"
///
/// Kural: "dosya yok" ile "dosya var ama okunamıyor" ayrı tutulur. İkincisinde (ör. iPad açıldıktan sonra kilidi
/// henüz açılmadan arka planda başlatılan uygulama, okuma hatası) kütüphane boş sayılıp üstüne yazılmamalıdır.
enum IndexFile {
    enum Outcome<Value> {
        /// Dizin hiç yok (yeni kurulum ya da eski sürümden geçiş)
        case missing
        /// Okundu. Dizin bozuksa son sağlam kopyadan gelir.
        case loaded(Value)
        /// Dizin bozuk ve sağlam kopya da yok
        case corrupt
        /// Dosya var ama şu an okunamıyor: hiçbir şey yazılmamalı, sonra yeniden denenmeli
        case unreadable
    }

    /// Okuma ve çözme. `decode` nil dönerse veri hiç çözülemedi; `skipped` > 0 ise bazı kayıtlar atlandı.
    /// `keepAside` bozuk ya da eksik çözülen veriyi kenara kopyalar (sonraki kayıt üstüne yazsa da kaybolmasın).
    /// Dizin tam çözülürse `previous` adresine kopyası yazılır: sonraki açılışta dizin bozuksa ondan açılır.
    static func load<Value>(index: URL, previous: URL,
                            keepAside: (Data) -> Void,
                            decode: (Data) -> (value: Value, skipped: Int)?) -> Outcome<Value> {
        let data: Data
        do {
            data = try Data(contentsOf: index)
        } catch {
            guard isMissing(error) else { return .unreadable }
            // Dizin silinmiş ama son sağlam kopyası duruyor: ondan aç
            if let backup = intact(previous, decode) { return .loaded(backup) }
            return .missing
        }
        guard let decoded = decode(data) else {
            keepAside(data)
            if let backup = intact(previous, decode) { return .loaded(backup) }
            return .corrupt
        }
        if decoded.skipped > 0 {
            // Eksik çözüldü: sağlam kopyayı bununla değiştirme
            keepAside(data)
        } else {
            try? data.write(to: previous, options: .atomic)
        }
        return .loaded(decoded.value)
    }

    /// Hata "böyle bir dosya yok" mu? İzin, kilitli cihaz ya da giriş/çıkış hataları `false` döner.
    static func isMissing(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError {
            return true
        }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOENT) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isMissing(underlying) }
        return false
    }

    private static func intact<Value>(_ url: URL, _ decode: (Data) -> (value: Value, skipped: Int)?) -> Value? {
        guard let data = try? Data(contentsOf: url), let decoded = decode(data), decoded.skipped == 0 else { return nil }
        return decoded.value
    }
}
