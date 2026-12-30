import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The key this phone signs its answers with, one per Mac: made in the Secure Enclave, never leaving it,
/// and usable only after Face ID, Touch ID or the passcode, each time. The Mac keeps the public half
/// from the first time it is sent after pairing and refuses another one. Not in the share sheet.
enum ApprovalKey {
    enum Problem: LocalizedError {
        case cancelled, unavailable(String)
        var errorDescription: String? {
            switch self {
            case .cancelled: nil
            case let .unavailable(why): why
            }
        }
    }

    /// A simulator has no Secure Enclave of its own and an agent can work one: it never gets a key.
    static var possible: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        SecureEnclave.isAvailable
        #endif
    }

    /// What the phone asks for before a yes.
    @MainActor static var check: String {
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return "Passcode" }
        return switch ctx.biometryType {
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "Face ID"
        }
    }

    /// The public key for this Mac (x9.63, base64), made the first time. Asks for nothing.
    static func publicKey(machineId: String) -> String? {
        guard possible, LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
        switch read(machineId) {
        case .found(let blob):
            // One that will not open now is still the one the Mac knows: never made anew over it.
            return (try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob))?.publicKey.x963Representation.base64EncodedString()
        case .failed: return nil // locked, say: the next connection asks again
        case .none: break
        }
        guard let access = access(), let k = try? SecureEnclave.P256.Signing.PrivateKey(accessControl: access),
              write(machineId, k.dataRepresentation) else { return nil }
        return k.publicKey.x963Representation.base64EncodedString()
    }

    /// Ask who is holding the phone, then sign. Always asks: a fresh context has nothing to reuse.
    static func sign(_ bytes: Data, machineId: String, reason: String) async throws -> String {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        ctx.touchIDAuthenticationAllowableReuseDuration = 0
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            throw Problem.unavailable("Set a passcode on this device to answer here. Until then, answer on your Mac.")
        }
        guard possible, let access = access(), case .found(let blob) = read(machineId) else {
            throw Problem.unavailable("This device cannot sign an answer. Answer on your Mac.")
        }
        do {
            guard try await ctx.evaluateAccessControl(access, operation: .useKeySign, localizedReason: reason) else {
                throw Problem.cancelled
            }
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob, authenticationContext: ctx)
            return try key.signature(for: bytes).derRepresentation.base64EncodedString()
        } catch let e as LAError where e.code == .userCancel {
            throw Problem.cancelled
        } catch let e as LAError where [.systemCancel, .appCancel].contains(e.code) {
            // Not the person's doing (a call came in, the screen changed): said, or the button seems to do nothing.
            throw Problem.unavailable("The check was interrupted, so nothing was allowed. Try again.")
        }
    }

    private static func access() -> SecAccessControl? {
        SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                        [.privateKeyUsage, .userPresence], nil)
    }

    // The Enclave's own wrapped form of the key: of no use on another device, or without the check. Kept
    // out of the app group, so no extension can even ask with it.
    private static func query(_ machineId: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.superagent.approval-key",
         kSecAttrAccount as String: machineId,
         kSecUseDataProtectionKeychain as String: true]
    }

    enum Kept: Equatable { case found(Data), none, failed }

    /// Only "there is no such item" means there is none. A locked device answers otherwise, and a key made then would
    /// take the place of the one the Mac trusts (review, 2026-12-27).
    static func kept(_ status: OSStatus, _ out: Data?) -> Kept {
        switch status {
        case errSecSuccess: out.map(Kept.found) ?? .failed
        case errSecItemNotFound: .none
        default: .failed
        }
    }

    private static func read(_ machineId: String) -> Kept {
        var q = query(machineId)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return kept(status, out as? Data)
    }

    /// Adds, and never replaces: one that is there already makes this fail.
    private static func write(_ machineId: String, _ blob: Data) -> Bool {
        var q = query(machineId)
        q[kSecValueData as String] = blob
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
