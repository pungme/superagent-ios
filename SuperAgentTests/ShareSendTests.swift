import Foundation
import Testing
@testable import SuperAgent

/// The share sheet's own send. On 2026-12-25 a photo shared while phone and Mac were both online said
/// "your Mac is offline": the Mac had answered, but its first message (every project and chat, 500 KB)
/// was still on its way through a slow upload when the sheet gave up.
@MainActor
@Suite(.serialized)
struct ShareSendTests {
    typealias Fake = DirectLinkTests.Fake
    typealias Made = DirectLinkTests.Made
    typealias Mac = DirectLinkTests.Mac

    private func setUp() -> (Connection, Made, PairedMachine) {
        Connection.directEnabled = false
        let machine = PairedMachine(id: "share-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid", deviceId: "d",
                                    secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let c = Connection(machine: machine)
        c.sendOnly = true
        let made = Made()
        c._makeTransport = { emit in let f = Fake(host: nil, keys: nil, emit: emit); made.add(f); return f }
        return (c, made, machine)
    }
    private func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private func photo(_ m: PairedMachine) throws -> ShareInbox.Item {
        try #require(ShareInbox.save(text: "", imageDatas: [Data(repeating: 5, count: 270_000)],
                                     destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: m.id,
                                                        workspaceId: "w", chatId: "main", note: "look", conductor: true, place: "“Fix the header”")))
    }
    private func kept(_ i: ShareInbox.Item) -> Bool { ShareInbox.items().contains { $0.id == i.id } }
    private func sends(_ frames: [[String: Any]]) -> [[String: Any]] { frames.filter { $0["method"] as? String == "chat.send" } }

    /// The Mac hears the phone at once; what it says back takes longer than the sheet used to wait.
    @Test func aSlowWelcomeDoesNotStopThePhoto() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect() }
        let sending = Task { await ShareDelivery.sendNow(item, via: c) }
        await settle(7000)
        try mac.welcome()
        await settle()
        let asked = try #require(sends(mac.heard()).first, "the photo never left the phone")
        try mac.answer(asked["id"] as! String)
        #expect(await sending.value == .sent)
        #expect(!kept(item))
    }

    /// Longer than the 12 s the phone gave a Mac before: it hung up then, and asked for all of it again.
    @Test func theLineIsNotDroppedUnderAPhotoOnItsWay() async throws {
        let (c, made, machine) = setUp()
        c._handshakeTimeout = .milliseconds(200)
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect() }
        let sending = Task { await ShareDelivery.sendNow(item, via: c) }
        await settle(700)
        let said = mac.heard()
        #expect(said.first?["t"] as? String == "hello")
        #expect((said.first?["caps"] as? [String])?.contains("send-only") == true)
        let asked = try #require(sends(said).first, "sent right behind the hello, before any welcome")
        #expect(made.relay.count == 1)
        #expect(kept(item), "kept until the Mac has it")
        try mac.answer(asked["id"] as! String)
        #expect(await sending.value == .sent)
        #expect(!kept(item))
    }

    @Test func aLineThatDropsMidSendGoesAgainUnderTheSameId() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect() }
        let sending = Task { await ShareDelivery.sendNow(item, via: c) }
        await settle(300)
        let first = try #require(sends(mac.heard()).first)
        made.relay[0].emit(.closed(code: 1006, reason: "gone"))
        await settle(1500)
        #expect(kept(item))
        let back = Mac(try #require(made.relay.last), machine)
        #expect(made.relay.count == 2)
        back.socket.emit(.opened)
        await settle(500)
        let again = try #require(sends(back.heard()).first)
        let id = { (o: [String: Any]) in (o["params"] as? [String: Any])?["localId"] as? String }
        #expect(id(first) == ShareDelivery.localId(item, chat: "main") && id(again) == id(first))
        try back.answer(again["id"] as! String)
        #expect(await sending.value == .sent)
        #expect(!kept(item))
    }

    /// The relay opens the line and says it right after, each time it is dialled.
    @Test func offlineIsWhatTheRelaySays() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect() }
        let relay = Task { @MainActor in
            var n = 0
            while !Task.isCancelled {
                if made.relay.count > n {
                    let s = made.relay[n]; n += 1
                    s.emit(.opened)
                    await settle(150)
                    s.emit(.text("{\"t\":\"offline\"}"))
                    s.emit(.closed(code: 4404, reason: "machine offline"))
                }
                await settle(20)
            }
        }
        defer { relay.cancel() }
        #expect(await ShareDelivery.sendNow(item, via: c, offlineAfter: 4) == .offline)
        #expect(kept(item))
    }

    @Test func aMacThatIsThereAndSilentIsNotCalledOffline() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect() }
        #expect(await ShareDelivery.sendNow(item, via: c, patience: 1) == .unconfirmed)
        #expect(kept(item))
        #expect(sends(mac.heard()).count == 1)
        // Opened next, the app sends what is kept, under the id the sheet used: the Mac takes it once.
        let app = Connection(machine: machine)
        app._makeTransport = c._makeTransport
        app.connect()
        defer { app.disconnect() }
        let other = Mac(try #require(made.relay.last), machine)
        other.socket.emit(.opened)
        try other.welcome()
        await settle()
        let delivering = Task { await ShareDelivery.deliverWaiting(via: app) }
        await settle(200)
        let sent = try #require(sends(other.heard()).first)
        #expect((sent["params"] as? [String: Any])?["localId"] as? String == ShareDelivery.localId(item, chat: "main"))
        try other.answer(sent["id"] as! String)
        await delivering.value
        // The app's own hook (Connection.onConnected) may have been the one sending it.
        await settle(200)
        #expect(sends(other.heard()).isEmpty, "once, not by both")
        #expect(!kept(item))
    }

    @Test func noLineAndARefusalAreSaidAsWhatTheyAre() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect() }
        #expect(await ShareDelivery.sendNow(item, via: c, patience: 0.5) == .noLine)
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let sending = Task { await ShareDelivery.sendNow(item, via: c) }
        await settle(300)
        let id = try #require(sends(mac.heard()).first)["id"] as! String
        mac.socket.emit(.text(try mac.sealer.seal("{\"t\":\"res\",\"id\":\"\(id)\",\"ok\":false,\"error\":{\"code\":\"not-found\",\"message\":\"no such chat\"}}")))
        #expect(await sending.value == .gone)
        // Kept with everything in it, and no destination: the app asks for one, and nothing sends it by itself.
        let left = ShareInbox.current(item)
        #expect(kept(item) && left.chatId == nil && left.workspaceId == nil && left.gone == "“Fix the header”")
        #expect(left.note == "look" && ShareInbox.imageDatas(left).first?.count == 270_000)
        await ShareDelivery.deliverWaiting(via: c)
        await settle()
        #expect(sends(mac.heard()).isEmpty)
        // Aimed at another chat, it goes there.
        var again = left
        again.workspaceId = "w"; again.chatId = "other"; again.gone = nil
        ShareInbox.update(again)
        let second = Task { await ShareDelivery.sendNow(again, via: c) }
        await settle(300)
        let sent = try #require(sends(mac.heard()).first)
        #expect((sent["params"] as? [String: Any])?["chatId"] as? String == "other")
        try mac.answer(sent["id"] as! String)
        #expect(await second.value == .sent)
        #expect(!kept(item))
    }

    /// Kept from an earlier time, its chat deleted since: the app is told to ask, once.
    @Test func aKeptItemWhoseChatIsGoneIsAskedAbout() async throws {
        // Not the test host's own app: it would send this Mac's items first.
        let hook = Connection.onConnected
        Connection.onConnected = nil
        defer { Connection.onConnected = hook }
        let (c, made, machine) = setUp()
        c.sendOnly = false
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let item = try photo(machine)
        defer { ShareInbox.remove(item); c.disconnect(); OfflineCache.remove(machine.id) }
        try mac.welcome()
        await settle()
        _ = mac.heard()
        let asking = Task { await ShareDelivery.deliverWaiting(via: c) }
        await settle(300)
        let id = try #require(sends(mac.heard()).first)["id"] as! String
        try no(mac, id, "not-found", "no such chat")
        #expect(await asking.value)
        #expect(ShareInbox.current(item).workspaceId == nil)
        #expect(kept(item))
        #expect(await ShareDelivery.deliverWaiting(via: c) == false)
    }

    private func no(_ mac: Mac, _ id: String, _ code: String, _ why: String) throws {
        mac.socket.emit(.text(try mac.sealer.seal("{\"t\":\"res\",\"id\":\"\(id)\",\"ok\":false,\"error\":{\"code\":\"\(code)\",\"message\":\"\(why)\"}}")))
    }

    /// A link, words and a note for an ordinary chat or an agent: the same message a Conductor would get.
    @Test func aChatGetsWhatAConductorGets() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        defer { c.disconnect() }
        for chat in ["plain-chat", "agent-chat"] {
            let item = try #require(ShareInbox.save(text: "https://example.com", imageDatas: [Data([1, 2])],
                                                    destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: machine.id,
                                                                       workspaceId: "w", chatId: chat, note: "read this")))
            defer { ShareInbox.remove(item) }
            let sending = Task { await ShareDelivery.sendNow(item, via: c) }
            await settle(300)
            let asked = try #require(sends(mac.heard()).first)
            let p = try #require(asked["params"] as? [String: Any])
            #expect(p["chatId"] as? String == chat)
            #expect(p["text"] as? String == "read this\n\nhttps://example.com")
            #expect((p["images"] as? [Any])?.count == 1)
            try mac.answer(asked["id"] as! String)
            #expect(await sending.value == .sent)
            #expect(!kept(item))
        }
    }

    /// The new chat is made, and the line drops before the message is confirmed: it goes again into that chat.
    @Test func aNewChatIsMadeOnceHoweverOftenItIsTried() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        let item = try #require(ShareInbox.save(text: "words", imageDatas: [],
                                                destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: machine.id,
                                                                   workspaceId: "__desktop_chat__", chatId: nil, spaceId: "hobby")))
        defer { ShareInbox.remove(item); c.disconnect() }
        let sending = Task { await ShareDelivery.sendNow(item, via: c) }
        await settle(300)
        let create = try #require(mac.heard().first { $0["method"] as? String == "chat.create" })
        let p = try #require(create["params"] as? [String: Any])
        #expect(p["spaceId"] as? String == "hobby")
        #expect(p["requestId"] as? String == ShareDelivery.requestId(item))
        mac.socket.emit(.text(try mac.sealer.seal("{\"t\":\"res\",\"id\":\"\(create["id"] as! String)\",\"ok\":true,\"result\":{\"chatId\":\"new1\",\"spaceId\":\"hobby\"}}")))
        await settle(200)
        #expect(ShareInbox.current(item).chatId == "new1")
        made.relay[0].emit(.closed(code: 1006, reason: "gone"))
        await settle(1500)
        let back = Mac(try #require(made.relay.last), machine)
        back.socket.emit(.opened)
        await settle(500)
        let said = back.heard()
        #expect(!said.contains { $0["method"] as? String == "chat.create" })
        let again = try #require(sends(said).first)
        #expect((again["params"] as? [String: Any])?["chatId"] as? String == "new1")
        try back.answer(again["id"] as! String)
        #expect(await sending.value == .sent)
        #expect(!kept(item))
    }

    private func ok(_ mac: Mac, _ f: [String: Any], _ result: String = "{}") throws {
        mac.socket.emit(.text(try mac.sealer.seal("{\"t\":\"res\",\"id\":\"\(f["id"] as! String)\",\"ok\":true,\"result\":\(result)}")))
    }
    private func params(_ f: [String: Any]) -> [String: Any] { f["params"] as? [String: Any] ?? [:] }
    private func words(_ m: PairedMachine, _ workspace: String, _ chat: String?) throws -> ShareInbox.Item {
        try #require(ShareInbox.save(text: "words", imageDatas: [],
                                     destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: m.id, workspaceId: workspace, chatId: chat, place: chat ?? "new")))
    }
    /// The app's own link, up, with nothing of the test host's in between.
    private func appLink() async throws -> (Connection, Mac, PairedMachine, () -> Void) {
        let hook = Connection.onConnected
        Connection.onConnected = nil
        let (c, made, machine) = setUp()
        c.sendOnly = false
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        try mac.welcome()
        await settle()
        _ = mac.heard()
        return (c, mac, machine, { c.disconnect(); Connection.onConnected = hook; OfflineCache.remove(machine.id); ShareSnapshot.remove(machineId: machine.id) })
    }

    /// New chat in A is made and the message refused; then New chat in B. It must be another chat, asked for as another.
    @Test func aNewChatInAnotherProjectIsAnotherChat() async throws {
        let (c, mac, machine, done) = try await appLink()
        let item = try words(machine, "A", nil)
        defer { ShareInbox.remove(item); done() }
        let first = Task { await ShareDelivery.deliver(item, via: c) }
        await settle(200)
        let a = try #require(mac.heard().first { $0["method"] as? String == "chat.create" })
        try ok(mac, a, "{\"chatId\":\"in-A\"}")
        await settle(200)
        try no(mac, try #require(sends(mac.heard()).first)["id"] as! String, "agent", "no agent here")
        #expect(await first.value == .failed("no agent here"))

        var other = ShareInbox.current(item)
        other.workspaceId = "B"; other.chatId = nil
        ShareInbox.update(other)
        let second = Task { await ShareDelivery.deliver(other, via: c) }
        await settle(200)
        let b = try #require(mac.heard().first { $0["method"] as? String == "chat.create" })
        #expect(params(b)["workspaceId"] as? String == "B")
        #expect(params(b)["requestId"] as? String != params(a)["requestId"] as? String)
        try ok(mac, b, "{\"chatId\":\"in-B\"}")
        await settle(200)
        let sent = try #require(sends(mac.heard()).first)
        #expect(params(sent)["chatId"] as? String == "in-B")
        try ok(mac, sent)
        #expect(await second.value == .sent)
    }

    /// No answer from A, which may have it. To B it is another message, or the Mac says "I have that one" and the phone
    /// says B has it. To A again it is the same one.
    @Test func anotherChatIsAnotherMessageAndTheSameChatTheSameOne() async throws {
        let (c, mac, machine, done) = try await appLink()
        let item = try words(machine, "w", "A")
        defer { ShareInbox.remove(item); done() }
        var ids: [String] = []
        for chat in ["A", "B", "A", "B"] {
            var aimed = ShareInbox.current(item)
            aimed.workspaceId = "w"; aimed.chatId = chat
            ShareInbox.update(aimed)
            let going = Task { await ShareDelivery.deliver(aimed, via: c) }
            await settle(200)
            let f = try #require(sends(mac.heard()).first)
            #expect(params(f)["chatId"] as? String == chat)
            let id = try #require(params(f)["localId"] as? String)
            #expect(id.count <= 80)
            ids.append(id)
            try no(mac, f["id"] as! String, "timeout", "no answer")
            _ = await going.value
        }
        #expect(ids[0] != ids[1])
        #expect(ids[0] == ids[2] && ids[1] == ids[3])
        // What an earlier build sent it under: a share waiting across the update still goes once.
        #expect(ids[0] == "share-" + item.id)
    }

    /// The inbox sheet: no answer from A leaves the item to choose again and says where it may be; B then gets it once,
    /// and what has gone out is not sent again.
    @Test func choosingAgainAfterNoAnswerSaysWhereItMayBe() async throws {
        let (c, mac, machine, done) = try await appLink()
        let item = try words(machine, "w", "A")
        defer { ShareInbox.remove(item); done() }
        let first = Task { await ShareDelivery.redirect(item, via: c) }
        await settle(200)
        let a = try #require(sends(mac.heard()).first)
        #expect(await ShareDelivery.redirect(item, via: c) != .sent)
        try no(mac, a["id"] as! String, "timeout", "no answer")
        #expect(await first.value == .unconfirmed)
        let left = ShareInbox.current(item)
        #expect(left.chatId == nil && left.workspaceId == nil && left.maybeIn == "A")

        var other = item // as the sheet's row still has it
        other.chatId = "B"; other.place = "B"
        let second = Task { await ShareDelivery.redirect(other, via: c) }
        await settle(200)
        let b = try #require(sends(mac.heard()).first)
        #expect(params(b)["chatId"] as? String == "B")
        #expect(params(b)["localId"] as? String != params(a)["localId"] as? String)
        try ok(mac, b)
        #expect(await second.value == .sent)
        #expect(!kept(item))
        #expect(await ShareDelivery.redirect(item, via: c) == .already)
        #expect(sends(mac.heard()).isEmpty)
    }

    /// The Mac's list replaces the kept one, a deleted chat with it, and the sheet's own line asks for it only then.
    @Test func theListIsAskedForWhenThePickerOpens() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        let mac = Mac(made.relay[0], machine)
        #expect(await c.refreshList() == false)
        made.relay[0].emit(.opened)
        await settle()
        #expect(!mac.heard().contains { $0["t"] as? String == "req" })
        defer { c.disconnect(); OfflineCache.remove(machine.id); ShareSnapshot.remove(machineId: machine.id) }
        let asking = Task { await c.refreshList() }
        let results: [String: String] = [
            "tree.list": "[{\"id\":\"f\",\"name\":\"__flat\",\"color\":\"\",\"workspaces\":[{\"id\":\"w\",\"name\":\"api\",\"path\":\"/api\",\"kind\":\"code\",\"status\":\"idle\"}]}]",
            "chat.list": "[{\"id\":\"c\",\"workspaceId\":\"w\",\"title\":\"Hi\",\"updatedAt\":1,\"live\":false}]",
            "spaces.list": "{\"spaces\":[],\"active\":\"\"}", "worktrees.list": "[]"]
        var asked: [String] = []
        for _ in 0..<40 {
            await settle(30)
            for f in mac.heard() {
                guard let method = f["method"] as? String, let id = f["id"] as? String else { continue }
                asked.append(method)
                mac.socket.emit(.text(try mac.sealer.seal("{\"t\":\"res\",\"id\":\"\(id)\",\"ok\":true,\"result\":\(results[method] ?? "{}")}")))
            }
            if asked.contains("worktrees.list") { break }
        }
        #expect(await asking.value)
        #expect(asked == ["tree.list", "chat.list", "spaces.list", "worktrees.list"])
        #expect(c.chats.map(\.id) == ["c"] && c.flatProjects.map(\.name) == ["api"])
        #expect(c.listAsked == 0)
    }

    /// The sheet's empty welcome must not empty what the app and the picker keep.
    @Test func theSheetsWelcomeReplacesNothingKept() async throws {
        let (c, made, machine) = setUp()
        c.connect()
        made.relay[0].emit(.opened)
        await settle()
        let mac = Mac(made.relay[0], machine)
        _ = mac.heard()
        try mac.welcome()
        await settle(200)
        #expect(c.state == .connected)
        #expect(OfflineCache.load(machine.id, "chats", as: [WireChat].self) == nil)
        #expect(!ShareSnapshot.load().contains { $0.id == machine.id })
        // Nor does it ask the Mac for more.
        #expect(mac.heard().isEmpty)
        c.disconnect()
    }
}
