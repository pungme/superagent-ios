import Foundation

/// How Superagent's own messages to an agent read on the phone. Mirrors the Mac's
/// `shared/quiet-turns.ts` (2026-12-01: the WePush Conductor showed a whole heartbeat prompt as a
/// grey paragraph, then Main's "Nothing new for you…" as a bubble).
///
/// A current Mac already sends each notice as its one human line ("Let me check on the agents…")
/// and a quiet reply as an event kind nobody draws. This side:
/// - reads a raw "[Superagent] …" (an older Mac, or one the phone cached) into the same line;
/// - folds a check-in (a notice line ending in "…") whose turn said nothing to the person into
///   "Checked on the agents at 23:56, nothing new", and a run of those into one line;
/// - hides "[quiet]" replies, and an older "Nothing new…" reply to a check-in.
enum QuietTurns {
    static let quietMark = "[quiet]"
    static let heartbeatLine = "Let me check on the agents…"

    /// The line for a raw "[Superagent] …" / "[Conductor] …" text (prefix already removed or not).
    static func line(for raw: String) -> String {
        var d = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let conductor = d.hasPrefix("[Conductor]")
        for p in ["[Superagent]", "[Conductor]"] where d.hasPrefix(p) {
            d = String(d.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        if conductor {
            return d.hasPrefix("Continue from where you stopped") ? "Told it to pick up where it stopped" : "Told it to keep going"
        }
        if d.hasPrefix("heartbeat:") { return heartbeatLine }
        if d.hasPrefix("Watch") {
            if d.contains("never came true") { return "A watch ran out, so let me say what still waits" }
            let cond = first(#"^Watch "(.+?)""#, in: d) ?? ""
            let tickets = all(#"#\d+"#, in: cond)
            if !tickets.isEmpty { return "Checking on \(list(tickets))…" }
            return cond.hasPrefix("load") ? "The Mac has room now, picking up what waited…" : "Time to pick up what I said I would…"
        }
        if d.hasPrefix("Finished:") {
            let head = d.components(separatedBy: "\n").first ?? d
            if let n = first(#"^Finished: (\d+) agents\."#, in: head) {
                let t = all(#"#\d+"#, in: head)
                return "\(t.isEmpty || t.count > 3 ? "\(n) agents" : list(t)) finished, let me look"
            }
            if let t = first(#"^Finished: (#\d+)"#, in: head) { return "\(t) finished, let me look" }
            if let title = first(#"^Finished: "(.+?)""#, in: head) { return "\"\(short(title))\" finished, let me look" }
            return "An agent finished, let me look"
        }
        if let t = first(#"^Reminder: (#\d+)"#, in: d) { return "\(t) finished, let me tell you" }
        if d.contains("just finished a turn. You promised") {
            return "\(first(#"\((#\d+)\)"#, in: d) ?? (first(#"^"(.+?)""#, in: d).map { "\"\(short($0))\"" } ?? "An agent")) finished a turn, let me check…"
        }
        if d.hasPrefix("The session \""), let title = first(#"^The session "(.+?)""#, in: d) {
            return "\"\(short(title))\" \(d.contains("Needs you:") ? "needs you" : "stopped"), let me look"
        }
        if d.hasPrefix("(Superagent: your last turn was cut off by a usage limit") { return "Carrying on after a usage limit" }
        if d.hasPrefix("The Mac is free now") { return "The Mac has room now, carrying on" }
        if d.contains("Superagent restarted") || d.hasPrefix("Continue from where you stopped") { return "Superagent restarted, picking up where it stopped" }
        return "Looking at something Superagent flagged"
    }

    /// "Checked on the agents at 23:56, nothing new (3 checks since 22:40)".
    static func checkedLine(_ line: String, at: String, checks: Int = 1, since: String? = nil) -> String {
        let what: String
        if line == heartbeatLine { what = "Checked on the agents" }
        else if line.hasPrefix("Checking on "), line.hasSuffix("…") {
            what = "Checked on " + line.dropFirst("Checking on ".count).dropLast()
        } else { what = "Checked" }
        let more = checks > 1 ? " (\(checks) checks since \(since ?? at))" : ""
        return "\(what) at \(at), nothing new\(more)"
    }

    private static let nothingNew = try! NSRegularExpression(
        pattern: #"^\W*(nothing (new|changed|has changed|to report|moved)|no (news|change|changes|update|updates)\b|still (nothing|no change|the same)|all quiet|quiet\b|no-?op\b)"#,
        options: [.caseInsensitive])

    /// A reply with nothing for the person. `afterCheck`: it answers a check-in.
    static func quietReply(_ text: String, afterCheck: Bool) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix(quietMark) { return true }
        guard afterCheck else { return false }
        if t.isEmpty { return true }
        return nothingNew.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// Whether streaming words may still turn into the quiet mark ("[qu").
    static func mayBeQuiet(_ streaming: String) -> Bool {
        let t = streaming.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !t.isEmpty && (t.hasPrefix(quietMark) || quietMark.hasPrefix(t))
    }

    static func isCheck(_ line: String) -> Bool { line.hasSuffix("…") }

    /// The events as drawn: check-ins folded, quiet replies left out. `clock` writes "23:56".
    static func fold(_ events: [WireEvent], clock: (Double) -> String = QuietTurns.clock) -> [WireEvent] {
        var out: [WireEvent] = []
        out.reserveCapacity(events.count)
        /// Where in `out` the last folded check sits, while nothing drawn followed it.
        var prev: (index: Int, line: String, checks: Int, since: String)?
        var i = 0
        while i < events.count {
            let e = events[i]
            if case let .assistant(_, t) = e.data, quietReply(t, afterCheck: false) { i += 1; continue }
            guard case let .notice(line) = e.data, isCheck(line) else {
                switch e.data {
                case .user, .assistant, .notice, .tool, .file, .approval, .secureAsk: prev = nil
                default: break
                }
                out.append(e); i += 1; continue
            }
            // The turn it started: up to its end (a line the Mac writes later is not its answer), or
            // the next message into the agent.
            var end = i + 1
            while end < events.count {
                if case .user = events[end].data { break }
                if case .notice = events[end].data { break }
                end += 1
                if case .turnEnd = events[end - 1].data { break }
            }
            let turn = events[(i + 1)..<end]
            let news = turn.last { if case let .assistant(_, t) = $0.data { return !t.trimmingCharacters(in: .whitespaces).isEmpty } ; return false }
            if let news, case let .assistant(_, t) = news.data, !quietReply(t, afterCheck: true) {
                prev = nil
                out.append(e); i += 1; continue // news: drawn as it is
            }
            // A permission it asks for stays answerable, folded or not.
            let asks = turn.filter { switch $0.data { case .approval, .secureAsk, .approvalEnd: true; default: false } }
            let over = turn.contains { if case .turnEnd = $0.data { return true }; return false }
            guard over else {
                prev = nil
                out.append(e); out.append(contentsOf: asks); i = end; continue // still checking: only its line
            }
            let at = clock(news?.ts ?? e.ts)
            var folded = e
            if let p = prev, p.line == line {
                out.remove(at: p.index)
                prev = (out.count, line, p.checks + 1, p.since)
            } else {
                prev = (out.count, line, 1, clock(e.ts))
            }
            folded.data = .notice(text: checkedLine(line, at: at, checks: prev!.checks, since: prev!.since))
            out.append(folded)
            if !asks.isEmpty { out.append(contentsOf: asks); prev = nil }
            i = end
        }
        return out
    }

    static func clock(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
    }

    // MARK: - small helpers

    private static func short(_ s: String, _ n: Int = 40) -> String {
        s.count > n ? String(s.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    private static func list(_ t: [String]) -> String {
        var seen = Set<String>(); let u = t.filter { seen.insert($0).inserted }
        if u.count > 3 { return "\(u.count) agents" }
        return u.count == 1 ? u[0] : u.dropLast().joined(separator: ", ") + " and " + u.last!
    }

    /// Compiled once per pattern: compiling is most of what a match costs.
    private nonisolated(unsafe) static var compiled: [String: NSRegularExpression] = [:]
    private static let compiledLock = NSLock()
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        compiledLock.lock(); defer { compiledLock.unlock() }
        if let re = compiled[pattern] { return re }
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        compiled[pattern] = re
        return re
    }

    private static func first(_ pattern: String, in s: String) -> String? {
        guard let re = regex(pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        let r = m.numberOfRanges > 1 ? m.range(at: 1) : m.range
        return Range(r, in: s).map { String(s[$0]) }
    }

    private static func all(_ pattern: String, in s: String) -> [String] {
        guard let re = regex(pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
    }
}
