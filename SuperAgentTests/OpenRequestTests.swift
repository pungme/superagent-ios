import Foundation
import Testing
@testable import SuperAgent

/// The request behind "Open to answer" is found wherever it stands in its chat (2026-12-30: 21 events above the end).
@MainActor
struct OpenRequestTests {
    private func ask(_ id: String, minutes: Double = 10, command: String = "kubectl auth can-i --list") -> SecureAsk {
        var a = HarnessApprovals.key(at: Date().timeIntervalSince1970 * 1000, minutes: minutes)
        a.id = id
        a.command = command
        return a
    }
    private func events(_ d: [WireEventData]) -> [WireEvent] {
        d.enumerated().map { WireEvent(chatId: "c", seq: $0.offset + 1, ts: 0, data: $0.element) }
    }
    private let words = WireEventData.assistant(id: "a", text: "The run waits for your yes.")
    private let end = WireEventData.turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil)

    @Test func itIsFoundUnderWhatTheAgentSaidSince() {
        let a = ask("g1")
        #expect(OpenRequest.waiting(in: events([.secureAsk(a, text: ""), end]))?.buried == false)
        let w = OpenRequest.waiting(in: events([.secureAsk(a, text: ""), words, end, words]))
        #expect(w?.ask == a)
        #expect(w?.buried == true)
        #expect(OpenRequest.card("g1", in: events([words, .secureAsk(a, text: ""), words])) == a)
        #expect(OpenRequest.card("g2", in: events([.secureAsk(a, text: "")])) == nil)
    }

    @Test func oneThatIsOverIsNotWaiting() {
        #expect(OpenRequest.waiting(in: events([.secureAsk(ask("g1", minutes: -1), text: ""), words])) == nil)
        #expect(OpenRequest.waiting(in: events([.secureAsk(ask("g1"), text: ""), words, .approvalEnd(id: "g1", outcome: .denied, by: .desktop)])) == nil)
        // An older one still up is the one, under a newer that was answered.
        let w = OpenRequest.waiting(in: events([.secureAsk(ask("g1"), text: ""), .secureAsk(ask("g2"), text: ""), .approvalEnd(id: "g2", outcome: .approved, by: .ios)]))
        #expect(w?.ask.id == "g1")
        #expect(w?.buried == true)
    }

    @Test func shownAgainOnlyForTheVerySameCommand() {
        let old = ask("g1", minutes: -1)
        #expect(OpenRequest.again(old, in: events([.secureAsk(old, text: ""), .secureAsk(ask("g2"), text: "")]))?.id == "g2")
        #expect(OpenRequest.again(old, in: events([.secureAsk(old, text: ""), .secureAsk(ask("g2", command: "kubectl delete ns"), text: "")])) == nil)
        #expect(OpenRequest.again(old, in: events([.secureAsk(old, text: "")])) == nil)
    }

    @Test func theOneThatWasNamedAndNoOther() {
        let a = ask("g1"), b = ask("g2")
        let two = events([.secureAsk(a, text: ""), words, .secureAsk(b, text: "")])
        #expect(OpenRequest.show("g1", in: two) == .sheet(a))
        #expect(OpenRequest.show("g2", in: two) == .here)
        // Over: its own card says so, instead of another request.
        #expect(OpenRequest.show("g1", in: two + events([.approvalEnd(id: "g1", outcome: .denied, by: .desktop)])) == .sheet(a))
        // An ordinary permission above or below a key's card: the chat, as before.
        let plain = WireEventData.approval(id: "p1", toolName: "Bash", preview: "ls", approvalKind: "permission", expiresAt: 0, line: nil, risk: nil)
        #expect(OpenRequest.show("p1", in: events([.secureAsk(a, text: ""), words, plain])) == .here)
        // Not here yet: waited for, nothing else shown meanwhile.
        #expect(OpenRequest.show("g3", in: two) == .wait)
        // An older Mac names none.
        #expect(OpenRequest.show(nil, in: two) == .here)
        #expect(OpenRequest.show(nil, in: events([.secureAsk(a, text: ""), words])) == .sheet(a))
        #expect(OpenRequest.show(nil, in: events([words])) == .wait)
    }

    @Test func whyItCannotBeAnswered() {
        #expect(RequestSheet.settled(nil) == nil)
        #expect(RequestSheet.settled(.init(outcome: .approved, again: false)) == "Already answered: allowed.")
        #expect(RequestSheet.settled(.init(outcome: .denied, again: false)) == "Already answered: not allowed.")
        #expect(RequestToAnswer(chatId: "c", approval: .init(requestId: "key-1", preview: "p", toolName: "mcp__cove-browser__ask_for_key")).isKeyBox)
        #expect(!RequestToAnswer(chatId: "c", ask: ask("gate-1")).isKeyBox)
    }
}
