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

/// Where every request of a conversation stands, from its events. A Mac up to 2.1.37 counts its requests from `gate-1`
/// again after each start, and the chat keeps the old ones: an id alone is not a request, its place in the chat is
/// (`seq`). `open` and `ended` are about the newest request of an id.
struct ApprovalStates: Equatable, Sendable {
    struct End: Equatable, Sendable {
        var outcome: ApprovalOutcome
        var again: Bool
        /// Closed while there was still time: nobody let it run out. By the Mac's own clock.
        var withdrawn = false
    }
    var open: Set<String> = []
    var ended: [String: End] = [:]
    /// Where the newest request of each id stands.
    private var newest: [String: Int] = [:]
    /// How the ones before it ended.
    private var past: [Int: End] = [:]

    /// This very request, not a later one that got its id.
    func isNewest(_ id: String, _ seq: Int) -> Bool { newest[id].map { $0 == seq } ?? true }
    func waits(_ id: String, _ seq: Int) -> Bool { open.contains(id) && isNewest(id, seq) }
    func end(_ id: String, _ seq: Int) -> End? { isNewest(id, seq) ? ended[id] : past[seq] }

    init() {}
    init(_ events: [WireEvent]) {
        var until: [String: Double] = [:]
        /// Ends whose request has not come (yet): judged by time when one does.
        var early: [String: (end: End, at: Double)] = [:]
        func closed(_ end: End, at: Double, until: Double) -> End {
            var end = end
            end.withdrawn = end.outcome == .expired && !end.again && until > 0 && at < until - 2_000
            return end
        }
        func asked(_ id: String, _ e: WireEvent, until time: Double) {
            if let before = newest[id] {
                // Nobody answers the older one any more: the Mac that asked it has started anew.
                past[before] = ended[id].map { End(outcome: $0.outcome, again: false, withdrawn: $0.withdrawn) }
                    ?? End(outcome: .expired, again: false, withdrawn: true)
            }
            newest[id] = e.seq
            until[id] = time
            if let known = early.removeValue(forKey: id), known.at >= e.ts {
                ended[id] = closed(known.end, at: known.at, until: time)
                open.remove(id)
            } else {
                ended[id] = nil
                open.insert(id)
            }
        }
        for e in events {
            switch e.data {
            case let .approval(id, _, _, _, expiresAt, _, _, _): asked(id, e, until: expiresAt)
            case let .secureAsk(ask, _): asked(ask.id, e, until: Double(ask.expiresAt))
            case let .approvalEnd(id, outcome, _, again):
                let end = End(outcome: outcome, again: again)
                if newest[id] == nil { early[id] = (end, e.ts) }
                ended[id] = closed(end, at: e.ts, until: until[id] ?? 0)
                open.remove(id)
            default: break
            }
        }
    }
}
