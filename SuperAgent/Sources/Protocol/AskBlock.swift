import Foundation

/// The desktop's ```ask block: `{question, multiple, options:[{label, hint}]}`, an agent's question
/// with options to tap. The Mac's rules (shared/ask-block.ts, assistantSegments.ts), so a block reads
/// the same on both: every block in a message, not only the last; a payload a model closed one or two
/// brackets early is repaired; one still being written is a placeholder until its fence closes.
struct AskChoices: Codable, Equatable, Hashable, Sendable {
    struct Option: Codable, Equatable, Hashable, Sendable {
        var label: String
        var hint: String?
    }
    var question: String
    var multiple: Bool
    var options: [Option]
    /// Made by the Mac from a plain-text question, not a block the agent wrote (Conductor cards).
    var fromText = false
}

enum AskBlock {
    enum Part: Equatable {
        case text(String)
        case ask(AskChoices)
        /// A block whose closing fence has not arrived yet: the reply is still being written.
        case pending
        /// A closed block that is not a question with options. Never shown as its JSON.
        case unreadable
    }

    /// A message as prose runs and ask blocks, in order.
    static func split(_ text: String) -> [Part] {
        guard text.contains("```ask") else { return [.text(text)] }
        var out: [Part] = []
        var rest = Substring(text)
        func prose(_ s: Substring) {
            if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.text(String(s))) }
        }
        while let open = rest.range(of: "```ask") {
            // "```ask" then optional spaces and a line break, as the Mac's /```ask\s*\n/.
            var i = open.upperBound
            while i < rest.endIndex, rest[i] == " " || rest[i] == "\t" || rest[i] == "\r" { i = rest.index(after: i) }
            guard i < rest.endIndex else {
                prose(rest[..<open.lowerBound]); out.append(.pending); return out
            }
            guard rest[i] == "\n" || rest[i].isNewline else {
                // "```asking" or similar: not a block. Leave it to Markdown.
                prose(rest[..<rest.index(after: open.lowerBound)])
                rest = rest[rest.index(after: open.lowerBound)...]
                continue
            }
            let bodyStart = rest.index(after: i)
            prose(rest[..<open.lowerBound])
            guard let close = rest[bodyStart...].range(of: "```") else {
                out.append(.pending)
                return out
            }
            let body = String(rest[bodyStart..<close.lowerBound])
            out.append(parse(body).map(Part.ask) ?? .unreadable)
            rest = rest[close.upperBound...]
        }
        prose(rest)
        return out
    }

    /// The question in a block's JSON, or nil.
    static func parse(_ source: String) -> AskChoices? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        for candidate in [trimmed, closeTruncated(trimmed)].compactMap({ $0 }) {
            guard let data = candidate.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let c = choices(from: obj) { return c }
        }
        return nil
    }

    static func choices(from obj: [String: Any]) -> AskChoices? {
        guard let opts = obj["options"] as? [Any] else { return nil }
        let options: [AskChoices.Option] = opts.compactMap { o in
            if let s = o as? String { return .init(label: s, hint: nil) }
            guard let d = o as? [String: Any], let l = d["label"] as? String,
                  !l.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            let h = (d["hint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .init(label: l, hint: h)
        }
        // Two options with one label would be one button.
        var seen = Set<String>()
        let unique = options.filter { seen.insert($0.label).inserted }
        guard !unique.isEmpty else { return nil }
        return AskChoices(question: (obj["question"] as? String) ?? "",
                          multiple: (obj["multiple"] as? Bool) ?? false,
                          options: unique,
                          fromText: (obj["fromText"] as? Bool) ?? false)
    }

    /// A payload finished one or two closing brackets early, closed. Anything else (an open string,
    /// mismatched brackets) stays broken, as on the Mac.
    static func closeTruncated(_ source: String) -> String? {
        var stack: [Character] = []
        var inString = false, escaped = false
        for ch in source {
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                continue
            }
            switch ch {
            case "\"": inString = true
            case "{": stack.append("}")
            case "[": stack.append("]")
            case "}", "]": if stack.popLast() != ch { return nil }
            default: break
            }
        }
        if inString || escaped || stack.isEmpty { return nil }
        return source + String(stack.reversed())
    }
}

/// Which options of each question have been answered, read from what was said after it.
///
/// A question is answered once a message of yours after it is one of its options (or, for a
/// question that takes several, a list of them as the app sends it, "A, B"). A bare answer belongs
/// to the questions of the reply just before it; an answer to an older one carries that question
/// as its quote (see `answerNeedsQuestion`). When one is answered, an identical question asked
/// again is answered with it: the Conductor repeats an open question, and the copy must not take a
/// second answer.
enum AskAnswers {
    /// Assistant message id → the labels picked in each of its blocks (by block index).
    typealias Map = [String: [Int: Set<String>]]

    static func build(_ events: [WireEvent]) -> Map {
        struct Open { let id: String; let index: Int; let choices: AskChoices; var recent: Bool }
        var open: [Open] = []
        var out: Map = [:]
        for e in events {
            switch e.data {
            case let .assistant(id, text):
                guard text.contains("```ask") else { continue }
                var i = 0
                for part in AskBlock.split(text) {
                    if case let .ask(c) = part { open.append(Open(id: id, index: i, choices: c, recent: true)); i += 1 }
                }
            case let .user(_, text, _, _, replyTo):
                guard !open.isEmpty else { continue }
                let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
                var answered: [(AskChoices, Set<String>)] = []
                for o in open {
                    let fits: Bool
                    if let q = replyTo?.text, replyTo?.role == .assistant {
                        fits = quotes(q, o.choices)
                    } else {
                        fits = o.recent
                    }
                    guard fits, let picked = match(said, o.choices) else { continue }
                    out[o.id, default: [:]][o.index] = picked
                    answered.append((o.choices, picked))
                }
                open.removeAll { o in
                    if out[o.id]?[o.index] != nil { return true }
                    if let a = answered.first(where: { same($0.0, o.choices) }) {
                        out[o.id, default: [:]][o.index] = a.1
                        return true
                    }
                    return false
                }
                for k in open.indices { open[k].recent = false }
            default:
                continue
            }
        }
        return out
    }

    /// The labels a message picks, or nil when it is not an answer to these options.
    static func match(_ said: String, _ c: AskChoices) -> Set<String>? {
        let labels = Set(c.options.map(\.label))
        if labels.contains(said) { return [said] }
        guard c.multiple else { return nil }
        let parts = said.components(separatedBy: ", ")
        guard parts.count > 1, parts.allSatisfy(labels.contains) else { return nil }
        return Set(parts)
    }

    private static func quotes(_ quote: String, _ c: AskChoices) -> Bool {
        let q = c.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let shown = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.hasPrefix(String(q.prefix(80))) || q.hasPrefix(String(shown.prefix(80)))
    }

    private static func same(_ a: AskChoices, _ b: AskChoices) -> Bool {
        a.question == b.question && a.options.map(\.label) == b.options.map(\.label)
    }
}

extension AskBlock {
    /// The prose of a split message, the blocks cut out.
    static func prose(_ parts: [Part]) -> String {
        parts.compactMap { if case let .text(t) = $0 { t } else { nil } }
            .joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Only the blocks, in order: `.ask`, `.pending`, `.unreadable`. An `.ask`'s place here is its
    /// index in `AskAnswers.Map`, which counts only readable blocks; so readable ones come first in
    /// their own order and the rest after (a message has at most a trailing unfinished one).
    static func asks(_ parts: [Part]) -> [Part] {
        let readable = parts.filter { if case .ask = $0 { true } else { false } }
        let other = parts.filter { if case .text = $0 { false } else if case .ask = $0 { false } else { true } }
        return readable + other
    }
}
