import CryptoKit
import Foundation

// The phone's half of the same-Wi-Fi handshake. Mirrors superagent-desktop
// app/src/main/companion/direct-crypto.ts, which says why each step is there.
//
//   phone → Mac   e(32) ‖ HMAC(helloKey, "sa-direct-1 phone" ‖ machineId ‖ e ‖ step)
//   step          floor(unix seconds / 300), 8 bytes big-endian; not sent
//   Mac → phone   f(32) ‖ HMAC(confirm, "sa-direct-1 mac" ‖ t)
//   both          t = SHA-256("sa-direct-1" ‖ machineId ‖ e ‖ f)
//                 m2p ‖ p2m ‖ confirm = HKDF(X25519(e, f) ‖ psk, salt = t)

/// The handshake version this app speaks; a Mac offering another one is reached through the relay.
let directVersion = 1
private let label = "sa-direct-1"

struct DirectHandshake: Sendable {
    static let bytes = 64
    private let psk: Data
    private let helloKey: SymmetricKey
    private let machineId: String
    private let own: Curve25519.KeyAgreement.PrivateKey
    /// What the phone says first.
    let hello: Data

    init(secret: Data, machineId: String, own: Curve25519.KeyAgreement.PrivateKey = .init(), now: Date = .now) {
        self.machineId = machineId
        self.own = own
        let ikm = SymmetricKey(data: secret), salt = Data(machineId.utf8)
        psk = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("\(label)-psk".utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }
        helloKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("\(label)-hello".utf8), outputByteCount: 32)
        let e = own.publicKey.rawRepresentation
        // The Mac takes this message once, and only near this time: a recording of it is no use.
        let step = withUnsafeBytes(of: UInt64(max(0, now.timeIntervalSince1970) / 300).bigEndian) { Data($0) }
        hello = e + Data(HMAC<SHA256>.authenticationCode(for: Data("\(label) phone\(machineId)".utf8) + e + step, using: helloKey))
    }

    /// This connection's keys, or nil when whoever answered is not our Mac.
    func finish(_ answer: Data) -> DeviceKeys? {
        guard answer.count == Self.bytes else { return nil }
        let answer = Data(answer) // from index 0
        let f = answer.prefix(32), tag = answer.suffix(32)
        guard let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: f),
              let shared = try? own.sharedSecretFromKeyAgreement(with: theirs) else { return nil }
        let t = Data(SHA256.hash(data: Data((label + machineId).utf8) + own.publicKey.rawRepresentation + f))
        let okm = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: shared.withUnsafeBytes { Data($0) } + psk),
                                         salt: t, info: Data("\(label)-keys".utf8), outputByteCount: 96)
            .withUnsafeBytes { Data($0) }
        guard HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: Data("\(label) mac".utf8) + t,
                                                     using: SymmetricKey(data: okm.suffix(32))) else { return nil }
        return DeviceKeys(m2p: SymmetricKey(data: okm.prefix(32)), p2m: SymmetricKey(data: okm.dropFirst(32).prefix(32)))
    }
}
