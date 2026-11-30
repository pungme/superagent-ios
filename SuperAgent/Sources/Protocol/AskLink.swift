import Foundation

/// One question wherever it shows (the Mac's shared/ask-link.ts, companion `conductor: 6`). An agent's
/// ask block shows in its chat and on its card, and the Conductor relays it word for word into its
/// Main chat: the same question. The Mac keeps what happened to it; the phone asks (`asks.views`)
/// what each copy shows, and answers through `asks.answer`, which the Mac claims first, so a copy
/// answered anywhere else can never send a second answer.
enum AskLink {
    /// Assistant message id → block index → the line under a settled question.
    typealias Notes = [String: [Int: String]]

    /// What the Mac says one copy shows.
    struct View: Decodable, Equatable, Sendable {
        struct Agent: Decodable, Equatable, Sendable {
            var chatId: String
            var ticket: Int?
            var title: String
        }
        /// open | answered | aside | gone
        var state: String
        var choice: [String]?
        /// card | chat | conductor | phone | agent
        var via: String?
        var agent: Agent?

        var settled: Bool { state == "answered" || state == "gone" }

        /// The line under a settled copy: the Mac's `settledLine`, word for word.
        var line: String? {
            let who: String = agent.map { a in a.ticket.map { "#\($0)" } ?? (a.title.isEmpty ? "the agent" : a.title) } ?? ""
            switch state {
            case "answered":
                let picks = choice ?? []
                let whereSaid: String
                switch via {
                case "card": whereSaid = " on its card"
                case "phone": whereSaid = " on your phone"
                case "conductor": whereSaid = " in the Conductor"
                case "agent" where !who.isEmpty: whereSaid = ", sent to \(who)"
                default: whereSaid = ""
                }
                if !picks.isEmpty { return "You chose: \(picks.joined(separator: ", "))\(whereSaid)" }
                return who.isEmpty ? "Answered" : "Answered in \(who)'s chat"
            case "gone":
                return who.isEmpty ? "No longer open" : "No longer open: \(who) moved on"
            default:
                return nil
            }
        }
    }

    /// One ask block of a chat, as the Mac is asked about it.
    struct Ask: Equatable, Sendable {
        var messageId: String
        var index: Int
        var at: Double
        var choices: AskChoices
    }

    /// The ask blocks in these events (newest `limit`), with the message and block they are in.
    static func asks(in events: [WireEvent], limit: Int = 40) -> [Ask] {
        var out: [Ask] = []
        for e in events {
            guard case let .assistant(id, text) = e.data, text.contains("```ask") else { continue }
            var i = 0
            for part in AskBlock.split(text) {
                if case let .ask(c) = part { out.append(Ask(messageId: id, index: i, at: e.ts, choices: c)); i += 1 }
            }
        }
        return Array(out.suffix(limit))
    }

    /// The request body for one question: `{chatId, at, spec: {question, multiple, options}}`.
    static func request(chatId: String, at: Double?, choices: AskChoices) -> JSONValue {
        var o: [String: JSONValue] = [
            "chatId": .string(chatId),
            "spec": .object([
                "question": .string(choices.question),
                "multiple": .bool(choices.multiple),
                "options": .array(choices.options.map { opt in
                    var d: [String: JSONValue] = ["label": .string(opt.label)]
                    if let h = opt.hint { d["hint"] = .string(h) }
                    return .object(d)
                })
            ])
        ]
        if let at { o["at"] = .number(at) }
        return .object(o)
    }

    /// The Mac's views laid over the conversation's own reading: a settled copy shows its picks
    /// (or none, "Answered") and the Mac's line.
    static func merge(_ asks: [Ask], _ views: [View]) -> (answers: AskAnswers.Map, notes: Notes) {
        var answers: AskAnswers.Map = [:]
        var notes: Notes = [:]
        for (a, v) in zip(asks, views) where v.settled {
            answers[a.messageId, default: [:]][a.index] = Set(v.choice ?? [])
            if let line = v.line { notes[a.messageId, default: [:]][a.index] = line }
        }
        return (answers, notes)
    }
}
