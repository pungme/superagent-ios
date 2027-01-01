import Testing
import Foundation
@testable import SuperAgent

/// The Conductor's chat on the phone (2026-11-30, builds 227/228): replies gone after coming back,
/// a sent message landing above the reply being written, and sends that never got an answer.
@MainActor
struct ConductorTranscriptTests {
    private func connection() -> Connection {
        Connection(machine: PairedMachine(id: "m-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                          deviceId: "d", secret: Data(repeating: 1, count: 32),
                                          token: "t", pairedAt: .now))
    }
    private func ev(_ seq: Int, _ data: WireEventData, ts: Double? = nil) -> WireEvent {
        WireEvent(chatId: "cm", seq: seq, ts: ts ?? Double(seq) * 1000, data: data)
    }
    private func user(_ id: String, _ text: String, from: Origin = .ios) -> WireEventData {
        .user(id: id, text: text, images: [], from: from, replyTo: nil)
    }
    private let end = WireEventData.turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil)
    private let session = WireEventData.session(claudeSessionId: "s", model: nil, commands: [], models: [])

    // MARK: Decoding

    /// The Mac's Conductor wrote its own lines without an id. The frame used to fail to decode and
    /// was dropped, so the phone never got past it.
    @Test func anAssistantLineWithoutAnIdStillArrives() throws {
        let json = #"{"t":"event","event":{"chatId":"cm","seq":2417,"ts":1,"data":{"kind":"assistant","text":"Cleaned up the folders of 6 finished agents."}}}"#
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        guard case .event(let e) = frame, case let .assistant(_, text) = e.data else { Issue.record("not an assistant event"); return }
        #expect(e.seq == 2417)
        #expect(text.hasPrefix("Cleaned up"))
    }

    /// An event this build cannot read keeps its place instead of losing the frame.
    @Test func anUnreadableEventKeepsItsPlace() throws {
        let json = #"{"t":"event","event":{"chatId":"cm","seq":9,"ts":1,"data":{"kind":"tool","detail":"no id or name"}}}"#
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        guard case .event(let e) = frame else { Issue.record("frame lost"); return }
        #expect(e.seq == 9)
        #expect(e.data == .unknown(kind: "tool"))
    }

    // MARK: A hole the Mac cannot fill

    /// The Mac's log can have a number its catch-up never sends (its memory skipped a line written
    /// straight to the database). Asked again, it sends the same gap: the phone takes it and goes on,
    /// so the replies after it show and your sent message is confirmed by its echo.
    @Test func aGapTheMacCannotFillIsJumpedAndTheRepliesShow() async throws {
        Connection.gapPatience = 0.15
        defer { Connection.gapPatience = 2 }
        let c = connection()
        c.subscribe(chatId: "cm")
        for i in 1...5 { c._applyForTests(.event(ev(i, .assistant(id: "a\(i)", text: "\(i)")))) }
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.transcripts["cm"]?.lastSeq == 5)
        // The catch-up from 5: 6 never comes.
        let replay: () -> Void = {
            c._applyForTests(.event(ev(7, self.user("Li-1", "Status?"))))
            c._applyForTests(.event(ev(8, .assistant(id: "a8", text: "All six agents are working."))))
            c._applyForTests(.event(ev(9, self.end)))
        }
        replay()
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.transcripts["cm"]?.lastSeq == 5)
        // The phone asks once more after its patience; the same answer comes back and is taken.
        try await Task.sleep(for: .milliseconds(200))
        replay()
        try await Task.sleep(for: .milliseconds(60))
        let t = try #require(c.transcripts["cm"])
        #expect(t.lastSeq == 9)
        #expect(t.events.map(\.seq) == [1, 2, 3, 4, 5, 7, 8, 9])
        // And what follows lands as usual.
        c._applyForTests(.event(ev(10, .notice(text: "heartbeat"))))
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.transcripts["cm"]?.lastSeq == 10)
    }

    @Test func aGapIsNotJumpedBeforeTheMacHadTimeToAnswer() async throws {
        Connection.gapPatience = 5
        defer { Connection.gapPatience = 2 }
        let c = connection()
        c.subscribe(chatId: "cm")
        c._applyForTests(.event(ev(1, user("u", "go"))))
        try await Task.sleep(for: .milliseconds(60))
        for _ in 0..<3 {
            c._applyForTests(.event(ev(3, .assistant(id: "a", text: "x"))))
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(c.transcripts["cm"]?.lastSeq == 1)
        // The missing one arrives: everything runs on.
        c._applyForTests(.event(ev(2, .assistant(id: "a2", text: "y"))))
        c._applyForTests(.event(ev(3, .assistant(id: "a3", text: "z"))))
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.transcripts["cm"]?.events.map(\.seq) == [1, 2, 3])
    }

    /// With a hole held, a repeat of an older event is recognised (it used to read as a cleared
    /// chat and wipe the copy: replies gone), and the missing one, if it ever comes, slots in.
    @Test func aHeldHoleKeepsRepeatsAndTakesTheMissingOne() {
        var t = Transcript()
        for i in 1...5 { _ = t.apply(ev(i, .assistant(id: "a\(i)", text: "\(i)"))) }
        let jumped = t.jumpGap(ev(8, .assistant(id: "a8", text: "8")))
        #expect(jumped)
        _ = t.apply(ev(9, .assistant(id: "a9", text: "9")))
        #expect(t.holds(ev(3, .assistant(id: "a3", text: "3"))))
        #expect(t.holds(ev(9, .assistant(id: "a9", text: "9"))))
        #expect(!t.holds(ev(6, .assistant(id: "a6", text: "6"))))
        let filled = t.fillHole(ev(6, .assistant(id: "a6", text: "6")))
        #expect(filled)
        #expect(t.events.map(\.seq) == [1, 2, 3, 4, 5, 6, 8, 9])
        #expect(t.holds(ev(6, .assistant(id: "a6", text: "6"))))
        let again = t.fillHole(ev(6, .assistant(id: "a6", text: "6")))
        #expect(!again)
    }

    // MARK: Conversation order

    /// The real shape (Conductor log seq 2405-2412): your message logged while the Conductor was
    /// still finishing the previous answer. It shows after that answer, not above it.
    @Test func aMessageSentMidTurnShowsAfterTheAnswerBeingWritten() {
        let events = [
            ev(1, user("Li-a", "The needs u should show clearly")),
            ev(2, session),
            ev(3, .tool(id: "t1", name: "mcp__cove-browser__conductor_send_to_session", detail: "Adding to your task", task: nil)),
            ev(4, .toolResult(toolId: "t1", ok: true, summary: "Sent to #168.", images: [])),
            ev(5, user("Li-b", "Please fix the ios and push to testflight please")),
            ev(6, .assistant(id: "m1", text: "Agreed, a \"Needs you\" that opens onto nothing is broken.")),
            ev(7, end),
            ev(8, session),
            ev(9, .assistant(id: "m2", text: "On it. The iPhone app gets all the fixes.")),
            ev(10, end),
        ]
        let o = ConversationOrder.arrange(events)
        #expect(o.events.map(\.seq) == [1, 2, 3, 4, 6, 7, 5, 8, 9, 10])
        #expect(o.queued.isEmpty)
        let turns = TurnBuilder.build(o.events)
        #expect(turns.count == 2)
        // Each turn: the message, then the answer to it.
        #expect(turns[1].items.first?.id == "cm#5")
        #expect(turns[1].items.last?.id == "cm#9")
    }

    /// General in HOBBY, 2026-12-08: one turn that ran for an hour, nine messages sent into it, no
    /// turn_end. Every one used to sink under all of the agent's answers. Each stays where the Mac
    /// logged it: the agent acted on it right after (a result, a tool), and its answer follows.
    @Test func aBurstSentIntoALongTurnStaysWhereItWasSent() {
        let events = [
            ev(1, user("Li-0", "build the quiz")),
            ev(2, session),
            ev(3, .assistant(id: "a1", text: "Now the result screen.")),
            ev(4, user("Li-1", "Also option to translate please")),
            ev(5, user("Li-2", "On device")),
            ev(6, .tool(id: "t1", name: "Bash", detail: "build", task: nil)),
            ev(7, .toolResult(toolId: "t1", ok: true, summary: "ok", images: [])),
            ev(8, .assistant(id: "a2", text: "Wiring translation in.")),
            ev(9, .tool(id: "t2", name: "Bash", detail: "run", task: nil)),
            ev(10, user("Li-3", "Make it nice simple and good")),
            ev(11, .toolResult(toolId: "t2", ok: true, summary: "ok", images: [])),
            ev(12, .assistant(id: "a3", text: "Polishing the home screen.")),
            ev(13, user("Li-4", "Once done push to my iPhone Duo")),
            ev(14, .toolResult(toolId: "t3", ok: true, summary: "ok", images: [])),
            ev(15, .assistant(id: "a4", text: "Understood: installing on the Duo.")),
            ev(16, .tool(id: "t4", name: "Bash", detail: "install", task: nil)),
        ]
        let o = ConversationOrder.arrange(events)
        #expect(o.events.map(\.seq) == Array(1...16))
        #expect(o.queued.isEmpty)
        // And the answer to each message comes after it, not above the burst.
        let turns = TurnBuilder.build(o.events)
        let last = turns.last!
        #expect(last.items.first?.id == "cm#13")
        #expect(last.items.contains { $0.id == "cm#15" })
    }

    /// Messages sent one after another into the end of a turn keep the order they were sent in.
    @Test func aQueuedBurstKeepsItsOrderWhenTheTurnEnds() {
        let events = [
            ev(1, user("u0", "go")), ev(2, session),
            ev(3, .tool(id: "t", name: "Read", detail: "a", task: nil)),
            ev(4, .toolResult(toolId: "t", ok: true, summary: "", images: [])),
            ev(5, .assistant(id: "m", text: "Almost done.")),
            ev(6, user("Li-a", "first")), ev(7, user("Li-b", "second")), ev(8, user("Li-c", "third")),
            ev(9, .assistant(id: "m2", text: "Done.")), ev(10, end),
            ev(11, session), ev(12, .assistant(id: "r", text: "Answering all three.")), ev(13, end),
        ]
        let o = ConversationOrder.arrange(events)
        #expect(o.events.map(\.seq) == [1, 2, 3, 4, 5, 9, 10, 6, 7, 8, 11, 12, 13])
        let turns = TurnBuilder.build(o.events)
        #expect(turns.last?.items.last?.id == "cm#12")
    }

    /// Typed on the phone, then the Mac's echo, then the reply: the unconfirmed copy is below
    /// everything until the echo retires it, and the reply (later in the log) lands under the echo.
    @Test func theOutboxCopyIsRetiredByTheEchoAndTheReplyFollowsIt() {
        var t = Transcript()
        _ = t.apply(ev(1, user("u0", "go")))
        _ = t.apply(ev(2, session))
        _ = t.apply(ev(3, .assistant(id: "a", text: "Working.")))
        t.outbox.append(Outgoing(id: "Li-x", chatId: "cm", text: "and also this", images: [], ts: 5_000,
                                 model: nil, mode: nil, replyTo: nil))
        #expect(t.outbox.count == 1)
        _ = t.apply(ev(4, user("Li-x", "and also this")))
        #expect(t.outbox.isEmpty)
        _ = t.apply(ev(5, .tool(id: "t", name: "Bash", detail: "x", task: nil)))
        _ = t.apply(ev(6, .assistant(id: "a2", text: "Taking that in.")))
        let order = ConversationOrder.arrange(t.events).all.map(\.seq)
        #expect(order == [1, 2, 3, 4, 5, 6])
    }

    /// Still being written: the message waits under the streaming reply, and nothing is reordered
    /// when the reply then finishes (it was below it all along).
    @Test func aMessageSentWhileTheReplyStreamsWaitsUnderIt() {
        var events = [
            ev(1, user("Li-a", "status?")),
            ev(2, session),
            ev(3, .tool(id: "t1", name: "Read", detail: "a", task: nil)),
            ev(4, user("Li-b", "also check #170")),
        ]
        var o = ConversationOrder.arrange(events)
        #expect(o.events.map(\.seq) == [1, 2, 3])
        #expect(o.queued.map(\.seq) == [4])
        events += [ev(5, .assistant(id: "m", text: "All working.")), ev(6, end)]
        o = ConversationOrder.arrange(events)
        #expect(o.events.map(\.seq) == [1, 2, 3, 5, 6, 4])
        #expect(o.queued.isEmpty)
    }

    /// The phone's clock minutes off the Mac's changes nothing: the order is by number only.
    @Test func aPhoneClockMinutesOffChangesNothing() {
        for skew in [-300_000.0, 0, 300_000] {
            let events = [
                ev(1, user("u1", "first"), ts: 10_000),
                ev(2, .assistant(id: "m1", text: "working"), ts: 11_000),
                ev(3, user("Li-x", "sent from the phone"), ts: 12_000 + skew),
                ev(4, .assistant(id: "m2", text: "first done"), ts: 13_000),
                ev(5, end, ts: 13_500),
                ev(6, .assistant(id: "m3", text: "answer to the phone"), ts: 14_000),
                ev(7, end, ts: 15_000),
            ]
            #expect(ConversationOrder.arrange(events).events.map(\.seq) == [1, 2, 4, 5, 3, 6, 7])
        }
    }

    /// Quiet chats and stopped agents hold nothing back; a message to a dead turn is released by
    /// the next run starting.
    @Test func nothingIsHeldWhenTheAgentIsNotAnswering() {
        let quiet = [ev(1, user("u1", "hi")), ev(2, .assistant(id: "m", text: "hello")), ev(3, end), ev(4, user("u2", "again"))]
        #expect(ConversationOrder.arrange(quiet).events.map(\.seq) == [1, 2, 3, 4])
        let crashed = [ev(1, user("u1", "go")), ev(2, .tool(id: "t", name: "Bash", detail: "x", task: nil)),
                       ev(3, .notice(text: "The agent stopped.")), ev(4, user("u2", "again")), ev(5, session),
                       ev(6, .assistant(id: "m", text: "back")), ev(7, end)]
        let o = ConversationOrder.arrange(crashed)
        #expect(o.events.map(\.seq) == [1, 2, 3, 4, 5, 6, 7])
        #expect(o.queued.isEmpty)
    }

    // MARK: Sending: exactly once, with a state that says where it is

    private func sends(_ c: Connection) -> () -> [(id: String, localId: String)] {
        var log: [(String, String)] = []
        c.frameHook = { frame in
            if case let .req(id, method, params) = frame, method == "chat.send",
               case let .object(o)? = params, case let .string(l)? = o["localId"] { log.append((id, l)) }
        }
        return { log.map { (id: $0.0, localId: $0.1) } }
    }
    private func status(_ c: Connection) -> Outgoing.Status? { c.transcripts["cm"]?.outbox.first?.status }

    /// Sent while the socket is reconnecting: it waits ("Waiting for the Mac") and goes once the
    /// link is back, once.
    @Test func aSendWhileReconnectingGoesOnceWhenTheLinkIsBack() async throws {
        let c = connection()
        let log = sends(c)
        c.subscribe(chatId: "cm")
        c.sendMessage(chatId: "cm", text: "Status?")
        try await Task.sleep(for: .milliseconds(30))
        #expect(status(c) == .queued)
        #expect(log().isEmpty)
        c._connectForTests()
        try await Task.sleep(for: .milliseconds(30))
        #expect(log().count == 1)
        #expect(status(c) == .sending)
        c._applyForTests(.res(id: log()[0].id, result: .success(Data("{}".utf8))))
        try await Task.sleep(for: .milliseconds(30))
        #expect(status(c) == .sent)
        // The echo retires the bubble: the conversation's own copy takes its place.
        let localId = log()[0].localId
        c._applyForTests(.event(ev(1, user(localId, "Status?"))))
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.transcripts["cm"]?.outbox.isEmpty == true)
        #expect(log().count == 1)
    }

    /// The link drops mid-send: no half-minute "Sending", no dead "Not delivered". It is queued
    /// again and resent under the same id when the link is back (the Mac takes a repeat id once).
    @Test func aSendCutOffByADropIsResentUnderTheSameId() async throws {
        let c = connection()
        let log = sends(c)
        c.subscribe(chatId: "cm")
        c._connectForTests()
        c.sendMessage(chatId: "cm", text: "Also check #170")
        try await Task.sleep(for: .milliseconds(30))
        #expect(log().count == 1)
        c._dropForTests()
        try await Task.sleep(for: .milliseconds(30))
        #expect(status(c) == .queued)
        c._connectForTests()
        try await Task.sleep(for: .milliseconds(30))
        #expect(log().count == 2)
        #expect(log()[0].localId == log()[1].localId)
        c._applyForTests(.res(id: log()[1].id, result: .success(Data(#"{"duplicate":true}"#.utf8))))
        try await Task.sleep(for: .milliseconds(30))
        #expect(status(c) == .sent)
    }

    /// The Mac says no: the person sees it, with Retry, and nothing is resent on its own.
    @Test func aRefusedSendSaysSoAndWaitsForRetry() async throws {
        let c = connection()
        let log = sends(c)
        c.subscribe(chatId: "cm")
        c._connectForTests()
        c.sendMessage(chatId: "cm", text: "go")
        try await Task.sleep(for: .milliseconds(30))
        c._applyForTests(.res(id: log()[0].id, result: .failure(RpcError(code: "unavailable-agent", message: "agent not accepting input"))))
        try await Task.sleep(for: .milliseconds(30))
        guard case .failed = status(c) else { Issue.record("not failed: \(String(describing: status(c)))"); return }
        #expect(log().count == 1)
        c.retry(chatId: "cm", id: c.transcripts["cm"]!.outbox[0].id)
        try await Task.sleep(for: .milliseconds(30))
        #expect(log().count == 2)
    }

    /// Sent while a Conductor turn runs: delivered at once (the Mac holds it for the turn's end),
    /// shown under the reply being written, and placed after that reply once its turn ends.
    @Test func aSendWhileTheConductorIsAnsweringLandsAfterTheAnswer() async throws {
        let c = connection()
        let log = sends(c)
        c.subscribe(chatId: "cm")
        c._connectForTests()
        c._applyForTests(.event(ev(1, user("u1", "status?"))))
        c._applyForTests(.event(ev(2, session)))
        c._applyForTests(.event(ev(3, .tool(id: "t", name: "mcp__cove-browser__conductor_send_to_session", detail: "x", task: nil))))
        c._applyForTests(.delta(chatId: "cm", text: "Two agents are"))
        try await Task.sleep(for: .milliseconds(60))
        c.sendMessage(chatId: "cm", text: "and #170?")
        try await Task.sleep(for: .milliseconds(30))
        #expect(log().count == 1)
        let localId = log()[0].localId
        c._applyForTests(.res(id: log()[0].id, result: .success(Data("{}".utf8))))
        // The Mac logs it now, then the rest of the answer, then the turn's end.
        c._applyForTests(.event(ev(4, user(localId, "and #170?"))))
        try await Task.sleep(for: .milliseconds(60))
        var o = ConversationOrder.arrange(c.transcripts["cm"]!.events)
        #expect(o.queued.map(\.seq) == [4])
        #expect(c.stream("cm").text == "Two agents are")
        c._applyForTests(.event(ev(5, .assistant(id: "m", text: "Two agents are working."))))
        c._applyForTests(.event(ev(6, end)))
        try await Task.sleep(for: .milliseconds(60))
        o = ConversationOrder.arrange(c.transcripts["cm"]!.events)
        #expect(o.events.map(\.seq) == [1, 2, 3, 5, 6, 4])
        #expect(c.transcripts["cm"]?.outbox.isEmpty == true)
    }

    // MARK: The user's real Conductor log (opt-in)

    /// `TEST_RUNNER_CONDUCTOR_EVENTS=<file>`: the Conductor chat's events exported as wire events
    /// (a read-only copy of the Mac's store). Every event decodes, the order keeps every event
    /// once, and no message ends up above the answer that was being written when it was sent.
    @Test func theRealConductorLogKeepsEveryReply() throws {
        guard let path = ProcessInfo.processInfo.environment["CONDUCTOR_EVENTS"] else { return }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let events = try JSONDecoder().decode([WireEvent].self, from: data)
        #expect(events.count > 100)
        let o = ConversationOrder.arrange(events)
        #expect(Set(o.all.map(\.seq)) == Set(events.map(\.seq)))
        #expect(o.all.count == events.count)
        let assistants = events.filter { if case .assistant = $0.data { return true }; return false }.count
        let turns = TurnBuilder.build(o.events) + TurnBuilder.build(o.queued)
        let shown = turns.flatMap(\.items).filter { if case let .event(e) = $0, case .assistant = e.data { return true }; return false }.count
        #expect(shown == assistants)
        // No turn of a message the phone sent carries an answer that closes the turn before it.
        for turn in turns {
            guard case let .event(first) = turn.items.first, case .user = first.data else { continue }
            #expect(turn.items.allSatisfy { if case let .event(e) = $0 { return e.seq >= first.seq || e.id == first.id }; return true })
        }
    }
}
