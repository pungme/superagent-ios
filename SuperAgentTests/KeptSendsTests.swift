import Testing
import Foundation
@testable import SuperAgent

/// Words typed on the phone are never lost when sending fails: the agent sheet, "send when it's
/// done", save for later and "Ask for a report" (code audit B1, 2026-12-25: all four cleared the
/// words first and dropped the error). The Mac here is played frame by frame, by the real one's
/// rules: `chat.send` takes a repeated localId once, `saved.add` keeps one copy of a text, and
/// `conductor.send` and `chat.queueSend` know no id, so those must never go twice.
@MainActor
struct KeptSendsTests {
    final class Mac {
        var log: [(id: String, method: String, text: String?, localId: String?, images: Int)] = []
        func all(_ m: String) -> [(id: String, method: String, text: String?, localId: String?, images: Int)] { log.filter { $0.method == m } }
        /// Whatever carried these words, by any method.
        func carrying(_ t: String) -> [(id: String, method: String, text: String?, localId: String?, images: Int)] { log.filter { $0.text == t } }
    }

    private func make(connected: Bool = true) async -> (Connection, Mac) {
        let c = Connection(machine: PairedMachine(id: "kept-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        let mac = Mac()
        c.frameHook = { frame in
            guard case let .req(id, method, params) = frame, case let .object(o)? = params else { return }
            func s(_ k: String) -> String? { if case let .string(v)? = o[k] { v } else { nil } }
            var n = 0
            if case let .array(a)? = o["images"] { n = a.count }
            mac.log.append((id, method, s("text"), s("localId"), n))
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.6", protocolVersion: 1, remoteControl: nil, conductor: 14),
                                  tree: [], chats: []))
        if !connected { c._dropForTests() }
        await tick()
        mac.log.removeAll()
        return (c, mac)
    }
    private func tick() async { try? await Task.sleep(for: .milliseconds(40)) }
    private func ok(_ c: Connection, _ id: String?, _ json: String = "{}") async {
        c._applyForTests(.res(id: id ?? "none", result: .success(Data(json.utf8)))); await tick()
    }
    private func no(_ c: Connection, _ id: String?, _ code: String, _ why: String) async {
        c._applyForTests(.res(id: id ?? "none", result: .failure(RpcError(code: code, message: why)))); await tick()
    }
    private func silence(_ c: Connection, _ id: String?) async { await no(c, id, "timeout", "the Mac did not answer") }

    // MARK: The agent sheet

    @Test func sheetKeepsWordsAndPicturesWhileTheMacIsAway() async {
        let (c, mac) = await make(connected: false)
        c.sendToAgent(chatId: "a", text: "darken the footer", images: [("image/jpeg", Data([1, 2, 3]))])
        await tick()
        let kept = c.transcripts["a"]?.outbox.first
        #expect(kept?.text == "darken the footer")
        #expect(kept?.images.count == 1)
        #expect(kept?.status == .queued)
        c._connectForTests(); await tick()
        #expect(mac.carrying("darken the footer").count == 1)
        #expect(mac.carrying("darken the footer").first?.images == 1)
    }

    @Test func sheetSaysWhyAfterATimeoutAndRetriesUnderTheSameId() async throws {
        let (c, mac) = await make()
        c.sendToAgent(chatId: "a", text: "darken the footer")
        await tick()
        await silence(c, mac.log.last?.id)
        let kept = try #require(c.transcripts["a"]?.outbox.first, "the words are gone")
        #expect(kept.status == .failed("the Mac did not answer"))
        c.retry(chatId: "a", id: kept.id); await tick()
        let sent = mac.carrying("darken the footer")
        #expect(sent.count == 2)
        #expect(sent.allSatisfy { $0.method == "chat.send" }, "the only method that takes a repeated id once")
        #expect(sent.first?.localId != nil)
        #expect(Set(sent.map(\.localId)).count == 1)
        await ok(c, sent.last?.id, #"{"duplicate":true}"#)
        // Nobody watches this chat, so no echo comes to retire it: the Mac's yes does.
        #expect(c.transcripts["a"]?.outbox.isEmpty == true)
    }

    @Test func sheetKeepsWordsTheMacRefused() async {
        let (c, mac) = await make()
        c.sendToAgent(chatId: "a", text: "darken the footer")
        await tick()
        await no(c, mac.log.last?.id, "not-found", "no such chat")
        #expect(c.transcripts["a"]?.outbox.first?.status == .failed("no such chat"))
    }

    // MARK: Send when it's done

    @Test func queueKeepsWordsWhenTheMacIsAwayAndCanTryAgain() async throws {
        let (c, mac) = await make(connected: false)
        _ = try? await c.queueSend(chatId: "a", text: "then run the tests")
        let kept = try #require(c.transcripts["a"]?.heldSends.first, "the words are gone")
        #expect(kept.text == "then run the tests")
        #expect(kept.phase == .failed("your Mac is not connected", unsure: false))
        c._connectForTests(); await tick()
        c.retryQueued(chatId: "a", id: kept.id); await tick()
        #expect(c.transcripts["a"]?.heldSends.first?.phase == .sending)
        await ok(c, mac.all("chat.queueSend").last?.id, #"{"id":"q1"}"#)
        #expect(c.transcripts["a"]?.heldSends.map(\.id) == ["q1"])
        #expect(c.transcripts["a"]?.heldSends.first?.phase == .held)
    }

    /// The Mac may hold it already and knows no id for it: the words stay, and nothing goes again.
    @Test(arguments: ["timeout", "dropped", "closed"])
    func queueUnansweredKeepsWordsAndNeverGoesTwice(code: String) async throws {
        let (c, mac) = await make()
        Task { _ = try? await c.queueSend(chatId: "a", text: "then run the tests") }
        await tick()
        await no(c, mac.all("chat.queueSend").last?.id, code, "the Mac did not answer")
        let kept = try #require(c.transcripts["a"]?.heldSends.first, "the words are gone")
        #expect(kept.text == "then run the tests")
        guard case .failed(_, unsure: true) = kept.phase else { Issue.record("\(kept.phase)"); return }
        c.retryQueued(chatId: "a", id: kept.id); await tick()
        c._dropForTests(); c._connectForTests(); await tick()
        #expect(mac.carrying("then run the tests").count == 1)
        // Putting it away is local: the Mac has no such id.
        try? await c.cancelQueuedSend(chatId: "a", id: kept.id)
        #expect(c.transcripts["a"]?.heldSends.isEmpty == true)
        #expect(mac.all("chat.cancelQueuedSend").isEmpty)
    }

    /// Nothing was running, so the Mac sent it at once: no row stays behind.
    @Test func queueSentAtOnceLeavesNoRow() async {
        let (c, mac) = await make()
        Task { _ = try? await c.queueSend(chatId: "a", text: "go") }
        await tick()
        await ok(c, mac.all("chat.queueSend").last?.id, #"{"id":null,"sent":true}"#)
        #expect(c.transcripts["a"]?.heldSends.isEmpty ?? true)
    }

    // MARK: Save for later

    @Test func savedWordsOutliveTheMacsOwnListAndGoWhenTheLinkIsBack() async {
        let (c, mac) = await make(connected: false)
        try? await c.addSaved(chatId: "a", text: "yearly prices")
        #expect(c.savedTrouble("a") == "your Mac is not connected")
        c._connectForTests(); await tick()
        // The Mac's list does not have it yet: it used to replace the phone's copy, words and all.
        c._applyForTests(.saved(chatId: "a", prompts: [WireSavedPrompt(id: "s1", text: "old one", at: 1)])); await tick()
        #expect(c.savedPrompts["a"]?.map(\.text) == ["yearly prices", "old one"])
        #expect(mac.all("saved.add").count == 1)
        await ok(c, mac.all("saved.add").last?.id, #"[{"id":"s2","text":"yearly prices","at":2},{"id":"s1","text":"old one","at":1}]"#)
        #expect(c.savedPrompts["a"]?.map(\.id) == ["s2", "s1"])
        #expect(c.savedTrouble("a") == nil)
    }

    @Test func savedTimeoutKeepsWordsSaysWhyAndNeverDoubles() async {
        let (c, mac) = await make()
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        await silence(c, mac.all("saved.add").last?.id)
        #expect(c.savedTrouble("a") == "the Mac did not answer")
        c._applyForTests(.saved(chatId: "a", prompts: [])); await tick()
        #expect(c.savedPrompts["a"]?.map(\.text) == ["yearly prices"])
        // The Mac had it after all, and says so.
        c._applyForTests(.saved(chatId: "a", prompts: [WireSavedPrompt(id: "s2", text: "yearly prices", at: 2)])); await tick()
        #expect(c.savedPrompts["a"]?.map(\.id) == ["s2"])
        #expect(c.savedTrouble("a") == nil)
    }

    // MARK: Ask for a report

    @Test func reportSaysItFailedAndGoesAgainUnderTheSameId() async {
        let (c, mac) = await make()
        let first = Task { await c.askForReport(chatId: "a", title: "Footer", text: "[Conductor] report please") }
        await tick()
        await silence(c, mac.log.last?.id)
        #expect(await first.value == false)
        #expect(c.failedReport?.chatId == "a")
        #expect(c.failedReport?.why == "the Mac did not answer")
        let again = Task { await c.askForReport(chatId: "a", title: "Footer", text: "[Conductor] report please") }
        await tick()
        await ok(c, mac.log.last?.id, #"{"duplicate":true}"#)
        #expect(await again.value)
        #expect(c.failedReport == nil)
        let sent = mac.carrying("[Conductor] report please")
        #expect(sent.count == 2)
        #expect(sent.allSatisfy { $0.method == "chat.send" && $0.localId != nil })
        #expect(Set(sent.map(\.localId)).count == 1)
    }

    @Test func reportFailsAtOnceWhileTheMacIsAway() async {
        let (c, mac) = await make(connected: false)
        #expect(await c.askForReport(chatId: "a", title: "Footer", text: "report") == false)
        #expect(c.failedReport?.why == "your Mac is not connected")
        // Not sent on its own later: by then the agent may be working again.
        c._connectForTests(); await tick()
        #expect(mac.carrying("report").isEmpty)
    }
}
