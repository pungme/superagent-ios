import Foundation

/// One prompt of the Mac's prompt library (`WireLibraryPrompt` in companion-protocol.ts): kept to use
/// again in every project. Not a `WireSavedPrompt`, which is one chat's draft and gone once used.
struct WireLibraryPrompt: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var text: String
    var createdAt: Double
    var updatedAt: Double
    var usedAt: Double?
    /// One of ours, not changed by the person yet.
    var example: Bool?
    /// Only the start of the text is here (`length`: all of it, in UTF-16); `prompts.get` has the whole.
    var cut: Bool?
    var length: Int?
    /// The blanks to fill in, "[subject]", in order. The Mac says which brackets are blanks and which are code.
    var blanks: [String]?

    var isCut: Bool { cut == true }
}

/// What the prompt library does with words, the Mac's rules (shared/prompt-library.ts).
enum PromptRules {
    /// The Mac's MAX_TEXT, in UTF-16 as it counts.
    static let maxText = 200_000

    /// Prompts holding every word of the query, name matches first. Whole letters, not a loose match:
    /// a long prompt holds the letters of almost anything in order.
    static func search(_ list: [WireLibraryPrompt], _ query: String) -> [WireLibraryPrompt] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        let words = q.split(whereSeparator: \.isWhitespace)
        var hits: [(p: WireLibraryPrompt, score: Int, at: Int)] = []
        for (i, p) in list.enumerated() {
            let name = p.name.lowercased()
            var score = name.hasPrefix(q) ? 40 : name.contains(q) ? 30 : 0
            var text: String?
            let all = words.allSatisfy { w in
                if name.contains(w) { score += 5; return true }
                if text == nil { text = p.text.lowercased() }
                return text!.contains(w)
            }
            if all { hits.append((p, score, i)) }
        }
        return hits.sorted { ($0.score, $1.at) > ($1.score, $0.at) }.map(\.p)
    }

    /// The prompt put into what is already typed, at the cursor, as its own paragraph; nothing typed is
    /// ever replaced (with a selection it goes after it). `start` and `end`: where it stands in the new text.
    static func place(_ prompt: String, in value: String, at caret: Int?) -> (text: String, start: Int, end: Int) {
        let count = value.count
        let cut = value.index(value.startIndex, offsetBy: min(max(caret ?? count, 0), count))
        let before = value[..<cut], after = value[cut...]
        func gap(_ breaks: Int) -> String { String(repeating: "\n", count: max(0, 2 - breaks)) }
        func blank(_ s: Substring) -> Bool { s.allSatisfy(\.isWhitespace) }
        let lead = blank(before) ? "" : gap(before.reversed().prefix { $0 == "\n" }.count)
        let tail = blank(after) ? "" : gap(after.prefix { $0 == "\n" }.count)
        let start = before.count + lead.count
        return ("\(before)\(lead)\(prompt)\(tail)\(after)", start, start + prompt.count)
    }

    /// Where these blanks still stand in the text, in order. Found again each time: the words round them move.
    static func standing(_ blanks: [String], in text: String) -> [Range<String.Index>] {
        guard !blanks.isEmpty, text.contains("[") else { return [] }
        var out: [Range<String.Index>] = []
        for raw in Set(blanks) where !raw.isEmpty {
            var from = text.startIndex
            while let r = text.range(of: raw, options: .literal, range: from..<text.endIndex) {
                out.append(r)
                from = r.upperBound
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The next blank after the cursor (or the one before it), round the end; nil when none is left.
    static func next(_ blanks: [String], in text: String, from cursor: Range<Int>?, back: Bool = false) -> Range<String.Index>? {
        let left = standing(blanks, in: text)
        guard let first = left.first, let last = left.last else { return nil }
        func index(_ n: Int) -> String.Index { text.index(text.startIndex, offsetBy: min(max(n, 0), text.count)) }
        if back {
            let at = index(cursor?.lowerBound ?? 0)
            return left.last { $0.upperBound <= at } ?? last
        }
        let at = index(cursor?.upperBound ?? 0)
        return left.first { $0.lowerBound >= at } ?? first
    }

    /// A sent message as a prompt to keep: without the line that names its files. nil when the phone does
    /// not hold all of it (`WireText.clip`): half a prompt must not be kept as if it were the whole.
    static func fromMessage(_ text: String) -> String? {
        guard !text.hasSuffix(WireText.clippedEnd) else { return nil }
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if let last = lines.last, last.hasPrefix("📎 ") { lines.removeLast() }
        let kept = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? nil : kept
    }

    /// The row's second line: the prompt's words after the ones its name was made from.
    static func preview(_ p: WireLibraryPrompt) -> String {
        let flat = p.text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let name = p.name.hasSuffix("…") ? String(p.name.dropLast()) : p.name
        guard flat.hasPrefix(name) else { return flat }
        let rest = flat.dropFirst(name.count).drop { ".:,; ".contains($0) }
        return rest.isEmpty ? flat : String(rest)
    }
}

extension String {
    /// The empty range at this many characters from the start (or the end, past it): a cursor.
    func range(at offset: Int) -> Range<String.Index> {
        let i = index(startIndex, offsetBy: min(max(offset, 0), count))
        return i..<i
    }
}
