import Foundation

// Mirrors superagent-desktop/app/src/shared/companion-protocol.ts.
// Both test suites decode the same JSON fixtures, so drift fails CI on either side.

let protocolVersion = 1

// MARK: - Events

struct DiffHunk: Codable, Hashable, Sendable {
    var removed: [String]
    var added: [String]
}

struct ImageMeta: Codable, Hashable, Sendable {
    var mediaType: String
    var size: Int
}

struct WireModelOption: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String
    var hint: String
    /// An earlier version of a family the list also carries current (Opus 4.8
    /// beside Opus 5.5); the picker keeps these behind "Older models".
    var older: Bool?

    init(id: String, label: String, hint: String, older: Bool? = nil) {
        self.id = id; self.label = label; self.hint = hint; self.older = older
    }
}

/// Antigravity lists a model once per reasoning effort ("Gemini 4 Neon (Low)",
/// "(Medium)", "(High)", "(XHigh)"), which the Mac sends as one label with the
/// effort as its hint. The picker shows such a model once, its efforts one level
/// down. Same rule as the Mac's `groupModelOptions` (shared/model-groups.ts).
enum ModelRow: Identifiable, Equatable {
    case one(WireModelOption)
    case efforts(label: String, options: [WireModelOption])

    var id: String {
        switch self {
        case .one(let m): "one-\(m.id)"
        case .efforts(let label, _): "efforts-\(label)"
        }
    }

    private static let order = ["minimal", "low", "medium", "high", "xhigh", "max"]
    static func effortRank(_ hint: String) -> Int? {
        order.firstIndex(of: hint.trimmingCharacters(in: .whitespaces).lowercased())
    }

    static func group(_ options: [WireModelOption]) -> [ModelRow] {
        var byLabel: [String: [WireModelOption]] = [:]
        for o in options where !o.id.isEmpty && effortRank(o.hint) != nil { byLabel[o.label, default: []].append(o) }
        var rows: [ModelRow] = []
        var placed = Set<String>()
        for o in options {
            guard let same = byLabel[o.label], same.count > 1, same.contains(o) else { rows.append(.one(o)); continue }
            guard placed.insert(o.label).inserted else { continue }
            rows.append(.efforts(label: o.label, options: same.sorted { (effortRank($0.hint) ?? 0) < (effortRank($1.hint) ?? 0) }))
        }
        return rows
    }

    /// "Gemini 4 Neon · High" when the model comes at several efforts, else its label.
    static func pillLabel(_ options: [WireModelOption], id: String) -> String? {
        guard let o = options.first(where: { $0.id == id }) else { return nil }
        let siblings = options.filter { $0.label == o.label && !$0.id.isEmpty && effortRank($0.hint) != nil }
        return siblings.count > 1 && effortRank(o.hint) != nil ? "\(o.label) · \(o.hint)" : o.label
    }
}

enum ApprovalOutcome: String, Codable, Sendable { case approved, denied, expired }
enum Origin: String, Codable, Sendable {
    case desktop, ios
    /// Written by the Conductor and routed to this agent (a brief, a follow-up), not typed by the
    /// person. On the wire it is `via: "conductor"` beside the message (Mac level 13 and later);
    /// it is folded in here so a message is still one `.user` with an origin.
    case conductor
}

/// The message a reply answers, WhatsApp-style.
///
/// It travels beside the text, not inside it: the Mac turns it into a blockquote
/// for the agent to read, but a device drawing the conversation wants the quote
/// as its own thing so it can show a chip, and wants the text to be only what
/// the person typed.
struct ReplyQuote: Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    var role: Role
    var text: String

    /// The most of a quote that goes to the Mac, in UTF-16 units (what the
    /// Mac counts in). A Mac before 2.0.1 refused a quote over 4,000 and with
    /// it the whole message, so a reply to a long answer of the agent's never
    /// went. The agent is only told the first 400 characters of it anyway.
    static let wireLimit = 2_000

    /// This quote, short enough for any Mac to take.
    var forWire: ReplyQuote {
        guard text.utf16.count > Self.wireLimit else { return self }
        var used = 0
        var kept = ""
        for ch in text {
            let n = String(ch).utf16.count
            if used + n > Self.wireLimit - 1 { break }
            kept.append(ch)
            used += n
        }
        return ReplyQuote(role: role, text: kept + "…")
    }
}

/// A message can be a megabyte (a pasted log, a whole file). Laid out in full it
/// held the main thread past iOS's ten seconds and the app was killed on opening
/// the conversation, so the phone keeps the first part and says what it left out.
enum WireText {
    static let limit = 20_000

    static func clip(_ text: String) -> String {
        guard text.utf8.count > limit + 4_000 else { return text }
        let kept = text.prefix(limit)
        let left = text.count - kept.count
        return String(kept) + "\n\n… [\(left.formatted())" + clippedEnd
    }

    /// How a text ends that is not all here.
    static let clippedEnd = " more characters, not shown on the phone]"
}

/// Messages the app writes into a conversation itself, shown as quiet notices rather than the person's bubble.
enum SystemNotice {
    static let prefix = "[Superagent]"
    /// The notice's words, or nil when this is the person's own message.
    static func text(of text: String, source: String?, from: Origin) -> String? {
        let flagged = source.map { ["system", "superagent", "notice"].contains($0.lowercased()) } ?? false
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The prefix fallback is for the Mac's own messages only: what you type on the phone stays yours.
        let prefixed = from != .ios && t.hasPrefix(prefix)
        guard flagged || prefixed else { return nil }
        // One line in the Conductor's voice, never the instruction itself (QuietTurns).
        // A short plain line the Mac already worded stays as it is; an instruction never shows.
        return t.hasPrefix("[") || t.hasPrefix("(") || t.count > 100 ? QuietTurns.line(for: t) : t
    }
}

enum WireEventData: Hashable, Sendable {
    case user(id: String, text: String, images: [ImageMeta], from: Origin, replyTo: ReplyQuote?)
    case assistant(id: String, text: String)
    case thinking(id: String, text: String)
    /// `about`: the step in plain words ("List files") when the agent gave one;
    /// `detail` stays the command or target itself.
    case tool(id: String, name: String, detail: String, task: TaskInfo?, about: String? = nil, route: ToolRoute? = nil)
    /// `images`: a screenshot tool's own picture, or one Claude's Read opened —
    /// fetched over chat.image keyed by this toolId, same store a message's
    /// own sent pictures use.
    case toolResult(toolId: String, ok: Bool, summary: String, images: [ImageMeta])
    case diff(id: String, file: String, hunks: [DiffHunk])
    /// `contextTokens` is the live context when the turn ended — what the next
    /// prompt will carry. `tokens` sums the whole turn, which can exceed the
    /// window several times over; the meter wants the former.
    case turnEnd(ok: Bool, subtype: String, costUsd: Double?, tokens: Int?, contextTokens: Int?)
    case session(claudeSessionId: String, model: String?, commands: [String], models: [WireModelOption])
    case notice(text: String)
    /// A file the agent handed over: a generated PDF, an export, a report.
    case file(id: String, path: String, name: String, workspaceId: String?, size: Int?, mediaType: String?)
    /// `line`: what it is about in plain words; `risk`: why it deserves a careful look. `why`: the Mac's own reason to
    /// ask here (an Apple Watch message started the work); a yes is then for this one alone. Newer Macs.
    case approval(id: String, toolName: String, preview: String, approvalKind: String, expiresAt: Double,
                  line: String? = nil, risk: String? = nil, why: String? = nil)
    /// Use of a key or a saved login: a notice (`text`, what an older app draws) with its whole card.
    case secureAsk(SecureAsk, text: String)
    /// `again`: nobody answered, and it can be shown once more.
    case approvalEnd(id: String, outcome: ApprovalOutcome, by: Origin, again: Bool = false)
    /// The person edited their last message and sent it again: every event from `from` up to, not including, `to` is no longer
    /// part of the conversation (Transcript.cut). One that came after those, while the Mac was cutting, stays.
    case cut(from: Int, to: Int)
    /// A kind this build doesn't know. Kept so an old app never chokes on a new Mac.
    case unknown(kind: String)

    var kind: String {
        switch self {
        case .user: "user"
        case .assistant: "assistant"
        case .thinking: "thinking"
        case .tool: "tool"
        case .toolResult: "tool_result"
        case .diff: "diff"
        case .turnEnd: "turn_end"
        case .session: "session"
        case .notice, .secureAsk: "notice"
        case .file: "file"
        case .approval: "approval"
        case .approvalEnd: "approval_end"
        case .cut: "cut"
        case .unknown(let k): k
        }
    }
}

extension WireEventData: Codable {
    private enum K: String, CodingKey {
        case kind, id, text, images, from, to, source, via, name, detail, toolId, ok, summary, file, hunks, path, size, mediaType, workspaceId, replyTo, about, route
        case subtype, costUsd, tokens, contextTokens, claudeSessionId, model, commands, models, toolName, preview, approvalKind, expiresAt, outcome, by, task, line, risk, why, ask, again
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "user":
            let text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
            let said = try c.decodeIfPresent(Origin.self, forKey: .from) ?? .desktop
            // The Conductor's own words to an agent: not the person's, whichever device they went through.
            let from: Origin = (try c.decodeIfPresent(String.self, forKey: .via)) == "conductor" ? .conductor : said
            // A system notice ("Superagent noticed …") is not something the person said. The Mac flags it with
            // `source`; before that flag existed it was told by its "[Superagent]" prefix.
            if let notice = SystemNotice.text(of: text, source: try c.decodeIfPresent(String.self, forKey: .source), from: from) {
                self = .notice(text: WireText.clip(notice))
                return
            }
            self = .user(
                id: try c.decode(String.self, forKey: .id),
                text: WireText.clip(text),
                images: try c.decodeIfPresent([ImageMeta].self, forKey: .images) ?? [],
                from: from,
                replyTo: try c.decodeIfPresent(ReplyQuote.self, forKey: .replyTo))
        case "assistant":
            // No id is allowed: the Mac's Conductor wrote its own lines ("Cleaned up the folders of 6
            // finished agents…") without one, and requiring it lost the whole frame (see WireEvent).
            self = .assistant(id: try c.decodeIfPresent(String.self, forKey: .id) ?? "", text: WireText.clip(try c.decodeIfPresent(String.self, forKey: .text) ?? ""))
        case "thinking":
            self = .thinking(id: try c.decodeIfPresent(String.self, forKey: .id) ?? "", text: WireText.clip(try c.decodeIfPresent(String.self, forKey: .text) ?? ""))
        case "tool":
            self = .tool(
                id: try c.decode(String.self, forKey: .id),
                name: try c.decode(String.self, forKey: .name),
                detail: try c.decodeIfPresent(String.self, forKey: .detail) ?? "",
                task: try c.decodeIfPresent(TaskInfo.self, forKey: .task),
                about: try c.decodeIfPresent(String.self, forKey: .about),
                route: try c.decodeIfPresent(ToolRoute.self, forKey: .route))
        case "tool_result":
            self = .toolResult(
                toolId: try c.decode(String.self, forKey: .toolId),
                ok: try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true,
                summary: try c.decodeIfPresent(String.self, forKey: .summary) ?? "",
                images: try c.decodeIfPresent([ImageMeta].self, forKey: .images) ?? [])
        case "diff":
            self = .diff(
                id: try c.decode(String.self, forKey: .id),
                file: try c.decodeIfPresent(String.self, forKey: .file) ?? "",
                hunks: try c.decodeIfPresent([DiffHunk].self, forKey: .hunks) ?? [])
        case "turn_end":
            self = .turnEnd(
                ok: try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true,
                subtype: try c.decodeIfPresent(String.self, forKey: .subtype) ?? "success",
                costUsd: try c.decodeIfPresent(Double.self, forKey: .costUsd),
                tokens: try c.decodeIfPresent(Int.self, forKey: .tokens),
                contextTokens: try c.decodeIfPresent(Int.self, forKey: .contextTokens))
        case "session":
            self = .session(
                claudeSessionId: try c.decode(String.self, forKey: .claudeSessionId),
                model: try c.decodeIfPresent(String.self, forKey: .model),
                commands: try c.decodeIfPresent([String].self, forKey: .commands) ?? [],
                models: try c.decodeIfPresent([WireModelOption].self, forKey: .models) ?? [])
        case "file":
            // Decoded a field at a time: as one call the type checker gave up.
            let fileId = try c.decode(String.self, forKey: .id)
            let filePath = try c.decode(String.self, forKey: .path)
            let fileName = try c.decode(String.self, forKey: .name)
            let fileWs = try c.decodeIfPresent(String.self, forKey: .workspaceId)
            let fileSize = try c.decodeIfPresent(Int.self, forKey: .size)
            let fileType = try c.decodeIfPresent(String.self, forKey: .mediaType)
            self = .file(id: fileId, path: filePath, name: fileName,
                         workspaceId: fileWs, size: fileSize, mediaType: fileType)
        case "notice":
            let text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
            // A card this build cannot read whole is the line it came with.
            if let ask = try? c.decodeIfPresent(SecureAsk.self, forKey: .ask) { self = .secureAsk(ask, text: text) }
            else { self = .notice(text: text) }
        case "approval":
            self = .approval(
                id: try c.decode(String.self, forKey: .id),
                toolName: try c.decodeIfPresent(String.self, forKey: .toolName) ?? "",
                preview: try c.decodeIfPresent(String.self, forKey: .preview) ?? "",
                approvalKind: try c.decodeIfPresent(String.self, forKey: .approvalKind) ?? "guardrail",
                expiresAt: try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0,
                line: try c.decodeIfPresent(String.self, forKey: .line),
                risk: try c.decodeIfPresent(String.self, forKey: .risk),
                why: try c.decodeIfPresent(String.self, forKey: .why))
        case "cut":
            self = .cut(from: try c.decode(Int.self, forKey: .from), to: try c.decode(Int.self, forKey: .to))
        case "approval_end":
            self = .approvalEnd(
                id: try c.decode(String.self, forKey: .id),
                outcome: try c.decodeIfPresent(ApprovalOutcome.self, forKey: .outcome) ?? .expired,
                by: try c.decodeIfPresent(Origin.self, forKey: .by) ?? .desktop,
                again: try c.decodeIfPresent(Bool.self, forKey: .again) ?? false)
        default:
            self = .unknown(kind: kind)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(kind, forKey: .kind)
        switch self {
        case let .user(id, text, images, from, replyTo):
            try c.encode(id, forKey: .id); try c.encode(text, forKey: .text)
            if !images.isEmpty { try c.encode(images, forKey: .images) }
            if from == .conductor {
                try c.encode(Origin.desktop, forKey: .from); try c.encode("conductor", forKey: .via)
            } else {
                try c.encode(from, forKey: .from)
            }
            try c.encodeIfPresent(replyTo, forKey: .replyTo)
        case let .assistant(id, text), let .thinking(id, text):
            try c.encode(id, forKey: .id); try c.encode(text, forKey: .text)
        case let .tool(id, name, detail, task, about, route):
            try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(detail, forKey: .detail)
            try c.encodeIfPresent(task, forKey: .task); try c.encodeIfPresent(about, forKey: .about)
            try c.encodeIfPresent(route, forKey: .route)
        case let .toolResult(toolId, ok, summary, images):
            try c.encode(toolId, forKey: .toolId); try c.encode(ok, forKey: .ok); try c.encode(summary, forKey: .summary)
            if !images.isEmpty { try c.encode(images, forKey: .images) }
        case let .file(id, path, name, workspaceId, size, mediaType):
            try c.encode(id, forKey: .id)
            try c.encode(path, forKey: .path)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(workspaceId, forKey: .workspaceId)
            try c.encodeIfPresent(size, forKey: .size)
            try c.encodeIfPresent(mediaType, forKey: .mediaType)
        case let .diff(id, file, hunks):
            try c.encode(id, forKey: .id); try c.encode(file, forKey: .file); try c.encode(hunks, forKey: .hunks)
        case let .turnEnd(ok, subtype, costUsd, tokens, contextTokens):
            try c.encode(ok, forKey: .ok); try c.encode(subtype, forKey: .subtype)
            try c.encodeIfPresent(costUsd, forKey: .costUsd); try c.encodeIfPresent(tokens, forKey: .tokens); try c.encodeIfPresent(contextTokens, forKey: .contextTokens)
        case let .session(sid, model, commands, models):
            try c.encode(sid, forKey: .claudeSessionId); try c.encodeIfPresent(model, forKey: .model)
            if !commands.isEmpty { try c.encode(commands, forKey: .commands) }
            if !models.isEmpty { try c.encode(models, forKey: .models) }
        case let .notice(text):
            try c.encode(text, forKey: .text)
        case let .secureAsk(ask, text):
            try c.encode(text, forKey: .text); try c.encode(ask, forKey: .ask)
        case let .approval(id, toolName, preview, approvalKind, expiresAt, line, risk, why):
            try c.encode(id, forKey: .id); try c.encode(toolName, forKey: .toolName)
            try c.encode(preview, forKey: .preview); try c.encode(approvalKind, forKey: .approvalKind)
            try c.encode(expiresAt, forKey: .expiresAt)
            try c.encodeIfPresent(line, forKey: .line); try c.encodeIfPresent(risk, forKey: .risk)
            try c.encodeIfPresent(why, forKey: .why)
        case let .approvalEnd(id, outcome, by, again):
            if again { try c.encode(true, forKey: .again) }
            try c.encode(id, forKey: .id); try c.encode(outcome, forKey: .outcome); try c.encode(by, forKey: .by)
        case let .cut(from, to):
            try c.encode(from, forKey: .from); try c.encode(to, forKey: .to)
        case .unknown:
            break
        }
    }
}

struct WireEvent: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var seq: Int
    var ts: Double
    var data: WireEventData
    var id: String { "\(chatId)#\(seq)" }

    init(chatId: String, seq: Int, ts: Double, data: WireEventData) {
        self.chatId = chatId; self.seq = seq; self.ts = ts; self.data = data
    }

    private enum K: String, CodingKey { case chatId, seq, ts, data }
    private struct KindOnly: Decodable { var kind: String? }

    /// An event whose body this build cannot read still arrives, as `.unknown`, keeping its place.
    /// When the whole frame failed instead, the event never landed, every event after it was a
    /// gap, and asking again brought the same event back: the Conductor's chat on the phone froze
    /// at an assistant line the Mac wrote without an id, its replies after it never came, and
    /// your own messages sat unconfirmed (2026-11-30, builds 227/228).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        chatId = try c.decode(String.self, forKey: .chatId)
        seq = try c.decode(Int.self, forKey: .seq)
        ts = try c.decodeIfPresent(Double.self, forKey: .ts) ?? 0
        do {
            data = try c.decode(WireEventData.self, forKey: .data)
        } catch {
            data = .unknown(kind: (try? c.decode(KindOnly.self, forKey: .data))?.kind ?? "unreadable")
        }
    }
}

// MARK: - Summaries

enum WorkspaceStatus: String, Codable, Sendable {
    case idle, working
    case needsYou = "needs-you"
}

struct WireWorkspace: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var path: String
    var kind: String
    var status: WorkspaceStatus
    var branch: String?
    var browserUrl: String?
    var subrepos: [WireSubrepo]?
    /// Changes when the project's icon is set or reset on the Mac ('' = the folder's own): the icon
    /// cache is keyed on it, so a new icon shows at once. Absent from older Macs.
    var iconRev: String? = nil
    /// The workspace (the Mac's "Space") this project belongs to. nil from an older Mac, and for the
    /// Computer row, which no workspace owns.
    var spaceId: String? = nil
    /// Archived on the Mac: out of every list, kept whole. Absent when it is not, and from older Macs.
    var archived: Bool? = nil

    var isArchived: Bool { archived == true }
    var isBrowser: Bool { kind == "browser" }
    var isComputer: Bool { kind == "desktop" }
    /// Host of a browser project, for its favicon and a short label.
    var host: String? { browserUrl.flatMap { URL(string: $0)?.host }?.replacingOccurrences(of: "www.", with: "") }
}

/// One of the Mac's workspaces (work, hobby…), as `spaces.list` answers.
struct WireSpace: Codable, Hashable, Sendable, Identifiable {
    struct Icon: Codable, Hashable, Sendable {
        var kind: String          // "neutral" | "letters" | "image"
        var text: String? = nil
        var color: String? = nil
        var dataUri: String? = nil
    }
    var id: String
    var name: String
    var position: Int
    var icon: Icon
}

struct WireSpaces: Codable, Hashable, Sendable {
    var spaces: [WireSpace]
    var active: String
}

struct WireSubrepo: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var path: String
    var branch: String?
    /// Still being cloned: no branch yet.
    var cloning: Bool? = nil
    var id: String { path }
}

struct WireDir: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var path: String
    var repo: Bool
    var id: String { path }
}

struct WireGroup: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var color: String
    var workspaces: [WireWorkspace]
}

/// One of the Mac's splits: the conversations it holds, in window order.
struct WireSplit: Codable, Hashable, Sendable, Identifiable {
    struct Tile: Codable, Hashable, Sendable {
        var workspaceId: String
        var chatId: String
    }
    var id: String
    var name: String?
    var tiles: [Tile]
}

struct WireChat: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var workspaceId: String
    var title: String?
    var updatedAt: Double
    var pinned: Bool? = nil
    /// The Pinned list's order, newest first — the Mac's, so both show pins in
    /// the order you set. nil from an older Mac; last activity stands in.
    var pinnedAt: Double? = nil
    var live: Bool
    var preview: String?
    /// Which copy of the project this chat is in: "" for the project folder
    /// itself, otherwise the worktree's path. nil from a Mac too old to say,
    /// which is the only reason opening a project has a guess in it at all.
    var cwd: String?
    /// Waiting for its first message to cut its branch. It has no cwd yet,
    /// exactly like the folder's own chat, so this is what tells them apart.
    var pending: Bool?
    /// Which agent this conversation runs on — "claude", "codex" or
    /// "antigravity". The phone's
    /// model and mode pickers are Claude Code's, so a conversation on Codex must
    /// not be sent them: they are not a bad setting, they are a CLI that refuses
    /// to start. nil from a Mac too old to say.
    var provider: String?
    /// The /loop repeating a prompt in this conversation. nil when none is
    /// running, and from a Mac too old to say.
    var loop: WireLoop?
    /// Conductor: "main" for a project's Main chat, "session" for one of its numbered
    /// worker sessions. nil for an ordinary chat, and from a Mac too old to say.
    var conductor: String? = nil
    var ticket: Int? = nil
    /// A session the Conductor closed; the Mac's sidebar hides it, so does the phone.
    var closed: Bool? = nil
    /// In the Mac's Favorites. nil from a Mac too old to say.
    var favorite: Bool? = nil
    var favoriteAt: Double? = nil
    /// The workspace a Computer-row chat lives in; a project's chats follow the project.
    var spaceId: String? = nil
    /// Archived on the Mac: out of every list until it is brought back or gets a message.
    var archived: Bool? = nil
    var isArchived: Bool { archived == true }
    /// Works in its own copy of the project, which Keep and Throw away are about.
    var hasOwnCopy: Bool { !(cwd ?? "").isEmpty }
    var isFavorite: Bool { favorite == true }
    var isCodex: Bool { provider == "codex" }
    var isClosedSession: Bool { conductor == "session" && closed == true }
    var isConductorMain: Bool { conductor == "main" }
    /// The title as a row shows it. A session carries its tracker key in the title when it has one
    /// ("WD-284 Fix the header"); the Conductor's own numbering is internal and not shown.
    var displayTitle: String {
        if isConductorMain { return "Conductor" }
        return title ?? "New chat"
    }
    var isPinned: Bool { pinned == true }
    /// The conversation in the project folder — what the project row opens.
    /// The same test the Mac's sidebar makes: in the folder, and staying there.
    var isFolderChat: Bool { cwd == "" && pending != true }
}

/// A /loop running in a conversation on the Mac — it re-sends the prompt until stopped.
struct WireLoop: Codable, Hashable, Sendable {
    var prompt: String
    /// Fixed gap between rounds; nil when the agent paces itself.
    var intervalMs: Double?
    /// Rounds sent so far, this one included.
    var count: Int
    /// When the next round is due, when one is scheduled (ms since 1970).
    var nextAt: Double?
    /// Held: the round in flight finishes, no new one starts until resumed.
    /// nil from a Mac too old to pause.
    var paused: Bool?
    var isPaused: Bool { paused == true }

    /// "every 5m", as the Mac's bar says it.
    var every: String? {
        guard let ms = intervalMs, ms > 0 else { return nil }
        for (unit, size) in [("d", 86_400_000.0), ("h", 3_600_000.0), ("m", 60_000.0)]
        where ms.truncatingRemainder(dividingBy: size) == 0 {
            return "\(Int(ms / size))\(unit)"
        }
        return "\(Int((ms / 1000).rounded()))s"
    }
}

/// A prompt set aside with Save for later; a chat's list is newest first.
struct WireSavedPrompt: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var text: String
    /// When it was set aside, ms since 1970.
    var at: Double
}

/// A skill or slash command an agent on the Mac can run (`skills.list`).
struct WireSkill: Codable, Hashable, Sendable {
    var name: String
    var description: String
    /// "claude.ai" (synced from the account, managed there), "global" or "project".
    var scope: String
    /// "skill" or "command".
    var kind: String
}

/// The Mac's battery. The Mac leaves it out when it has none (a desktop).
struct WireBattery: Codable, Hashable, Sendable {
    var percent: Int
    /// On the charger (the battery may still be filling).
    var pluggedIn: Bool
}

struct WireMachine: Codable, Hashable, Sendable {
    var name: String
    var appVersion: String
    var protocolVersion: Int
    /// Present, and true, only while Remote control is switched on at the Mac.
    /// A Mac from before, or with it off, leaves it out: no "Control this Mac".
    var remoteControl: Bool?
    /// Which Conductor methods the Mac answers (2 adds `conductor.overview` and `conductor.image`
    /// and a receipt's target). nil from a Mac from before: the phone asks nothing of the newer ones.
    var conductor: Int?
    /// The prompt library this Mac answers for (`prompts.*`). nil from a Mac from before: nothing of it shows.
    var promptLibrary: Int?
    /// `activity.*`: the Mac keeps the Live Activity current while the app is closed. nil from an older Mac.
    var workActivity: Int? = nil
    /// What the Mac answers of each phone work package (Connection+<Name>.swift). nil from a Mac from before.
    var packages: Packages?
    struct Packages: Codable, Hashable, Sendable {
        var agents: Int?
        var history: Int?
        var lists: Int?
        var panels: Int?
        var macSettings: Int?
        var builds: Int?
        var apps: Int?
    }
    /// This Mac takes a phone's signed answer about keys and logins. nil from a Mac from before.
    var approvals: Int? = nil
    enum CodingKeys: String, CodingKey { case name, appVersion, protocolVersion = "protocol", remoteControl, conductor, promptLibrary, workActivity, packages, approvals }
}

// MARK: - Frames

struct RpcError: Codable, Hashable, Sendable, LocalizedError {
    var code: String
    var message: String
    var errorDescription: String? { message }
    /// The phone's own: the socket closed before the answer came.
    static let dropped = "dropped"
    /// The phone's own: there was no link to send it on. The Mac's refusals say "unavailable" too, so
    /// the words tell them apart: this one never left the phone.
    static let notConnected = RpcError(code: "unavailable", message: "not connected")
}

/// Mac → phone. `res` carries its result as raw JSON so each call site decodes what it expects.
enum ServerFrame: Sendable {
    case welcome(machine: WireMachine, tree: [WireGroup], chats: [WireChat])
    case paired(token: String, machine: WireMachine)
    case bye(reason: String)
    /// Where this Mac listens for a phone on its own Wi-Fi; no hosts: nowhere now.
    case direct(DirectOffer)
    case event(WireEvent)
    case delta(chatId: String, text: String)
    /// The conversation was emptied on the Mac; its events start again at 1.
    case reset(chatId: String)
    /// What is typed and unsent in a chat's composer on the Mac ("" for none).
    case draft(chatId: String, text: String)
    case status(workspaceId: String, status: WorkspaceStatus)
    case chats([WireChat])
    /// Only the chats that changed since the list this phone holds (same chats, same order); replace each by id.
    case chatsDelta([WireChat])
    /// The project list again, after a project's name or icon changed on the Mac.
    case tree([WireGroup])
    case browser(WireBrowser)
    case simulator(WireSimulator)
    /// Remote control: where it stands (see RemoteFrames.swift).
    case remote(WireRemote)
    /// The Mac's battery, after welcome and when it changes; nil: this Mac has none.
    case battery(WireBattery?)
    /// Save for later: a chat's list, whenever it changes on the Mac or a phone.
    case saved(chatId: String, prompts: [WireSavedPrompt])
    /// A chat's pins or its "Until done" changed, there or on another phone: ask again if it is on screen.
    case history(chatId: String)
    /// The prompt library changed on the Mac (sent only to a phone whose hello caps say `prompts`).
    case prompts(rev: String)
    /// Remote control: a piece of the Mac's screen. Normally taken off the
    /// socket before it gets here (Connection.handle), so the main thread never
    /// parses one; decoded here for the fixtures.
    case screen(WireScreenFrame)
    /// "Delete 31 closed agents?": a delete that waits for the person, and what became of it (BulkDelete.swift).
    case bulkDelete(BulkDeleteEvent)
    /// The Mac's clean-up questions, all that are open (MacAsk.swift).
    case macAsks([WireMacAsk])
    /// The agent called `open_file`: show this file, as the Mac just did.
    case openFile(workspaceId: String, path: String, chatId: String?)
    case res(id: String, result: Result<Data, RpcError>)
    case pong
    case unknown(t: String)
}

extension ServerFrame: Decodable {
    private enum K: String, CodingKey { case t, machine, tree, chats, token, reason, event, chatId, text, workspaceId, status, id, ok, result, error, browser, simulator, path, remote, frame, battery, prompts, rev, v, port, hosts, asks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let t = try c.decode(String.self, forKey: .t)
        switch t {
        case "welcome":
            self = .welcome(
                machine: try c.decode(WireMachine.self, forKey: .machine),
                tree: try c.decodeIfPresent([WireGroup].self, forKey: .tree) ?? [],
                chats: try c.decodeIfPresent([WireChat].self, forKey: .chats) ?? [])
        case "paired":
            self = .paired(token: try c.decode(String.self, forKey: .token), machine: try c.decode(WireMachine.self, forKey: .machine))
        case "bye":
            self = .bye(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
        case "direct":
            self = .direct(DirectOffer(v: try c.decode(Int.self, forKey: .v), port: try c.decode(Int.self, forKey: .port),
                                       hosts: try c.decode([String].self, forKey: .hosts)))
        case "event":
            self = .event(try c.decode(WireEvent.self, forKey: .event))
        case "delta":
            self = .delta(chatId: try c.decode(String.self, forKey: .chatId), text: try c.decode(String.self, forKey: .text))
        case "reset":
            self = .reset(chatId: try c.decode(String.self, forKey: .chatId))
        case "draft":
            self = .draft(chatId: try c.decode(String.self, forKey: .chatId), text: try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "status":
            self = .status(workspaceId: try c.decode(String.self, forKey: .workspaceId), status: try c.decode(WorkspaceStatus.self, forKey: .status))
        case "browser":
            self = .browser(try c.decode(WireBrowser.self, forKey: .browser))
        case "simulator":
            self = .simulator(try c.decode(WireSimulator.self, forKey: .simulator))
        case "remote":
            self = .remote(try c.decode(WireRemote.self, forKey: .remote))
        case "saved":
            self = .saved(chatId: try c.decode(String.self, forKey: .chatId),
                          prompts: try c.decodeIfPresent([WireSavedPrompt].self, forKey: .prompts) ?? [])
        case "history":
            self = .history(chatId: try c.decode(String.self, forKey: .chatId))
        case "prompts":
            self = .prompts(rev: try c.decode(String.self, forKey: .rev))
        case "battery":
            self = .battery(try c.decodeIfPresent(WireBattery.self, forKey: .battery))
        case "screen":
            self = .screen(try c.decode(WireScreenFrame.self, forKey: .frame))
        case "chats":
            self = .chats(try c.decode([WireChat].self, forKey: .chats))
        case "chatsDelta":
            self = .chatsDelta(try c.decode([WireChat].self, forKey: .chats))
        case "tree":
            self = .tree(try c.decode([WireGroup].self, forKey: .tree))
        case "bulkDelete":
            self = .bulkDelete(try c.decode(BulkDeleteEvent.self, forKey: .event))
        case "macAsks":
            self = .macAsks(try c.decode([WireMacAsk].self, forKey: .asks))
        case "openFile":
            self = .openFile(workspaceId: try c.decode(String.self, forKey: .workspaceId),
                             path: try c.decode(String.self, forKey: .path),
                             chatId: try c.decodeIfPresent(String.self, forKey: .chatId))
        case "res":
            let id = try c.decode(String.self, forKey: .id)
            if try c.decode(Bool.self, forKey: .ok) {
                // Re-encode the raw result so callers can decode their own type.
                let raw = try c.decodeIfPresent(JSONValue.self, forKey: .result) ?? .null
                self = .res(id: id, result: .success(try JSONEncoder().encode(raw)))
            } else {
                self = .res(id: id, result: .failure(try c.decode(RpcError.self, forKey: .error)))
            }
        case "pong":
            self = .pong
        default:
            self = .unknown(t: t)
        }
    }
}

struct DeviceInfo: Codable, Sendable {
    var id: String
    var name: String
    var model: String
    var pushToken: String?
}

/// Phone → Mac.
enum ClientFrame: Encodable, Sendable {
    case hello(device: String, token: String, app: String, caps: [String] = [])
    case pair(device: DeviceInfo)
    /// `afterTs` is the time of the event numbered `afterSeq`: a cleared chat
    /// numbers its events from 1 again, so the number alone does not say
    /// which conversation it counts in.
    ///
    /// `tail`, sent when nothing of the chat is held: only its last that many
    /// events are wanted, not the thousands a long conversation has.
    case subscribe(chatId: String, afterSeq: Int, afterTs: Double? = nil, tail: Int? = nil)
    case unsubscribe(chatId: String)
    case req(id: String, method: String, params: JSONValue?)
    case ping

    private enum K: String, CodingKey { case t, v, device, token, app, caps, chatId, afterSeq, afterTs, tail, id, method, params }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case let .hello(device, token, app, caps):
            try c.encode("hello", forKey: .t); try c.encode(protocolVersion, forKey: .v)
            try c.encode(device, forKey: .device); try c.encode(token, forKey: .token); try c.encode(app, forKey: .app)
            if !caps.isEmpty { try c.encode(caps, forKey: .caps) }
        case let .pair(device):
            try c.encode("pair", forKey: .t); try c.encode(device, forKey: .device)
        case let .subscribe(chatId, afterSeq, afterTs, tail):
            try c.encode("subscribe", forKey: .t); try c.encode(chatId, forKey: .chatId); try c.encode(afterSeq, forKey: .afterSeq)
            try c.encodeIfPresent(afterTs, forKey: .afterTs)
            try c.encodeIfPresent(tail, forKey: .tail)
        case let .unsubscribe(chatId):
            try c.encode("unsubscribe", forKey: .t); try c.encode(chatId, forKey: .chatId)
        case let .req(id, method, params):
            try c.encode("req", forKey: .t); try c.encode(id, forKey: .id); try c.encode(method, forKey: .method)
            try c.encodeIfPresent(params, forKey: .params)
        case .ping:
            try c.encode("ping", forKey: .t)
        }
    }
}

// MARK: - Pairing

struct PairPayload: Codable, Sendable, Hashable, Identifiable {
    var v: Int
    var name: String
    var relay: String
    var m: String
    var k: String
    var id: String { m + k }

    /// Parses `superagent://pair#<base64url json>` (what the QR and the copied link contain).
    static func parse(_ text: String) -> PairPayload? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hash = trimmed.range(of: "#") else { return nil }
        let b64 = String(trimmed[hash.upperBound...])
        guard let data = Data(base64URL: b64) else { return nil }
        return try? JSONDecoder().decode(PairPayload.self, from: data)
    }

    var secret: Data? { Data(base64URL: k) }
}

// MARK: - Loose JSON (for RPC params/results)

enum JSONValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), null
    case array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

extension Data {
    init?(base64URL: String) {
        var s = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        self.init(base64Encoded: s)
    }
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Phase 2 payloads

/// What a planning tool call said (TodoWrite, TaskCreate, TaskUpdate).
struct TaskInfo: Codable, Hashable, Sendable {
    struct Todo: Codable, Hashable, Sendable {
        var text: String
        var status: String
    }
    var todos: [Todo]?
    var subject: String?
    var description: String?
    var taskId: String?
    var status: String?
}

/// What a conversation has open in the Mac's browser pane.
struct WireBrowser: Codable, Hashable, Sendable {
    var chatId: String
    var open: Bool
    var url: String
    var title: String
    var canGoBack: Bool
    var canGoForward: Bool
    var loading: Bool
    /// The page is in the person's own browser app on the Mac ("Brave"): to look at, not to use from here.
    var app: String?
}

/// What today has cost on the relay, as the relay itself reports it.
struct RelayUsage: Sendable, Equatable {
    var day: String
    var bytes: Int
    var limit: Int
    /// "free" or "plus". Old relays send neither, which reads as free.
    var tier: String = "free"
    /// When the relay's Plus grant runs out (it sends this only for Plus).
    var until: Date? = nil

    var isPlus: Bool { tier == "plus" }
    var fraction: Double { limit > 0 ? min(1, Double(bytes) / Double(limit)) : 0 }
    /// From 80% on the Relay section says so, in place, instead of the day simply ending.
    var isNearLimit: Bool { fraction >= 0.8 }
    var isOver: Bool { limit > 0 && bytes >= limit }

    /// "12 MB of 500 MB today", "1.2 GB of 5 GB today" — the unit follows the size.
    var summary: String { "\(Self.size(bytes)) of \(Self.size(limit)) today" }

    static func size(_ n: Int) -> String {
        n >= 1_000_000_000
            ? String(format: "%g GB", (Double(n) / 100_000_000).rounded() / 10)
            : "\(n / 1_000_000) MB"
    }

    /// Off until a Plus product exists in App Store Connect. Copy that points at
    /// Plus must not ship while there is nothing to buy: that is a dead end.
    nonisolated(unsafe) static var plusForSale = false
    /// `-openPlus` (debug builds): Settings opens with the Plus sheet up, for screenshots.
    static var debugOpensPlus: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-openPlus")
        #else
        false
        #endif
    }

    /// What the footer says. Plus users get no upsell; free users near the limit get the way out.
    var note: String {
        if isPlus { return "Superagent Plus. Resets at midnight UTC." }
        let sell = Self.plusForSale
        if isOver { return "Today's \(Self.size(limit)) is used up, so your Mac is out of reach until midnight UTC." + (sell ? " Plus raises it to 5 GB a day." : "") }
        if isNearLimit && sell { return "Nearly used up. Plus raises the daily limit to 5 GB." }
        return "Resets at midnight UTC. Mirroring a page or the simulator is what spends it; everything else is tiny."
    }
}

/// The iOS Simulator a conversation has open on the Mac.
/// One checkout of a project: the folder you opened, or a branch cut from it.
/// The Mac's sidebar is a row per one of these, so this one is too.
struct WireWorktree: Codable, Hashable, Sendable, Identifiable {
    var path: String
    var branch: String?
    /// The folder the project was opened as, rather than a branch cut from it.
    var main: Bool
    /// Where this branch merges home to. Nil for main.
    var base: String?
    /// The conversation happening in it, when there is one.
    var chatId: String?
    var chatTitle: String?

    var id: String { path }
    /// What the row calls itself when there is no conversation in it yet.
    var label: String { branch ?? (path as NSString).lastPathComponent }
}

struct WireSimulator: Codable, Hashable, Sendable {
    var chatId: String
    var open: Bool
    var udid: String
    var device: String
}

/// One still of that device, as the Mac's own pane draws it.
struct WireSimulatorShot: Codable, Sendable {
    var udid: String
    var device: String
    /// A whole `data:image/jpeg;base64,…` URL. Empty when `unchanged`.
    var url: String
    /// Byte-identical to the last frame we were sent, so it was not sent again.
    var unchanged: Bool?
    /// As on WireBrowserShot.
    var digest: String?
}

/// `browser.input`: the phone using the page it mirrors (BrowserInputAction in
/// the desktop's companion-protocol.ts). Points are fractions of the picture,
/// 0...1 across and down; the Mac maps them onto its pane. A Mac from before
/// 2.1 answers `bad-params` ("unknown method").
enum BrowserInput: Equatable, Sendable {
    /// The pointer moves there: hover, or a drag while a button is down.
    case move(CGPoint)
    /// Press and let go: a tap, the trackpad's click; `right` for a two-finger tap.
    case click(CGPoint, right: Bool = false, count: Int = 1)
    /// The left button goes down there and stays down until `up`: selecting, dragging.
    case down(CGPoint)
    case up(CGPoint)
    /// The wheel at a point. `delta` is how far the finger moved, as a fraction of
    /// the picture: the page follows the finger (positive y shows what is above).
    case scroll(at: CGPoint, delta: CGSize)
    case text(String)
    /// One of the Mac's BROWSER_INPUT_KEYS: Enter, Backspace, Tab, Escape, ArrowUp…
    case key(String, shift: Bool = false)

    static let keys: Set<String> = ["Enter", "Backspace", "Delete", "Tab", "Escape", "ArrowUp", "ArrowDown",
                                    "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"]

    /// Held inside the picture, as the Mac requires.
    private static func clamp(_ v: CGFloat) -> JSONValue {
        .number(Double(min(1, max(0, v.isFinite ? v : 0))))
    }

    var json: JSONValue {
        func at(_ type: String, _ p: CGPoint) -> [String: JSONValue] {
            ["type": .string(type), "x": Self.clamp(p.x), "y": Self.clamp(p.y)]
        }
        switch self {
        case .move(let p): return .object(at("move", p))
        case .click(let p, let right, let count):
            var o = at("click", p)
            if right { o["button"] = .string("right") }
            if count > 1 { o["count"] = .number(Double(min(3, count))) }
            return .object(o)
        case .down(let p): return .object(at("down", p))
        case .up(let p): return .object(at("up", p))
        case .scroll(let p, let d):
            var o = at("scroll", p)
            o["dx"] = .number(Double(min(10, max(-10, d.width.isFinite ? d.width : 0))))
            o["dy"] = .number(Double(min(10, max(-10, d.height.isFinite ? d.height : 0))))
            return .object(o)
        case .text(let t): return .object(["type": .string("text"), "text": .string(String(t.prefix(2000)))])
        case .key(let k, let shift):
            var o: [String: JSONValue] = ["type": .string("key"), "key": .string(k)]
            if shift { o["shift"] = .bool(true) }
            return .object(o)
        }
    }
}

struct WireBrowserShot: Codable, Sendable {
    var url: String
    var title: String
    var canGoBack: Bool
    var canGoForward: Bool
    var width: Int
    var height: Int
    /// Empty when `unchanged`.
    var jpeg: String
    /// Byte-identical to the last frame we were sent, so it was not sent again.
    var unchanged: Bool?
    /// Which frame this is. Sent back as `have` with the next request: the Mac
    /// then spares us the bytes while the page is still, and only then. (It
    /// used to go by the last frame it sent to anyone, so a phone that had lost
    /// its copy, relaunched, was never sent a still page again: a spinner for
    /// ever. A Mac from before this sends no digest.)
    var digest: String?
    /// As on WireBrowser.
    var app: String?
}

/// `chat.image`: the Mac's thumbnail for one picture on one message.
struct WireImage: Decodable, Sendable {
    var messageId: String
    var index: Int
    var mediaType: String
    var data: String
}

/// `project.icon`: what a project actually IS, read off its own files on the
/// Mac — a website's favicon, a native app's own app icon, a manual override,
/// or (no picture to show) a symbolic glyph for a non-dev project. Mirrors
/// desktop's DetectedIcon (project-icon.ts). nil when nothing was detected —
/// the caller falls back to its own generic folder glyph.
enum ProjectIconResult: Decodable, Sendable, Hashable {
    case image(dataUri: String)
    case kind(String)

    private enum CodingKeys: String, CodingKey { case source, dataUri, kind }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if try c.decode(String.self, forKey: .source) == "kind" {
            self = .kind(try c.decode(String.self, forKey: .kind))
        } else {
            self = .image(dataUri: try c.decode(String.self, forKey: .dataUri))
        }
    }
}

/// `files.pdfinfo`: what a card for a PDF shows before anything is opened.
struct WirePdfInfo: Codable, Sendable {
    enum State: String, Codable, Sendable { case ok, invalid, locked, tooBig = "too-big" }
    var path: String
    var size: Int
    var state: State
    var pages: Int?
    var mtime: Double?
    /// First page, JPEG, base64.
    var thumb: String?
}

/// `files.chunk`: one slice of a file's bytes, base64, indexed from 0.
struct WireFileChunk: Decodable, Sendable {
    var path: String
    var index: Int
    var chunks: Int
    var data: String
}

enum WireFileContent: Decodable, Sendable {
    case text(path: String, size: Int, text: String, truncated: Bool)
    case image(path: String, size: Int, mediaType: String, data: String)
    /// A PDF the phone renders itself, so the text stays selectable and
    /// searchable. The bytes do not ride along: the relay caps a frame at 1 MB,
    /// so they come in `chunks` pulls of `files.chunk`.
    case pdf(path: String, size: Int, chunks: Int)
    case binary(path: String, size: Int)

    private enum K: String, CodingKey { case kind, path, size, text, truncated, mediaType, data, chunks }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let path = try c.decode(String.self, forKey: .path)
        let size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        switch try c.decode(String.self, forKey: .kind) {
        case "text":
            self = .text(path: path, size: size, text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
                         truncated: try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false)
        case "image":
            self = .image(path: path, size: size, mediaType: try c.decodeIfPresent(String.self, forKey: .mediaType) ?? "image/jpeg",
                          data: try c.decodeIfPresent(String.self, forKey: .data) ?? "")
        case "pdf":
            self = .pdf(path: path, size: size, chunks: try c.decodeIfPresent(Int.self, forKey: .chunks) ?? 0)
        default:
            self = .binary(path: path, size: size)
        }
    }
}

struct WireFileList: Decodable, Sendable {
    var root: String
    var files: [String]
}

struct WireBackgroundTask: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var toolUseId: String
    var command: String
    var description: String?
    var startedAt: Double
    var output: String?
    var manual: Bool?
    var id: String { toolUseId }
}

struct WireBranch: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var current: Bool
    var worktree: String?
    var id: String { name }
}

struct WireSearchHit: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var workspaceId: String
    var title: String?
    var ts: Double
    var role: String
    var snippet: String
    var id: String { chatId + "/" + role }
}

enum CardStatus: String, Codable, CaseIterable, Sendable {
    case todo, doing, testing, done
    var label: String {
        switch self { case .todo: "Todo"; case .doing: "Doing"; case .testing: "Testing"; case .done: "Done" }
    }
}

struct WireCard: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var workspaceId: String
    var title: String
    var body: String
    var status: CardStatus
    var chatId: String?
    var branch: String?
    var images: [String]
    var tags: [String]
    var position: Double
    var createdAt: Double
    var updatedAt: Double
}

/// An event on Superagent's calendar on the Mac (`today.get`).
struct WireCalendarEvent: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    /// YYYY-MM-DD (all day) or YYYY-MM-DDTHH:mm, in the Mac's local time.
    var start: String
    var end: String?
    var allDay: Bool
    var notes: String
    var color: String?
    /// Its last change, sent back with an edit so a newer one on the Mac is not written over.
    var updatedAt: Double? = nil

    /// Minutes past midnight, for a timed event.
    var startMinutes: Int { Self.minutes(start) }
    var endMinutes: Int { end.map(Self.minutes) ?? startMinutes + 30 }
    static func minutes(_ iso: String) -> Int {
        guard iso.count >= 16 else { return 0 }
        let t = iso.dropFirst(11)
        return (Int(t.prefix(2)) ?? 0) * 60 + (Int(t.dropFirst(3).prefix(2)) ?? 0)
    }
}

/// `today.get`: the day's events and every project's open to-dos.
struct WireToday: Codable, Hashable, Sendable {
    var date: String
    var events: [WireCalendarEvent]
    var cards: [WireCard]
}

struct WireRoutine: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var workspaceId: String
    var prompt: String
    var intervalMs: Double
    var enabled: Int
    var nextRunAt: Double
    var lastRunAt: Double?
    var lastRunStatus: String?
    var lastRunSummary: String?
    var runCount: Int?
    var lastRunTokens: Int?
    var isEnabled: Bool { enabled != 0 }
}

/// A subscription an agent on the Mac can run on, and how much of its allowance
/// is used (the Mac's Settings → Agents). Same shape as the desktop's Account.
struct WireAccount: Codable, Hashable, Sendable, Identifiable {
    struct Window: Codable, Hashable, Sendable {
        var label: String
        var percent: Int
        var resetsAt: Double?
        /// Set when the window is one model's own allowance ("fable"): running
        /// it out only moves a chat to the next model, so it is listed but does
        /// not make the account look full. Absent from older Macs.
        var model: String? = nil
    }
    struct Usage: Codable, Hashable, Sendable {
        var windows: [Window]
        var at: Double
    }
    var id: String
    var provider: String
    var name: String
    var kind: String
    var detail: String
    var limitedUntil: Double?
    var needsAuth: String?
    var usage: Usage?

    /// "Your Claude login" reads as "Claude" where space is short.
    var shortName: String {
        if name.hasPrefix("Your "), name.hasSuffix(" login") {
            return String(name.dropFirst(5).dropLast(6))
        }
        return name
    }

    /// The windows that have not started over since they were read.
    func liveWindows(now: Date = .now) -> [Window] {
        (usage?.windows ?? []).map { w in
            guard let r = w.resetsAt, r / 1000 <= now.timeIntervalSince1970 else { return w }
            return Window(label: w.label, percent: 0, resetsAt: nil, model: w.model)
        }
    }

    /// The fullest of the account's own windows still running (a model's own
    /// week left out), or nil when nothing has been read — the Mac's rule.
    func fullestWindow(now: Date = .now) -> Window? {
        (usage?.windows ?? [])
            .filter { w in w.model == nil && (w.resetsAt.map { $0 / 1000 > now.timeIntervalSince1970 } ?? true) }
            .max { $0.percent < $1.percent }
    }

    /// The fullest window, 0–100, or nil when nothing has been read.
    func fullest(now: Date = .now) -> Int? { fullestWindow(now: now)?.percent }

    /// Out of allowance: its fullest window is spent, or the Mac saw it refused.
    func isBlocked(now: Date = .now) -> Bool {
        (fullest(now: now) ?? 0) >= 100 || (limitedUntil ?? 0) / 1000 > now.timeIntervalSince1970
    }
}

/// Every agent's accounts, and the one the chat asked about is on.
struct WireAccounts: Codable, Hashable, Sendable {
    var claude: [WireAccount]
    var codex: [WireAccount]
    var antigravity: [WireAccount]
    var current: String?

    func accounts(for provider: String) -> [WireAccount] {
        switch provider {
        case "codex": codex
        case "antigravity": antigravity
        default: claude
        }
    }
}

/// Which browser a conversation's agent drives on the Mac, and what else the
/// Mac has: its built-in pane, or Brave, Chrome or Edge with their sign-ins.
struct BrowserChoices: Codable, Hashable, Sendable {
    struct Option: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var name: String
    }
    var current: String
    var browsers: [Option]
    /// The name on the pill. The built-in one is "Superagent" on the Mac too.
    var currentName: String { browsers.first { $0.id == current }?.name ?? "Superagent" }
}
