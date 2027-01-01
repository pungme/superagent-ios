import Testing
import Foundation
@testable import SuperAgent

/// Reviewer's throwaway reproductions. Each states what a person would expect; a failure is a finding.
@MainActor
struct ZzReviewReproTests {
    final class Mac { var log: [(id: String, method: String, text: String?)] = [] }
    private func make(connected: Bool = true, machine: String = "zz-\(UUID().uuidString)") async -> (Connection, Mac) {
        let c = Connection(machine: PairedMachine(id: machine, name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        let mac = Mac()
        c.frameHook = { frame in
            guard case let .req(id, method, params) = frame, case let .object(o)? = params else { return }
            var t: String?; if case let .string(v)? = o["text"] { t = v }
            mac.log.append((id, method, t))
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.6", protocolVersion: 1, remoteControl: nil, conductor: 14), tree: [], chats: []))
        if !connected { c._dropForTests() }
        await tick(); mac.log.removeAll()
        return (c, mac)
    }
    private func tick() async { try? await Task.sleep(for: .milliseconds(60)) }
    private func ok(_ c: Connection, _ id: String?, _ json: String) async { c._applyForTests(.res(id: id ?? "none", result: .success(Data(json.utf8)))); await tick() }
    private func no(_ c: Connection, _ id: String?, _ code: String, _ why: String) async { c._applyForTests(.res(id: id ?? "none", result: .failure(RpcError(code: code, message: why)))); await tick() }

    @Test func removedWhileSaveOnTheWayStaysRemoved() async {
        let (c, mac) = await make()
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        try? await c.removeSaved(chatId: "a", id: c.savedPrompts["a"]!.first!.id)
        await ok(c, mac.log.first { $0.method == "saved.add" }?.id, #"[{"id":"s2","text":"yearly prices","at":2}]"#)
        #expect((c.savedPrompts["a"] ?? []).isEmpty, "came back: \(c.savedPrompts["a"] ?? [])")
    }

    @Test func removedDuringTheReconnectRetryIsNotSent() async {
        let (c, mac) = await make(connected: false)
        try? await c.addSaved(chatId: "a", text: "one")
        try? await c.addSaved(chatId: "a", text: "two")
        c._connectForTests(); await tick()
        let two = c.savedPrompts["a"]!.first { $0.text == "two" }!
        try? await c.removeSaved(chatId: "a", id: two.id)
        await ok(c, mac.log.first { $0.method == "saved.add" }?.id, #"[{"id":"s1","text":"one","at":1}]"#)
        #expect(!mac.log.contains { $0.method == "saved.add" && $0.text == "two" }, "the removed one was still sent")
    }

    @Test func removedAfterATimeoutStaysRemoved() async {
        let (c, mac) = await make()
        Task { try? await c.addSaved(chatId: "a", text: "yearly prices") }
        await tick()
        await no(c, mac.log.last?.id, "timeout", "the Mac did not answer")
        try? await c.removeSaved(chatId: "a", id: c.savedPrompts["a"]!.first!.id)
        await tick()
        c._applyForTests(.saved(chatId: "a", prompts: [WireSavedPrompt(id: "s2", text: "yearly prices", at: 2)])); await tick()
        #expect((c.savedPrompts["a"] ?? []).isEmpty, "came back: \(c.savedPrompts["a"] ?? [])")
    }

    @Test func unsentWordsOutliveTheAppBeingClosed() async {
        let id = "zz-kill-\(UUID().uuidString)"
        let (c, _) = await make(connected: false, machine: id)
        c.sendToAgent(chatId: "a", text: "sheet words")
        _ = try? await c.queueSend(chatId: "a", text: "queued words")
        try? await c.addSaved(chatId: "a", text: "saved words")
        let (again, _) = await make(connected: false, machine: id)
        #expect(again.transcripts["a"]?.outbox.first?.text == "sheet words")
        #expect(again.transcripts["a"]?.heldSends.first?.text == "queued words")
        #expect(again.savedPrompts["a"]?.first?.text == "saved words")
    }

    @Test func aMacThatSaysUnavailableIsNotAskedInALoop() async {
        let (c, mac) = await make()
        c.sendToAgent(chatId: "a", text: "darken the footer")
        await tick()
        for _ in 0..<5 { await no(c, mac.log.last?.id, "unavailable", "agent not accepting input") }
        let n = mac.log.filter { $0.method == "chat.send" }.count
        #expect(n == 1, "sent \(n) times; status \(String(describing: c.transcripts["a"]?.outbox.first?.status))")
        c.discard(chatId: "a", id: c.transcripts["a"]!.outbox.first!.id)
    }
}
