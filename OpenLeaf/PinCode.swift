import Foundation
import CommonCrypto
import Security

/// OpenLeaf PIN'inin biçimi. Uygulama kilidini ve kilitli defterleri iPad parolası yerine açar.
enum PinCode {
    static let length = 6

    /// Yalnızca 6 ASCII rakam (başka yazı sistemlerinin rakamları tuş takımında yok)
    static func isValid(_ pin: String) -> Bool {
        pin.count == length && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// PIN'in tuzlu PBKDF2-SHA256 özeti. PIN'in kendisi hiçbir yerde saklanmaz.
struct PinHash: Codable, Equatable {
    var salt: Data
    var hash: Data
    var rounds: UInt32

    static let defaultRounds: UInt32 = 200_000

    static func make(_ pin: String, rounds: UInt32 = defaultRounds) -> PinHash {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        if status != errSecSuccess { salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }) }
        return PinHash(salt: salt, hash: derive(pin, salt: salt, rounds: rounds), rounds: rounds)
    }

    func matches(_ pin: String) -> Bool {
        let other = Self.derive(pin, salt: salt, rounds: rounds)
        guard other.count == hash.count else { return false }
        // Sabit süreli karşılaştırma
        return zip(other, hash).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func derive(_ pin: String, salt: Data, rounds: UInt32) -> Data {
        let password = Array(pin.utf8)
        var out = Data(count: 32)
        out.withUnsafeMutableBytes { outPtr in
            salt.withUnsafeBytes { saltPtr in
                _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                         password.map { CChar(bitPattern: $0) }, password.count,
                                         saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                                         outPtr.bindMemory(to: UInt8.self).baseAddress, 32)
            }
        }
        return out
    }
}

/// Art arda yanlış PIN denemelerini sınırlar: 4 yanlışa kadar serbest, sonra 30 sn, 1 dk, 5 dk, 15 dk bekletir.
struct PinAttempts: Codable, Equatable {
    private(set) var fails = 0
    /// Yeniden denenebilecek an
    private(set) var until: Date?
    /// Bekleme başladığındaki gecikme; saat geri alınırsa bekleme bundan uzun olmasın
    private(set) var delay: TimeInterval = 0

    static func delay(afterFails n: Int) -> TimeInterval {
        switch n {
        case ..<5: 0
        case 5: 30
        case 6: 60
        case 7: 300
        default: 900
        }
    }

    mutating func recordFailure(now: Date = Date()) {
        fails += 1
        delay = Self.delay(afterFails: fails)
        until = delay > 0 ? now.addingTimeInterval(delay) : nil
    }

    mutating func reset() {
        fails = 0
        until = nil
        delay = 0
    }

    /// Kaç saniye daha beklenmeli (0 ise denenebilir)
    func wait(now: Date = Date()) -> TimeInterval {
        guard let until else { return 0 }
        return min(max(0, until.timeIntervalSince(now)), delay).rounded(.up)
    }
}
