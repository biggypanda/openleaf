// OpenLeaf PIN'inin özet ve deneme sınırı mantığının denetimi. Mac'te derlenip çalıştırılır:
//
//   swiftc OpenLeaf/PinCode.swift Tests/PinCheck/main.swift -o /tmp/pin-check && /tmp/pin-check

import Foundation

var failures = 0

func check(_ name: String, _ ok: Bool) {
    if ok { print("GEÇTİ  \(name)") } else { failures += 1; print("KALDI  \(name)") }
}

// Biçim: yalnızca 6 rakam
check("6 rakam geçerli", PinCode.isValid("012345"))
check("5 rakam geçersiz", !PinCode.isValid("12345"))
check("7 rakam geçersiz", !PinCode.isValid("1234567"))
check("harf geçersiz", !PinCode.isValid("12a456"))
check("Arapça rakam geçersiz", !PinCode.isValid("١٢٣٤٥٦"))

// Özet: doğru PIN eşleşir, yanlışı eşleşmez, aynı PIN iki kez farklı tuzla özetlenir
let h = PinHash.make("482913")
check("doğru PIN eşleşir", h.matches("482913"))
check("yanlış PIN eşleşmez", !h.matches("482914"))
check("boş PIN eşleşmez", !h.matches(""))
let h2 = PinHash.make("482913")
check("tuz her seferinde farklı", h.salt != h2.salt && h.hash != h2.hash)
check("özet PIN'i düz tutmaz", !String(decoding: h.hash, as: UTF8.self).contains("482913"))
check("en az 100 bin tur", h.rounds >= 100_000)
// Kayıt JSON'a yazılıp okunabilir (Keychain'de böyle durur)
let data = try! JSONEncoder().encode(h)
let back = try! JSONDecoder().decode(PinHash.self, from: data)
check("JSON gidiş-dönüş eşleşir", back.matches("482913") && !back.matches("000000"))

// Deneme sınırı: 4 yanlışa kadar bekleme yok, sonra 30 sn, 1 dk, 5 dk, 15 dk
let t0 = Date(timeIntervalSince1970: 1_000_000)
var a = PinAttempts()
for _ in 0..<4 { a.recordFailure(now: t0) }
check("4 yanlışta bekleme yok", a.wait(now: t0) == 0)
a.recordFailure(now: t0)
check("5. yanlışta 30 sn", a.wait(now: t0) == 30)
check("süre geçince bekleme biter", a.wait(now: t0.addingTimeInterval(31)) == 0)
a.recordFailure(now: t0)
check("6. yanlışta 60 sn", a.wait(now: t0) == 60)
a.recordFailure(now: t0)
check("7. yanlışta 5 dk", a.wait(now: t0) == 300)
a.recordFailure(now: t0)
check("8. yanlışta 15 dk", a.wait(now: t0) == 900)
a.recordFailure(now: t0)
check("sonrakiler de 15 dk", a.wait(now: t0) == 900)
// Saat geri alınırsa bekleme uzamaz ama kısalmaz da: bitiş anına göre en çok gecikme kadar
check("saat geri alınınca en çok 15 dk", a.wait(now: t0.addingTimeInterval(-10_000)) == 900)
a.reset()
check("doğru PIN sonrası sıfırlanır", a.fails == 0 && a.wait(now: t0) == 0)
// Kalıcı kayıt: JSON gidiş-dönüş
var b = PinAttempts(); for _ in 0..<5 { b.recordFailure(now: t0) }
let bb = try! JSONDecoder().decode(PinAttempts.self, from: JSONEncoder().encode(b))
check("deneme durumu kaydedilir", bb.fails == 5 && bb.wait(now: t0) == 30)

print(failures == 0 ? "\nHepsi geçti" : "\n\(failures) denetim kaldı")
exit(failures == 0 ? 0 : 1)
