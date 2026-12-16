import SwiftUI

/// An `agent WD-516 (#251) "title"` reference in a sent message (what a card dropped into the
/// Conductor's box on the Mac writes), drawn as a chip in the bubble: the Mac's
/// `splitAgentRefs` (renderer/src/lib/agent-chips.ts), same pattern.
enum AgentChips {
    struct Ref: Equatable { var key: String?; var ticket: Int?; var title: String
        /// "WD-516" or "#251", what the chip leads with.
        var id: String { key ?? ticket.map { "#\($0)" } ?? "agent" }
    }
    enum Part: Equatable { case text(String), ref(Ref) }

    private static let pattern = try! NSRegularExpression(
        pattern: #"(^|[\s(])agent ([A-Z][A-Z0-9]{1,9}-\d{1,6})(?: \(#(\d{1,6})\))?(?: "([^"\n]*)")?|(^|[\s(])agent #(\d{1,6})(?: "([^"\n]*)")?"#)

    static func split(_ text: String) -> [Part] {
        let ns = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [.text(text)] }
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        var out: [Part] = []
        var last = 0
        for m in matches {
            let lead = (group(m, 1) ?? group(m, 5) ?? "").utf16.count
            let start = m.range.location + lead
            if start > last { out.append(.text(ns.substring(with: NSRange(location: last, length: start - last)))) }
            let num = group(m, 3) ?? group(m, 6)
            out.append(.ref(Ref(key: group(m, 2), ticket: num.flatMap(Int.init), title: group(m, 4) ?? group(m, 7) ?? "")))
            last = m.range.location + m.range.length
        }
        if last < ns.length { out.append(.text(ns.substring(from: last))) }
        return out
    }

    static func hasRefs(_ text: String) -> Bool {
        text.contains("agent ") && split(text).contains { if case .ref = $0 { true } else { false } }
    }

    /// The message with each reference as a pill: id in monospace, the title after it, on a lighter
    /// band of the bubble's own colour.
    static func attributed(_ text: String, chipBackground: Color) -> AttributedString {
        var out = AttributedString()
        for part in split(text) {
            switch part {
            case let .text(t): out += AttributedString(t)
            case let .ref(r):
                var id = AttributedString("\u{2009}\(r.id)")
                id.font = .system(size: 13.5, weight: .semibold, design: .monospaced)
                id.backgroundColor = chipBackground
                var title = AttributedString(r.title.isEmpty ? "\u{2009}" : " \(r.title)\u{2009}")
                title.font = .system(size: 14.5, weight: .medium)
                title.backgroundColor = chipBackground
                out += id
                out += title
            }
        }
        return out
    }
}
