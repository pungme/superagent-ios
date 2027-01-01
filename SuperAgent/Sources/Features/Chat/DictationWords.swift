import Foundation

/// What the Mac's cleanup is told about a dictation, built from what the phone already has
/// (the Mac's lib/dictation-words.ts, the same shape): the words a speech model would spell
/// wrong, and the last lines of the chat.
enum DictationWords {
    static let builtIn = ["Superagent", "Conductor", "Claude", "Codex", "TestFlight", "iOS", "macOS", "Xcode"]

    /// Projects, then the chats of this project by title with the Conductor's number ("#207 Title"),
    /// each once, at most `max`.
    static func vocabulary(projects: [String], chats: [(title: String?, ticket: Int?)], max: Int = 120) -> [String] {
        var out = builtIn + projects
        for c in chats {
            let title = (c.title ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !title.isEmpty else { continue }
            out.append(c.ticket.map { "#\($0) \(title)" } ?? title)
        }
        var seen = Set<String>()
        return out.compactMap { w -> String? in
            let t = String(w.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
            guard !t.isEmpty, seen.insert(t.lowercased()).inserted else { return nil }
            return t
        }.prefix(max).map { $0 }
    }

    /// The last `count` messages, newest last, as "Person: …" / "Agent: …" lines of at most 400 characters.
    static func context(_ messages: [(fromPerson: Bool, text: String)], count: Int = 4) -> String {
        messages.suffix(count)
            .map { "\($0.fromPerson ? "Person" : "Agent"): \(String($0.text.prefix(400)))" }
            .joined(separator: "\n")
    }

    /// The draft with dictated words after what was already typed, one space between.
    static func joined(base: String, dictated: String) -> String {
        let d = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !d.isEmpty else { return base }
        guard !base.isEmpty else { return d }
        return base.last?.isWhitespace == true ? base + d : base + " " + d
    }
}
