import Testing
import Foundation
@testable import SuperAgent

/// Phone work package B: reading a chat back to its start, pins, Until done, @ files, Edit & resend. The Mac is
/// played frame by frame, by the rules of its `history-rpc.ts`.
@MainActor
struct HistoryPackageTests {
    final class Mac { var log: [(id: String, method: String, p: [String: JSONValue])] = [] }

    private let me = ChatReader()

    private func make(history: Int? = 1) async -> (Connection, Mac) {
        let c = Connection(machine: PairedMachine(id: "history-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        let mac = Mac()
        c.frameHook = { frame in
            guard case let .req(id, method, params) = frame, case let .object(o)? = params else { return }
            mac.log.append((id, method, o))
        }
        var m = WireMachine(name: "Mac", appVersion: "2.2.0", protocolVersion: 1, remoteControl: nil, conductor: 17)
        m.packages = history.map { .init(history: $0) }
        c._applyForTests(.welcome(machine: m, tree: [], chats: []))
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
    private func user(_ seq: Int, _ from: Origin = .ios) -> WireEvent {
        WireEvent(chatId: "a", seq: seq, ts: Double(seq) * 1000, data: .user(id: "u\(seq)", text: "ask \(seq)", images: [], from: from, replyTo: nil))
    }
    private func says(_ seq: Int, chars: Int = 200) -> WireEvent {
        WireEvent(chatId: "a", seq: seq, ts: Double(seq) * 1000, data: .assistant(id: "a\(seq)", text: String(repeating: "x", count: chars)))
    }
    /// Turns of ten: a message, then nine replies.
    private func chat(_ r: ClosedRange<Int>) -> [WireEvent] { r.map { $0 % 10 == 1 ? user($0) : says($0) } }
    private func page(_ r: ClosedRange<Int>, atStart: Bool) throws -> String {
        String(decoding: try JSONEncoder().encode(WireHistoryPage(events: chat(r), atStart: atStart)), as: UTF8.self)
    }
    private func hold(_ c: Connection, _ r: ClosedRange<Int>) {
        var t = Transcript(); t.events = chat(r); t.lastSeq = r.upperBound
        c.transcripts["a"] = t
    }

    // MARK: Reading back

    @Test func pagesGoToTheFirstEventWithNothingMissing() async throws {
        let (c, mac) = await make()
        hold(c, 801...1200)
        c.startReadingBack(chatId: "a", by: me)
        for r in [401...800, 1...400] {
            let ask = Task { await c.loadOlder(chatId: "a") }
            await tick()
            #expect(mac.log.last?.method == "history.before")
            #expect(mac.log.last?.p["before"] == .number(Double(r.upperBound + 1)))
            await ok(c, mac.log.last?.id, try page(r, atStart: r.lowerBound == 1))
            #expect(await ask.value)
        }
        let t = try #require(c.transcripts["a"])
        #expect(((t.older ?? []) + t.events).map(\.seq) == Array(1...1200))
        #expect(!c.canReadBack("a"), "at the start there is nothing to ask for")
        c.stopReadingBack(chatId: "a", by: me)
        #expect(c.transcripts["a"]?.older == nil)
        #expect(c.canReadBack("a"), "let go of, it can be read again")
    }

    /// The same chat in two tiles of an iPad.
    @Test func whatOneTileReadsStaysWhileAnotherIsDone() {
        let c = Connection(machine: PairedMachine(id: "history-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        func held() -> Int? { c.transcripts["a"]?.older?.count }
        hold(c, 801...1200)
        c.startReadingBack(chatId: "a", by: me)
        c.transcripts["a"]!.prepend(chat(401...800), atStart: false)
        // The other one opens, reads, and goes back to the end.
        c.stopReadingBack(chatId: "a")
        #expect(held() == 400, "opened there: nothing is taken from this one")
        let other = ChatReader()
        c.startReadingBack(chatId: "a", by: other)
        c.stopReadingBack(chatId: "a", by: other)
        #expect(held() == 400)
        // One that was closed while it read holds nothing.
        do { let gone = ChatReader(); c.startReadingBack(chatId: "a", by: gone) }
        c.stopReadingBack(chatId: "a", by: me)
        #expect(held() == nil)
    }

    @Test func whatArrivesMeanwhileLeavesNoHole() {
        var t = Transcript(); t.events = chat(1...900); t.lastSeq = 900; t.older = []
        for s in 901...1400 { let took = t.apply(says(s)); #expect(took) }
        #expect(t.events.count <= Transcript.keep + 200)
        #expect(((t.older ?? []) + t.events).map(\.seq) == Array(1...1400))
        // Nobody reading: the oldest go, as before.
        var plain = Transcript(); plain.events = chat(1...900); plain.lastSeq = 900
        for s in 901...1400 { _ = plain.apply(says(s)) }
        #expect(plain.older == nil && plain.events.count <= Transcript.keep + 200)
    }

    @Test func aPageForAChatClearedMeanwhileIsNotTaken() async throws {
        let (c, mac) = await make()
        hold(c, 801...1200)
        c.startReadingBack(chatId: "a", by: me)
        let ask = Task { await c.loadOlder(chatId: "a") }
        await tick()
        c._applyForTests(.reset(chatId: "a"))
        await ok(c, mac.log.last?.id, try page(401...800, atStart: false))
        #expect(await ask.value == false)
        #expect(c.transcripts["a"]?.events.isEmpty == true && c.transcripts["a"]?.older == nil)
    }

    @Test func aPageThatDidNotComeSaysWhyAndCanBeAskedAgain() async throws {
        let (c, mac) = await make()
        hold(c, 801...1200)
        c.startReadingBack(chatId: "a", by: me)
        let ask = Task { await c.loadOlder(chatId: "a") }
        await tick()
        await no(c, mac.log.last?.id, "timeout", "the Mac did not answer")
        #expect(await ask.value == false)
        #expect(c.historyState.trouble["a"] == "the Mac did not answer")
        let again = Task { await c.loadOlder(chatId: "a") }
        await tick()
        await ok(c, mac.log.last?.id, try page(401...800, atStart: false))
        #expect(await again.value)
        #expect(c.historyState.trouble["a"] == nil)
    }

    @Test(arguments: [nil, 0] as [Int?])
    func anOlderMacIsAskedNothing(level: Int?) async {
        let (c, mac) = await make(history: level)
        hold(c, 801...1200)
        c.startReadingBack(chatId: "a", by: me)
        #expect(!c.canReadBack("a"))
        #expect(await c.loadOlder(chatId: "a") == false)
        await c.refreshHistory(chatId: "a")
        #expect(await c.mentionFiles(chatId: "a", query: "he").isEmpty)
        #expect(mac.log.isEmpty)
    }

    /// The rows on screen keep their names while pages land above them: new names are new views, and the page jumps.
    @Test func rowsKeepTheirNamesAsPagesLand() {
        // One turn far longer than a page: message 1, then replies only.
        let all = [user(1)] + (2...900).map { says($0) } + [user(901)] + (902...1000).map { says($0) }
        var read = ReadBack(breaks: [701])
        var t = Transcript(); t.events = Array(all[700...]); t.lastSeq = 1000; t.older = []
        var named: [String: String] = [:]
        for first in [701, 401, 101, 1] {
            if first < 701 {
                t.prepend(Array(all[(first - 1)..<(t.firstSeq! - 1)]), atStart: first == 1)
                read.begin(at: first)
            }
            let turns = TurnBuilder.build(read.events(t), breaks: read.breaks)
            #expect(Set(turns.map(\.id)).count == turns.count)
            for turn in turns { for item in turn.items {
                if let was = named[item.id] { #expect(was == turn.id, "\(item.id) moved from \(was) to \(turn.id)") }
                named[item.id] = turn.id
            } }
        }
        #expect(named.count == 1000)
    }

    // MARK: How much is laid out while reading

    @Test func readingUpLeavesTheNewestRowsOut() throws {
        let turns = TurnBuilder.build(chat(1...2000))
        let items = turns.flatMap(\.items)
        let floor = items[500].id
        let end = try #require(TurnWindow.end(turns, from: floor, keep: items[505].id))
        let w = TurnWindow.between(turns, floor: floor, end: end)
        let shown = w.turns.flatMap(\.items)
        #expect(w.firstItemId == floor)
        #expect(shown.reduce(0) { $0 + $1.weight } <= TurnWindow.readingCap + 400)
        #expect(w.hidden + shown.count + w.below == items.count)
        #expect(shown.map(\.id) == items[500..<(500 + shown.count)].map(\.id))
        // What is on screen stays, however heavy the rows are.
        let heavy = TurnBuilder.build((1...50).map { says($0, chars: 30_000) }), rows = heavy.flatMap(\.items)
        let last = TurnWindow.end(heavy, from: rows[0].id, keep: rows[12].id)
        #expect(rows.firstIndex { $0.id == last }! >= 12)
        // Near the end everything is there.
        #expect(TurnWindow.end(turns, from: items[1950].id, keep: nil) == nil)
    }

    @Test func readingDownBringsTheRestBackAndReachesTheNewest() throws {
        let turns = TurnBuilder.build(chat(1...2000))
        let items = turns.flatMap(\.items)
        var floor = items[0].id
        var end = TurnWindow.end(turns, from: floor, keep: nil)
        var steps = 0
        while let e = end, steps < 100 {
            let was = items.firstIndex { $0.id == e }!
            // The reader is near the bottom of what is there.
            let top = items[was - 10].id
            let next = TurnWindow.later(turns, floor: floor, end: e, top: top, weight: 10_000)
            #expect(items.firstIndex { $0.id == next.floor }! <= was - 14, "nothing on screen is taken away")
            if let n = next.end { #expect(items.firstIndex { $0.id == n }! > was) }
            let shown = TurnWindow.between(turns, floor: next.floor, end: next.end)
            #expect(shown.turns.flatMap(\.items).reduce(0) { $0 + $1.weight } <= TurnWindow.readingCap + 10_500)
            (floor, end) = next
            steps += 1
        }
        #expect(end == nil && steps > 3)
    }

    @Test func aPinnedMessageIsFoundInItsRow() {
        let step = WireEvent(chatId: "a", seq: 3, ts: 0, data: .tool(id: "t", name: "Read", detail: "", task: nil))
        let turns = TurnBuilder.build([user(1), says(2), step, says(4)])
        #expect(TurnWindow.row(ofSeq: 4, in: turns) == "a#4")
        #expect(TurnWindow.row(ofSeq: 3, in: turns) == "g-a#3")
        #expect(TurnWindow.row(ofSeq: 9, in: turns) == nil)
    }

    // MARK: Edit & resend

    @Test func aCutHidesTheMessageAndAllAfterItAndLeavesNoGap() throws {
        let raw = #"{"chatId":"a","seq":13,"ts":1,"data":{"kind":"cut","from":11,"to":13}}"#
        let e = try JSONDecoder().decode(WireEvent.self, from: Data(raw.utf8))
        #expect(e.data == .cut(from: 11, to: 13))
        #expect(try JSONDecoder().decode(WireEvent.self, from: JSONEncoder().encode(e)) == e)
        var t = Transcript(); t.events = chat(1...12); t.lastSeq = 12; t.older = []
        let cut = t.apply(e), next = t.apply(user(14))
        #expect(cut && next)
        let turns = TurnBuilder.build(t.events)
        #expect(turns.flatMap(\.items).map(\.seq) == Array(1...10) + [14])
        #expect(t.events.map(\.seq) == Array(1...14))
        #expect(MessageActions.lastOwn(in: t.events) == 14)
    }

    /// The Mac sent in the chat while it was cutting: that message came before the cut's own number, and stays.
    @Test func aMessageThatCameWhileTheMacWasCuttingStays() {
        var t = Transcript(); t.events = chat(1...12); t.lastSeq = 12
        _ = t.apply(user(13, .desktop))
        _ = t.apply(WireEvent(chatId: "a", seq: 14, ts: 1, data: .cut(from: 11, to: 13)))
        _ = t.apply(says(15))
        #expect(TurnBuilder.build(t.events).flatMap(\.items).map(\.seq) == Array(1...10) + [13, 15])
        #expect(MessageActions.lastOwn(in: t.events) == 13)
    }

    @Test func onlyThePersonsOwnLastMessageCanBeEdited() {
        #expect(MessageActions.lastOwn(in: chat(1...25)) == 21)
        #expect(MessageActions.lastOwn(in: chat(1...25) + [user(26, .conductor)]) == nil)
        #expect(MessageActions.lastOwn(in: [says(1)]) == nil)
    }

    @Test func anEditGoesUnderOneIdHoweverOftenTheLinkDrops() async throws {
        let (c, mac) = await make()
        hold(c, 1...12)
        let id = c.sendMessage(chatId: "a", text: "say it better", edits: 11)
        await tick()
        #expect(mac.log.map(\.method) == ["history.editResend"])
        #expect(mac.log[0].p["seq"] == .number(11) && mac.log[0].p["localId"] == .string(id))
        c._dropForTests(); await tick()
        #expect(c.transcripts["a"]?.outbox.first?.text == "say it better", "the words stay")
        c._connectForTests(); await tick()
        let sent = mac.log.filter { $0.method == "history.editResend" }
        #expect(sent.count == 2 && sent.allSatisfy { $0.p["localId"] == .string(id) && $0.p["seq"] == .number(11) })
        #expect(!mac.log.contains { $0.method == "chat.send" })
    }

    @Test func aRefusedEditKeepsTheWordsAndCanGoAsAMessage() async throws {
        let (c, mac) = await make()
        hold(c, 1...12)
        let id = c.sendMessage(chatId: "a", text: "say it better", edits: 11)
        await tick()
        await no(c, mac.log.last?.id, "unavailable", "the agent is working. Nothing was removed.")
        #expect(c.transcripts["a"]?.outbox.first?.status == .failed("the agent is working. Nothing was removed."))
        #expect(c.transcripts["a"]?.events.count == 12)
        c.sendEditAsNew(chatId: "a", id: id); await tick()
        #expect(mac.log.last?.method == "chat.send" && mac.log.last?.p["text"] == .string("say it better"))
    }

    @Test func anEditForAnOlderMacIsRefusedHere() async {
        let (c, mac) = await make(history: nil)
        hold(c, 1...12)
        c.sendMessage(chatId: "a", text: "say it better", edits: 11)
        await tick()
        #expect(mac.log.isEmpty)
        guard case .failed = c.transcripts["a"]?.outbox.first?.status else { Issue.record("not refused"); return }
    }

    @Test func anUnsentEditIsStillAnEditAfterTheAppWasClosed() async {
        let id = "history-disk-\(UUID().uuidString)"
        let machine = PairedMachine(id: id, name: "Mac", relay: "wss://example.invalid", deviceId: "d",
                                    secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let a = Connection(machine: machine)
        a.keepUnsentOnDisk()
        a.sendMessage(chatId: "a", text: "say it better", edits: 11)
        let b = Connection(machine: machine)
        b.keepUnsentOnDisk()
        #expect(b.transcripts["a"]?.outbox.first?.edits == 11)
        #expect(b.transcripts["a"]?.outbox.first?.text == "say it better")
        b.discard(chatId: "a", id: b.transcripts["a"]?.outbox.first?.id ?? "")
        // One still being written, too.
        a.keepEdit("a", EditTarget(seq: 11, text: "half a sen", bare: false))
        b.restoreEdit("a")
        #expect(b.historyState.edits["a"]?.text == "half a sen")
        b.keepEdit("a", nil)
    }

    // MARK: Pins and Until done

    @Test func pinsAndUntilDoneAreTheMacs() async throws {
        let (c, mac) = await make()
        let ask = Task { await c.refreshHistory(chatId: "a") }
        await tick()
        await ok(c, mac.log.first { $0.method == "history.untilDone" }?.id, #"{"on":true,"count":2,"max":10,"note":"It asked you something","hint":"h"}"#)
        await ok(c, mac.log.first { $0.method == "history.pins" }?.id, #"{"pins":[{"id":"x","role":"user","text":"keep this","seq":4}]}"#)
        await ask.value
        #expect(c.historyState.untilDone["a"]?.count == 2)
        #expect(c.historyState.pins["a"]?.first?.seq == 4)
        let off = Task { try await c.setPinned(chatId: "a", seq: 4, id: "x", on: false) }
        await tick()
        #expect(mac.log.last?.p["id"] == .string("x") && mac.log.last?.p["on"] == .bool(false))
        await no(c, mac.log.last?.id, "not-found", "gone")
        await #expect(throws: RpcError.self) { try await off.value }
        #expect(c.historyState.pins["a"]?.count == 1, "refused: still pinned")
    }

    /// Pinned or switched on the Mac while the chat is open here: it says so, and the chat asks again.
    @Test func theMacSaysWhenPinsOrUntilDoneChanged() async throws {
        let (c, _) = await make()
        c._applyForTests(try JSONDecoder().decode(ServerFrame.self, from: Data(#"{"t":"history","chatId":"a"}"#.utf8)))
        await tick()
        #expect(c.historyState.changes["a"] == 1 && c.historyState.changes["b"] == nil)
    }

    // MARK: @

    @Test func anAtIsAFileOnlyWhereOneCanStart() {
        func q(_ s: String, _ caret: Int? = nil) -> String? { MentionRules.asked(in: s, caret: caret)?.query }
        #expect(q("@") == "")
        #expect(q("look at @src/He") == "src/He")
        #expect(q("(@hero") == "hero")
        #expect(q("me@example.com") == nil)
        #expect(q("look at @hero now") == nil)
        #expect(q("look at @hero now", 13) == "hero")
        #expect(q("no at all") == nil)
    }

    @Test func thePinnedStripSaysPlainWords() {
        #expect(PinStrip.words("Done. Three things changed:\n- **Header**: the nav collapses at `640pt`\n- **Hero**: see [the page](https://a.b)")
            == "Done. Three things changed: Header: the nav collapses at 640pt Hero: see the page")
        #expect(PinStrip.words("```swift\nlet a = 1\n```") == "let a = 1")
        #expect(PinStrip.words("Two lines,\n\nno marks: 2 - 1 = 1") == "Two lines, no marks: 2 - 1 = 1")
        #expect(PinStrip.words("![](/tmp/shot.png)") == "Picture")
    }

    @Test func aPickedFileTakesThePlaceOfWhatWasTyped() throws {
        let end = try #require(MentionRules.asked(in: "fix @he", caret: nil))
        #expect(MentionRules.put("src/Hero.tsx", for: end, in: "fix @he") == ("fix @src/Hero.tsx ", 18))
        let middle = try #require(MentionRules.asked(in: "fix @he please", caret: 7))
        #expect(MentionRules.put("a.ts", for: middle, in: "fix @he please") == ("fix @a.ts please", 10))
    }
}
