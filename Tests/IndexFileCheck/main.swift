// Kütüphane dizini okuma denetimi. Uygulama hedefinde değildir; Mac'te derlenip çalıştırılır:
//
//   swiftc OpenLeaf/IndexFile.swift Tests/IndexFileCheck/main.swift -o "$TMPDIR/dizin-test" && "$TMPDIR/dizin-test"
//
// Biri kalırsa çıkış kodu 1 olur.

import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failed += 1 }
}

/// Basit dizin biçimi: JSON dizisi. Sözlük olmayan öğeler "atlanan kayıt" sayılır.
func decode(_ data: Data) -> (value: [String], skipped: Int)? {
    guard let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
    let names = list.compactMap { ($0 as? [String: String])?["ad"] }
    return (names, list.count - names.count)
}

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("dizin-denetim-\(UUID().uuidString)", isDirectory: true)
try! fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }

var setNumber = 0
func fresh() -> (index: URL, previous: URL) {
    setNumber += 1
    let dir = root.appendingPathComponent("\(setNumber)", isDirectory: true)
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    return (dir.appendingPathComponent("index.json"), dir.appendingPathComponent("index-onceki.json"))
}

func load(_ urls: (index: URL, previous: URL), aside: inout [Data]) -> IndexFile.Outcome<[String]> {
    var kept: [Data] = []
    let outcome = IndexFile.load(index: urls.index, previous: urls.previous, keepAside: { kept.append($0) }, decode: decode)
    aside = kept
    return outcome
}

func names(_ o: IndexFile.Outcome<[String]>) -> [String]? {
    if case .loaded(let v) = o { return v }
    return nil
}

let good = Data(#"[{"ad":"Biyoloji"},{"ad":"Kimya"}]"#.utf8)
let partial = Data(#"[{"ad":"Biyoloji"},42]"#.utf8)
let broken = Data(#"[{"ad":"Biyo"#.utf8)
var aside: [Data] = []

// 1. Yeni kurulum: dizin yok, kopya yok
do {
    let u = fresh()
    let o = load(u, aside: &aside)
    if case .missing = o { check(true, "dizin yok -> missing") } else { check(false, "dizin yok -> missing") }
    check(!fm.fileExists(atPath: u.previous.path), "dizin yokken kopya yazılmaz")
}

// 2. Sağlam dizin: okunur ve kopyası alınır
do {
    let u = fresh()
    try! good.write(to: u.index)
    let o = load(u, aside: &aside)
    check(names(o) == ["Biyoloji", "Kimya"], "sağlam dizin okunur")
    check((try? Data(contentsOf: u.previous)) == good, "sağlam dizinin kopyası yazılır")
    check(aside.isEmpty, "sağlam dizin kenara alınmaz")
}

// 3. Bozuk dizin, sağlam kopya var: kopyadan açılır, bozuk veri kenara alınır
do {
    let u = fresh()
    try! good.write(to: u.previous)
    try! broken.write(to: u.index)
    let o = load(u, aside: &aside)
    check(names(o) == ["Biyoloji", "Kimya"], "bozuk dizin -> son sağlam kopyadan açılır")
    check(aside == [broken], "bozuk dizin kenara alınır")
    check((try? Data(contentsOf: u.previous)) == good, "bozuk dizin sağlam kopyanın üstüne yazılmaz")
}

// 4. Bozuk dizin, kopya yok
do {
    let u = fresh()
    try! broken.write(to: u.index)
    let o = load(u, aside: &aside)
    if case .corrupt = o { check(true, "bozuk dizin, kopya yok -> corrupt") } else { check(false, "bozuk dizin, kopya yok -> corrupt") }
    check(aside == [broken], "kopya yokken de bozuk dizin kenara alınır")
}

// 5. Kısmen çözülen dizin: okunanlar döner, veri kenara alınır, sağlam kopya değişmez
do {
    let u = fresh()
    try! good.write(to: u.previous)
    try! partial.write(to: u.index)
    let o = load(u, aside: &aside)
    check(names(o) == ["Biyoloji"], "kısmen çözülen dizinin okunabilen kayıtları döner")
    check(aside == [partial], "kısmen çözülen dizin kenara alınır")
    check((try? Data(contentsOf: u.previous)) == good, "kısmen çözülen dizin sağlam kopyayı değiştirmez")
}

// 6. Dizin var ama okunamıyor (izin yok): boş kütüphane DEĞİL
do {
    let u = fresh()
    try! good.write(to: u.index)
    try! fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: u.index.path)
    let o = load(u, aside: &aside)
    if case .unreadable = o { check(true, "okunamayan dizin -> unreadable") } else { check(false, "okunamayan dizin -> unreadable") }
    check(!fm.fileExists(atPath: u.previous.path), "okunamayan dizinde kopya yazılmaz")
    try! fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: u.index.path)
    // İzin geri gelince (ör. cihazın kilidi açılınca) yeniden deneme okur
    check(names(load(u, aside: &aside)) == ["Biyoloji", "Kimya"], "izin gelince yeniden deneme okur")
}

// 7. Dizin yerinde bir klasör var: okunamaz, yok sayılmaz
do {
    let u = fresh()
    try! fm.createDirectory(at: u.index, withIntermediateDirectories: true)
    let o = load(u, aside: &aside)
    if case .unreadable = o { check(true, "klasör olan dizin -> unreadable") } else { check(false, "klasör olan dizin -> unreadable") }
}

// 8. Dizin silinmiş, sağlam kopya duruyor: kopyadan açılır
do {
    let u = fresh()
    try! good.write(to: u.previous)
    check(names(load(u, aside: &aside)) == ["Biyoloji", "Kimya"], "dizin yok ama kopya var -> kopyadan açılır")
}

// 9. Hata sınıflandırma
do {
    let missing = root.appendingPathComponent("yok.json")
    do { _ = try Data(contentsOf: missing); check(false, "olmayan dosya okunmamalı") } catch {
        check(IndexFile.isMissing(error), "olmayan dosya hatası 'yok' sayılır")
    }
    check(!IndexFile.isMissing(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)), "izin hatası 'yok' sayılmaz")
    check(!IndexFile.isMissing(NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))), "giriş/çıkış hatası 'yok' sayılmaz")
    let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                          userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))])
    check(IndexFile.isMissing(wrapped), "sarılmış ENOENT 'yok' sayılır")
}

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
