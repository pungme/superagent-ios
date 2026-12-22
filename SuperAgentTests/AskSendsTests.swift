import Testing
import Foundation
@testable import SuperAgent

/// One answer to one question, whatever the link does (AskSends). The Mac here is played frame by
/// frame; the rules it follows are the real one's (main/ask-ledger.ts): a claim is taken once, and
/// a chat's own question is claimed first and sent as a message after.
@MainActor
struct AskSendsTests {
    private let ask = AskChoices(question: "Ship the hero tonight?", multiple: false,
                                 options: [.init(label: "Ship it"), .init(label: "Wait")])

    final class Mac {
        var log: [(id: String, method: String, text: String?, localId: String?)] = []
        func count(_ m: String) -> Int { log.filter { $0.method == m }.count }
        func last(_ m: String) -> String { log.last { $0.method == m }?.id ?? "none" }
    }

    private func make(connected: Bool = true) async -> (Connection, Mac) {
        let c = Connection(machine: PairedMachine(id: "ask-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        let mac = Mac()
        c.frameHook = { frame in
            guard case let .req(id, method, params) = frame, case let .object(o)? = params else { return }
            func s(_ k: String) -> String? { if case let .string(v)? = o[k] { v } else { nil } }
            mac.log.append((id, method, s("text"), s("localId")))
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.6", protocolVersion: 1, remoteControl: nil, conductor: 14),
                                  tree: [], chats: []))
        if !connected { c._dropForTests() }
        await tick()
        mac.log.removeAll()
        return (c, mac)
    }
    private func tick() async { try? await Task.sleep(for: .milliseconds(40)) }
    private func ok(_ c: Connection, _ id: String, _ json: String = "{}") async {
        c._applyForTests(.res(id: id, result: .success(Data(json.utf8)))); await tick()
    }
    private func no(_ c: Connection, _ id: String, _ code: String, _ why: String = "no") async {
        c._applyForTests(.res(id: id, result: .failure(RpcError(code: code, message: why)))); await tick()
    }
    @discardableResult private func tap(_ c: Connection, _ label: String = "Ship it", card: Bool = false) async -> Bool {
        let took = c.answerAsk(chatId: "c", choices: ask, picked: [label], askedAt: card ? nil : 1000,
                               route: card ? .card : .chat(messageId: "a1", quote: ask.question, model: nil, mode: nil))
        await tick()
        return took
    }
    private func state(_ c: Connection, askedAt: Double? = 1000) -> AskHold.State? {
        c.askHolds(chatId: "c").hold(ask, askedAt: askedAt)?.state
    }

    @Test func aSlowMacHoldsTheQuestionAndASecondTapSendsNothing() async {
        let (c, mac) = await make()
        #expect(await tap(c))
        #expect(state(c) == .sending)
        #expect(await tap(c, "Wait") == false)
        #expect(await tap(c) == false)
        #expect(mac.count("asks.answer") == 1)
        await ok(c, mac.last("asks.answer"), #"{"route":"self"}"#)
        #expect(state(c) == .sending)
        #expect(await tap(c, "Wait") == false)
        await ok(c, mac.last("chat.send"))
        #expect(state(c) == .sent)
        #expect(await tap(c, "Wait") == false)
        #expect(mac.count("chat.send") == 1)
        #expect(mac.count("asks.answer") == 1)
        // The very same question asked again later is a new one.
        #expect(state(c, askedAt: Date().timeIntervalSince1970 * 1000 + 60_000) == nil)
    }

    @Test func whileTheMacIsAwayItWaitsAndGoesOnce() async {
        let (c, mac) = await make(connected: false)
        #expect(await tap(c))
        #expect(state(c) == .waiting)
        #expect(await tap(c, "Wait") == false)
        #expect(mac.log.isEmpty)
        c._connectForTests(); await tick()
        #expect(mac.count("asks.answer") == 1)
        await ok(c, mac.last("asks.answer"), #"{"route":"agent"}"#)
        #expect(state(c) == .sent)
        #expect(mac.count("chat.send") == 0)
    }

    /// The link drops after the Mac took the claim and before it said so.
    @Test func aDroppedClaimIsLookedUpNotSentTwice() async {
        let (c, mac) = await make()
        await tap(c)
        c._dropForTests(); await tick()
        #expect(state(c) == .waiting)
        c._connectForTests(); await tick()
        #expect(mac.count("asks.answer") == 1)
        await ok(c, mac.last("asks.views"), #"{"views":[{"state":"answered","choice":["Ship it"],"via":"phone"}]}"#)
        #expect(mac.count("asks.answer") == 1)
        #expect(mac.log.filter { $0.method == "chat.send" }.map(\.text) == ["Ship it"])
    }

    @Test func aDroppedClaimTheMacNeverSawGoesAgain() async {
        let (c, mac) = await make()
        await tap(c, card: true)
        c._dropForTests(); await tick()
        c._connectForTests(); await tick()
        #expect(mac.count("conductor.send") == 1)
        await ok(c, mac.last("asks.views"), #"{"views":[{"state":"open"}]}"#)
        #expect(mac.count("conductor.send") == 2)
        await ok(c, mac.last("conductor.send"))
        #expect(state(c, askedAt: nil) == .sent)
    }

    /// A card's answer that arrived, its reply lost: asking the Mac again is all that happens.
    @Test func aCardAnswerThatArrivedIsNotSentAgain() async {
        let (c, mac) = await make()
        await tap(c, card: true)
        c._dropForTests(); await tick()
        c._connectForTests(); await tick()
        await ok(c, mac.last("asks.views"), #"{"views":[{"state":"answered","choice":["Ship it"],"via":"phone"}]}"#)
        #expect(mac.count("conductor.send") == 1)
        #expect(state(c, askedAt: nil) == .sent)
    }

    @Test func aRefusalSaysSoAndAnotherOptionMayGo() async {
        let (c, mac) = await make()
        await tap(c, card: true)
        await no(c, mac.last("conductor.send"), "unavailable", "could not send")
        #expect(state(c) == .failed("could not send", canChange: true))
        #expect(await tap(c, "Wait", card: true))
        #expect(state(c) == .sending)
        await ok(c, mac.last("conductor.send"))
        #expect(mac.log.filter { $0.method == "conductor.send" }.map(\.text) == ["Ship it", "Wait"])
    }

    /// No answer on a live link: it may have arrived, so only the same answer can go, after a look.
    @Test func aTimeoutAllowsOnlyTheSameAnswerAfterALook() async {
        let (c, mac) = await make()
        await tap(c, card: true)
        await no(c, mac.last("conductor.send"), "timeout", "the Mac did not answer")
        #expect(state(c) == .failed("the Mac did not answer", canChange: false))
        #expect(await tap(c, "Wait", card: true) == false)
        c.retryAsk(chatId: "c", choices: ask); c.retryAsk(chatId: "c", choices: ask); await tick()
        #expect(mac.count("asks.views") == 1)
        #expect(mac.count("conductor.send") == 1)
    }

    @Test func aMessageThatFailedGoesAgainUnderItsOwnId() async {
        let (c, mac) = await make()
        await tap(c)
        await ok(c, mac.last("asks.answer"), #"{"route":"self"}"#)
        await no(c, mac.last("chat.send"), "timeout", "the Mac did not answer")
        #expect(state(c) == .failed("the Mac did not answer", canChange: false))
        c.retryAsk(chatId: "c", choices: ask); await tick()
        #expect(state(c) == .sending)
        let ids = mac.log.filter { $0.method == "chat.send" }.map(\.localId)
        #expect(ids.count == 2 && ids[0] == ids[1])
        #expect(mac.count("asks.answer") == 1)
        // Discarded instead: open again, and the next pick is not refused as "already answered".
        await no(c, mac.last("chat.send"), "timeout")
        c.discard(chatId: "c", id: ids[0]!)
        #expect(state(c) == .open)
        #expect(await tap(c, "Wait"))
        #expect(mac.count("asks.answer") == 1)
        #expect(mac.log.last?.text == "Wait")
    }

    @Test func answeredElsewhereSendsNothing() async {
        let (c, mac) = await make()
        await tap(c)
        await no(c, mac.last("asks.answer"), "gone")
        #expect(state(c) == .elsewhere)
        #expect(await tap(c, "Wait") == false)
        #expect(mac.count("chat.send") == 0)
    }

    /// Main's relayed copy, while the agent's card is sending.
    @Test func theRelayedCopyIsHeldWithTheCard() {
        let relayed = AskChoices(question: "#167 Design review: Ship the hero tonight?", multiple: false, options: ask.options)
        let holds = AskHolds(linked: [.init(question: ask.question, labels: ["Ship it", "Wait"], hold: AskHold(picked: ["Wait"], state: .sending))])
        #expect(holds.hold(relayed)?.picked == ["Wait"])
        #expect(holds.hold(AskChoices(question: "Another question entirely?", multiple: false, options: ask.options)) == nil)
    }

    @Test func whatTheQuestionDraws() {
        func shown(_ s: AskHold.State, said: Set<String>? = nil, mac: Set<String>? = nil) -> AskShown {
            AskShown(said: said, mac: mac, hold: AskHold(picked: ["Ship it"], state: s))
        }
        #expect(shown(.sending).done == ["Ship it"])
        #expect(shown(.waiting).note == "Sends when your Mac is back")
        #expect(shown(.failed("no", canChange: true)).done == nil)
        #expect(shown(.failed("no", canChange: false)).done == ["Ship it"])
        // The Mac counts a claim as answered; the message never went, so the failure shows.
        #expect(shown(.failed("no", canChange: false), mac: ["Ship it"]).failure?.answer == "Ship it")
        #expect(shown(.open, mac: ["Ship it"]).done == nil)
        // What the conversation itself says always wins.
        #expect(shown(.failed("no", canChange: true), said: ["Wait"]) == AskShown(said: ["Wait"]))
    }
}
