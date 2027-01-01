import Foundation
import Testing
@testable import SuperAgent

/// The decision above the message box of the Conductor's chat (2027-01-01: two waited, the chat beside the list said nothing).
@MainActor
struct DecisionBarTests {
    private func agent(_ n: Int, _ title: String = "Landing pictures") -> WireConductorSession {
        WireConductorSession(chatId: "c\(n)", title: title, ticket: n, summary: "", status: "needs-you", updatedAt: Double(n))
    }
    private func command(_ n: Int, main: Bool? = nil, risk: String? = nil) -> WireDecisions.Item {
        .init(id: "a:g\(n)", chatId: main == true ? "main" : "c\(n)", title: main == true ? "The Conductor" : "Landing pictures", ticket: main == true ? nil : n, main: main,
              approval: .init(requestId: "g\(n)", preview: "git push", line: "Wants to run: git push", risk: risk, toolName: "Bash"), updatedAt: Double(n))
    }
    private func question(_ n: Int, _ words: String) -> WireDecisions.Item {
        .init(id: "q:\(n)", chatId: "c\(n)", title: "Landing pictures", ticket: n,
              ask: .init(question: words, options: [.init(label: "Yes"), .init(label: "No")]), askAt: Double(n), updatedAt: Double(n))
    }
    private func state(_ items: [WireDecisions.Item]?) -> WireConductorState {
        var st = WireConductorState(chatId: "main", routing: "auto", sessions: [agent(1), agent(2), agent(3)])
        st.decisions = items.map { WireDecisions(open: $0) }
        return st
    }

    @Test func oneSaysWhoAndWhat() throws {
        let l = try #require(DecisionBar.Line(state([question(1, "Publish the pictures now?")])))
        #expect(l.heading == "Needs your decision" && l.button == "Decide")
        #expect(l.ref == "#1" && l.title == "Landing pictures" && l.words == "Publish the pictures now?" && l.risk == nil)
    }

    @Test func severalAreCountedAndTheFirstInLineIsNamed() throws {
        let st = state([question(1, "Publish the pictures now?"), command(2, risk: "pushes")])
        let l = try #require(DecisionBar.Line(st))
        #expect(l.heading == "2 need your decision" && l.button == "One by one")
        #expect(l.chatId == "c2" && l.words == "Wants to run: git push" && l.risk == "pushes", "what an agent stands still for comes first")
        // The button opens on the one the card names, with every one in the round.
        let r = try #require(RequestToAnswer(in: WireWorkspace(id: "w1", name: "superagent", path: "/p", kind: "app", status: .idle), open: Decision.open(st), at: l.chatId))
        #expect(r.requestId == "g2" && r.open.count == 2)
    }

    /// The keyboard up on a short screen: one line, which still says how many wait, to the eye and to VoiceOver.
    @Test func theOneLineCardSaysHowManyWait() throws {
        let one = try #require(DecisionBar.Line(state([question(1, "Publish the pictures now?")])))
        #expect(one.slimCount == nil && one.spoken.hasPrefix("Needs your decision. "))
        let two = try #require(DecisionBar.Line(state([question(1, "Publish the pictures now?"), command(2)])))
        #expect(two.slimCount == "2 ·" && two.words == "Wants to run: git push" && two.spoken.hasPrefix("2 need your decision. "))
    }

    @Test func theConductorsOwnAloneStandsInItsChatAlready() throws {
        #expect(DecisionBar.Line(state([command(4, main: true)])) == nil)
        let l = try #require(DecisionBar.Line(state([command(0, main: true), command(3)])))
        #expect(l.chatId == "c3" && l.count == 2)
    }

    @Test func goneWhenNothingWaitsAndNotForAnOlderMac() {
        #expect(DecisionBar.Line(nil) == nil)
        #expect(DecisionBar.Line(state([])) == nil)
        var old = state(nil)
        old.sessions[0].approval = .init(requestId: "g1", preview: "ls", toolName: "Bash")
        #expect(DecisionBar.Line(old) == nil)
    }

    /// One poll: the card asks only when the list beside it has gone quiet, and never shows another project's.
    @Test func theListsPollServesBoth() {
        let feed = ConductorFeed(), now = Date()
        #expect(feed.isQuiet(for: "w1", now: now))
        feed.note(state([command(1)]), for: "w1", at: now)
        #expect(!feed.isQuiet(for: "w1", now: now + 4) && feed.isQuiet(for: "w1", now: now + 8))
        #expect(feed.state(for: "w1") != nil && feed.state(for: "w2") == nil && feed.isQuiet(for: "w2", now: now))
        // Nothing new is still an answer.
        feed.note(feed.state, for: "w1", at: now + 8)
        #expect(!feed.isQuiet(for: "w1", now: now + 10))
    }
}
