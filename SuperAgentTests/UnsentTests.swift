import Testing
import Foundation
@testable import SuperAgent

/// Unsent words outlive the app being closed, answer the agent's question from its sheet, and never go
/// twice (review of code audit B1, 2026-12-26). A second `Connection` for the same Mac stands for the
/// app opened again. The Mac is played frame by frame, as in KeptSendsTests.
@MainActor
struct UnsentTests {
    final class Mac {
        var log: [(id: String, method: String, o: [String: JSONValue])] = []
        func all(_ m: String) -> [(id: String, method: String, o: [String: JSONValue])] { log.filter { $0.method == m } }
        func text(_ i: Int, _ m: String) -> String? { if case let .string(s)? = all(m)[i].o["text"] { s } else { nil } }
        func localIds(_ m: String) -> [String] { all(m).compactMap { if case let .string(s)? = $0.o["localId"] { s } else { nil } } }
        /// Nothing sent on its own while the test looked away.
        func clear() { log.removeAll() }
    }

    private func make(_ machine: String = "unsent-\(UUID().uuidString)", connected: Bool = true, level: Int = 14) async -> (Connection, Mac, String) {
        let c = Connection(machine: PairedMachine(id: machine, name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        let mac = Mac()
        c.frameHook = { frame in
            guard case let .req(id, method, params) = frame, case let .object(o)? = params else { return }
            mac.log.append((id, method, o))
        }
        if connected {
            c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.6", protocolVersion: 1, remoteControl: nil, conductor: level),
                                      tree: [], chats: []))
        }
        await tick()
        mac.log.removeAll { !["chat.send", "chat.queueSend", "saved.add", "saved.remove", "conductor.get", "asks.views", "asks.answer"].contains($0.method) }
        return (c, mac, machine)
    }
    private func tick() async { try? await Task.sleep(for: .milliseconds(50)) }
    private func ok(_ c: Connection, _ id: String?, _ json: String = "{}") async {
        c._applyForTests(.res(id: id ?? "none", result: .success(Data(json.utf8)))); await tick()
    }
    private func no(_ c: Connection, _ id: String?, _ code: String, _ why: String = "no") async {
        c._applyForTests(.res(id: id ?? "none", result: .failure(RpcError(code: code, message: why)))); await tick()
    }
    private func echo(_ c: Connection, chat: String, id: String, seq: Int, text: String) async throws {
        let json = #"{"chatId":"\#(chat)","seq":\#(seq),"ts":\#(seq),"data":{"kind":"user","id":"\#(id)","text":"\#(text)","images":[],"from":"ios"}}"#
        c._applyForTests(.event(try JSONDecoder().decode(WireEvent.self, from: Data(json.utf8)))); await tick()
    }
    private func files(_ machine: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: UnsentStore(machineId: machine).dir.path)) ?? []).sorted()
    }

    // MARK: Closed and opened again

    @Test func everythingUnsentIsThereAfterTheAppWasClosed() async throws {
        let (c, _, machine) = await make(connected: false)
        let pictures = [Data([1, 2, 3]), Data([4, 5])]
        c.sendToAgent(chatId: "a", text: "darken the footer", images: pictures.map { ("image/jpeg", $0) })
        _ = try? await c.queueSend(chatId: "a", text: "then run the tests")
        try? await c.addSaved(chatId: "a", text: "yearly prices")
        try? await c.addSaved(chatId: "a", text: "monthly prices")
        await c.askForReport(chatId: "b", title: "Footer", text: "report please")
        let before = (c.transcripts["a"]?.outbox.first?.id, c.failedReport?.id)

        let (d, mac, _) = await make(machine, connected: false)
        let m = try #require(d.transcripts["a"]?.outbox.first)
        #expect(m.id == before.0)
        #expect(m.text == "darken the footer")
        #expect(m.images.map(\.data) == pictures)
        #expect(m.status == .queued)
        #expect(d.transcripts["a"]?.heldSends.first?.phase == .failed("your Mac is not connected", unsure: false))
        #expect(d.savedPrompts["a"]?.map(\.text) == ["monthly prices", "yearly prices"])
        #expect(d.failedReport?.id == before.1)
        #expect(d.failedReport?.title == "Footer")
        // The message and the prompts go by themselves; the queued one and the report wait for the person.
        d._connectForTests(); await tick()
        #expect(mac.localIds("chat.send") == [m.id])
        #expect(mac.all("saved.add").count == 1)
        #expect(mac.all("chat.queueSend").isEmpty)
    }

    /// Closed with everything on its way: only what the Mac takes once goes again.
    @Test func cutOffMidSendGoesAgainOnlyUnderItsId() async throws {
        let (c, mac, machine) = await make()
        c.sendToAgent(chatId: "a", text: "darken the footer")
        Task { _ = try? await c.queueSend(chatId: "a", text: "then run the tests") }
        Task { await c.askForReport(chatId: "b", title: "Footer", text: "report please") }
        await tick()
        #expect(mac.all("chat.queueSend").count == 1)

        let (d, again, _) = await make(machine, connected: false)
        #expect(d.transcripts["a"]?.heldSends.first?.phase == .failed("the app was closed before the Mac answered", unsure: true))
        #expect(d.failedReport?.why == "the app was closed before the Mac answered")
        d._connectForTests(); await tick()
        d.retryQueued(chatId: "a", id: d.transcripts["a"]!.heldSends[0].id); await tick()
        #expect(again.all("chat.queueSend").isEmpty)
        #expect(again.localIds("chat.send").count == 1)
        #expect(mac.localIds("chat.send").contains(again.localIds("chat.send").first ?? "none"))
    }

    @Test func aMessageTriedLongAgoWaitsForThePerson() async throws {
        let (c, mac, machine) = await make()
        c.sendToAgent(chatId: "a", text: "darken the footer"); await tick()
        let id = try #require(c.transcripts["a"]?.outbox.first?.id)
        c.changeOutgoing(chatId: "a", id: id) { $0.triedAt! -= Connection.repeatWindow + 1000 }
        let (d, again, _) = await make(machine, connected: false)
        d._connectForTests(); await tick()
        #expect(again.all("chat.send").isEmpty)
        #expect(d.transcripts["a"]?.outbox.first?.unconfirmed == true)
        d.retry(chatId: "a", id: id); await tick()
        #expect(again.localIds("chat.send") == mac.localIds("chat.send"))
    }

    @Test func theStoredCopyGoesOnceTheMacHasItOrItIsDiscarded() async throws {
        let (c, mac, machine) = await make()
        c.sendToAgent(chatId: "a", text: "one", images: [("image/jpeg", Data([1]))]); await tick()
        #expect(files(machine).count == 2)
        await ok(c, mac.log.last?.id)
        #expect(files(machine).isEmpty)

        c.sendToAgent(chatId: "a", text: "two"); await tick()
        await no(c, mac.log.last?.id, "timeout")
        #expect(files(machine).count == 1)
        c.discard(chatId: "a", id: c.transcripts["a"]!.outbox[0].id)
        #expect(files(machine).isEmpty)

        // Unanswered, and then the Mac's own copy shows, even as an event already held.
        c.sendToAgent(chatId: "a", text: "three"); await tick()
        await no(c, mac.log.last?.id, "timeout")
        try await echo(c, chat: "a", id: c.transcripts["a"]!.outbox[0].id, seq: 1, text: "three")
        #expect(c.transcripts["a"]?.outbox.isEmpty == true)
        #expect(files(machine).isEmpty)

        Task { try? await c.addSaved(chatId: "a", text: "prompt") }
        Task { _ = try? await c.queueSend(chatId: "a", text: "queued") }
        await tick()
        #expect(files(machine).count == 2)
        await ok(c, mac.all("saved.add").last?.id, #"[{"id":"s1","text":"prompt","at":1}]"#)
        await ok(c, mac.all("chat.queueSend").last?.id, #"{"id":"q1"}"#)
        #expect(files(machine).isEmpty)
    }

    @Test func keptOutOfBackupsAndGoneWithTheMac() async throws {
        let (c, _, machine) = await make(connected: false)
        c.sendToAgent(chatId: "a", text: "words"); await tick()
        let dir = UnsentStore(machineId: machine).dir
        #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        c.retire()
        OfflineCache.remove(machine)
        // Whatever the old connection still does, nothing comes back.
        c.sendToAgent(chatId: "a", text: "late"); await tick()
        #expect(files(machine).isEmpty)
        let (d, _, _) = await make(machine, connected: false)
        #expect(d.transcripts["a"] == nil)
    }

    // MARK: Limits

    @Test func aLinkThatDropsEachTimeStopsAfterAFewAndRetryIsThePersons() async throws {
        let (c, mac, _) = await make()
        c.sendToAgent(chatId: "a", text: "darken the footer"); await tick()
        for _ in 0..<12 { await no(c, mac.log.last?.id, "dropped") }
        #expect(mac.all("chat.send").count == Connection.dropLimit)
        let m = try #require(c.transcripts["a"]?.outbox.first)
        #expect(m.status == .failed("the link dropped each time"))
        c.retry(chatId: "a", id: m.id); await tick()
        #expect(mac.all("chat.send").count == Connection.dropLimit + 1)
        #expect(Set(mac.localIds("chat.send")).count == 1)
    }

    @Test func aPromptTheMacRefusedWaitsForTryAgain() async {
        let (c, mac, _) = await make()
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        await no(c, mac.all("saved.add").last?.id, "unavailable", "no room")
        #expect(c.savedTrouble("a") == "no room")
        for _ in 0..<3 { c._dropForTests(); c._connectForTests(); await tick() }
        #expect(mac.all("saved.add").count == 1)
        c.flushSaved(chatId: "a"); await tick()
        #expect(mac.all("saved.add").count == 2)
    }

    // MARK: Removed prompts

    @Test func aPromptRemovedAfterATimeoutIsTakenOffTheMacToo() async {
        let (c, mac, machine) = await make()
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        await no(c, mac.all("saved.add").last?.id, "timeout")
        try? await c.removeSaved(chatId: "a", id: c.savedPrompts["a"]![0].id)
        // Closed in between: it is still not wanted.
        let (d, again, _) = await make(machine)
        d.takeSaved("a", [WireSavedPrompt(id: "s2", text: "yearly prices", at: 2), WireSavedPrompt(id: "s1", text: "old", at: 1)]); await tick()
        #expect(d.savedPrompts["a"]?.map(\.id) == ["s1"])
        #expect(again.all("saved.remove").count == 1)
        await ok(d, again.all("saved.remove").last?.id, "[]")
        #expect(files(machine).isEmpty)
        // Written again later, by anyone: it shows.
        d.takeSaved("a", [WireSavedPrompt(id: "s3", text: "yearly prices", at: 3)])
        #expect(d.savedPrompts["a"]?.map(\.id) == ["s3"])
    }

    @Test func savedAgainAfterRemovingItStays() async {
        let (c, mac, _) = await make()
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        await no(c, mac.all("saved.add").last?.id, "timeout")
        try? await c.removeSaved(chatId: "a", id: c.savedPrompts["a"]![0].id)
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        await ok(c, mac.all("saved.add").last?.id, #"[{"id":"s2","text":"yearly prices","at":2}]"#)
        #expect(c.savedPrompts["a"]?.map(\.id) == ["s2"])
        #expect(mac.all("saved.remove").isEmpty)
    }

    // MARK: The agent's open question

    private func state(_ label: [String]?, question: String = "Which blue?") -> String {
        let ask = label.map { #","ask":{"question":"\#(question)","multiple":false,"options":[\#($0.map { #"{"label":"\#($0)"}"# }.joined(separator: ","))]}"# } ?? ""
        return #"{"chatId":"main","sessions":[{"chatId":"a","title":"Footer","summary":"","status":"needs-you","updatedAt":1\#(ask)}],"routing":"auto"}"#
    }

    @Test func wordsFromTheSheetAnswerTheOpenQuestionFirst() async {
        let (c, mac, _) = await make()
        c.sendToAgent(chatId: "a", text: "the darker one", workspaceId: "w"); await tick()
        #expect(mac.all("chat.send").isEmpty)
        await ok(c, mac.all("conductor.get").last?.id, state(["Navy", "Sky"]))
        #expect(mac.all("asks.answer").count == 1)
        #expect(mac.all("asks.answer").first?.o["open"] == .bool(true))
        #expect(mac.text(0, "asks.answer") == "the darker one")
        await ok(c, mac.all("asks.answer").last?.id, #"{"route":"self","view":{"state":"answered"}}"#)
        #expect(mac.all("chat.send").count == 1)
        await ok(c, mac.all("chat.send").last?.id)
        #expect(c.transcripts["a"]?.outbox.isEmpty == true)
    }

    @Test func noQuestionOrAnOlderMacIsAPlainMessage() async {
        let (c, mac, _) = await make()
        c.sendToAgent(chatId: "a", text: "hello", workspaceId: "w"); await tick()
        await ok(c, mac.all("conductor.get").last?.id, state(nil))
        #expect(mac.all("asks.answer").isEmpty)
        #expect(mac.all("chat.send").count == 1)
        let (old, oldMac, _) = await make(level: 5)
        old.sendToAgent(chatId: "a", text: "hello", workspaceId: "w"); await tick()
        #expect(oldMac.log.map(\.method) == ["chat.send"])
    }

    /// The claim's answer was lost: the Mac is asked what became of it, and the question is not claimed twice.
    @Test func anUnansweredClaimIsLookedUpBeforeAnythingGoesAgain() async throws {
        let (c, mac, machine) = await make()
        c.sendToAgent(chatId: "a", text: "Navy", workspaceId: "w"); await tick()
        await ok(c, mac.all("conductor.get").last?.id, state(["Navy", "Sky"]))
        #expect(mac.all("asks.answer").count == 1)
        // Closed here. Opened again, the same words are still there and the claim did arrive.
        let (d, again, _) = await make(machine)
        await tick()
        #expect(again.all("asks.answer").isEmpty)
        #expect(again.all("chat.send").isEmpty)
        await ok(d, again.all("asks.views").last?.id, #"{"views":[{"state":"answered","choice":["Navy"],"via":"phone"}]}"#)
        #expect(again.all("asks.answer").isEmpty)
        #expect(again.all("chat.send").count == 1)
        #expect(again.localIds("chat.send") == [try #require(d.transcripts["a"]?.outbox.first?.id)])
    }

    @Test func aQuestionSomebodyElseAnsweredSaysSoAndRetryIsAMessage() async throws {
        let (c, mac, _) = await make()
        c.sendToAgent(chatId: "a", text: "Navy", workspaceId: "w"); await tick()
        await ok(c, mac.all("conductor.get").last?.id, state(["Navy", "Sky"]))
        await no(c, mac.all("asks.answer").last?.id, "gone", "that question was answered already")
        let m = try #require(c.transcripts["a"]?.outbox.first)
        #expect(m.status == .failed("that question was answered already"))
        #expect(mac.all("chat.send").isEmpty)
        c.retry(chatId: "a", id: m.id); await tick()
        #expect(mac.all("chat.send").count == 1)
        #expect(mac.all("asks.answer").count == 1)
    }

    @Test func twoQuickMessagesAnswerOnceAndBothArrive() async {
        let (c, mac, _) = await make()
        c.sendToAgent(chatId: "a", text: "Navy", workspaceId: "w")
        c.sendToAgent(chatId: "a", text: "and a thinner line", workspaceId: "w"); await tick()
        #expect(mac.all("conductor.get").count == 1)
        await ok(c, mac.all("conductor.get").last?.id, state(["Navy", "Sky"]))
        await ok(c, mac.all("asks.answer").last?.id, #"{"route":"self"}"#)
        await ok(c, mac.all("chat.send").last?.id)
        #expect(mac.all("conductor.get").count == 2)
        // The Mac's list may still show the question for a moment.
        await ok(c, mac.all("conductor.get").last?.id, state(["Navy", "Sky"]))
        await no(c, mac.all("asks.answer").last?.id, "gone")
        #expect([mac.text(0, "chat.send"), mac.text(1, "chat.send")] == ["Navy", "and a thinner line"])
    }

    @Test func signInOpensTheMacsWindowAndIsNeverAMessage() async {
        let (c, mac, machine) = await make()
        c.sendToAgent(chatId: "a", text: "sign in", workspaceId: "w"); await tick()
        await ok(c, mac.all("conductor.get").last?.id, state(["Sign in"], question: "Its sign-in expired"))
        #expect(mac.text(0, "asks.answer") == "sign in")
        await ok(c, mac.all("asks.answer").last?.id, #"{"view":{"state":"open"}}"#)
        #expect(mac.all("chat.send").isEmpty)
        #expect(c.transcripts["a"]?.outbox.isEmpty == true)
        #expect(files(machine).isEmpty)
        // Other words to that agent are a message, not an answer to the sign-in.
        c.sendToAgent(chatId: "a", text: "what happened?", workspaceId: "w"); await tick()
        await ok(c, mac.all("conductor.get").last?.id, state(["Sign in"], question: "Its sign-in expired"))
        #expect(mac.all("asks.answer").count == 1)
        #expect(mac.all("chat.send").count == 1)
    }

    @Test func anUnansweredSignInIsNotOpenedAgainByItself() async throws {
        let (c, mac, machine) = await make()
        c.sendToAgent(chatId: "a", text: "Sign in", workspaceId: "w"); await tick()
        await ok(c, mac.all("conductor.get").last?.id, state(["Sign in"], question: "Its sign-in expired"))
        let (d, again, _) = await make(machine)
        await tick()
        let m = try #require(d.transcripts["a"]?.outbox.first)
        #expect(m.unconfirmed)
        #expect(again.log.isEmpty)
        d.retry(chatId: "a", id: m.id); await tick()
        // It had arrived: the agent is signed in and nothing is left to do.
        await ok(d, again.all("conductor.get").last?.id, state(nil))
        #expect(d.transcripts["a"]?.outbox.isEmpty == true)
        #expect(again.all("chat.send").isEmpty)
        #expect(again.all("asks.answer").isEmpty)
    }

    // MARK: Reports

    @Test func theReportOnScreenStaysTheOldestOne() async {
        let (c, _, _) = await make(connected: false)
        for chat in ["z", "a", "m"] { await c.askForReport(chatId: chat, title: chat, text: "report") }
        #expect(c.failedReport?.chatId == "z")
        c.dismissReport(c.failedReport!)
        #expect(c.failedReport?.chatId == "a")
    }
}
