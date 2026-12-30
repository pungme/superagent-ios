import Foundation

#if DEBUG
/// `-macHistory 1` with `-sidebarHarness`: a stand-in Mac for package B. `-macHistory 0`: one from before it.
/// The chat on screen ("c1") is the END of a long one: `-historyEvents 4000` events come before it (or
/// `-historyFile <path>`: a JSON array of wire events, older than the ones shown), handed out in the Mac's page sizes.
/// `-historyPage <n>`: that many events a page instead. `-historySlow <ms>`: how long a page takes. `-historyDrop`: the link goes under the first edit, after the cut.
/// `-historyWorking`: the agent in it is still working.
/// `-historyFail <n>`: from the n-th page on none comes for 25 s. `-historyOutage <n>`: the link goes under the
/// n-th page and is back 60 s later. `-historyClear <n>`: the chat is cleared on the Mac 3 s after the n-th page.
struct HistoryHarness {
    var pins: [WirePin] = []
    var until = WireUntilDone(on: false, count: 0, max: 10, note: nil,
                              hint: "Sent on when it stops, until it says it is done: at most 10 times, 4 hours or $25. It waits when it spots a question or a step that is yours, but can miss one. It approves nothing.")
    var older: [WireEvent] = []
    /// Edits taken, by the phone's id for them.
    var cut: Set<String> = []
    var drops = 0
    var pages = 0
    var failsUntil = Date.distantPast, downUntil = Date.distantPast
}

extension Connection {
    func seedHarnessHistory(level: Int) {
        var p = info?.packages ?? WireMachine.Packages()
        p.history = level
        info?.packages = p
        guard level > 0, let t = transcripts["c1"] else { return }
        let args = ProcessInfo.processInfo.arguments
        // Its agent is done, so the last message can be edited; `-historyWorking`: not yet.
        if !args.contains("-historyWorking"), !args.contains("-liveChat"), let i = chats.firstIndex(where: { $0.id == "c1" }) { chats[i].live = false }
        func arg(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if let path = arg("-historyFile"), let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let events = try? JSONDecoder().decode([WireEvent].self, from: d) {
            historyState.harness.older = events.map { WireEvent(chatId: "c1", seq: $0.seq, ts: $0.ts, data: $0.data) }
        } else if let n = arg("-historyEvents").flatMap(Int.init) {
            // The chat's own events again and again, numbered before them: the same rows as below, thousands of them.
            let shape = t.events
            guard !shape.isEmpty else { return }
            let first = shape[0].ts
            historyState.harness.older = (0..<n).map { i in
                let e = shape[i % shape.count], r = "-h\(i / shape.count)"
                let data: WireEventData = switch e.data {
                case let .user(id, _, _, _, _): .user(id: id + r, text: "Message \(i + 1): look at this part again, and say what changed.", images: [], from: .ios, replyTo: nil)
                case let .assistant(id, text): .assistant(id: id + r, text: "Answer \(i + 1). " + text)
                case let .tool(id, name, detail, task, about, route): .tool(id: id + r, name: name, detail: detail, task: task, about: about, route: route)
                case let .toolResult(id, ok, summary, images): .toolResult(toolId: id + r, ok: ok, summary: summary, images: images)
                default: e.data
                }
                return WireEvent(chatId: "c1", seq: i + 1, ts: first - Double(n - i) * 60_000, data: data)
            }
            // What is on screen follows on from them.
            var now = t
            now.events = shape.enumerated().map { WireEvent(chatId: "c1", seq: n + 1 + $0.offset, ts: $0.element.ts, data: $0.element.data) }
            now.lastSeq = n + shape.count
            transcripts["c1"] = now
        }
        let all = historyState.harness.older + (transcripts["c1"]?.events ?? [])
        func pin(_ e: WireEvent?) {
            guard let e else { return }
            switch e.data {
            case let .user(id, text, _, _, _): historyState.harness.pins.append(WirePin(id: id, role: "user", text: text, at: e.ts, seq: e.seq))
            case let .assistant(id, text): historyState.harness.pins.append(WirePin(id: id, role: "assistant", text: text, at: e.ts, seq: e.seq))
            default: break
            }
        }
        if args.contains("-historyPins") {
            func says(_ e: WireEvent) -> Bool { switch e.data { case .user, .assistant: true; default: false } }
            // One far back, one half way, one near the end.
            for part in [0.12, 0.55, 0.97] { pin(all.suffix(from: Int(Double(all.count) * part)).first(where: says)) }
        }
    }

    func harnessHistory(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        let args = ProcessInfo.processInfo.arguments
        func s(_ k: String) -> String { if case let .string(v)? = p[k] { return v }; return "" }
        func n(_ k: String) -> Int? { if case let .number(v)? = p[k] { return Int(v) }; return nil }
        func b(_ k: String) -> Bool? { if case let .bool(v)? = p[k] { return v }; return nil }
        func say<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }
        let slow = args.firstIndex(of: "-historySlow").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 150
        try await Task.sleep(for: .milliseconds(slow))
        struct Pins: Encodable { var pins: [WirePin] }
        struct Files: Encodable { var files: [String] }
        switch method {
        case "history.before":
            historyState.harness.pages += 1
            func now(_ flag: String) -> Bool { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } == historyState.harness.pages }
            if now("-historyFail") { historyState.harness.failsUntil = Date().addingTimeInterval(25) }
            if Date() < historyState.harness.failsUntil { throw RpcError(code: "timeout", message: "the Mac did not answer") }
            if now("-historyOutage") {
                _dropForTests()
                historyState.harness.downUntil = Date().addingTimeInterval(60)
                Task { try? await Task.sleep(for: .seconds(60.2)); _connectForTests() }
            }
            if Date() < historyState.harness.downUntil { throw RpcError.notConnected }
            if now("-historyClear") {
                let chatId = s("chatId")
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    historyState.harness.older = []
                    _applyForTests(.reset(chatId: chatId))
                    _applyForTests(.event(WireEvent(chatId: chatId, seq: 1, ts: Date().timeIntervalSince1970 * 1000,
                                                    data: .user(id: "fresh", text: "A fresh start", images: [], from: .desktop, replyTo: nil))))
                }
            }
            let all = historyState.harness.older.filter { $0.seq < (n("before") ?? 0) }
            // The Mac's page: 400 events, or fewer when they are long.
            let size = args.firstIndex(of: "-historyPage").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 400
            var bytes = 0, page: [WireEvent] = []
            for e in all.reversed() {
                bytes += (try say(e)).count * 4 / 3
                if !page.isEmpty, page.count >= size || bytes > 330_000 { break }
                page.append(e)
            }
            return try say(WireHistoryPage(events: page.reversed(), atStart: page.count == all.count))
        case "history.untilDone":
            if let on = b("on") { historyState.harness.until.on = on }
            return try say(historyState.harness.until)
        case "history.files":
            let q = s("query").lowercased()
            let files = ["README.md", "package.json", "src/components/Hero.tsx", "src/components/HeroButtons.tsx", "src/components/Header.tsx",
                         "src/styles/hero.css", "src/pages/index.tsx", "docs/design/hero-notes.md", "public/images/hero@2x.png", "tests/hero.spec.ts"]
            return try say(Files(files: files.filter { q.isEmpty || $0.lowercased().contains(q) }))
        case "history.pins":
            return try say(Pins(pins: historyState.harness.pins))
        case "history.pin":
            let seq = n("seq"), id = s("id")
            historyState.harness.pins.removeAll { ($0.seq != nil && $0.seq == seq) || $0.id == id }
            let all = historyState.harness.older + (transcripts["c1"]?.older ?? []) + (transcripts["c1"]?.events ?? [])
            if b("on") == true, let e = all.first(where: { $0.seq == seq }) {
                switch e.data {
                case let .user(id, text, _, _, _): historyState.harness.pins.append(WirePin(id: id, role: "user", text: text, at: e.ts, seq: e.seq))
                case let .assistant(id, text): historyState.harness.pins.append(WirePin(id: id, role: "assistant", text: text, at: e.ts, seq: e.seq))
                default: break
                }
                historyState.harness.pins.sort { ($0.seq ?? 0) < ($1.seq ?? 0) }
            }
            return try say(Pins(pins: historyState.harness.pins))
        case "history.editResend":
            let id = s("localId"), chatId = s("chatId")
            if stream(chatId).active || chats.first(where: { $0.id == chatId })?.live == true {
                throw RpcError(code: "unavailable", message: "the agent is working. Stop it or wait until it is done, then try again. Nothing was removed.")
            }
            func next(_ d: WireEventData) {
                _applyForTests(.event(WireEvent(chatId: chatId, seq: (transcripts[chatId]?.lastSeq ?? 0) + 1, ts: Date().timeIntervalSince1970 * 1000, data: d)))
            }
            if historyState.harness.cut.insert(id).inserted, let seq = n("seq") {
                next(.cut(from: seq, to: (transcripts[chatId]?.lastSeq ?? 0) + 1))
                try await Task.sleep(for: .milliseconds(60))
                if args.contains("-historyDrop") { throw RpcError(code: RpcError.dropped, message: "the link dropped") }
            }
            next(.user(id: id, text: s("text"), images: [], from: .ios, replyTo: nil))
            return try say(["localId": id])
        default:
            return Data("{}".utf8)
        }
    }
}
#endif
