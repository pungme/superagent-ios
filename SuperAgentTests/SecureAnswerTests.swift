import CryptoKit
import Foundation
import Testing
@testable import SuperAgent

/// What this phone signs is byte for byte what the Mac checks (Fixtures/secure-answer.json, written by
/// the desktop's secure-answer.test.ts), and what each side does with one that is older.
struct SecureAnswerTests {
    private struct Vector: Decodable {
        var machineId, deviceId, digest, allowText, publicKey, signature: String
        var ask: SecureAsk
    }
    private final class Token {}
    private func vector() throws -> Vector {
        let b = Bundle(for: Token.self)
        let url = try #require(b.url(forResource: "secure-answer", withExtension: "json", subdirectory: "Fixtures")
            ?? b.url(forResource: "secure-answer", withExtension: "json"))
        return try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
    }

    @Test func theMacsVectorComesOutTheSame() throws {
        let v = try vector()
        #expect(SecureAnswer.digest(v.ask) == v.digest)
        let bytes = SecureAnswer.bytes(machineId: v.machineId, deviceId: v.deviceId, id: v.ask.id, digest: v.digest, approve: true)
        #expect(String(decoding: bytes, as: UTF8.self) == v.allowText)
        let key = try P256.Signing.PublicKey(x963Representation: Data(base64Encoded: v.publicKey)!)
        let sig = try P256.Signing.ECDSASignature(derRepresentation: Data(base64Encoded: v.signature)!)
        #expect(key.isValidSignature(sig, for: bytes))
        let no = SecureAnswer.bytes(machineId: v.machineId, deviceId: v.deviceId, id: v.ask.id, digest: v.digest, approve: false)
        #expect(!key.isValidSignature(sig, for: no))
    }

    @Test func everythingOnTheCardIsInTheDigest() throws {
        let a = try vector().ask
        let was = SecureAnswer.digest(a)
        for (n, change) in ([{ $0.id += "x" }, { $0.what = "login" }, { $0.title += " " }, { $0.command += "\n" }, { $0.note += "." },
                             { $0.says += "." }, { $0.agent += "x" }, { $0.project += "x" }, { $0.chat += "x" }, { $0.expiresAt += 1 }]
                            as [(inout SecureAsk) -> Void]).enumerated() {
            var b = a
            change(&b)
            #expect(SecureAnswer.digest(b) != was, "field \(n)")
        }
        // A character moved from one field to the next is another card.
        var c = a
        c.agent = a.agent + "p"; c.project = String(a.project.dropFirst())
        #expect(SecureAnswer.digest(c) != was)
    }

    private func event(_ json: String) throws -> WireEventData { try JSONDecoder().decode(WireEventData.self, from: Data(json.utf8)) }

    @Test func anOlderMacsNoticeStaysANotice() throws {
        guard case let .notice(t) = try event(#"{"kind":"notice","text":"Use of a key: answer on your Mac"}"#) else { Issue.record("notice"); return }
        #expect(t == "Use of a key: answer on your Mac")
        // A card from a Mac that says less, or something else: no half card with buttons.
        guard case .notice = try event(#"{"kind":"notice","text":"x","ask":{"id":"gate-1","what":"key"}}"#) else { Issue.record("half"); return }
    }

    @Test func aCardAndItsEndRoundTrip() throws {
        let ask = try vector().ask
        let d = WireEventData.secureAsk(ask, text: "Use of a key: answer on your Mac")
        let back = try JSONDecoder().decode(WireEventData.self, from: JSONEncoder().encode(d))
        #expect(back == d && back.kind == "notice")
        guard case let .approval(_, _, _, _, _, line, risk, _) = try event(#"{"kind":"approval","id":"g","toolName":"Bash","preview":"git push -f","approvalKind":"permission","expiresAt":1,"line":"Wants to run: git push -f","risk":"force push"}"#)
        else { Issue.record("approval"); return }
        #expect(line == "Wants to run: git push -f" && risk == "force push")
        guard case let .approvalEnd(_, outcome, _, again) = try event(#"{"kind":"approval_end","id":"g","outcome":"expired","by":"desktop","again":true}"#)
        else { Issue.record("end"); return }
        #expect(outcome == .expired && again)
    }

    @Test func aCardStopsWaitingWhenItEnds() throws {
        let ask = try vector().ask
        func e(_ n: Int, _ d: WireEventData) -> WireEvent { WireEvent(chatId: "c", seq: n, ts: 0, data: d) }
        let open = ApprovalStates([e(1, .secureAsk(ask, text: ""))])
        #expect(open.open == [ask.id])
        let over = ApprovalStates([e(1, .secureAsk(ask, text: "")), e(2, .approvalEnd(id: ask.id, outcome: .expired, by: .desktop, again: true))])
        #expect(over.open.isEmpty && over.ended[ask.id] == .init(outcome: .expired, again: true))
    }

    @Test @MainActor func anOlderMacIsNeverSentAnAnswerForAKey() async throws {
        let c = Connection(machine: PairedMachine(id: "m-old", name: "Old Mac", relay: "ws://127.0.0.1:1", deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: Date()))
        let ask = try vector().ask
        await #expect(throws: RpcError.self) { try await c.answerSecure(ask, approve: true) }
        await #expect(throws: RpcError.self) { try await c.answerSecure(ask, approve: false) }
    }

    @Test func allowForThisTurnOnlyOnTheInjectionCheck() {
        #expect(ApprovalCard.offersTurn(kind: "guardrail", toolName: "Bash"))
        #expect(!ApprovalCard.offersTurn(kind: "permission", toolName: "Bash"))
        for t in ["computer_use", "run_with_key", "sign_in", "ask_for_key"] {
            #expect(!ApprovalCard.offersTurn(kind: "guardrail", toolName: "mcp__cove-browser__\(t)"), "\(t)")
        }
    }

    /// Work an Apple Watch message started: the Mac says why it asks and takes each yes for one command.
    @Test func aWatchCardHasItsReasonAndNoYesForTheTurn() throws {
        let d = try event(#"{"kind":"approval","id":"g","toolName":"Bash","preview":"git push origin main","approvalKind":"guardrail","expiresAt":1,"why":"A message from your Apple Watch started this work."}"#)
        guard case let .approval(_, tool, _, kind, _, _, _, why) = d else { Issue.record("approval"); return }
        #expect(why == "A message from your Apple Watch started this work.")
        #expect(!ApprovalCard.offersTurn(kind: kind, toolName: tool, why: why))
        #expect(try JSONDecoder().decode(WireEventData.self, from: JSONEncoder().encode(d)) == d)
    }

    @Test func keysAndLoginsOpenTheChatFromAConductorCard() {
        for t in ["run_with_key", "sign_in", "ask_for_key"] {
            #expect(AgentApproval.opensChat(.init(requestId: "r", preview: "p", toolName: "mcp__cove-browser__\(t)")))
        }
        #expect(AgentApproval.opensChat(.init(requestId: "r", preview: "p", openOnly: true)))
        #expect(!AgentApproval.opensChat(.init(requestId: "r", preview: "p", toolName: "Bash")))
    }

    @Test func linesAreCountedNotCut() {
        #expect(CommandBox.lineCount("a\nb\n\nc", perLine: 40) == 4)
        #expect(CommandBox.lineCount(String(repeating: "x", count: 81), perLine: 40) == 3)
    }
}
