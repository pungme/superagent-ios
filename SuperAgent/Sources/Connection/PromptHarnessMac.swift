import Foundation

/// The harness Mac's prompt library, in memory, answering `prompts.*` as the real one does: for looking at
/// the screens and for the taps in the UI tests. `-withPrompts` (60 of them, short and long),
/// `-withPrompts empty`, `-withPrompts one`, `-withPrompts huge` (190,000 characters); without the flag it is an older Mac that has none.
@MainActor
final class PromptHarnessMac {
    var prompts: [WireLibraryPrompt]
    private var gone: [String: WireLibraryPrompt] = [:]
    private var version = 1
    /// The copy this phone has from an earlier time.
    var keptBefore: PromptLibrary.Kept?
    private var clock = 1_766_600_000_000.0

    init(_ kind: String) {
        prompts = kind == "empty" ? [] : kind == "one" ? [Self.made[0]] : kind == "huge" ? [Self.huge] : Self.many
        if let data = try? ask("prompts.list", .object([:])) { keptBefore = try? JSONDecoder().decode(PromptLibrary.Kept.self, from: data) }
    }

    /// Delay only the UI-test reply, after the mutation has happened on the fake Mac.
    func reply(_ method: String, _ params: JSONValue) async throws -> Data {
        let result = try ask(method, params)
        if method == "prompts.save", ProcessInfo.processInfo.arguments.contains("-promptSaveDelayed") {
            try await Task.sleep(for: .seconds(5))
        }
        if method == "prompts.remove", ProcessInfo.processInfo.arguments.contains("-promptDeleteLost") {
            throw RpcError(code: "dropped", message: "lost delete reply")
        }
        return result
    }

    func ask(_ method: String, _ params: JSONValue) throws -> Data {
        guard case .object(let o) = params else { throw RpcError(code: "bad-params", message: "object") }
        func string(_ k: String) -> String? { if case .string(let s)? = o[k] { s } else { nil } }
        func answer(_ fields: [String: JSONValue]) throws -> Data { try JSONEncoder().encode(JSONValue.object(fields)) }
        func json(_ p: WireLibraryPrompt) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(p))
        }
        let id = string("id") ?? ""
        let at = prompts.firstIndex { $0.id == id }
        switch method {
        case "prompts.list":
            if string("have") == "r\(version)" { return try answer(["rev": .string("r\(version)"), "same": .bool(true)]) }
            return try answer(["rev": .string("r\(version)"), "total": .number(Double(prompts.count)),
                               "prompts": .array(prompts.map { p in
                                   var p = p
                                   if p.text.count > 4000 {
                                       p.length = p.text.utf16.count; p.text = String(p.text.prefix(4000)); p.cut = true; p.blanks = nil
                                   }
                                   return try json(p)
                               })])
        case "prompts.get":
            guard let at else { throw RpcError(code: "not-found", message: "no such prompt") }
            return try JSONEncoder().encode(prompts[at])
        case "prompts.save":
            let text = (string("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw RpcError(code: "bad-params", message: "Write the prompt first.") }
            if !id.isEmpty, at == nil { return try answer(["gone": .bool(true)]) }
            if let at, case .number(let base)? = o["base"], base != prompts[at].updatedAt {
                return try answer(["conflict": try json(prompts[at])])
            }
            if at == nil, let same = prompts.first(where: { $0.text == text }) {
                return try answer(["prompt": try json(same), "existed": .bool(true)])
            }
            clock += 1000; version += 1
            let name = string("name").flatMap { $0.isEmpty ? nil : $0 } ?? String(text.prefix(40))
            let p = Self.prompt(at.map { prompts[$0].id } ?? "new-\(version)", name, text, clock)
            if let at { prompts[at] = p } else { prompts.insert(p, at: 0) }
            return try answer(["prompt": try json(p)])
        case "prompts.remove":
            if let at { gone[id] = prompts.remove(at: at); version += 1 }
            return try answer([:])
        case "prompts.restore":
            guard let p = gone.removeValue(forKey: id) else { throw RpcError(code: "gone", message: "This prompt cannot be brought back any more.") }
            prompts.insert(p, at: 0); version += 1
            return try answer(["prompt": try json(p)])
        case "prompts.used":
            if let at { prompts.insert(prompts.remove(at: at), at: 0); version += 1 }
            return try answer([:])
        case "prompts.examples":
            prompts += Self.made.prefix(4).map { var p = $0; p.example = true; return p }; version += 1
            return try answer([:])
        default:
            throw RpcError(code: "bad-params", message: "unknown method \(method)")
        }
    }

    private static func prompt(_ id: String, _ name: String, _ text: String, _ at: Double) -> WireLibraryPrompt {
        let blanks = text.matches(of: /\[\p{L}[^\[\]\n]{1,59}\]/).map { String($0.output) }
        return WireLibraryPrompt(id: id, name: name, text: text, createdAt: at, updatedAt: at,
                                 blanks: blanks.isEmpty ? nil : NSOrderedSet(array: blanks).array as? [String])
    }

    private static let made: [WireLibraryPrompt] = [
        prompt("p1", "Several careful passes", """
            Do this job in passes instead of stopping at the first version that works.

            The job: [what you want made]

            1. Before you start, find three to five strong examples of the same kind of work. Say in one line each what makes them good.
            2. Make a complete first version.
            3. Look at the real result the way a demanding stranger would: open it, use it, read it. List the five weakest points, the worst first.
            4. Fix all five, then look again from the start.
            5. Repeat steps 3 and 4 until a pass finds nothing worth changing.

            Finish with the result, what changed in each pass, and anything you are still unsure about. Send it to [who it is for] by [date].
            """, 9),
        prompt("p2", "Plan it before you build it", "Do not change anything yet. Read what is already there, then write me a short plan:\n\n- what you will change, and where\n- what you will leave alone\n- what could go wrong, and how you will notice\n- how you will check that it works\n\nIf something is unclear, ask me now rather than guessing. Start once I say go.", 8),
        prompt("p3", "Find the real cause", "Something is wrong: [what happens]\nI expected: [what should happen]\n\nMake it happen yourself first. Then find the cause, not only a way to hide it, and show me the evidence. Fix it in the smallest way that solves it, and check that it no longer happens.", 7),
        prompt("p4", "Review the last change in this project as if someone else wrote it, and be strict about the small things", "Look for things that break, cases nobody handled, and anything that is more complicated than it needs to be. Run it where you can instead of only reading it.", 6),
        prompt("p5", "Weekly numbers for the newsletter", "Take this week's numbers from the dashboard and write four sentences for the newsletter to [name, team].", 5)
    ]

    private static let huge = prompt("huge", "A whole handbook", "Read [part] first.\n"
        + String(repeating: "Every page says what it is for, who reads it and what they do next. ", count: 2800), 1)

    private static let many: [WireLibraryPrompt] = {
        let topics = ["Release notes from the last commits", "Check the page at 320 points", "Answer a support mail", "Rename a setting everywhere",
                      "Reply to a review", "Tidy the settings screen", "Write the change log", "Compare two designs", "Translate the new strings",
                      "Look for slow queries", "Summarise a long thread"]
        var list = made
        list.append(prompt("long", "House rules for every project", "These rules hold for every project. Read all of them first.\n\n"
            + (1...140).map { "\($0). Before you change file number \($0), read what is around it, say in one line what you will do, and check it afterwards in [environment]." }.joined(separator: "\n"), 4))
        for i in 0..<54 {
            let t = topics[i % topics.count]
            list.append(prompt("m\(i)", i < topics.count ? t : "\(t) (\(i / topics.count + 1))",
                               "\(t). Start with the part people see first, keep the words short and plain, and show me the result before you go on to the next one.", 3))
        }
        return list
    }()
}
