#if DEBUG
import UIKit
import os

/// `-storm`: the load a busy afternoon puts on the phone, made up — 64 Conductor agents (40 working),
/// the chat list changing a dozen chats ten times a second, two chats streaming words and events,
/// the Conductor's list refreshed with new previews. Used with `-withConductor -conductorMany`
/// (or `-heavyTranscript` for a long open chat). `PerfProbe` prints what the main thread suffered.
extension Connection {
    static var stormOn: Bool { ProcessInfo.processInfo.arguments.contains("-storm") }

    static var stormAgents: [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        let tick = Int(now / 3000)
        return (0..<64).map { i in
            let status = i < 3 ? "needs-you" : i < 43 ? "working" : i < 58 ? "idle" : "closed"
            return WireConductorSession(
                chatId: "s\(i)", title: "WD-\(300 + i) Investigate the payment queue \(i)", ticket: 300 + i,
                summary: status == "idle" ? "Done — all green, \(i) files touched." : "", status: status,
                updatedAt: now - Double(i) * 60_000,
                branch: "agent-\(i)-branch", unmerged: i % 4 == 0 ? 2 : nil, files: i % 2 == 0 ? ["a.ts", "b.ts"] : nil,
                preview: status == "working" ? "Reading step \(tick + i) of the query planner output" : nil,
                icon: ["bug", "design", "docs", "backend", "research"][i % 5], messages: 20 + i,
                progress: status == "working" ? WireProgress(pct: (20 + i * 7 + tick * 3) % 95, approx: false, source: "tasks", detail: "\(i % 9) of 9 tasks") : nil)
        }
    }

    static func stormChats() -> [WireChat] {
        let now = Date().timeIntervalSince1970 * 1000
        return (0..<64).map { i in
            var c = WireChat(id: "s\(i)", workspaceId: "w-site", title: "WD-\(300 + i) Investigate the payment queue \(i)",
                             updatedAt: now - Double(i) * 60_000, live: i >= 3 && i < 43, preview: "Reading the planner output", conductor: "session")
            c.ticket = 300 + i
            return c
        }
    }

    func startStorm() {
        guard Self.stormOn else { return }
        PerfProbe.shared.start()
        harnessFeeder?.cancel()
        harnessFeeder = Task { @MainActor [weak self] in
            var n = 0
            var seq = 100_000
            // A delta patches the list the phone holds; the harness holds none until one arrives whole.
            self?._applyForTests(.chats(self?.chats ?? []))
            while !Task.isCancelled, let self {
                n += 1
                // A dozen chats move ten times a second, the way a Mac with many agents working sends deltas.
                let now = Date().timeIntervalSince1970 * 1000
                let changed: [WireChat] = (0..<12).map { k in
                    let i = (n * 5 + k) % 40 + 3
                    var c = WireChat(id: "s\(i)", workspaceId: "w-site", title: "WD-\(300 + i) Investigate the payment queue \(i)",
                                     updatedAt: now, live: true, preview: "Reading step \(n) of the planner output", conductor: "session")
                    c.ticket = 300 + i
                    return c
                }
                self._applyForTests(.chatsDelta(changed))
                // Two open chats streaming words (30 a second) and a tool event or message now and then.
                for id in ["c1", "c6"] {
                    for _ in 0..<3 { self._applyForTests(.delta(chatId: id, text: "word\(n) ")) }
                    if n % 4 == 0 {
                        seq += 1
                        let data: [String: Any] = n % 8 == 0
                            ? ["kind": "assistant", "id": "st\(seq)", "text": "Step \(n): the **planner** reads `orders` twice; [details](http://x).\n\n- one\n- two"]
                            : ["kind": "tool", "id": "tt\(seq)", "name": "Bash", "detail": "rg -n payment src/ | head -\(n % 50)"]
                        let row: [String: Any] = ["chatId": id, "seq": self.transcripts[id]?.lastSeq.advanced(by: 1) ?? seq, "ts": now, "data": data]
                        if let body = try? JSONSerialization.data(withJSONObject: ["t": "event", "event": row]),
                           let frame = try? JSONDecoder().decode(ServerFrame.self, from: body) { self._applyForTests(frame) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

extension Connection {
    /// `-liveChat`: the agent keeps working in the open chat ("c1"): its last 150 events arrive again as they did,
    /// two a second over the wire's own path, each reply streamed word by word first. For ever (they come round again).
    func startLiveChat() {
        guard ProcessInfo.processInfo.arguments.contains("-liveChat"), let t = transcripts["c1"] else { return }
        let later = Array(t.events.suffix(150))
        Task { @MainActor [weak self] in
            var round = 0
            while !Task.isCancelled {
                round += 1
                for e in later {
                    guard let self else { return }
                    if case let .assistant(_, text) = e.data {
                        for word in text.prefix(400).split(separator: " ", omittingEmptySubsequences: false).chunks(6) {
                            self._applyForTests(.delta(chatId: "c1", text: word.joined(separator: " ") + " "))
                            try? await Task.sleep(for: .milliseconds(60))
                        }
                    }
                    self._applyForTests(.event(Self.again(e, round: round, seq: (self.transcripts["c1"]?.lastSeq ?? 0) + 1)))
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    /// The same event, as a new one.
    private static func again(_ e: WireEvent, round: Int, seq: Int) -> WireEvent {
        let r = "-r\(round)"
        let data: WireEventData
        switch e.data {
        case let .user(id, text, images, from, replyTo): data = .user(id: id + r, text: text, images: images, from: from, replyTo: replyTo)
        case let .assistant(id, text): data = .assistant(id: id + r, text: text)
        case let .thinking(id, text): data = .thinking(id: id + r, text: text)
        case let .tool(id, name, detail, task, about, route): data = .tool(id: id + r, name: name, detail: detail, task: task, about: about, route: route)
        case let .toolResult(id, ok, summary, images): data = .toolResult(toolId: id + r, ok: ok, summary: summary, images: images)
        case let .diff(id, file, hunks): data = .diff(id: id + r, file: file, hunks: hunks)
        default: data = e.data
        }
        return WireEvent(chatId: "c1", seq: seq, ts: Date().timeIntervalSince1970 * 1000, data: data)
    }
}

private extension Array {
    func chunks(_ n: Int) -> [[Element]] { stride(from: 0, to: count, by: n).map { Array(self[$0..<Swift.min($0 + n, count)]) } }
}

/// Counts what the main thread does while the storm runs: frames drawn late, frames that took
/// over 100 ms, the longest, stalls seen from a thread of its own, and the app's CPU.
final class PerfProbe: NSObject, @unchecked Sendable {
    static let shared = PerfProbe()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0, hitches = 0, hangs = 0
    private var worst: Double = 0
    private var windowStart: CFTimeInterval = 0
    private var cpuStart: Double = 0
    private let stalls = OSAllocatedUnfairLock(initialState: (count: 0, worst: 0.0))
    private var windows = 0
    private let log = Logger(subsystem: "computer.superagent.perf", category: "probe")

    private func cpuSeconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }

    @MainActor func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        windowStart = CACurrentMediaTime(); cpuStart = cpuSeconds()
        let t = Thread { [weak self] in
            while let self {
                let sent = CACurrentMediaTime()
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { sem.signal() }
                sem.wait()
                let d = CACurrentMediaTime() - sent
                if d > 0.25 { self.stalls.withLock { $0.count += 1; $0.worst = max($0.worst, d) } }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        t.qualityOfService = .utility; t.start()
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if last > 0 {
            let d = (now - last) * 1000
            frames += 1
            if d > 25 { hitches += 1 }
            if d > 100 { hangs += 1 }
            worst = max(worst, d)
        }
        last = now
        let span = CACurrentMediaTime() - windowStart
        if span >= 5 {
            windows += 1
            let cpu = (cpuSeconds() - cpuStart) / span * 100
            let s = stalls.withLock { let v = $0; $0 = (0, 0); return v }
            let line = String(format: "PERF w%d frames=%d hitches>25ms=%d frames>100ms=%d worstFrame=%.0fms mainStalls>250ms=%d worstStall=%.0fms cpu=%.0f%%",
                              windows, frames, hitches, hangs, worst, s.count, s.worst * 1000, cpu)
            print(line); log.notice("\(line, privacy: .public)")
            frames = 0; hitches = 0; hangs = 0; worst = 0; windowStart = CACurrentMediaTime(); cpuStart = cpuSeconds()
        }
    }
}
#endif
