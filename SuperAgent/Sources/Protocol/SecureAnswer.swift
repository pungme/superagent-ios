import CryptoKit
import Foundation

/// A question only a verified answer may settle: may this command have a kept key, may the agent use a
/// saved login. As the Mac sends it (`SecureAsk` in its companion-protocol.ts): names and the exact
/// command, never a key's value or a password.
struct SecureAsk: Codable, Hashable, Sendable {
    var id: String
    /// "key" or "login".
    var what: String
    var title: String
    var command: String
    var note: String
    var says: String
    var agent: String
    var project: String
    var chat: String
    var expiresAt: Int64

    var expires: Date { Date(timeIntervalSince1970: Double(expiresAt) / 1000) }
}

/// The bytes a phone signs, the same as the Mac's secure-answer.ts (Fixtures/secure-answer.json holds
/// both to them). The digest covers everything the card shows, so the signature is for what the
/// person read and for nothing else.
enum SecureAnswer {
    static func digest(_ a: SecureAsk) -> String {
        var h = SHA256()
        h.update(data: Data("superagent-ask-v1".utf8))
        for f in [a.id, a.what, a.title, a.command, a.note, a.says, a.agent, a.project, a.chat, String(a.expiresAt)] {
            let b = Data(f.utf8)
            h.update(data: Data("\(b.count):".utf8))
            h.update(data: b)
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func bytes(machineId: String, deviceId: String, id: String, digest: String, approve: Bool) -> Data {
        Data(["superagent-answer-v1", machineId, deviceId, id, digest, approve ? "allow-once" : "deny"]
            .joined(separator: "\n").utf8)
    }
}

/// Where every request of a conversation stands, from its events.
struct ApprovalStates: Equatable, Sendable {
    struct End: Equatable, Sendable {
        var outcome: ApprovalOutcome
        var again: Bool
        /// Closed while there was still time: nobody let it run out. By the Mac's own clock.
        var withdrawn = false
    }
    var open: Set<String> = []
    var ended: [String: End] = [:]

    init() {}
    init(_ events: [WireEvent]) {
        var until: [String: Double] = [:], closed: [String: Double] = [:]
        for e in events {
            switch e.data {
            case let .approval(id, _, _, _, expiresAt, _, _, _):
                open.insert(id)
                until[id] = expiresAt
            case let .secureAsk(ask, _):
                open.insert(ask.id)
                until[ask.id] = Double(ask.expiresAt)
            case let .approvalEnd(id, outcome, _, again):
                open.remove(id)
                ended[id] = End(outcome: outcome, again: again)
                if outcome == .expired, !again { closed[id] = e.ts }
            default: break
            }
        }
        // Over is over, in whatever order the two arrived.
        open.subtract(ended.keys)
        for (id, at) in closed { if let end = until[id], end > 0, at < end - 2_000 { ended[id]?.withdrawn = true } }
    }
}
