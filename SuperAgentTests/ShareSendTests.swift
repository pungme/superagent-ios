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
                                                        workspaceId: "w", chatId: "main", note: "look", conductor: true)))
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
        #expect(id(first) == ShareDelivery.localId(item) && id(again) == id(first))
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
        #expect((sent["params"] as? [String: Any])?["localId"] as? String == ShareDelivery.localId(item))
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
        #expect(await sending.value == .refused("no such chat"))
        #expect(kept(item))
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
