import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failed += 1 }
}

let a = UUID(), b = UUID(), c = UUID()
let t0 = Date(timeIntervalSinceReferenceDate: 1000.25)
let h1 = InkIndex.key(size: 120, modified: t0), h2 = InkIndex.key(size: 120, modified: t0.addingTimeInterval(0.5))

check(InkIndex.key(size: 0, modified: t0) == "", "missing or empty ink has empty key")
check(h1 != h2, "key changes when the file is rewritten")
check(h1 != InkIndex.key(size: 121, modified: t0), "key changes with size")
check(InkIndex.key(size: 120, modified: t0) == h1, "key is stable")

var idx = InkIndex()
var todo = idx.update([(a, h1), (b, "")])
check(todo == [a], "new inked page needs recognition, empty page does not")
idx.set(a, key: h1, text: "Mitochondria")
check(idx.text(order: [a, b]) == "Mitochondria", "text joins recognized pages")

todo = idx.update([(a, h1), (b, "")])
check(todo.isEmpty, "unchanged pages are not recognized again")

// Page b gets the same ink as a (duplicated page): text reused, no recognition
todo = idx.update([(a, h1), (b, h1)])
check(todo.isEmpty, "identical ink reuses existing text")
check(idx.text(order: [a, b]) == "Mitochondria\nMitochondria", "reused text indexed for both pages")

// Page a changes: needs recognition; old text stays until replaced
todo = idx.update([(a, h2), (b, h1)])
check(todo == [a], "changed ink needs recognition")
check(idx.text(order: [a, b]).contains("Mitochondria"), "old text kept until new text arrives")
idx.set(a, key: h2, text: "Ribosome")
check(idx.text(order: [a, b]) == "Ribosome\nMitochondria", "new text replaces old")

// Page b deleted, c added empty
todo = idx.update([(a, h2), (c, "")])
check(todo.isEmpty, "removed page needs nothing")
check(idx.text(order: [a, c]) == "Ribosome", "removed page text dropped")

// set for a page whose ink changed since recognition started is ignored
_ = idx.update([(a, h1)])
idx.set(a, key: h2, text: "stale")
check(idx.text(order: [a]) != "stale", "stale recognition result ignored")

// Codable roundtrip
let data = try! JSONEncoder().encode(idx)
let back = try! JSONDecoder().decode(InkIndex.self, from: data)
check(back == idx, "json roundtrip")

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
