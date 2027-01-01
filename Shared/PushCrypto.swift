import CryptoKit
import Foundation
import UserNotifications

// End-to-end encrypted push. Mirrors superagent-desktop/app/src/main/companion/push-crypto.ts.
//
//   key_push = HKDF-SHA256(k, salt = machineId, info = "sa-push")
//   blob     = base64( nonce(12, random) ‖ ciphertext ‖ tag(16) )   AES-256-GCM
//   AAD      = machineId ‖ "push"
//
// The Mac sends APNs a neutral alert ("Superagent" / "An agent needs you"),
// `mutable-content: 1`, and `sa: {v: 1, e: blob}`. The Notification Service
// Extension opens the blob with the pairing secret and puts the real title,
// body and routing ids in place; on any failure the neutral alert stays.
// Plain-text pushes from an older Mac carry `sa.kind` and no `e`, and pass
// through untouched.

/// What a sealed push holds: what the phone shows, and what it routes on.
struct PushContent: Codable, Equatable, Sendable {
    var title: String
    var subtitle: String?
    var body: String
    var category: String
    var threadId: String
    var interruption: String
    var kind: String
    var chatId: String?
    var workspaceId: String?
    var approvalId: String?
    /// One question with its options, answered from the notification (Shared/AskActions.swift).
    /// Absent from older Macs and from every push that is not exactly one question.
    var ask: PushAsk?
}

enum PushCrypto {
    static let info = Data("sa-push".utf8)

    static func key(secret: Data, machineId: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data(machineId.utf8),
                               info: info, outputByteCount: 32)
    }

    /// Opens one blob with one Mac's key; nil if it is not that Mac's, or tampered with.
    static func open(blob: String, secret: Data, machineId: String) -> PushContent? {
        guard let data = Data(base64Encoded: blob), data.count >= 12 + 16,
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key(secret: secret, machineId: machineId),
                                            authenticating: Data((machineId + "push").utf8))
        else { return nil }
        // The Mac pads with trailing spaces; JSON ignores them.
        return try? JSONDecoder().decode(PushContent.self, from: plain)
    }

    /// The sealed blob of a push, if it is an encrypted one.
    static func blob(in userInfo: [AnyHashable: Any]) -> String? {
        guard let sa = userInfo["sa"] as? [String: Any], let e = sa["e"] as? String else { return nil }
        return e
    }

    /// Tries every paired Mac (a phone has a few at most): the one whose key
    /// authenticates the blob is the sender.
    static func open(userInfo: [AnyHashable: Any],
                     machines: [(id: String, secret: Data)]) -> (machineId: String, content: PushContent)? {
        guard let blob = blob(in: userInfo) else { return nil }
        for m in machines {
            if let c = open(blob: blob, secret: m.secret, machineId: m.id) { return (m.id, c) }
        }
        return nil
    }

    /// The `sa` dictionary as an unencrypted push carries it, so a tap routes
    /// the same way whichever kind arrived.
    static func routing(_ c: PushContent, machineId: String) -> [String: Any] {
        var sa: [String: Any] = ["kind": c.kind, "machineId": machineId]
        if let v = c.chatId { sa["chatId"] = v }
        if let v = c.workspaceId { sa["workspaceId"] = v }
        if let v = c.approvalId { sa["approvalId"] = v }
        if let a = c.ask {
            var d: [String: Any] = ["question": a.question, "options": a.options]
            if let at = a.at { d["at"] = at }
            sa["ask"] = d
        }
        return sa
    }

    /// Puts the real notification in place of the neutral one. Keeps the
    /// rest of userInfo (aps) so the system and the app see a normal push.
    static func apply(_ c: PushContent, machineId: String, to content: UNMutableNotificationContent) {
        content.title = c.title
        content.subtitle = c.subtitle ?? ""
        content.body = c.body
        // A question's own buttons (registered by the extension before it shows): only for a
        // question the Mac sent with its options; anything else keeps the Mac's category.
        content.categoryIdentifier = c.category == "ASK" ? (c.ask.map(AskActions.categoryId) ?? "DONE") : c.category
        content.threadIdentifier = c.threadId
        content.interruptionLevel = c.interruption == "time-sensitive" ? .timeSensitive : .active
        var info = content.userInfo
        info["sa"] = routing(c, machineId: machineId)
        content.userInfo = info
    }

    /// The extension's whole job, minus the system calls: decrypt with the
    /// paired Macs and rewrite, or leave the neutral alert exactly as it came.
    /// Returns whether it decrypted.
    @discardableResult
    static func process(_ content: UNMutableNotificationContent,
                        machines: () -> [(id: String, secret: Data)]) -> Bool {
        // Plain pushes (an older Mac) are already readable: touch nothing,
        // and don't read the Keychain for them.
        guard blob(in: content.userInfo) != nil else { return false }
        guard let (id, c) = open(userInfo: content.userInfo, machines: machines()) else { return false }
        apply(c, machineId: id, to: content)
        return true
    }
}
