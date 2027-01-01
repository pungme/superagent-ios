import Foundation

/// A project's Conductor as the Mac sends it (`conductor.get`): its numbered sessions and how Main routes.
struct WireConductorSession: Codable, Hashable, Sendable, Identifiable {
    struct Approval: Codable, Hashable, Sendable {
        var requestId: String
        var preview: String
        /// What it is about in one line ("Wants to run: git status"). Newer Macs.
        var line: String? = nil
        /// Why it deserves a careful look ("force push"), when it does. Newer Macs.
        var risk: String? = nil
        /// The tool that asks. Newer Macs.
        var toolName: String? = nil
        /// Answered where its whole card is, not from here (keys). Newer Macs.
        var openOnly: Bool? = nil
        /// "Allow for this turn" is on offer. Newer Macs.
        var turnTrust: Bool? = nil
        /// "handoff" (a step only a person can do) or "browser" (the person's own browser): no command. Newer Macs.
        var kind: String? = nil
        /// What it wants in one line: the Mac's words, else made from the command.
        var words: String { line.flatMap { $0.isEmpty ? nil : $0 } ?? HumanApproval.of(preview).line }
    }
    /// The question its last message ended with (an ```ask block, or one the Mac made from a
    /// plain-text question: `fromText`), while nobody has answered it. Newer Macs.
    struct Ask: Codable, Hashable, Sendable {
        struct Option: Codable, Hashable, Sendable { var label: String; var hint: String? }
        var question: String?
        var multiple: Bool?
        var options: [Option]
        var fromText: Bool?
        /// What the agent does once it is answered. Newer Macs.
        var next: String? = nil
        /// A technical question in plain words, by the agent itself: read it with `plainWords`. Newer Macs.
        var plain: String? = nil
        /// The summary as it may be shown: one run of plain text, nothing hidden in it, 400 characters at most (the Mac's
        /// shared/ask-plain.ts, done here again: it is an agent's text). Beside the question, never in `choices`: those go on
        /// to pushes, the Watch and the answer.
        var plainWords: String? {
            guard let plain, let q = question?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return nil }
            let shown = String(String.UnicodeScalarView(plain.unicodeScalars.prefix(4000).compactMap { u in
                switch u.properties.generalCategory {
                case .control, .lineSeparator, .paragraphSeparator: " "
                case .format: nil
                default: u
                }
            }))
            let t = shown.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !t.isEmpty, t.lowercased() != q.lowercased() else { return nil }
            return t.count > 400 ? t.prefix(399) + "…" : t
        }
        var choices: AskChoices? {
            let opts = options.filter { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { AskChoices.Option(label: $0.label, hint: ($0.hint?.isEmpty ?? true) ? nil : $0.hint) }
            guard !opts.isEmpty else { return nil }
            return AskChoices(question: question ?? "", multiple: multiple ?? false, options: opts, fromText: fromText ?? false)
        }
    }
    var chatId: String
    var title: String
    var ticket: Int?
    /// The ticket it belongs to ("WD-299"), from its title or the start of its brief (newer Macs);
    /// shown in place of #ticket (`ref`).
    var key: String? = nil
    var summary: String
    /// "working", "needs-you", "idle" or "closed": the four values older phones decode.
    var status: String
    /// Where it honestly stands, as the Mac judged it (working, needs-you, later, waiting, idle, done,
    /// closed). nil from older Macs. Done comes ONLY from here: the phone never guesses it.
    var state: String? = nil
    /// The Mac's few words on why ("asks you: …", "left open: …", "stopped on an error").
    var stateWhy: String? = nil
    /// A finished reviewer that found problems: the author its findings were sent to ("#268"). nil when they were
    /// not, when it is not known, and from older Macs.
    var sentBackTo: String? = nil
    /// What a later check of a failed review's findings showed, as the Mac says it ("2 of 2 fixed in 75f2779f ·
    /// checked by #283"). nil when nobody checked, and from older Macs.
    var reviewCheck: String? = nil
    var updatedAt: Double
    var approval: Approval?
    var branch: String?
    var unmerged: Int?
    var files: [String]?
    /// The last thing said in the session, when it has no summary yet. Newer Macs.
    var preview: String?
    /// What the agent is about (bug, design, backend, test, release, research, docs, chat): the
    /// Conductor's own choice; absent, the phone guesses from the title as the Mac does.
    var icon: String?
    /// Pictures it sent or saved lately (absolute paths on the Mac, or web addresses), newest first.
    var images: [String]?
    var messages: Int?
    var keptGoing: Int?
    var keepNote: String?
    /// Set only when its agent has more than one account. Not shown on the card: the Conductor
    /// picks and switches accounts itself (the chat's Account pill is where a person chooses).
    var account: String?
    /// Its independent review (reviewing / verified / needs fixes). nil when never reviewed, and from older Macs.
    var review: WireReview?
    /// Estimated progress ("56%", "~30%" when guessed). nil when there is no honest number, and from older Macs.
    var progress: WireProgress?
    var ask: Ask? = nil
    /// A picture the agent showed with its question (a mockup, before / after), with its alt text.
    struct AskImage: Codable, Hashable, Sendable {
        var src: String
        var alt: String?
        /// The option it shows, by its place in the question: every option then has one. Newer Macs.
        var option: Int? = nil
        /// Its size in pixels, known before it is here. Newer Macs.
        var w: Double? = nil
        var h: Double? = nil
        /// A phone's screen or a long sheet: whole in a wide tile it would be a sliver (the Mac's `isTall`).
        var tall: Bool { (w ?? 0) > 0 && (h ?? 0) > (w ?? 0) * 1.2 }
    }
    /// The pictures that go with `ask`, in the order the agent wrote them. Newer Macs; nil without.
    var askImages: [AskImage]? = nil
    /// When the question was asked (ms): the Mac then takes one answer to it, from whichever place is first. Newer Macs.
    var askAt: Double? = nil
    /// Its last turn ended on the usage-limit message and nothing was sent since.
    var stalledOnLimit: Bool? = nil
    /// Every account it could run on is out: when the first resets (ms). It carries on by itself then.
    var limitResumeAt: Double? = nil
    /// When its latest own sentence was written (ms). Newer Macs.
    var latestAt: Double? = nil
    /// A state set by hand (the card's ⋯ menu); only its time is read here. Newer Macs.
    var hand: Hand? = nil
    /// A state set by hand (the Mac's ⋯ menu): done | later | idle (Not finished), with its one-line note.
    struct Hand: Codable, Hashable, Sendable {
        var at: Double?
        var state: String? = nil
        var by: String? = nil
        var note: String? = nil
    }
    /// The Mac's card notes (all optional, older Macs leave them out).
    var check: String? = nil
    var newInstruction: Bool? = nil
    var keepOff: Bool? = nil
    var keepUntilDone: Bool? = nil
    var keepRunCount: Int? = nil
    var keepRunNote: String? = nil
    var queued: Bool? = nil
    var queuedShort: String? = nil
    /// Why it is held, in a sentence ("The Mac is busy: load 31 of 18 cores"). Newer Macs.
    var queuedWhy: String? = nil
    /// The account it runs on, and until when that one is used up. Only when its agent has more than one.
    var accountId: String? = nil
    var accountLimitedUntil: Double? = nil
    var slot: Slot? = nil
    struct Slot: Codable, Hashable, Sendable { var state: String; var kind: String; var ahead: Int? }
    var unmergedApprox: Bool? = nil
    /// Its sub-agents and background tasks running now, by name (the Mac's live list, the same its opened
    /// chat's "Running in background" strip shows). nil when nothing runs, and from older Macs.
    var running: [Running]? = nil
    struct Running: Codable, Hashable, Sendable, Identifiable {
        var id: String
        /// "agent" (a sub-agent) or "task" (a background command or Monitor).
        var kind: String
        var label: String
        /// When it started (ms); 0 when unknown.
        var startedAt: Double
        var toolUseId: String? = nil
        var isAgent: Bool { kind == "agent" }
    }
    /// A closed agent: when the Mac's automatic cleanup deletes it (ms; `ConductorCleanupWords`).
    /// nil when the cleanup is Off, the agent is kept or pinned, and from older Macs.
    var deletesAt: Double? = nil
    /// Why the cleanup keeps it ("kept: unmerged work"). nil from older Macs.
    var keptReason: String? = nil
    /// What runs, only while the agent is open (a closed card never shows it).
    var liveRunning: [Running] { status == "closed" ? [] : (running ?? []) }
    var id: String { chatId }
    /// When it was last active: the newest of its last write, its latest sentence and a hand-set
    /// state (the Mac's `activityAt`). The order inside each group, newest first.
    var activityAt: Double { max(updatedAt, latestAt ?? 0, hand?.at ?? 0) }
    /// Most recently active first; a tie by number (#104 above #103), numberless after, then id
    /// (the Mac's `byActivity`).
    static func newerActivity(_ a: WireConductorSession, _ b: WireConductorSession) -> Bool {
        if a.activityAt != b.activityAt { return a.activityAt > b.activityAt }
        switch (a.ticket, b.ticket) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.chatId < b.chatId
        }
    }
    /// Stopped with every account out of usage: when it can go on. The only account news a card gives.
    var outOfUsageUntil: Double? {
        guard status != "closed", stalledOnLimit == true, let at = limitResumeAt else { return nil }
        return at
    }
    /// Held until the Mac has room: it has never run, so it is no Stopped agent (the Mac's `isQueued`).
    var isQueued: Bool { queued == true && status != "closed" && status != "needs-you" }
    /// Its account is used up, or its last turn ended on that: what "Move agents" moves.
    func isOnUsedUpAccount(now: Date = .now) -> Bool {
        status != "closed" && (stalledOnLimit == true || (accountLimitedUntil ?? 0) / 1000 > now.timeIntervalSince1970)
    }
    /// Something to answer right here: a permission, or a question with options.
    var hasRequest: Bool { approval != nil || ask?.choices != nil }
    /// Needs you only with something to click (the Mac's rule since 43f3e423): an older Mac's
    /// needs-you with neither reads as idle, and a pending question reads as needs-you.
    func normalized() -> WireConductorSession {
        var s = self
        if s.status == "closed" { s.ask = nil; return s }
        if s.approval != nil || (s.ask?.choices != nil && s.status != "working") { s.status = "needs-you" }
        else if s.status == "needs-you" { s.status = "idle" }
        return s
    }
    /// The tracker's ticket id at the start of the title ("WD-284 Fix header" -> "WD-284"), if any.
    var trackerKey: String? {
        StringMemo.trackerKey.value(title) { title in
            guard let r = title.range(of: #"^\s*[A-Z][A-Z0-9]{1,9}-\d{1,6}\b"#, options: .regularExpression) else { return "" }
            return title[r].trimmingCharacters(in: .whitespaces)
        }.nilIfEmpty
    }
    var titleWithoutKey: String {
        guard let k = trackerKey else { return title }
        let rest = title.replacingOccurrences(of: k, with: "", options: .anchored).trimmingCharacters(in: CharacterSet(charactersIn: " :–-"))
        return rest.isEmpty ? title : rest
    }
}

/// An agent's estimated progress (`shared/agent-progress.ts`): 0–100, a guess when `approx`.
struct WireProgress: Codable, Hashable, Sendable {
    var pct: Int
    var approx: Bool?
    var source: String?
    var detail: String?
    var needsYou: Bool?
    /// From a to-do list (the agent's `agent_todos`): how many are done of how many. Absent from older Macs.
    var done: Int? = nil
    var total: Int? = nil
    /// The list itself when the agent keeps a whole one.
    var items: [WireTodoItem]? = nil
    /// "3 of 7 done", only when the agent keeps a to-do list.
    var todoWords: String? {
        guard let total, total > 0 else { return nil }
        return "\(min(done ?? 0, total)) of \(total) done"
    }
    /// "56%", "~56%" — the Mac's `progressLabel`.
    var label: String { "\(approx == true ? "~" : "")\(min(100, max(0, pct)))%" }
    /// Its tooltip, as the Mac words it.
    var words: String { detail == "done" ? "Done" : "\(label) done" }
}

/// One step of an agent's to-do list; `status` is pending, in_progress or completed (the Mac's words).
struct WireTodoItem: Codable, Hashable, Sendable {
    var text: String
    var status: String
}

struct WireConductorState: Codable, Hashable, Sendable {
    var chatId: String
    var routing: String
    var sessions: [WireConductorSession]
    /// Custom groups in the agents list (Mac level 11; shared/agent-groups.ts). Absent from older Macs.
    var groups: [WireAgentGroup]? = nil
    /// "Delete closed agents after N days" on the Mac (0 is Off). Absent from older Macs: then the
    /// Closed list says nothing about it.
    var cleanupDays: Int? = nil
    /// The Mac's first automatic clean-up still waits for the person's OK.
    var cleanupAsks: Bool? = nil
    /// The Conductor's Auto-allow switch (Mac level 13). Absent from older Macs: then the phone shows no switch.
    var autoAllow: WireAutoAllow? = nil
    /// This Conductor's "Answers: Off / Obvious" (Mac level 14): true lets it answer agents' obvious,
    /// low-risk questions itself. Absent from older Macs: then the phone shows no Answers pill.
    var selfAnswer: Bool? = nil
    /// The project's own main is behind its remote. nil when it is not, or not known.
    var mainBehind: WireMainBehind? = nil
    /// The project's chats that are not connected to the Conductor.
    var unlinked: [WireLooseChat]? = nil
    /// Everything that waits for the person here (Mac level 18). Without it the agents' own cards say what does.
    var decisions: WireDecisions? = nil
    /// The Mac sent the whole list: then it is answered in one place (RequestSheet), and the cards only point there.
    var oneByOne: Bool { decisions?.readable == true }
}

/// `conductor.get {decisions: 1}` (the Mac's shared/decisions.ts phoneFeed): every open request of every agent, where a
/// session carries only its newest, and the Conductor's own. A version this app does not know, or a list it cannot
/// read, never costs the agents themselves: they load, and the phone goes by their cards.
struct WireDecisions: Codable, Hashable, Sendable {
    struct Item: Codable, Hashable, Sendable {
        /// The Mac's own, the same for as long as it is open.
        var id: String
        var chatId: String
        var title: String
        var ticket: Int?
        var key: String? = nil
        var icon: String? = nil
        /// The Conductor's own question or request, not an agent's.
        var main: Bool? = nil
        var approval: WireConductorSession.Approval? = nil
        var ask: WireConductorSession.Ask? = nil
        var askImages: [WireConductorSession.AskImage]? = nil
        var askAt: Double? = nil
        var updatedAt: Double
    }
    static let version = 1
    var v: Int
    var open: [Item]
    var readable: Bool { v == Self.version }

    init(open: [Item]) { v = Self.version; self.open = open }
    init(from decoder: Decoder) throws {
        let box = try? decoder.container(keyedBy: CodingKeys.self)
        let items = try? box?.decode([Item].self, forKey: .open)
        open = items ?? []
        v = items == nil ? 0 : (try? box?.decode(Int.self, forKey: .v)) ?? 0
    }
}

/// Auto-allow: every permission request of this Conductor's agents is allowed at once (not computer use,
/// saved logins or the phone remote). `keep` keeps it on after the Mac restarts.
struct WireAutoAllow: Codable, Hashable, Sendable {
    var on: Bool
    var keep: Bool
}

/// A custom group of agents ("Waiting on Apple", "Beta.89 follow-ups"): made by the Conductor or the person.
/// The list shows Needs you first (grouped or not), then the groups oldest first, then the other agents.
struct WireAgentGroup: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// A topic key, like an agent's icon.
    var icon: String? = nil
    /// "person" or "conductor": the Conductor never dissolves the person's.
    var by: String
    var at: Double
    var members: [String]
    var byPerson: Bool { by == "person" }
}

/// Where a card sits: Needs you, a custom group, the rest, or Closed (the Mac's `sectionOf`).
enum AgentSection: Hashable, Sendable {
    case needs, queued, group(String), rest, stopped, closed
}

func agentSection(_ s: WireConductorSession, groups: [WireAgentGroup]) -> AgentSection {
    if s.status == "needs-you" { return .needs }
    if s.status == "closed" { return .closed }
    if s.isQueued { return .queued }
    if let g = groups.first(where: { $0.members.contains(s.chatId) }) { return .group(g.id) }
    return s.group == .stopped ? .stopped : .rest
}


/// One thing Main saved to remember (`conductor.memory`): a decision, a data structure, a plan.
struct WireMemoryEntry: Codable, Hashable, Sendable, Identifiable {
    var key: String
    var kind: String
    var text: String
    var updatedAt: Double
    var id: String { key }
}


/// One of the person's Conductor rules (`conductor.rules`, Mac level 7): how their Conductor works.
/// `scope` is "global" (every project) or "project" (this one; wins over global on conflict).
struct WireConductorRule: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var scope: String
    var text: String
    var enabled: Bool
    var source: String?
}

/// Where a Conductor routing call went ("Sent to Fix the header #107"), from the tool event.
struct ToolRoute: Codable, Hashable, Sendable {
    var ticket: Int?
    var chatId: String?
    var title: String?
}

/// One project's Conductor row (`conductor.overview`): the sidebar's "N agents" / "needs you".
struct WireConductorOverview: Codable, Hashable, Sendable, Identifiable {
    var workspaceId: String
    var name: String
    var mainChatId: String
    var total: Int
    var needsYou: Int
    var working: Int
    var reviewing: Int?
    var needsFixes: Int?
    /// The honest states (newer Macs); absent, what is left over is idle, as the Mac does. `idle` is Stopped (rules v10).
    var waiting: Int?
    /// Ready for the person to check (newer Macs).
    var ready: Int?
    var idle: Int?
    var done: Int?
    /// Set aside by hand (Later). Absent on an older Mac.
    var later: Int? = nil
    /// The live agents for the row's stack of cards, in the list's order, at most 24 (`stripAgents`). Absent on an older Mac.
    var agents: [WireOverviewAgent]? = nil
    var id: String { workspaceId }
    /// "3 agents", "1 agent", "No agents yet".
    var agentsLine: String { total == 0 ? "No agents yet" : "\(total) \(total == 1 ? "agent" : "agents")" }
}

/// One agent as a small card in its project's sidebar row (the Mac's `OverviewAgent`).
struct WireOverviewAgent: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var title: String
    var ticket: Int?
    var key: String?
    /// needs-you, working, later, waiting, ready, idle, done.
    var state: String
    var icon: String?
    var id: String { chatId }
    var topic: AgentTopic { AgentTopic.of(title: title, icon: icon) }
    /// "Needs you", "Working", "Ready to check", "Stopped"… (the Mac's `stripStateWord`).
    var stateWord: String {
        switch state {
        case "needs-you": "Needs you"
        case "ready": "Ready to check"
        case "idle": "Stopped"
        default: state.prefix(1).uppercased() + state.dropFirst()
        }
    }
}

/// The groups the Agents list sorts into, as the Mac's `groupSessions` does.
enum AgentGroup: String, CaseIterable, Sendable {
    /// The Mac's order: Needs you · Working · Later · Waiting · Ready to check · Done · Stopped · Closed. `idle` stays the
    /// raw value of Waiting (a real, checkable wait); `stopped` is the Mac's `idle` (rules v10, 2026-12-01: the turn ended
    /// with no status and nothing it waits on: "Not finished", "No DONE line", "Access"), its own quiet section below Done.
    case needsYou = "needs-you", working, later, idle, ready, done, stopped, closed
    var label: String {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .later: "Later"
        case .idle: "Waiting"
        case .ready: "Ready to check"
        case .done: "Done"
        case .stopped: "Stopped"
        case .closed: "Closed"
        }
    }
}

extension WireConductorSession {
    /// A title as a receipt shows it: the same words, one line.
    static func cleanTitle(_ t: String) -> String { t.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }

    /// The Mac's own judgement (`groupOf` in shared/conductor.ts). Done only when the Mac says done:
    /// an idle agent with a summary is NOT Done (2026-12-01: the phone showed 36 Done where the Mac had 16).
    var group: AgentGroup {
        switch status {
        case "needs-you": return .needsYou
        case "working": return .working
        case "closed": return .closed
        default: break
        }
        switch state {
        case "done": return .done
        case "ready": return .ready
        case "later": return .later
        // The Mac's `idle` is Stopped (rules v10); no state at all (an older Mac) reads its status: idle is Stopped too,
        // as the Mac's `groupOf` does. A real wait ("waiting") stays Waiting.
        case "waiting": return .idle
        default: return .stopped
        }
    }

    /// "#107": the Conductor's own number, kept quietly beside the tracker key.
    var numberChip: String? { ticket.map { "#\($0)" } }

    /// The one line under the title: what it asks, what it reported, or its last words, as plain text.
    var contextLine: String {
        if let a = approval { return a.words }
        let text = summary.isEmpty ? (preview ?? "") : summary
        return PlainText.of(text)
    }

    var topic: AgentTopic { AgentTopic.of(title: title, icon: icon) }

    /// Pictures on this Mac's disk the phone can ask for (web addresses are left to the Mac's own view).
    var localImages: [String] { (images ?? []).filter { $0.hasPrefix("/") } }
    /// The question's pictures this phone can ask the Mac for (paths on its disk).
    var localAskImages: [AskImage] { (askImages ?? []).filter { $0.src.hasPrefix("/") } }
    /// Those that stand with their option, by its place. Empty unless each of the `options` has one this phone can show.
    func optionImages(_ options: Int) -> [Int: AskImage] {
        let own = Dictionary(localAskImages.compactMap { im in im.option.map { ($0, im) } }, uniquingKeysWith: { a, _ in a })
        return options > 1 && (0..<options).allSatisfy { own[$0] != nil } ? own : [:]
    }

    /// What a person sees as its id, everywhere (the Mac's `agentRef`): its ticket key ("WD-299"),
    /// else the Conductor's number ("#142").
    var ref: String? { (key?.isEmpty == false ? key : nil) ?? trackerKey ?? numberChip }
    /// The id is a ticket key, not the Conductor's own number.
    var refIsKey: Bool { ref.map { !$0.hasPrefix("#") } ?? false }

    func matches(_ query: String) -> Bool {
        query.trimmingCharacters(in: .whitespaces).isEmpty || matchScore(query) > 0
    }

    /// The id part of a search, as the Mac's `idMatch` (0 = none): its number or key exactly ("142", "#142",
    /// "WD-299", "wd299") 4, the key's own number ("299") 3, the start of the key or number 2.
    func idScore(_ query: String) -> Int {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return 0 }
        func idText(_ t: String) -> String { String(t.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init)) }
        let id = idText(q)
        if id.isEmpty { return 0 }
        let num = ticket.map(String.init) ?? ""
        let k = (key?.isEmpty == false ? key : nil) ?? trackerKey ?? ""
        let keyId = idText(k)
        let keyNum = String(k.reversed().prefix(while: { $0.isASCII && $0.isNumber }).reversed())
        if id == num || (!keyId.isEmpty && id == keyId) { return 4 }
        if !keyNum.isEmpty && id == keyNum { return 3 }
        let numberQuery: Bool = {
            let n = q.replacingOccurrences(of: " ", with: "")
            let digits = n.hasPrefix("#") ? n.dropFirst() : n[...]
            return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
        }()
        if (!num.isEmpty && numberQuery && num.hasPrefix(id))
            || (!keyId.isEmpty && id.count >= 2 && id.contains(where: \.isLetter) && keyId.hasPrefix(id)) { return 2 }
        return 0
    }

    /// The search's order (higher first, 0 = not found), as the Mac's `agentSearchScore`: an id hit above
    /// any words, then the fuzzy words (AgentFuzzy: title over summary over branch, start over inside, exact over a typo).
    func searchScore(_ query: String) -> Int {
        let id = idScore(query)
        if id >= 2 { return 10_000 + id }
        return AgentFuzzy.score(AgentFuzzy.words(query), [title, summary, branch])
    }

    /// How well a search finds it, as the Mac's `agentMatch` (0 = not at all): its id (`idScore`: 4, 3, 2),
    /// else its words 1 (title, summary, branch; fuzzy since 2026-12-03).
    func matchScore(_ query: String) -> Int {
        let id = idScore(query)
        if id >= 2 { return id }
        return AgentFuzzy.score(AgentFuzzy.words(query), [title, summary, branch]) > 0 ? 1 : 0
    }
}

/// Sessions by group, newest first inside each; empty groups left out (the Mac's `groupSessions`).
func groupAgents(_ sessions: [WireConductorSession], query: String = "") -> [(group: AgentGroup, items: [WireConductorSession])] {
    AgentGroup.allCases.compactMap { g in
        let items = sessions.filter { $0.group == g && $0.matches(query) }.sorted(by: WireConductorSession.newerActivity)
        return items.isEmpty ? nil : (g, items)
    }
}

enum AgentTopic: String, CaseIterable, Sendable {
    case bug, design, backend, test, release, research, docs, chat, `default`
    var symbol: String {
        switch self {
        case .bug: "ladybug"
        case .design: "paintbrush.pointed"
        case .backend: "server.rack"
        case .test: "checkmark.seal"
        case .release: "shippingbox"
        case .research: "magnifyingglass"
        case .docs: "doc.text"
        case .chat: "bubble.left"
        case .default: "sparkle"
        }
    }
    /// The Conductor's own choice when it set one, else a guess from the title's words (first match wins).
    static func of(title: String, icon: String?) -> AgentTopic {
        if let icon, let t = AgentTopic(rawValue: icon) { return t }
        return AgentTopic(rawValue: StringMemo.topic.value(title) { guess($0).rawValue }) ?? .default
    }
    /// The words each topic is guessed from, in rule order (first topic with a word in the title wins).
    /// A word set, not eight regexes: this ran inside `ReceiptCard.body` for every receipt of a chat, and
    /// each regex was compiled and run per title (3.45 s hang, build 242, symbolicated to this line).
    private static let topicWords: [(AgentTopic, Set<String>)] = [
        (.bug, ["bug", "fix", "crash", "broken", "error", "regression", "hotfix", "wrong", "fail", "fails", "issue"]),
        (.test, ["test", "tests", "e2e", "spec", "coverage", "qa", "check"]),
        (.release, ["release", "deploy", "ship", "publish", "version", "rollout", "migration"]),
        (.design, ["design", "ui", "ux", "layout", "style", "css", "header", "button", "screen", "page", "copy", "onboarding"]),
        (.backend, ["api", "backend", "server", "database", "db", "payout", "invoice", "payment", "wallet", "downpayment", "queue", "endpoint", "analytics", "monitoring", "targeting"]),
        (.docs, ["doc", "docs", "readme", "notes", "changelog", "requirements", "specification"]),
        (.research, ["research", "investigate", "explore", "spike", "review", "discovery", "compare", "audit", "analyse", "analyze"]),
        (.chat, ["question", "how", "why", "what", "help", "discuss", "chat", "idea"]),
    ]

    /// Where the words start: past a leading ticket key ("WD-284: "), as `^\s*[A-Z][A-Z0-9]{1,9}-\d{1,6}[\s:–-]*`.
    static func afterTicketKey(_ s: String) -> Substring {
        let u = s.unicodeScalars
        var i = u.startIndex
        while i < u.endIndex, u[i].properties.isWhitespace { i = u.index(after: i) }
        guard i < u.endIndex, ("A"..."Z").contains(u[i]) else { return s[...] }
        i = u.index(after: i)
        var run = 0
        while i < u.endIndex, ("A"..."Z").contains(u[i]) || ("0"..."9").contains(u[i]) { run += 1; i = u.index(after: i) }
        guard (1...9).contains(run), i < u.endIndex, u[i] == "-" else { return s[...] }
        i = u.index(after: i)
        var digits = 0
        while i < u.endIndex, ("0"..."9").contains(u[i]), digits < 6 { digits += 1; i = u.index(after: i) }
        guard digits >= 1 else { return s[...] }
        while i < u.endIndex, u[i].properties.isWhitespace || u[i] == ":" || u[i] == "–" || u[i] == "-" { i = u.index(after: i) }
        return s[i...]
    }

    private static func guess(_ title: String) -> AgentTopic {
        var words = Set<String>()
        var word = String.UnicodeScalarView()
        func flush() { if !word.isEmpty { words.insert(String(word).lowercased()); word = .init() } }
        for u in afterTicketKey(title).unicodeScalars {
            if u.properties.isAlphabetic || u.properties.numericType != nil || u == "_" { word.append(u) } else { flush() }
        }
        flush()
        for (topic, set) in topicWords where !set.isDisjoint(with: words) { return topic }
        return .default
    }
}

/// Markdown reduced to the plain words it says, for one line: no **, `, links or images.
enum PlainText {
    static func of(_ md: String) -> String { StringMemo.plain.value(md) { compute($0) } }
    private static func compute(_ md: String) -> String {
        var s = md
        let steps: [(String, String)] = [
            (#"```[\s\S]*?```"#, " "),
            (#"!\[([^\]]*)\]\([^)]*\)"#, "$1"),
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
            (#"<[^>]+>"#, " "),
            (#"(?m)^\s{0,3}(#{1,6}|>|[-*+]|\d+[.)])\s+"#, ""),
            (#"(\*\*|__|~~)"#, ""),
            (#"[*_`]"#, ""),
            (#"\s+"#, " "),
        ]
        for (re, with) in steps { s = s.replacingOccurrences(of: re, with: with, options: .regularExpression) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What an open approval asks, in a short human line, with the raw command kept for "Show command"
/// (the Mac's `humanApproval`). A script is never the line.
struct HumanApproval: Hashable, Sendable {
    var line: String
    var command: String?

    static func of(_ preview: String) -> HumanApproval {
        let key = StringMemo.approval.value(preview) { compute($0).line }
        return HumanApproval(line: key, command: compute0Command(preview))
    }
    private static func compute0Command(_ preview: String) -> String? {
        let p = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty || p == "(shell command)" { return nil }
        return p
    }
    private static func compute(_ preview: String) -> HumanApproval {
        let p = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        func first(_ re: String) -> [String]? {
            guard let m = try? NSRegularExpression(pattern: re).firstMatch(in: p, range: NSRange(p.startIndex..., in: p)) else { return nil }
            return (0..<m.numberOfRanges).map { i in
                Range(m.range(at: i), in: p).map { String(p[$0]) } ?? ""
            }
        }
        if !p.contains("\n"), let m = first(#"^(Edit|Write)\s+(\S.*)$"#) {
            let name = m[2].split(separator: "/").last.map(String.init) ?? m[2]
            return HumanApproval(line: "Wants to \(m[1] == "Edit" ? "edit" : "write") \(name)", command: p)
        }
        if p.hasPrefix("Send email") { return HumanApproval(line: "Wants to send an email", command: p) }
        if p.hasPrefix("Save unsent draft") { return HumanApproval(line: "Wants to save an email draft", command: p) }
        if p.hasPrefix("Upload to the page") { return HumanApproval(line: "Wants to upload files", command: p) }
        if !p.contains("\n"), let m = first(#"^((?:mcp__)?[A-Za-z][\w-]*): "#) {
            var t = m[1]
            if let r = t.range(of: #"^mcp__[^_]+(?:-[^_]+)*__"#, options: .regularExpression) { t.removeSubrange(r) }
            return HumanApproval(line: "Wants to use \(t.replacingOccurrences(of: "_", with: " "))", command: p)
        }
        if p.isEmpty || p == "(shell command)" { return HumanApproval(line: "Wants to run a command", command: nil) }
        return HumanApproval(line: "Wants to run a command", command: p)
    }
}


/// A session's review as the Mac sends it (`review` on a session, desktop 2.1.3 beta with `conductor: 3`).
struct WireReview: Codable, Hashable, Sendable {
    /// "reviewing", "verified", "needs-fixes" or "inconclusive".
    var state: String
    /// "pass", "pass-with-notes" or "fail".
    var verdict: String?
    var summary: String?
    var reviewerChatId: String?
    var reviewerTicket: Int?
    /// A failed review whose findings somebody else checked and found gone. nil from older Macs.
    var resolved: Bool? = nil
    /// With `resolved`: minor points of it that are still open.
    var minorOpen: Int? = nil

    /// The chip's words, as the Mac says them; nil for a state it does not know.
    var label: String {
        if resolved == true { return minorOpen.map { "\($0) minor open" } ?? "fixes checked" }
        return switch state {
        case "reviewing": "reviewing"
        case "verified": verdict == "pass-with-notes" ? "verified · notes" : "verified"
        case "needs-fixes": "needs fixes"
        default: "review unclear"
        }
    }
}

/// What a finished reviewer found, read from the Mac's reason (2026-12-23, "What do u mean done but verdict fail": a
/// green "Done · verdict: fail"). The agent stays Done; the pill says "Reviewed · problems found", in red. Reads
/// both the older Mac's "verdict: fail" and the newer one's "review found problems" (shared/review-words.ts).
enum ReviewOutcome: Sendable, Equatable {
    case passed, notes, problems, unclear
    /// It found problems; every one of them was checked since and is gone.
    case resolved
    /// Its blockers and majors are gone, this many minor points are still open: never plainly "resolved".
    case minorOpen(Int)
    /// It found problems; a later review of the same points took its place.
    case replaced
    init?(why: String?) {
        let why = why?.trimmingCharacters(in: .whitespaces).lowercased()
        if why?.hasPrefix("replaced by a newer review") == true { self = .replaced; return }
        if let m = why?.wholeMatch(of: /review has (\d+) minor points? open/), let n = Int(m.1) { self = .minorOpen(n); return }
        switch why {
        case "review problems resolved": self = .resolved
        case "verdict: pass", "review passed": self = .passed
        case "verdict: pass with notes", "verdict: pass-with-notes", "review passed with notes": self = .notes
        case "verdict: fail", "review found problems": self = .problems
        case "verdict", "review finished": self = .unclear
        default: return nil
        }
    }
    /// Finished, but neither red nor a pass's green: something took its place, or minor points are open.
    var isQuiet: Bool {
        switch self {
        case .replaced, .minorOpen: true
        default: false
        }
    }
    var label: String {
        switch self {
        case .passed: "Reviewed · passed"
        case .notes: "Reviewed · passed with notes"
        case .problems: "Reviewed · problems found"
        case .resolved: "Reviewed · problems resolved"
        case .minorOpen(let n): "Reviewed · \(n) minor \(n == 1 ? "point" : "points") open"
        case .replaced: "Replaced by a newer review"
        case .unclear: "Reviewed"
        }
    }
}

extension WireConductorSession {
    /// Set only on a finished review.
    var reviewOutcome: ReviewOutcome? { group == .done ? ReviewOutcome(why: stateWhy) : nil }
    /// What was checked since, else "Sent back to #268", on a review that found problems, when the Mac knows it.
    var sentBackLine: String? {
        if group == .done, let check = reviewCheck, !check.isEmpty { return check }
        guard reviewOutcome == .problems, let to = sentBackTo, !to.isEmpty else { return nil }
        return "Sent back to \(to)"
    }
}

/// The filter row above the cards (the Mac's `AgentFilter`).
enum AgentFilter: String, CaseIterable, Sendable {
    case active, needs, working, waiting, later, ready, done, stopped, closed
    var label: String {
        switch self {
        case .active: "All"
        case .needs: "Needs you"
        case .working: "Working"
        case .waiting: "Waiting"
        case .later: "Later"
        case .ready: "Ready to check"
        case .done: "Done"
        case .stopped: "Stopped"
        case .closed: "Closed"
        }
    }
    /// The calm line an empty one shows.
    var empty: String {
        switch self {
        case .active: "No active agents."
        case .needs: "Nothing needs you."
        case .working: "Nothing working right now."
        case .waiting: "Nothing waiting right now."
        case .later: "Nothing set aside for later."
        case .ready: "Nothing waiting for you to check."
        case .done: "Nothing done yet."
        case .stopped: "Nothing stopped."
        case .closed: "No closed agents."
        }
    }
    /// Whether an agent belongs here: the same state its pill shows (the Mac's `inFilter`).
    func holds(_ s: WireConductorSession) -> Bool {
        if s.status == "closed" { return self == .closed }
        switch self {
        case .closed: return false
        case .active: return true
        case .needs: return s.group == .needsYou
        case .working: return s.group == .working
        case .waiting: return s.group == .idle
        case .later: return s.group == .later
        case .ready: return s.group == .ready
        case .done: return s.group == .done
        case .stopped: return s.group == .stopped && !s.isQueued
        }
    }
    static func counts(_ sessions: [WireConductorSession]) -> [AgentFilter: Int] {
        var out: [AgentFilter: Int] = [:]
        for s in sessions { for f in allCases where f.holds(s) { out[f, default: 0] += 1 } }
        return out
    }
}

/// The cards list: one flat order, Needs you first, then Working, then the rest; the most recently active first inside each. Active hides Closed;
/// the others show just those; a search looks through all of them (the Mac's `orderAgents`).
func orderAgents(_ sessions: [WireConductorSession], filter: AgentFilter, query: String = "", groups: [WireAgentGroup] = []) -> [WireConductorSession] {
    let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
    // Scored once per agent, not per comparison.
    let scores: [String: Int] = searching
        ? Dictionary(sessions.map { ($0.chatId, $0.searchScore(query)) }, uniquingKeysWith: max) : [:]
    let order = groups.sorted { $0.at != $1.at ? $0.at < $1.at : $0.name < $1.name }
    let place = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0) })
    func state(_ s: WireConductorSession) -> Int { s.status == "needs-you" ? 0 : s.status == "working" ? 1 : s.status == "closed" ? 4 : s.group == .stopped ? 3 : 2 }
    // Custom groups (Mac level 11): Needs you, then each group (state order inside), then the rest.
    func rank(_ s: WireConductorSession) -> Int {
        switch agentSection(s, groups: groups) {
        case .needs: return 0
        // Held ones are the next to run: right after Needs you, above the groups they will go to.
        case .queued: return 5
        case .group(let id): return (1 + (place[id] ?? 0)) * 10 + state(s)
        case .rest: return (1 + order.count) * 10 + state(s)
        case .stopped: return (1 + order.count) * 10 + 3
        case .closed: return (2 + order.count) * 10
        }
    }
    return sessions
        .filter { s in
            if searching { return (scores[s.chatId] ?? 0) > 0 }
            return filter.holds(s)
        }
        .sorted {
            // A search puts an exact number or key first, then the rest by the usual order.
            if searching {
                let a = scores[$0.chatId] ?? 0, b = scores[$1.chatId] ?? 0
                if a != b { return a > b }
            }
            return rank($0) != rank($1) ? rank($0) < rank($1) : WireConductorSession.newerActivity($0, $1)
        }
}


/// Answers of pure string-to-string functions that run a regex, kept by input.
/// Agent cards call them from view bodies, once per card per pass, and a burst
/// of events re-evaluates every card (a 3.45 s hang in 1.0.8, Regex.firstMatch).
final class StringMemo: @unchecked Sendable {
    static let trackerKey = StringMemo()
    static let topic = StringMemo()
    static let plain = StringMemo()
    static let approval = StringMemo()
    static let loopLabel = StringMemo()
    static let collapsed = StringMemo()
    private let cache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>(); c.countLimit = 2000; return c
    }()
    func value(_ input: String, _ make: (String) -> String) -> String {
        if let hit = cache.object(forKey: input as NSString) { return hit as String }
        let v = make(input)
        cache.setObject(v as NSString, forKey: input as NSString)
        return v
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension String {
    /// Runs of whitespace become one space, the ends trimmed: `\s+` -> " " without a regex.
    var collapsingWhitespace: String { StringMemo.collapsed.value(self) { $0.collapsedNow } }
    private var collapsedNow: String {
        var out = String.UnicodeScalarView()
        var gap = false
        for u in unicodeScalars {
            if u.properties.isWhitespace { gap = !out.isEmpty; continue }
            if gap { out.append(" "); gap = false }
            out.append(u)
        }
        return String(out)
    }
}
