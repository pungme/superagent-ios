import SwiftUI
import UniformTypeIdentifiers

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

// MARK: An agent dropped on the Conductor's box (the Mac's agentChip / attachAgent / withAgents)


extension AgentChips {
    /// An agent attached to the Conductor's message box, like a dropped picture: shown as a chip above the
    /// field, sent as one `agent WD-516 (#251) "title"` line at the top of the message, exactly as the Mac
    /// sends a card dropped on its box, so the Conductor reads the same thing from either.
    struct Chip: Equatable, Identifiable, Codable, Sendable {
        /// "#232 Reference video stats everywhere", cut to ~56 characters.
        var label: String
        /// What the Conductor receives.
        var sent: String
        var ticket: Int?
        var key: String?
        /// The whole title, without its tracker key.
        var title: String
        /// The id it leads with: "WD-516" or "#251".
        var ref: String
        /// Looked up when it was picked up, for the chip's tile and dot.
        var chatId: String?
        var topic: String?
        var group: String?
        var id: String { sent }
    }

    /// The drag's own type: a text field never takes it as words, the sidebar never takes it as a chat.
    static let dragType = UTType(exportedAs: "dev.superagent.agent-ref", conformingTo: .data)

    private static let maxTitle = 44

    /// The Mac's `agentChip`: nil when the agent has no id to name it by.
    static func chip(title rawTitle: String, ticket: Int?, key: String?) -> Chip? {
        let trackerKey: String? = rawTitle.range(of: #"^\s*[A-Z][A-Z0-9]{1,9}-\d{1,6}\b"#, options: .regularExpression)
            .map { rawTitle[$0].trimmingCharacters(in: .whitespaces) }
        let k = (key?.isEmpty == false ? key : nil) ?? trackerKey
        let num = ticket.map { "#\($0)" }
        guard let ref = k ?? num else { return nil }
        let name = k.map { key in num.map { "\(key) (\($0))" } ?? key } ?? ref
        var stripped = rawTitle
        if trackerKey != nil, let r = rawTitle.range(of: #"^\s*[A-Z][A-Z0-9]{1,9}-\d{1,6}[\s:–-]*"#, options: .regularExpression) {
            let rest = String(rawTitle[r.upperBound...])
            if !rest.isEmpty { stripped = rest }
        }
        let full = stripped.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        var short = full
        if short.count > maxTitle {
            let head = String(short.prefix(maxTitle))
            let cut = head.replacingOccurrences(of: #"\s+\S*$"#, with: "", options: .regularExpression)
            short = (cut.isEmpty ? head : cut).replacingOccurrences(of: #"[.,;:!?\s]+$"#, with: "", options: .regularExpression) + "…"
        }
        let label = short.isEmpty ? "agent \(ref)" : "\(ref) \(short)"
        let sent = full.isEmpty ? "agent \(name)" : "agent \(name) \"\(full.replacingOccurrences(of: "\"", with: "'"))\""
        return Chip(label: label, sent: sent, ticket: ticket, key: k, title: full, ref: ref)
    }

    static func chip(for s: WireConductorSession) -> Chip? {
        guard var c = chip(title: s.title, ticket: s.ticket, key: s.key) else { return nil }
        c.chatId = s.chatId
        c.topic = s.topic.rawValue
        c.group = s.group.rawValue
        return c
    }

    /// The same agent dropped twice stays one chip.
    static func attach(_ list: [Chip], _ chip: Chip) -> [Chip] {
        list.contains { $0.sent == chip.sent } ? list : list + [chip]
    }

    /// The message that is sent: each attached agent on its own line, then what was typed.
    static func withAgents(_ text: String, _ agents: [Chip]) -> String {
        guard !agents.isEmpty else { return text }
        let head = agents.map(\.sent).joined(separator: "\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? head : "\(head)\n\(text)"
    }

    /// The card being dragged right now, so the drop target can name it while it hovers.
    @MainActor static var dragging: Chip?

    /// What a dragged card carries: the chip, as JSON, under its own type.
    static func itemProvider(_ chip: Chip) -> NSItemProvider {
        let p = NSItemProvider()
        let data = (try? JSONEncoder().encode(chip)) ?? Data()
        p.registerDataRepresentation(forTypeIdentifier: dragType.identifier, visibility: .ownProcess) { done in
            done(data, nil); return nil
        }
        p.suggestedName = chip.label
        return p
    }

    /// The chips in a drop, in order.
    @MainActor static func load(_ providers: [NSItemProvider]) async -> [Chip] {
        var out: [Chip] = []
        for p in providers where p.hasItemConformingToTypeIdentifier(dragType.identifier) {
            let data: Data? = await withCheckedContinuation { done in
                _ = p.loadDataRepresentation(forTypeIdentifier: dragType.identifier) { d, _ in done.resume(returning: d) }
            }
            if let data, let c = try? JSONDecoder().decode(Chip.self, from: data) { out.append(c) }
        }
        return out
    }
}
