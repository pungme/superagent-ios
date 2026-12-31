import CryptoKit
import Foundation
import Network
import os
import Testing
@testable import SuperAgent

/// The same-Wi-Fi link: the handshake (the desktop checks the same vectors), whom it is tried with,
/// and moving between it and the relay without losing or doubling anything.
@MainActor
@Suite(.serialized)
struct DirectLinkTests {
    final class Marker {}
    static func hex(_ s: String) -> Data {
        var d = Data(), i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return d
    }
    static func raw(_ k: SymmetricKey) -> Data { k.withUnsafeBytes { Data($0) } }

    @Test func handshakeMatchesTheDesktop() throws {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "direct-vectors", withExtension: "json"))
        let v = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        let own = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Self.hex(v["phonePrivateHex"]!))
        let h = DirectHandshake(secret: Self.hex(v["secretHex"]!), machineId: v["machineId"]!, own: own,
                                now: Date(timeIntervalSince1970: Double(v["unixSeconds"]!)!))
        #expect(h.hello == Self.hex(v["helloHex"]!))
        let answer = Self.hex(v["answerHex"]!)
        let keys = try #require(h.finish(answer))
        #expect(Self.raw(keys.m2p) == Self.hex(v["keyM2pHex"]!))
        #expect(Self.raw(keys.p2m) == Self.hex(v["keyP2mHex"]!))
        // One bit off, the phone's own words sent back, a Mac answering another connection: not our Mac.
        for i in [0, 40] { var bad = answer; bad[i] ^= 1; #expect(h.finish(bad) == nil) }
        #expect(h.finish(h.hello) == nil)
        #expect(h.finish(answer.dropLast()) == nil)
        #expect(DirectHandshake(secret: Self.hex(v["secretHex"]!), machineId: v["machineId"]!).finish(answer) == nil)
        // Another pairing secret.
        #expect(DirectHandshake(secret: Data(repeating: 9, count: 32), machineId: v["machineId"]!, own: own).finish(answer) == nil)
    }

    @Test func onlyPrivateAddressesOnThisNetworkAreTried() {
        let wifi = [DirectReach.Interface(address: DirectReach.ip("192.168.1.30")!, mask: DirectReach.ip("255.255.255.0")!)]
        #expect(DirectReach.near(["192.168.1.20", "10.0.0.4", "192.168.2.20", "8.8.8.8", "evil.example", "192.168.1"], interfaces: wifi) == ["192.168.1.20"])
        #expect(DirectReach.near(["192.168.1.20"], interfaces: []).isEmpty)
        let open = [DirectReach.Interface(address: DirectReach.ip("84.1.2.3")!, mask: DirectReach.ip("255.255.0.0")!)]
        #expect(DirectReach.near(["84.1.2.4"], interfaces: open).isEmpty, "never a public address")
    }

    @Test func aMissingFrameIsNoticedOnTheDirectLink() throws {
        let k = SymmetricKey(data: Data(repeating: 1, count: 32)), a = Data("x".utf8)
        var s = Sealer(key: k, aad: a), o = Opener(key: k, aad: a, gapless: true)
        let one = try s.seal("1"); _ = try s.seal("2"); let three = try s.seal("3")
        #expect(o.open(one) == "1")
        #expect(o.open(three) == nil)
    }

    // MARK: Moving

    final class Fake: DirectLink, @unchecked Sendable {
        let emit: @Sendable (RelayTransport.Event) -> Void
        let keys: DeviceKeys?
        let host: String?
        private let lock = NSLock()
        private var _closed = false
        private var _texts: [String] = []
        var closed: Bool { lock.withLock { _closed } }
        var texts: [String] { lock.withLock { _texts } }
        init(host: String?, keys: DeviceKeys?, emit: @escaping @Sendable (RelayTransport.Event) -> Void) { self.host = host; self.keys = keys; self.emit = emit }
        func connect(relay: String, machineId: String) {}
        func send(_ text: String) { lock.withLock { _texts.append(text) } }
        func close() { lock.withLock { _closed = true } }
    }
    final class Made: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Fake] = []
        func add(_ f: Fake) { lock.withLock { all.append(f) } }
        var relay: [Fake] { lock.withLock { all.filter { $0.host == nil } } }
        var direct: [Fake] { lock.withLock { all.filter { $0.host != nil } } }
    }
    /// The Mac's end of one socket.
    final class Mac {
        let socket: Fake
        var sealer: Sealer
        var opener: Opener
        var read = 0
        init(_ s: Fake, _ machine: PairedMachine) {
            socket = s
            let k = s.keys ?? DeviceKeys(secret: machine.secret, machineId: machine.id)
            sealer = Sealer(key: k.m2p, aad: aad(machineId: machine.id, direction: .m2p))
            opener = Opener(key: k.p2m, aad: aad(machineId: machine.id, direction: .p2m))
        }
        func say(_ o: [String: Any]) throws {
            socket.emit(.text(try sealer.seal(String(decoding: JSONSerialization.data(withJSONObject: o, options: .sortedKeys), as: UTF8.self))))
        }
        /// An answer, in the order the Mac writes it (`t` first).
        func answer(_ id: String) throws { socket.emit(.text(try sealer.seal("{\"t\":\"res\",\"id\":\"\(id)\",\"ok\":true,\"result\":{}}"))) }
        func welcome() throws { try say(["t": "welcome", "machine": ["name": "Mac", "appVersion": "9", "protocol": 1], "tree": [], "chats": []]) }
        func event(_ seq: Int, _ text: String) throws {
            try say(["t": "event", "event": ["chatId": "c", "seq": seq, "ts": seq * 1000, "data": ["kind": "assistant", "id": "a\(seq)", "text": text]]])
        }
        /// What the phone said since last asked.
        func heard() -> [[String: Any]] {
            let new = socket.texts.dropFirst(read)
            read += new.count
            return new.compactMap { opener.open($0) }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
    }

    private func setUp(near: Bool = true) -> (Connection, Made, PairedMachine) {
        Connection.directEnabled = true
        Connection.inFront = { true }
        let machine = PairedMachine(id: "direct-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid", deviceId: "d",
                                    secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let c = Connection(machine: machine)
        let made = Made()
        c._makeTransport = { emit in let f = Fake(host: nil, keys: nil, emit: emit); made.add(f); return f }
        c._makeDirect = { host, emit in
            let f = Fake(host: host, keys: DeviceKeys(m2p: SymmetricKey(size: .bits256), p2m: SymmetricKey(size: .bits256)), emit: emit)
            made.add(f); return f
        }
        c._near = { near ? $0 : [] }
        c._directBackoff = 0.3
        return (c, made, machine)
    }
    private func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private let offer: [String: Any] = ["t": "direct", "v": 1, "port": 5000, "hosts": ["192.168.1.20"]]

    /// Connected through the relay, told where the Mac is, and a direct socket being tried.
    private func trying() async throws -> (Connection, Made, PairedMachine, Mac, Mac) {
        let (c, made, machine) = setUp()
        c.connect()
        let relay = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        try relay.welcome()
        try relay.say(offer)
        await settle()
        #expect(c.state == .connected)
        #expect(c.route == .relay)
        let d = try #require(made.direct.first)
        #expect(d.host == "192.168.1.20")
        return (c, made, machine, relay, Mac(d, machine))
    }

    @Test func movesMidMessageWithNothingLostOrDoubled() async throws {
        let (c, made, _, relay, near) = try await trying()
        c.reportPresence(active: true, pushToken: "p")
        c.subscribe(chatId: "c")
        try relay.event(1, "one")
        await settle()
        c.sendMessage(chatId: "c", text: "sent on the relay")
        let slow = Task { try await c.rpc("git.push") as JSONValue }
        await settle()
        // Everything asked for on the relay so far (the splits, the workspaces, a slow push), unanswered
        // but for the message: the link does not move while one is (see the next test).
        var owed = relay.heard().filter { $0["t"] as? String == "req" }
        let sent = try #require(owed.firstIndex { $0["method"] as? String == "chat.send" })
        try relay.answer(owed.remove(at: sent)["id"] as! String)
        let asked = try #require(owed.first { $0["method"] as? String == "git.push" })
        await settle()
        // The Mac answers the handshake; the hello goes, still through the relay for everything else.
        near.socket.emit(.opened)
        await settle()
        #expect(near.heard().map { $0["t"] as? String } == ["hello"])
        #expect(c.route == .relay)
        try near.welcome()
        await settle()
        #expect(c.route == .sameWiFi)
        #expect(c.state == .connected)
        // The answer still owed comes on the old socket, which is kept for it and only then let go.
        #expect(made.relay[0].closed == false)
        #expect(c.transcripts["c"]?.outbox.first?.status == .sent)
        // The old link's last event, and the same one again on the new link, with the next.
        try relay.event(2, "two")
        for o in owed where o["id"] as? String != asked["id"] as? String { try relay.answer(o["id"] as! String) }
        await settle()
        #expect(made.relay[0].closed == false, "one answer still to come")
        try relay.answer(asked["id"] as! String)
        try near.event(2, "two")
        try near.event(3, "three")
        await settle(120)
        _ = try await slow.value
        #expect(made.relay[0].closed)
        #expect(c.transcripts["c"]?.outbox.first?.status == .sent)
        #expect(c.transcripts["c"]?.events.map(\.seq) == [1, 2, 3])
        // On the new link: presence again, the chat from where it stood, and no second send.
        let said = near.heard()
        #expect(said.contains { $0["method"] as? String == "device.presence" })
        #expect(said.first { $0["t"] as? String == "subscribe" }?["afterSeq"] as? Int == 1)
        #expect(!said.contains { $0["method"] as? String == "chat.send" })
        c.disconnect()
    }

    /// Two messages written one after the other reach the agent in that order, whatever the relay does.
    @Test func anUnansweredMessageKeepsTheLinkSoTheNextCannotOvertakeIt() async throws {
        let (c, made, _, relay, near) = try await trying()
        c.sendMessage(chatId: "c", text: "first")
        await settle()
        let first = try #require(relay.heard().first { $0["method"] as? String == "chat.send" })
        near.socket.emit(.opened); await settle()
        if !near.socket.closed { try near.welcome(); await settle() }
        c.sendMessage(chatId: "c", text: "second")
        await settle()
        #expect(!near.heard().contains { $0["method"] as? String == "chat.send" }, "second must not go another way than first")
        let second = try #require(relay.heard().first { $0["method"] as? String == "chat.send" })
        #expect(c.route == .relay)
        // Both answered: now it moves, by itself.
        try relay.answer(first["id"] as! String)
        try relay.answer(second["id"] as! String)
        await settle(2300)
        #expect(made.direct.count == 2)
        c.disconnect()
    }

    /// Something slow asked for on the relay (its own limit is 30 s) is not called lost 10 s after the move.
    @Test func anAnswerThatTakesLongerThanTenSecondsIsStillHeardAfterTheMove() async throws {
        let (c, made, _, relay, near) = try await trying()
        let slow = Task { try await c.rpc("git.push") as JSONValue }
        await settle()
        let asked = try #require(relay.heard().first { $0["method"] as? String == "git.push" })
        near.socket.emit(.opened); await settle()
        try near.welcome(); await settle()
        #expect(c.route == .sameWiFi)
        await settle(10_500)
        #expect(made.relay[0].closed == false)
        try relay.answer(asked["id"] as! String)
        _ = try await slow.value
        c.disconnect()
    }

    @Test func aDirectLinkThatDiesGoesToTheRelayAtOnceAndSendsTheCutMessageAgain() async throws {
        let (c, made, machine, _, near) = try await trying()
        near.socket.emit(.opened); await settle()
        try near.welcome(); await settle()
        #expect(c.route == .sameWiFi)
        c.sendMessage(chatId: "c", text: "cut off")
        await settle()
        let first = try #require(near.heard().first { $0["method"] as? String == "chat.send" })
        near.socket.emit(.closed(code: -1, reason: "the Wi-Fi went"))
        await settle(40)
        // No wait of a second first.
        #expect(made.relay.count == 2)
        let back = Mac(made.relay[1], machine)
        made.relay[1].emit(.opened)
        try back.welcome()
        await settle()
        #expect(c.state == .connected)
        #expect(c.route == .relay)
        let again = try #require(back.heard().first { $0["method"] as? String == "chat.send" })
        let id = { (o: [String: Any]) in (o["params"] as? [String: Any])?["localId"] as? String }
        #expect(id(first) != nil && id(first) == id(again), "the same id: the Mac takes it once")
        // And it finds its way back to the direct link, after a wait.
        try back.answer(again["id"] as! String)
        try back.say(offer)
        await settle(500)
        #expect(made.direct.count == 2)
        c.disconnect()
        #expect(made.direct[1].closed)
    }

    @Test func aReplyBeingTypedOutIsNotMovedUnderneath() async throws {
        let (c, made, _, relay, near) = try await trying()
        c.subscribe(chatId: "c")
        near.socket.emit(.opened); await settle()
        try relay.say(["t": "delta", "chatId": "c", "text": "Half a sen"])
        await settle()
        try near.welcome(); await settle()
        #expect(c.route == .relay)
        #expect(made.direct[0].closed)
        try relay.say(["t": "delta", "chatId": "c", "text": "tence"])
        await settle()
        #expect(c.stream("c").text == "Half a sentence")
        c.disconnect()
    }

    @Test func aRefusedOrBlockedNetworkLeavesTheRelayAloneAndStopsAsking() async throws {
        let (c, made, _, relay, near) = try await trying()
        near.socket.emit(.closed(code: DirectTransport.deniedCode, reason: "local network not allowed"))
        await settle(900)
        #expect(made.direct.count == 1, "not allowed: not tried again by itself")
        #expect(c.state == .connected && c.route == .relay && made.relay.count == 1)
        #expect(c.lastError == nil, "nothing to tell the person")
        c.connect() // back at the front (from Settings, perhaps): once more
        await settle()
        #expect(made.direct.count == 2)
        // A guest network that lets nothing through: each wait is longer than the last.
        made.direct[1].emit(.closed(code: -1, reason: "no answer")); await settle(400)
        #expect(made.direct.count == 3)
        made.direct[2].emit(.closed(code: -1, reason: "no answer")); await settle(400)
        #expect(made.direct.count == 3)
        #expect(relay.heard().filter { $0["t"] as? String == "hello" }.count == 1)
        c.disconnect()
    }

    /// The share sheet speaks as this same phone. It never goes direct, but a hello without the word would
    /// tell the Mac this app cannot, and the Mac would stop listening for the app itself.
    @Test func theShareSheetDoesNotTellTheMacToStopListening() async throws {
        let (c, made, machine) = setUp()
        Connection.directEnabled = false
        defer { Connection.directEnabled = true }
        c.connect()
        let relay = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        await settle()
        let hello = try #require(relay.heard().first { $0["t"] as? String == "hello" })
        #expect((hello["caps"] as? [String])?.contains("direct") == true)
        try relay.welcome()
        try relay.say(offer)
        await settle()
        #expect(made.direct.isEmpty)
        c.disconnect()
    }

    @Test func waitsBehindASystemQuestion() async throws {
        let (c, made, machine) = setUp()
        Connection.inFront = { false }
        defer { Connection.inFront = { true } }
        c.connect()
        let relay = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        try relay.welcome()
        try relay.say(offer)
        await settle()
        #expect(made.direct.isEmpty)
        Connection.inFront = { true }
        c.connect() // the question answered: the app is in front again
        #expect(made.direct.count == 1)
        c.disconnect()
    }

    @Test func aMacFromBeforeAnotherVersionOrAnotherNetworkStaysOnTheRelay() async throws {
        for (near, say) in [(true, nil), (true, ["t": "direct", "v": 2, "port": 5000, "hosts": ["192.168.1.20"]]), (false, offer)] as [(Bool, [String: Any]?)] {
            let (c, made, machine) = setUp(near: near)
            c.connect()
            let relay = Mac(made.relay[0], machine)
            made.relay[0].emit(.opened)
            try relay.welcome()
            if let say { try relay.say(say) }
            await settle()
            #expect(c.state == .connected && made.direct.isEmpty)
            c.disconnect()
        }
    }

    @Test func startsOnTheDirectLinkWhereItWorkedAndFallsBackWhenItDoesNotAnswer() async throws {
        let (c, made, machine, _, near) = try await trying()
        near.socket.emit(.opened); await settle()
        try near.welcome(); await settle()
        c.disconnect()
        #expect(near.socket.closed)
        c._directTimeout = .milliseconds(120)
        c.connect()
        #expect(made.relay.count == 1 && made.direct.count == 2)
        // Nothing is said before the Mac has proved itself, not even that the app is in front.
        c.reportPresence(active: true)
        #expect(made.direct[1].texts.isEmpty)
        // Tapping the Mac to retry, just after the handshake and before the welcome: a new socket,
        // and again not a word on it.
        made.direct[1].emit(.opened); await settle(30)
        #expect(made.direct[1].texts.count == 1)
        c.retryNow()
        c.reportPresence(active: true)
        #expect(made.direct.count == 3 && made.direct[2].texts.isEmpty)
        await settle(200)
        #expect(made.direct[2].closed)
        #expect(made.relay.count == 2)
        let back = Mac(made.relay[1], machine)
        made.relay[1].emit(.opened)
        try back.welcome()
        await settle()
        #expect(c.state == .connected && c.route == .relay)
        c.disconnect()
    }

    // MARK: The real socket

    /// A listener that is not our Mac: it gets 64 random-looking bytes and nothing else.
    @Test func aStrangerAtThatAddressLearnsNothing() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let heard = OSAllocatedUnfairLock(initialState: Data())
        listener.newConnectionHandler = { conn in
            conn.start(queue: .global())
            @Sendable func read() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, end, _ in
                    if let d { heard.withLock { $0 += d }; conn.send(content: Data(repeating: 5, count: 64), completion: .contentProcessed { _ in }) }
                    if !end { read() }
                }
            }
            read()
        }
        listener.start(queue: .global())
        while listener.port == nil || listener.port == .any { await settle(20) }
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let t = DirectTransport(host: "127.0.0.1", port: Int(listener.port!.rawValue), secret: Data(repeating: 7, count: 32), machineId: "m") { e in
            if case .closed(_, let why) = e { events.withLock { $0.append(why) } } else { events.withLock { $0.append("\(e)") } }
        }
        t.connect(relay: "", machineId: "m")
        await settle(500)
        #expect(events.withLock { $0 } == ["not our Mac"])
        #expect(heard.withLock { $0.count } == 64)
        listener.cancel()
    }

    /// The Mac's half of the handshake (desktop direct-crypto.ts), as far as an answer the phone takes.
    nonisolated private static func answer(_ hello: Data, secret: Data, machineId: String) throws -> Data {
        let label = "sa-direct-1", e = Data(hello.prefix(32)), mac = Curve25519.KeyAgreement.PrivateKey()
        let f = mac.publicKey.rawRepresentation
        let psk = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data(machineId.utf8),
                                         info: Data("\(label)-psk".utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
        let shared = try mac.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: e)).withUnsafeBytes { Data($0) }
        let t = Data(SHA256.hash(data: Data((label + machineId).utf8) + e + f))
        let okm = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: shared + psk), salt: t,
                                         info: Data("\(label)-keys".utf8), outputByteCount: 96).withUnsafeBytes { Data($0) }
        return f + Data(HMAC<SHA256>.authenticationCode(for: Data("\(label) mac".utf8) + t, using: SymmetricKey(data: okm.suffix(32))))
    }

    /// The last word (a removed Mac's `activity.forget`) reaches our Mac whole and the link then closes, once; whoever
    /// has not proved to be our Mac gets the phone's hello and no more.
    @Test(arguments: [true, false]) func theLastWordOnTheSameWiFi(ours: Bool) async throws {
        let secret = Data(repeating: 7, count: 32)
        let heard = OSAllocatedUnfairLock(initialState: (data: Data(), ended: false))
        let listener = try NWListener(using: .tcp, on: .any)
        defer { listener.cancel() }
        listener.newConnectionHandler = { conn in
            conn.start(queue: .global())
            @Sendable func read() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, end, error in
                    let all = heard.withLock { h in h.data += d ?? Data(); if end || error != nil { h.ended = true }; return h.data }
                    if ours, all.count == DirectHandshake.bytes, d != nil, let a = try? Self.answer(all, secret: secret, machineId: "m") {
                        conn.send(content: a, completion: .contentProcessed { _ in })
                    }
                    if !end, error == nil { read() }
                }
            }
            read()
        }
        listener.start(queue: .global())
        while listener.port == nil || listener.port == .any { await settle(20) }
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let t = DirectTransport(host: "127.0.0.1", port: Int(listener.port!.rawValue), secret: secret, machineId: "m") { e in
            events.withLock { if case .closed = e { $0.append("closed") } else if case .opened = e { $0.append("opened") } else { $0.append("other") } }
        }
        t.connect(relay: "", machineId: "m")
        for _ in 0..<50 where ours ? t.keys == nil : heard.withLock({ $0.data.count }) < DirectHandshake.bytes { await settle(20) }
        #expect((t.keys != nil) == ours)
        t.sendLast("the last word")
        for _ in 0..<50 where !heard.withLock({ $0.ended }) { await settle(20) }
        #expect(heard.withLock { $0.ended })
        #expect(heard.withLock { Data($0.data.dropFirst(DirectHandshake.bytes)) } == (ours ? Data([0, 0, 0, 13]) + Data("the last word".utf8) : Data()))
        // The two-second limit after it closes nothing a second time.
        await settle(Int(lastWordLimit * 1000) + 300)
        #expect(events.withLock { $0 } == (ours ? ["opened", "closed"] : ["closed"]))
    }
}
