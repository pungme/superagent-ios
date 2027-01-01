import Foundation
import Network
import PDFKit
import Observation
import UIKit
import os

private let log = Logger(subsystem: "dev.superagent.ios", category: "connection")

/// What the phone knows about one chat: its sequenced events. The text
/// streaming in lives apart from it, in LiveStream.
struct Transcript: Sendable {
    var events: [WireEvent] = []
    /// What came before `events`, oldest first, while the reader is reading back (ReadBack): pages asked of the Mac,
    /// and what `events` lets go of meanwhile. Nil: nobody is, and nothing old is kept.
    var older: [WireEvent]?
    /// The conversation's first event is held: there is nothing before it to ask for.
    var atStart = false
    /// The number of the oldest event held.
    var firstSeq: Int? { older?.first?.seq ?? events.first?.seq }
    var lastSeq: Int = 0
    var subscribed = false
    /// Nothing is held and only the chat's tail was asked for: the first event
    /// to arrive is where this copy starts, whatever its number. Off again as
    /// soon as one lands, so a real gap is still a gap.
    var startsAnywhere = false
    /// How many events are held once trimmed (see apply).
    static let keep = 800
    /// The live context after the last finished turn, and the model the session
    /// actually resolved to — what the meter under the composer draws.
    var contextTokens: Int?
    var model: String?
    /// Models reported by this running session (Codex supplies these).
    var models: [WireModelOption] = []
    /// Messages this phone has sent that the Mac hasn't echoed back yet. They
    /// render immediately; the echo (a `user` event with our id) retires them.
    var outbox: [Outgoing] = []
    /// "Send when it's done": messages held to go out once the Mac's current
    /// turn ends. The Mac holds these, not this phone — it sends them whether
    /// or not this phone is still around, exactly like the outbox above is
    /// retired by the same `user` echo. See `Connection.queueSend`.
    var heldSends: [HeldSend] = []

    /// The time of the newest event held, sent along when catching up.
    var lastTs: Double? { lastSeq > 0 ? events.last?.ts : nil }

    /// Whether an event numbered at or below `lastSeq` is one already held.
    /// The alternative is that the Mac emptied the conversation and started
    /// numbering again: then every new event looks like an old one, and
    /// dropping them as repeats is how sent messages vanished from the phone
    /// while the old conversation stayed on screen.
    ///
    /// A real repeat is always among the events held (the Mac only resends
    /// what comes after `lastSeq`), and says the same thing. Its time can be
    /// off by a moment: a live event is stamped just after its stored copy.
    func holds(_ e: WireEvent) -> Bool {
        guard let i = index(ofSeq: e.seq) else { return false }
        return events[i].data == e.data || abs(events[i].ts - e.ts) <= 2000
    }

    /// Where the event with this number is held. Straight from the end while the numbers run
    /// without a hole (the usual case), else searched: a hole the Mac could not fill (see
    /// `jumpGap`) shifted every older one, and a repeat of one of them read as a cleared chat.
    func index(ofSeq seq: Int) -> Int? {
        let i = events.count - 1 - (lastSeq - seq)
        if events.indices.contains(i), events[i].seq == seq { return i }
        var lo = 0, hi = events.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if events[mid].seq == seq { return mid }
            if events[mid].seq < seq { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    /// An event that belongs in a hole left by `jumpGap`, put in its place. False when it is
    /// not one (older than what is held, or no hole there).
    mutating func fillHole(_ e: WireEvent) -> Bool {
        guard let first = events.first, e.seq > first.seq, e.seq < lastSeq, index(ofSeq: e.seq) == nil else { return false }
        let at = events.firstIndex { $0.seq > e.seq } ?? events.count
        events.insert(e, at: at)
        return true
    }

    /// Take an event past a gap the Mac has no events for: it was asked again from `lastSeq`
    /// and answered with the same gap. Before, the chat waited for the missing ones for good,
    /// and nothing said after them ever showed.
    mutating func jumpGap(_ e: WireEvent) -> Bool {
        guard e.seq > lastSeq + 1 else { return false }
        startsAnywhere = true
        let wasEmpty = events.isEmpty
        if !wasEmpty {
            // apply() takes a first event anywhere only into an empty copy: append by hand.
            events.append(e)
            lastSeq = e.seq
            startsAnywhere = false
            return applyEffects(e)
        }
        lastSeq = 0
        return apply(e)
    }

    /// Forget what was said, keeping what is still waiting to be sent — from
    /// this phone, or held on the Mac for the end of a turn.
    mutating func reset() {
        events = []
        older = nil
        atStart = false
        lastSeq = 0
        contextTokens = nil
        model = nil
        models = []
    }

    mutating func apply(_ e: WireEvent) -> Bool {
        // Gaps mean we missed something; the caller re-subscribes from lastSeq.
        guard e.seq == lastSeq + 1 || (startsAnywhere && events.isEmpty && lastSeq == 0)
        else { return e.seq <= lastSeq }
        startsAnywhere = false
        events.append(e)
        lastSeq = e.seq
        // The phone shows and caches the last few hundred events; holding thousands more only made
        // every catch-up and every screen rebuild bigger (a chat of 8 800 events was kept whole).
        if events.count > Self.keep + 200 {
            let gone = events.count - Self.keep
            // Someone is reading further up: what leaves here goes on being theirs to read.
            if older != nil { older!.append(contentsOf: events[..<gone]) } else { atStart = false }
            events.removeFirst(gone)
        }
        return applyEffects(e)
    }

    /// A page of older events, put before everything held. Only what is older than all of it: the
    /// answer to an ask made before the copy changed adds nothing twice.
    mutating func prepend(_ page: [WireEvent], atStart: Bool) {
        let first = firstSeq ?? Int.max
        let new = page.filter { $0.seq < first }.sorted { $0.seq < $1.seq }
        older = new + (older ?? [])
        self.atStart = atStart
    }

    /// Nobody reads back any more.
    mutating func letGoOfOlder() {
        guard older != nil else { return }
        if older?.isEmpty == false { atStart = false }
        older = nil
    }

    /// The person's last message was edited: it and all after it are gone from the conversation. Their
    /// numbers stay, so nothing reads as a gap.
    private mutating func cut(from: Int, upTo: Int) {
        func hide(_ list: inout [WireEvent]) {
            for i in list.indices.reversed() {
                if list[i].seq < from { break }
                if list[i].seq < upTo { list[i].data = .unknown(kind: "hidden") }
            }
        }
        hide(&events)
        if older != nil { hide(&older!) }
    }

    private mutating func applyEffects(_ e: WireEvent) -> Bool {
        switch e.data {
        case let .turnEnd(_, _, _, _, ctx):
            if let ctx { contextTokens = ctx }
        case let .session(_, model, _, models):
            // A new session replaces the previous agent's metadata, including
            // missing values. Otherwise an unknown model displays the old one.
            self.model = model
            self.models = models
        case .user(let id, _, _, _, _):
            outbox.removeAll { $0.id == id }
            heldSends.removeAll { $0.id == id }
        case let .cut(from, to):
            cut(from: from, upTo: to)
        default: break
        }
        return true
    }
}

/// A message queued on the Mac to send once the chat's current turn ends.
struct HeldSend: Identifiable, Hashable, Sendable {
    /// `unsure`: it went unanswered, so the Mac may hold it all the same.
    enum Phase: Hashable, Sendable { case held, sending, failed(String, unsure: Bool) }
    let id: String
    let text: String
    var phase: Phase = .held
}

/// The reply being typed right now, for one chat — never persisted, only shown.
///
/// Its own observable object rather than a field on Transcript, on purpose:
/// every view in a conversation reads `transcripts`, so a word landing there
/// redrew the whole conversation, and the transcript is a non-lazy stack of
/// every message in it. Here a word redraws the bubble showing it and nothing
/// else. `active` flips only at the start and end of a reply, so what depends
/// on "is anything typing" redraws twice per reply, not per word.
@MainActor
@Observable
final class LiveStream {
    private(set) var text = ""
    private(set) var active = false

    func append(_ s: String) {
        guard !s.isEmpty else { return }
        text += s
        if !active { active = true }
    }

    func clear() {
        if !text.isEmpty { text = "" }
        if active { active = false }
    }
}

/// A message on its way to the Mac. Shown as a bubble the moment Send is
/// tapped; queued while the link is down, retried on demand if it fails.
struct Outgoing: Identifiable, Hashable, Sendable {
    enum Status: Hashable, Sendable { case queued, sending, sent, failed(String) }
    struct Image: Hashable, Sendable { let mediaType: String; let data: Data }

    let id: String
    let chatId: String
    let text: String
    let images: [Image]
    let ts: Double
    let model: String?
    let mode: String?
    /// The message this one answers. Kept on the outgoing copy so the bubble
    /// shows the quote while it is still in the outbox, before the Mac echoes
    /// it back with the same quote on the event.
    let replyTo: ReplyQuote?
    var status: Status = .queued
    /// When `chat.send` first left with it (ms). From then on only that, under this id, may carry it.
    var triedAt: Double?
    /// Times the link went under it since the person last sent it.
    var drops = 0
    /// Failed, but the Mac may have it: the row must not say it was not delivered.
    var unconfirmed = false
    /// Written on an agent's sheet: its open question is answered first (AgentSends.swift).
    var route: AgentRoute?
    /// Edit & resend: the number of the message this one replaces. The Mac cuts the chat back to before it,
    /// once for this id, and sends (`history.editResend`).
    var edits: Int?
}

/// The live link to one Mac. Foreground-only by design: assume it is dead every
/// time the app comes back, reconnect, and let `afterSeq` do the catching up.
@MainActor
@Observable
final class Connection {
    enum State: Equatable, Sendable {
        case idle
        case connecting
        case connected
        case machineOffline
        /** The Mac is fine; the relay's daily data budget is spent (resets midnight UTC). */
        case quotaExhausted
        case failed(String)
    }

    let machine: PairedMachine
    /// Fired after the Mac sends a fresh chat list (welcome or `chats`).
    var onChatsChanged: (() -> Void)?
    private(set) var state: State = .idle {
        // Into the freeze log: a screen that looks frozen is often one waiting
        // on a connection, with the main thread perfectly free.
        didSet {
            Connection.trail?("connection \(state)")
            // A restart for an update shows as the link going away (see `loadUpdate`).
            if state != .connected { macSettingsState.restarting?.dropped = true }
        }
    }
    var info: WireMachine?
    /// This link has reached the Mac at least once since the app started: a
    /// drop after that reads "Reconnecting…", not "Connecting".
    private(set) var everConnected = false
    /// `tree` and `chats` are written by the packages' extensions too: what they changed shows before the Mac's own push.
    var tree: [WireGroup] = [] { didSet { rescope() } }
    var chats: [WireChat] = [] { didSet { rescope() } }
    // MARK: Workspaces (the Mac's "Spaces")
    /// The Mac's workspaces; empty from a Mac too old to have them, which turns the whole feature off.
    private(set) var spaces: [WireSpace] = [] { didSet { rescope() } }
    /// The one the Mac itself shows: where a phone with no choice yet starts.
    private(set) var macActiveSpace: String?
    /// A new, still empty chat an older Mac made in its own workspace and could not move (createChat).
    private var unmovedChat: String?
    /// The workspace this phone shows, kept on the phone: switching here never moves the Mac's window.
    private var pickedSpace: String? { didSet { rescope() } }
    /// The tree and chats of the selected workspace only — the Mac's rule: a project belongs to one,
    /// and the Computer row's chats carry their own. `tree` and `chats` stay whole, so a push or a
    /// link into another workspace still finds its chat.
    private(set) var visibleTree: [WireGroup] = []
    private(set) var visibleChats: [WireChat] = []
    /// Archived on the Mac, in the workspace on screen: in the Archive and in no list. A project's chats go with it.
    private(set) var archivedProjects: [WireWorkspace] = []
    private(set) var archivedChats: [WireChat] = []
    @ObservationIgnored private var lastSpacesLoad = Date.distantPast
    /// A load asked for inside the 3 s gap: it runs at the gap's end instead of being dropped, so a
    /// workspace icon changed on the Mac right after a load still reaches the phone.
    @ObservationIgnored private var trailingSpacesLoad: Task<Void, Never>?
    /// A Conductor removal Undo can still put back, in the harness (the Mac keeps its own).
    @ObservationIgnored var harnessRemoved: [String: [(id: String, mark: String?)]] = [:]
    /// The harness's changed icons (PNG data URIs), per project.
    @ObservationIgnored var harnessIcons: [String: String] = [:]

    /// The harness's Auto-allow switches, per project.
    @ObservationIgnored var harnessAutoAllow: [String: WireAutoAllow] = [:]
    /// Each Conductor's Answers (Off / Obvious) as last heard from the Mac, by project: every
    /// `conductor.get` refreshes it, so the composer pill and Settings follow a flip made on the Mac.
    var conductorAnswers: [String: Bool] = [:]
    @ObservationIgnored var harnessSelfAnswer: [String: Bool] = [:]
    @ObservationIgnored var harnessChurn = 0
    struct HarnessAgentEdit { var hand: WireConductorSession.Hand?; var keepOff: Bool?; var keepUntilDone: Bool? }
    @ObservationIgnored var harnessAgentEdits: [String: HarnessAgentEdit] = [:]

    /// The Mac's splits, shown on the phone as a grid. Asked for whenever the
    /// chat list is (the Mac pushes the list when its splits change).
    var splits: [WireSplit] = []
    /// Every workspace's Conductors, as the Mac's overview last gave them; the list shows those of the workspace on screen.
    var conductorList: [WireConductorOverview] = [] {
        didSet { if conductorList != oldValue, machine.id != "harness" { OfflineCache.save(machine.id, "conductors", conductorList) } }
    }
    /// Every copy of each git project — the folder itself and the branches cut
    /// from it — keyed by project. The Mac's sidebar is a row per one of these,
    /// asked of git rather than of anything the app recorded.
    var worktreeLists: [String: [WireWorktree]] = [:]
    /// Which conversations have moved since you last had them open, on this
    /// phone. Local by nature — see Unread.
    let unread: Unread
    var transcripts: [String: Transcript] = [:]
    private(set) var lastError: String?
    /// Answers to agents' questions tapped here, by chat and question (AskSends.swift).
    var askSends: [String: AskSend] = [:]
    /// Slash commands the agent reported for a chat's session (for the "/" menu).
    private(set) var commands: [String: [String]] = [:]
    /// What each conversation has open in the Mac's browser pane.
    private(set) var browsers: [String: WireBrowser] = [:]
    /// Which browser each conversation's agent drives, and the Mac's others.
    private(set) var browserChoices: [String: BrowserChoices] = [:]
    /// The unsent text in each conversation's composer, as the Mac last said.
    /// `n` rises with every report, so hearing the same words twice (after a
    /// reconnect) still counts as hearing them.
    struct RemoteDraft: Equatable, Sendable { var text: String; var n: Int }
    private(set) var remoteDrafts: [String: RemoteDraft] = [:]
    /// What each conversation has open in the Mac's simulator pane.
    private(set) var simulators: [String: WireSimulator] = [:]
    /// Remote control, as the Mac last said (nil until it says, or when it is off).
    private(set) var remote: WireRemote?
    /// The Mac's battery, as it last said (nil until it says, or for a Mac with none).
    private(set) var battery: WireBattery?
    /// Agents the Mac asks to delete, and the ones that can still be brought back.
    var bulkDelete = BulkDeleteState()
    /// The Mac's clean-up questions as they are open now (Protocol/MacAsk.swift).
    var macAsks: [WireMacAsk] = []
    /// Save for later, per chat: the same list as the Mac's composer.
    var savedPrompts: [String: [WireSavedPrompt]] = [:]
    /// Prompts set aside here that the Mac has not confirmed (KeptSends.swift).
    var unsavedPrompts: [String: [UnsavedPrompt]] = [:]
    /// "Ask for a report" that failed, by agent, and the ones on their way.
    var failedReports: [ReportAsk] = []
    @ObservationIgnored var askingReports: [String: ReportAsk] = [:]
    /// Prompts whose `saved.add` is on its way, and removed ones the Mac may still list.
    @ObservationIgnored var savingNow: Set<String> = []
    @ObservationIgnored var removedPrompts: [String: [RemovedPrompt]] = [:]
    /// Unsent words on disk (Unsent.swift). nil: nothing is kept (the harness, a retired connection).
    @ObservationIgnored var unsentStore: UnsentStore?
    /// What is on disk now, by chat and file name.
    @ObservationIgnored var unsentOnDisk: [String: [String: Kept]] = [:]
    @ObservationIgnored var unsentUnread = false
    /// Questions answered from here through a sheet, so a second message is not told "answered already".
    @ObservationIgnored var answeredHere: Set<String> = []
    /// Outbox messages written on an agent's sheet, whose chat nobody may be watching.
    @ObservationIgnored var agentSends: Set<String> = []
    #if !SHARE_EXTENSION
    /// The Mac's prompt library. Shown and asked for only while `promptLibraryOn`.
    @ObservationIgnored private(set) lazy var library = PromptLibrary(
        ask: { [weak self] method, params in
            guard let self, self.state == .connected else { throw RpcError(code: "unavailable", message: "not connected") }
            if self.machine.id == "harness" {
                guard let mac = self.harnessPrompts else { throw RpcError(code: "bad-params", message: "unknown method \(method)") }
                return try await mac.reply(method, params)
            }
            return try await self.rpcData(method, params)
        },
        load: { [weak self, id = machine.id] in id == "harness" ? self?.harnessPrompts?.keptBefore : OfflineCache.load(id, "prompts", as: PromptLibrary.Kept.self) },
        store: { [id = machine.id] in if id != "harness" { OfflineCache.save(id, "prompts", $0) } })
    @ObservationIgnored var harnessPrompts: PromptHarnessMac?
    /// A Mac from before the library leaves it out: no button, no menu entry, and nothing asked.
    var workActivityOn: Bool { (info?.workActivity ?? 0) >= 1 }
    var promptLibraryOn: Bool { (info?.promptLibrary ?? 0) >= 1 }
    #endif
    /// The phone work packages' own state, each in its Connection+<Name>.swift.
    let agentsState = AgentsState()
    let historyState = HistoryState()
    let listsState = ListsState()
    let panelsState = PanelsState()
    let buildsState = BuildsState()
    let macSettingsState = MacSettingsState()
    /// The Mac's screen while a remote session runs. Frames are taken off the
    /// socket into this and never go through the observed properties above.
    let remoteScreen = RemoteScreenPipeline()
    /// The harness: what the phone sent a made-up Mac, and the pictures it is shown.
    var harnessRemoteInputs: [RemoteAction] = []
    /// The harness: what was sent to each Conductor agent (an answer from its card).
    var harnessConductorSent: [String: String] = [:]
    /// A harness Mac's custom groups per project (`CONDUCTOR_GROUPS` seeds them: {"w-site": [groups]}).
    var harnessGroups: [String: [WireAgentGroup]] = {
        guard let path = ProcessInfo.processInfo.environment["CONDUCTOR_GROUPS"],
              let data = FileManager.default.contents(atPath: path) else { return [:] }
        return (try? JSONDecoder().decode([String: [WireAgentGroup]].self, from: data)) ?? [:]
    }()
    @ObservationIgnored var harnessFeeder: Task<Void, Never>?
    @ObservationIgnored var harnessConductorMac: ConductorHarnessMac?
    /// Whether to offer "Control this Mac": the Mac has it switched on, and is reachable.
    /// Hidden for a Mac from before, and for one with it off.
    var remoteAvailable: Bool {
        state == .connected && (remote?.available ?? (info?.remoteControl == true))
    }

    /// What the relay says today has cost, so it can be seen climbing rather
    /// than discovered as an outage when the budget runs out. Sent by the room
    /// once per megabyte and when this phone joins.
    private(set) var relayUsage: RelayUsage? {
        didSet { if let tier = relayUsage?.tier { RelayLimitPrompt.rememberTier(tier, machineId: machine.id) } }
    }
    /// The plan this Mac was last seen on. A cold start at the limit gets only
    /// `{"t":"offline","reason":"quota"}`, with no usage and no plan: this decides the upsell then.
    var lastKnownRelayTier: String? { RelayLimitPrompt.rememberedTier(machineId: machine.id) }
    /// The agent asked (via `open_file`) that a file be shown. Whoever is on
    /// screen for that chat picks it up and pushes the viewer, then clears it.
    var openFileRequest: OpenFileRequest?

    /// How this phone reaches its Mac right now. Both carry the same sealed frames.
    enum Route: Sendable { case relay, sameWiFi }
    private(set) var route: Route = .relay
    /// The same-Wi-Fi link's bookkeeping (Connection+Direct below).
    @ObservationIgnored private var direct = DirectState()

    private var transport: (any Transport)?
    /// Which socket is the current one. An event from an earlier one is
    /// ignored: see `open()`.
    private var generation = 0
    private var lastGeneration = 0
    private func newGeneration() -> Int { lastGeneration += 1; return lastGeneration }
    private var eventTask: Task<Void, Never>?
    private var handshakeTask: Task<Void, Never>?
    /// Tests: a made-up socket in place of the one to the relay.
    var _makeTransport: (@Sendable (@escaping @Sendable (RelayTransport.Event) -> Void) -> any Transport)?
    /// The share sheet: it sends what was shared and leaves. It does not wait for the welcome to send,
    /// and asks the Mac to leave the projects and chats out of it ('send-only'). An older Mac sends
    /// them anyway, and through a slow upload they took longer than anyone waits: on 2026-12-25 the
    /// sheet called a Mac that had answered at once "offline". Set before `connect()`.
    @ObservationIgnored var sendOnly = false
    /// The line to the Mac is up and our hello is on it, its welcome perhaps not back yet.
    private(set) var lineOpen = false
    /// Requests may go: after the welcome, or for the share sheet right behind the hello.
    var canAsk: Bool { state == .connected || (sendOnly && lineOpen) }
    /// How long the Mac has to answer the hello, and a ping sent to check a
    /// link that may have died while the app was not in front.
    var _handshakeTimeout: Duration = .seconds(12)
    /// Tests: a made-up direct socket, which addresses are "near", and the waits.
    var _makeDirect: (@Sendable (String, @escaping @Sendable (RelayTransport.Event) -> Void) -> any Transport)?
    var _near: ([String]) -> [String] = { DirectReach.near($0) }
    var _directTimeout: Duration = .seconds(3)
    var _directBackoff: TimeInterval = 5
    var _aliveTimeout: Duration = .seconds(8)
    private var sealer: Sealer
    private var opener: Opener
    private var pending: [String: CheckedContinuation<Data, Error>] = [:]
    private var reconnectTask: Task<Void, Never>?
    private var attempt = 0
    private var wantConnected = false
    private var pingTask: Task<Void, Never>?
    private var lastPong = Date()

    init(machine: PairedMachine) {
        self.machine = machine
        unread = Unread(machineId: machine.id)
        let keys = DeviceKeys(secret: machine.secret, machineId: machine.id)
        sealer = Sealer(key: keys.p2m, aad: aad(machineId: machine.id, direction: .p2m))
        opener = Opener(key: keys.m2p, aad: aad(machineId: machine.id, direction: .m2p))
        // Last known picture of the Mac, so there is something to read before
        // (or without) a connection.
        info = OfflineCache.load(machine.id, "machine", as: WireMachine.self)
        tree = OfflineCache.load(machine.id, "tree", as: [WireGroup].self) ?? []
        chats = OfflineCache.load(machine.id, "chats", as: [WireChat].self)?.map { var c = $0; c.live = false; return c } ?? []
        splits = OfflineCache.load(machine.id, "splits", as: [WireSplit].self) ?? []
        unread.note(chats)
        pickedSpace = UserDefaults.standard.string(forKey: Self.spaceKey(machine.id))
        if let kept = OfflineCache.load(machine.id, "spaces", as: WireSpaces.self) {
            spaces = kept.spaces
            macActiveSpace = kept.active
        }
        rescope()
        if machine.id != "harness" { keepUnsentOnDisk() }
    }

    /// The share sheet: the rest of the list as the app last had it, before the Mac is asked anything.
    func loadKeptList() {
        conductorList = OfflineCache.load(machine.id, "conductors", as: [WireConductorOverview].self) ?? []
        worktreeLists = OfflineCache.load(machine.id, "worktrees", as: [String: [WireWorktree]].self) ?? [:]
        // The app was updated and not opened since: it kept no such list yet, only the older, shorter one.
        guard tree.isEmpty, let old = ShareSnapshot.load().first(where: { $0.id == machine.id }) else { return }
        let groups = old.groups ?? [.init(id: "flat", name: Self.flatGroupName)]
        spaces = (old.spaces ?? []).map {
            WireSpace(id: $0.id, name: $0.name, position: $0.position,
                      icon: .init(kind: $0.iconKind, text: $0.iconText, color: $0.iconColor, dataUri: $0.iconDataUri))
        }
        tree = [WireGroup(id: "computer", name: "Computer", color: "", workspaces: [
            WireWorkspace(id: Self.computerRow, name: "Computer", path: "", kind: "desktop", status: .idle)])]
            + groups.enumerated().map { i, g in
                WireGroup(id: g.id, name: g.name, color: "", workspaces: old.workspaces.filter { ($0.groupId ?? groups[0].id) == g.id }.map {
                    WireWorkspace(id: $0.id, name: $0.name, path: "", kind: $0.kind ?? "folder", status: .idle, spaceId: $0.spaceId)
                })
            }
        chats = old.chats.map {
            var c = WireChat(id: $0.id, workspaceId: $0.workspaceId, title: $0.title, updatedAt: $0.updatedAt, pinned: $0.pinned, live: false)
            c.conductor = $0.conductor
            return c
        }
    }

    /// The share sheet's list, asked of the Mac again: only once the person opens it, for the line belongs to what
    /// is being sent. False when the Mac did not answer; what was there stays.
    func refreshList() async -> Bool {
        guard canAsk else { return false }
        listAsked += 1
        defer { listAsked -= 1 }
        guard let t = try? await rpc("tree.list", as: [WireGroup].self) else { return false }
        if t != tree { tree = t }
        OfflineCache.save(machine.id, "tree", t)
        guard !Task.isCancelled, let c = try? await rpc("chat.list", as: [WireChat].self) else { return false }
        wireChats = c
        applyChatList(c)
        guard !Task.isCancelled else { return true }
        if let s = try? await rpc("spaces.list", as: WireSpaces.self) { applySpaces(s) }
        guard !Task.isCancelled else { return true }
        if let rows = await askOverview() { conductorList = rows }
        await loadWorktrees()
        return true
    }
    /// A list is on its way: an answer to anything else waits behind it.
    @ObservationIgnored private(set) var listAsked = 0

    /// Ask the Mac which copies of each project exist. Cheap, and only for git
    /// projects: a browser tab or a plain folder has no branches to list.
    func loadWorktrees() async {
        for ws in visibleTree.flatMap({ $0.workspaces }) where !ws.isBrowser && !ws.isComputer {
            if Task.isCancelled { return }
            if let rows = try? await worktrees(workspaceId: ws.id) {
                worktreeLists[ws.id] = rows.count > 1 ? rows : nil
            } else if !sendOnly {
                worktreeLists[ws.id] = nil
            }
        }
        if machine.id != "harness" { OfflineCache.save(machine.id, "worktrees", worktreeLists) }
    }

    /// How this list was left (folds, the workspace on screen, what is read), for the share sheet's (ListLook).
    func lendList() {
        guard machine.id != "harness", !sendOnly else { return }
        ListLook.lend(machine.id)
    }

    private static func spaceKey(_ machineId: String) -> String { "space.active.\(machineId)" }

    /// The workspace on screen: the phone's pick if it still exists, else the Mac's, else the first.
    /// nil when the Mac has no workspaces to tell about (an older one) — nothing is hidden then.
    var currentSpaceId: String? {
        guard !spaces.isEmpty else { return nil }
        for want in [pickedSpace, macActiveSpace] {
            if let want, spaces.contains(where: { $0.id == want }) { return want }
        }
        return spaces.first?.id
    }
    var currentSpace: WireSpace? { currentSpaceId.flatMap { id in spaces.first { $0.id == id } } }

    private static let computerRow = "__desktop_chat__"
    private static let flatGroupName = "__flat"

    private func rescope() {
        guard let sp = currentSpaceId else { return show(tree, chats) }
        let first = spaces.first?.id
        var owner: [String: String] = [:]
        for g in tree { for w in g.workspaces { if let s = w.spaceId { owner[w.id] = s } } }
        let t: [WireGroup] = tree.compactMap { g in
            if g.id == "computer" { return g }
            let mine = g.workspaces.filter { $0.spaceId == nil || $0.spaceId == sp }
            // A group whose projects all live in another workspace stays out of this one; an empty one stays.
            if g.name != Self.flatGroupName, !g.workspaces.isEmpty, mine.isEmpty { return nil }
            var copy = g; copy.workspaces = mine; return copy
        }
        show(t, Self.scoped(chats, owner: owner, space: sp, first: first))
    }

    /// The lists, without what is archived.
    private func show(_ scopedTree: [WireGroup], _ scopedChats: [WireChat]) {
        let split = ArchiveSplit(tree: scopedTree, chats: scopedChats)
        if visibleTree != split.tree { visibleTree = split.tree }
        if visibleChats != split.chats { visibleChats = split.chats }
        if archivedProjects != split.archivedProjects { archivedProjects = split.archivedProjects }
        if archivedChats != split.archivedChats { archivedChats = split.archivedChats }
    }

    /// The chats of one workspace. A project's chats follow the project; a loose chat follows its own workspace.
    /// A Conductor chat whose project the phone does not know (removed, archived, not in the tree yet) belongs
    /// to no workspace, so it shows in none: it used to show in every one, another workspace's Conductor.
    static func scoped(_ chats: [WireChat], owner: [String: String], space sp: String, first: String?) -> [WireChat] {
        chats.filter { chat in
            if chat.workspaceId == computerRow { return (chat.spaceId ?? first) == sp }
            if let s = owner[chat.workspaceId] { return s == sp }
            return chat.conductor == nil
        }
    }

    func selectSpace(_ id: String) {
        guard spaces.contains(where: { $0.id == id }) else { return }
        pickedSpace = id
        UserDefaults.standard.set(id, forKey: Self.spaceKey(machine.id))
        lendList()
    }

    /// Resolve ownership from IDs, never from whichever workspace happens to be visible.
    func selectDestination(chatId: String) -> WireChat? {
        guard let chat = chats.first(where: { $0.id == chatId }) else { return nil }
        let project = tree.flatMap(\.workspaces).first { $0.id == chat.workspaceId }
        guard chat.conductor == nil || project != nil else { return nil }
        let space = chat.workspaceId == Self.computerRow
            ? (chat.spaceId ?? spaces.first?.id) : project?.spaceId
        if let space { selectSpace(space) }
        return chat
    }

    /// Ask the Mac for its workspaces. An older Mac answers with an error: no workspaces, nothing scoped.
    func loadSpaces(force: Bool = false) async {
        guard state == .connected else { return }
        let since = Date().timeIntervalSince(lastSpacesLoad)
        if !force, since < 3 {
            guard trailingSpacesLoad == nil else { return }
            trailingSpacesLoad = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3 - since))
                guard let self else { return }
                self.trailingSpacesLoad = nil
                await self.loadSpaces(force: true)
            }
            return
        }
        trailingSpacesLoad?.cancel(); trailingSpacesLoad = nil
        lastSpacesLoad = Date()
        guard let r = try? await rpc("spaces.list", as: WireSpaces.self) else { return }
        applySpaces(r)
    }

    private func applySpaces(_ r: WireSpaces) {
        macActiveSpace = r.active
        if spaces != r.spaces {
            spaces = r.spaces
            // The share sheet groups Conductors by workspace and wears their pictures.
            writeShareSnapshot()
        }
        OfflineCache.save(machine.id, "spaces", r)
    }

    @discardableResult
    func createSpace(name: String) async throws -> String? {
        if machine.id == "harness" {
            let id = "s\(spaces.count + 1)"
            spaces.append(WireSpace(id: id, name: name, position: spaces.count, icon: .init(kind: "letters", text: String(name.prefix(1)).uppercased(), color: "#8e4ec6")))
            selectSpace(id); return id
        }
        struct R: Decodable { var spaces: [WireSpace]; var active: String; var id: String }
        let r = try await rpc("spaces.create", .object(["name": .string(name)]), as: R.self)
        applySpaces(WireSpaces(spaces: r.spaces, active: r.active))
        selectSpace(r.id)
        return r.id
    }

    func renameSpace(id: String, name: String) async throws {
        if machine.id == "harness" { spaces = spaces.map { var s = $0; if s.id == id { s.name = name }; return s }; return }
        applySpaces(try await rpc("spaces.rename", .object(["id": .string(id), "name": .string(name)]), as: WireSpaces.self))
    }

    func deleteSpace(id: String) async throws {
        applySpaces(try await rpc("spaces.delete", .object(["id": .string(id)]), as: WireSpaces.self))
    }

    /// File a project under another workspace; it leaves this one's list.
    func assignProject(_ workspaceId: String, toSpace spaceId: String) async throws {
        if machine.id != "harness" { applySpaces(try await rpc("spaces.assign", .object(["workspaceId": .string(workspaceId), "spaceId": .string(spaceId)]), as: WireSpaces.self)) }
        tree = tree.map { g in var g = g; g.workspaces = g.workspaces.map { var w = $0; if w.id == workspaceId { w.spaceId = spaceId }; return w }; return g }
    }

    /// File a conversation under another workspace. One inside a project leaves it for that workspace's Chats.
    func moveChat(chatId: String, toSpace spaceId: String) async throws {
        if machine.id != "harness" { _ = try await rpc("chat.moveSpace", .object(["chatId": .string(chatId), "spaceId": .string(spaceId)])) }
        chats = chats.map { var c = $0; if c.id == chatId { c.workspaceId = Self.computerRow; c.spaceId = spaceId }; return c }
    }

    /// The harness's made-up Mac, with workspaces (`-withSpaces`): Work (the first, neutral), Hobby and WePush.
    func seedHarnessSpaces(now: Double) {
        spaces = [
            WireSpace(id: "default", name: "Work", position: 0, icon: .init(kind: "neutral")),
            WireSpace(id: "hobby", name: "Hobby", position: 1, icon: .init(kind: "letters", text: "H", color: "#30a46c")),
            WireSpace(id: "wepush", name: "WePush", position: 2, icon: .init(kind: "letters", text: "W", color: "#0090ff"))
        ]
        macActiveSpace = "default"
        let owner = ["w-site": "default", "w-ios": "default", "w-tab": "default", "w-api": "hobby", "w-hobby": "hobby"]
        tree = tree.map { g in var g = g; g.workspaces = g.workspaces.map { var w = $0; w.spaceId = owner[w.id]; return w }; return g }
        var extra: [WireChat] = []
        for (id, title, sp, fav) in [("cf1", "Plan the week", "hobby", true), ("cf2", "Draft the launch post", "default", true),
                                      ("cf3", "Book the venue", "wepush", true), ("cf4", "Reply to the landlord", "wepush", false)] {
            var ch = WireChat(id: id, workspaceId: "__desktop_chat__", title: title, updatedAt: now - 7_200_000, live: false, preview: "Loose chat in \(sp).")
            ch.spaceId = sp; ch.favorite = fav ? true : nil; ch.favoriteAt = fav ? now - 3_600_000 : nil
            extra.append(ch)
        }
        chats += extra
        if let i = chats.firstIndex(where: { $0.id == "c1" }) { chats[i].favorite = true; chats[i].favoriteAt = now - 1_000 }
        if let i = chats.firstIndex(where: { $0.id == "c3" }) { chats[i].favorite = true; chats[i].favoriteAt = now - 2_000 }
        if let i = chats.firstIndex(where: { $0.id == "c5" }) { chats[i].spaceId = "default" }
        pickedSpace = nil
        if ProcessInfo.processInfo.arguments.contains("-realShape") { seedRealShape(now: now) }
    }

    /// The person's own shape (`-withSpaces -realShape`): Default, WePush and Hobby, projects each with a Conductor.
    static var realShapeOwners: [(id: String, name: String, space: String)] {
        var owners: [(id: String, name: String, space: String)] = [
        ("r-wepush", "wepush", "wepush"), ("r-superagent", "superagent", "default"), ("r-mff", "mff-landingpage", "default"),
        ("r-film", "film-projects", "default"), ("r-supercut", "supercut", "default"),
        ("r-garden", "garden-notes", "hobby"), ("r-bike", "bike-trips", "hobby")]
        // The sidebar cancellation regression needs the rows below supercut too:
        // a displaced card left its empty slot between film-projects and shotcaller.
        if ProcessInfo.processInfo.arguments.contains("-sidebarGesture") {
            let extra: [(id: String, name: String, space: String)] = [
                ("r-shotcaller", "shotcaller", "default"), ("r-opencrew", "opencrew", "default"),
                ("r-superdraft", "superdraft", "default"), ("r-levantto", "levantto", "default")]
            owners.insert(contentsOf: extra, at: 5)
        }
        return owners
    }

    private func seedRealShape(now: Double) {
        spaces = [WireSpace(id: "default", name: "Default", position: 0, icon: .init(kind: "neutral", text: "D")),
                  WireSpace(id: "wepush", name: "WePush", position: 1, icon: .init(kind: "letters", text: "W", color: "#0090ff")),
                  WireSpace(id: "hobby", name: "Hobby", position: 2, icon: .init(kind: "letters", text: "H", color: "#30a46c"))]
        // `-manySpaces`: more workspaces than fit, two starting with W (the Mac sends them as "We" and "Wo")
        // and a long name, as the Mac's distinctLetters would send them.
        if ProcessInfo.processInfo.arguments.contains("-manySpaces") {
            spaces[1].icon.text = "We"
            spaces += [WireSpace(id: "work", name: "Work", position: 3, icon: .init(kind: "letters", text: "Wo", color: "#e5484d")),
                       WireSpace(id: "film", name: "Film festival submissions and distribution", position: 4,
                                 icon: .init(kind: "letters", text: "FF", color: "#8e4ec6")),
                       WireSpace(id: "music", name: "Music", position: 5, icon: .init(kind: "letters", text: "M", color: "#f76b15")),
                       WireSpace(id: "teaching", name: "Teaching", position: 6, icon: .init(kind: "letters", text: "T", color: "#12a594"))]
        }
        // `-oneSpace`: only Default, holding every project.
        if ProcessInfo.processInfo.arguments.contains("-oneSpace") { spaces = [spaces[0]] }
        #if DEBUG
        // `-customSpaceIcons`: workspaces wearing their projects' own icons (a letters badge, an emoji
        // badge, an app icon) exactly as the Mac sends them.
        if ProcessInfo.processInfo.arguments.contains("-customSpaceIcons"),
           let url = Bundle.main.url(forResource: "SpaceIconsFixture", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            struct Fixture: Decodable { var icons: [String: WireSpace.Icon] }
            if let fixture = try? JSONDecoder().decode(Fixture.self, from: data) {
                spaces = spaces.map { var s = $0; if let i = fixture.icons[s.id] { s.icon = i }; return s }
            }
        }
        #endif
        macActiveSpace = "default"
        let projects = Self.realShapeOwners.map { o in
            var w = WireWorkspace(id: o.id, name: o.name, path: "/Users/you/HOBBY/" + o.name, kind: "app", status: .idle,
                                  branch: "main", browserUrl: nil, subrepos: [])
            w.spaceId = spaces.count == 1 ? "default" : o.space
            return w
        }
        tree = tree.filter { $0.id == "computer" } + [WireGroup(id: "flat", name: Self.flatGroupName, color: "#fff", workspaces: projects)]
        chats = chats.filter { $0.workspaceId == Self.computerRow } + Self.realShapeOwners.map { o in
            WireChat(id: "m-" + o.id, workspaceId: o.id, title: "Conductor", updatedAt: now - 5_000, live: false,
                     preview: "Started an agent for \(o.name).", conductor: "main")
        }
    }

    private struct RealShapeFile: Decodable {
        struct Project: Decodable { var id: String; var name: String; var spaceId: String }
        struct Chat: Decodable { var id: String; var workspaceId: String; var title: String; var updatedAt: Double
                                 var favorite: Bool; var pinned: Bool; var main: Bool }
        var spaces: [WireSpace]; var active: String; var projects: [Project]; var chats: [Chat]
    }

    func seedRealShapeFile(_ path: String) {
        guard let data = FileManager.default.contents(atPath: path),
              let f = try? JSONDecoder().decode(RealShapeFile.self, from: data) else { return }
        spaces = f.spaces
        macActiveSpace = f.active
        pickedSpace = nil
        let projects = f.projects.map { p in
            var w = WireWorkspace(id: p.id, name: p.name, path: "/Users/you/HOBBY/" + p.name, kind: "app", status: .idle,
                                  branch: "main", browserUrl: nil, subrepos: [])
            w.spaceId = p.spaceId
            return w
        }
        tree = tree.filter { $0.id == "computer" } + [WireGroup(id: "flat", name: Self.flatGroupName, color: "#fff", workspaces: projects)]
        chats = chats.filter { $0.workspaceId == Self.computerRow && $0.spaceId != nil } + f.chats.map { c in
            var w = WireChat(id: c.id, workspaceId: c.workspaceId, title: c.title, updatedAt: c.updatedAt, live: false,
                             preview: nil, conductor: c.main ? "main" : nil)
            if c.favorite { w.favorite = true; w.favoriteAt = c.updatedAt }
            if c.pinned { w.pinned = true; w.pinnedAt = c.updatedAt }
            return w
        }
    }

    func setFavorite(chatId: String, on: Bool) async throws {
        if machine.id != "harness" { _ = try await rpc("chat.favorite", .object(["chatId": .string(chatId), "on": .bool(on)])) }
        let now = Date().timeIntervalSince1970 * 1000
        chats = chats.map { var c = $0; if c.id == chatId { c.favorite = on; c.favoriteAt = on ? now : nil }; return c }
    }

    @ObservationIgnored private var transcriptSaves: [String: Task<Void, Never>] = [:]

    /// The chats something on screen is actually showing. Only these stay
    /// subscribed on the Mac. The phone used to subscribe to every chat it
    /// opened and never let go, so after visiting a few, every token of every
    /// session running on the Mac streamed here — and since all transcripts
    /// live in one observed dictionary, each of those tokens redrew whichever
    /// chat was on screen, however unrelated.
    @ObservationIgnored private var watching: Set<String> = []
    /// Chats a gap has already asked the Mac to replay: one ask per gap, not one per event that
    /// arrives out of order (a burst of them sent a burst of subscribes, each restarting the replay).
    @ObservationIgnored private var resubscribing: Set<String> = []
    /// How many views are showing each watched chat. The same conversation can
    /// be on screen twice for a moment: a notification about the chat you are
    /// in pushes a fresh copy of it, and the copy it replaces only reports
    /// leaving once its own transition ends — after the new one has arrived.
    /// Counted, so that late goodbye no longer unsubscribes the conversation
    /// still on screen; it went on showing what it had and never another word.
    @ObservationIgnored private var viewers: [String: Int] = [:]

    /// Streamed text waiting to be shown. A reply arrives a few characters
    /// per frame, dozens of frames a second, and each one used to redraw the
    /// whole conversation. Collected here and shown once per display frame.
    @ObservationIgnored private var pendingDeltas: [String: String] = [:]
    @ObservationIgnored private var streams: [String: LiveStream] = [:]

    /// The reply streaming into a chat. Always the same object per chat, so a
    /// view can hold on to it across redraws.
    func stream(_ chatId: String) -> LiveStream {
        if let s = streams[chatId] { return s }
        let s = LiveStream()
        streams[chatId] = s
        return s
    }
    @ObservationIgnored private var deltaFlush: Task<Void, Never>?
    @ObservationIgnored private var pendingEvents: [WireEvent] = []
    /// Where each chat was last asked again from, and when: a gap still there once the answer
    /// has had time to come is one the Mac cannot fill (see Transcript.jumpGap).
    @ObservationIgnored private var gapAsked: [String: (lastSeq: Int, at: Date)] = [:]
    /// Long enough for the Mac's answer to the ask to arrive; live events sent before it saw
    /// the ask can still be gaps until then.
    static var gapPatience: TimeInterval = 2
    @ObservationIgnored private var gapRetry: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var eventFlush: Task<Void, Never>?

    /// Show streamed text collected since the last frame — one chat's, or all.
    /// Apply the events held since the last tick, in order.
    private func flushEvents() {
        eventFlush?.cancel()
        eventFlush = nil
        let batch = pendingEvents
        pendingEvents.removeAll()
        var touched = Set<String>()
        for e in batch {
            apply(event: e)
            touched.insert(e.chatId)
        }
        for id in touched { scheduleTranscriptSave(id) }
    }

    private func apply(event e: WireEvent) {
        if case let .session(_, _, cmds, _) = e.data, !cmds.isEmpty { commands[e.chatId] = cmds }
        // Text streamed before this event belongs before it: an assistant
        // message clears `streaming`, and a delta flushed after that would
        // put the finished reply's tail back on screen as if still typing.
        flushDeltas(for: e.chatId)
        // The Mac has it and the chat here shows it: also when the event is a repeat, or fills a hole.
        // Not when it came ahead of a missing one: it is not in the chat yet, so its bubble stays.
        defer {
            if case let .user(id, _, _, _, _) = e.data, transcripts[e.chatId]?.index(ofSeq: e.seq) != nil {
                macHas(chatId: e.chatId, id: id)
            }
        }
        // Mutated in place. Copying the transcript out, appending and
        // writing it back copied its whole events array on every event —
        // the dictionary still held the old buffer — which made catching
        // up on a long conversation quadratic.
        if transcripts[e.chatId] == nil { transcripts[e.chatId] = Transcript() }
        // Numbered like something we have, but not it: the conversation was
        // cleared on a Mac too old to say so. Start over; the gap below asks
        // for the new one from the beginning.
        if e.seq <= transcripts[e.chatId]!.lastSeq, !transcripts[e.chatId]!.holds(e) {
            if transcripts[e.chatId]!.fillHole(e) { return }
            resetTranscript(e.chatId)
        }
        // Read in place, not through a copy: a `let t` held the events buffer
        // across the apply below, which then had to copy the whole array to add
        // one event (the quadratic catch-up the note above is about).
        let isNext: Bool = {
            let lastSeq = transcripts[e.chatId]!.lastSeq
            return e.seq == lastSeq + 1
                || (transcripts[e.chatId]!.startsAnywhere && transcripts[e.chatId]!.events.isEmpty && lastSeq == 0)
        }()
        Connection.trail?("event \(e.data.kind) seq \(e.seq)")
        if transcripts[e.chatId]!.apply(e) {
            resubscribing.remove(e.chatId)
            // Moved on (a repeat of something held is not moving on).
            if gapAsked[e.chatId]?.lastSeq != transcripts[e.chatId]!.lastSeq { gapAsked[e.chatId] = nil }
        } else if let asked = gapAsked[e.chatId], asked.lastSeq == transcripts[e.chatId]!.lastSeq,
                  Date().timeIntervalSince(asked.at) >= Self.gapPatience, transcripts[e.chatId]!.jumpGap(e) {
            // Asked again from here and the gap came back: the Mac has nothing for it.
            Connection.trail?("gap jumped to seq \(e.seq)")
            resubscribing.remove(e.chatId)
            gapAsked[e.chatId] = nil
        } else if watching.contains(e.chatId), resubscribing.insert(e.chatId).inserted {
            // Gap: ask again from what we have, once.
            resubscribe(e.chatId)
        } else if watching.contains(e.chatId), e.seq > transcripts[e.chatId]!.lastSeq + 1 {
            askAgainIfStuck(e.chatId)
        }
        // The finished message replaces what was typing it out. Also when it came again (a
        // resubscribe replays the newest event): only as the next one, a reply that landed that
        // way stayed on screen as if still being typed, its question a code box with nothing to tap.
        if isNext || e.seq >= transcripts[e.chatId]!.lastSeq {
            switch e.data {
            case .assistant, .notice, .turnEnd: streams[e.chatId]?.clear()
            default: break
            }
        }
    }

    /// The answer to the ask brought the gap back. Ask once more after the patience: if the gap
    /// comes again it is jumped (see apply(event:)), instead of the chat waiting for good.
    private func askAgainIfStuck(_ chatId: String) {
        guard gapRetry[chatId] == nil, let asked = gapAsked[chatId] else { return }
        let wait = max(0.1, Self.gapPatience - Date().timeIntervalSince(asked.at) + 0.1)
        gapRetry[chatId] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.gapRetry[chatId] = nil
            guard self.watching.contains(chatId), self.gapAsked[chatId]?.lastSeq == self.transcripts[chatId]?.lastSeq else { return }
            self.resubscribe(chatId)
        }
    }

    /// Ask the Mac for everything after what is held for this chat.
    private func resubscribe(_ chatId: String) {
        guard let t = transcripts[chatId] else { return }
        // Nothing held: ask for the end of the conversation, not all of it.
        // What is kept between launches is the same length (OfflineCache).
        let fresh = t.lastSeq == 0 && t.events.isEmpty
        if fresh { transcripts[chatId]?.startsAnywhere = true }
        // Timed from the FIRST ask at this point, so the answer to a second one can be judged.
        if gapAsked[chatId]?.lastSeq != t.lastSeq { gapAsked[chatId] = (t.lastSeq, Date()) }
        send(.subscribe(chatId: chatId, afterSeq: t.lastSeq, afterTs: t.lastTs,
                        tail: fresh ? OfflineCache.transcriptLimit : nil))
    }

    /// The conversation was emptied on the Mac: drop this phone's copy of it,
    /// in memory and on disk. What is still waiting to be sent stays.
    private func resetTranscript(_ chatId: String) {
        transcriptSaves[chatId]?.cancel()
        OfflineCache.removeTranscript(machine.id, chatId: chatId)
        pendingDeltas[chatId] = nil
        streams[chatId]?.clear()
        transcripts[chatId]?.reset()
        transcripts[chatId]?.startsAnywhere = false
    }

    private func flushDeltas(for chatId: String? = nil) {
        if let chatId {
            guard let text = pendingDeltas.removeValue(forKey: chatId) else { return }
            stream(chatId).append(text)
            return
        }
        deltaFlush = nil
        let batch = pendingDeltas
        pendingDeltas.removeAll()
        for (id, text) in batch { stream(id).append(text) }
    }

    /// Write a chat's recent events a moment after they settle (not per frame).
    private func scheduleTranscriptSave(_ chatId: String) {
        transcriptSaves[chatId]?.cancel()
        transcriptSaves[chatId] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self, let t = self.transcripts[chatId] else { return }
            OfflineCache.save(self.machine.id, "chat-" + chatId, Array(t.events.suffix(OfflineCache.transcriptLimit)))
        }
    }

    // MARK: Lifecycle

    /// Be connected. Called every time the app comes to the front, by Retry
    /// and by pull-to-refresh, so it is called often while a socket is already
    /// up or on its way — and it used to open another one each time, without
    /// closing the first. The two then undid each other: a frame from the old
    /// socket fixed the wrong salt, so the new one's welcome never opened and
    /// the phone sat on "Connecting" for good; the old one closing dropped the
    /// new; and the leftovers counted against the relay's eight phones a Mac.
    /// Now a socket that is up is kept (and checked), and one on its way is
    /// left to arrive.
    func connect() {
        wantConnected = true
        watchNetwork()
        if transport != nil {
            if state == .connected { checkAlive(); tryDirectAgain() }
            if state == .connected || state == .connecting { return }
        }
        reconnectTask?.cancel()
        open()
    }

    /// Someone asked for it (a tap on the Mac, pull to refresh, Retry): try now,
    /// from the shortest wait, even if an attempt is under way and stuck.
    func retryNow() {
        wantConnected = true
        attempt = 0
        if state == .connected { checkAlive(); return }
        reconnectTask?.cancel()
        open()
    }

    /// For good: this Mac is being unpaired, or paired again and served by a new connection. Whatever
    /// it still finishes no longer touches the disk.
    /// `last` still goes out when the Mac can hear it; its answer is not read, and nothing waits for it.
    func retire(saying last: ClientFrame? = nil) {
        unsentStore = nil
        for t in transcriptSaves.values { t.cancel() }
        if let last, state == .connected, let text = sealed(last) {
            transport?.sendLast(text)
            transport = nil
        }
        disconnect()
    }

    func disconnect() {
        browsers.removeAll()
        simulators.removeAll()
        wantConnected = false
        reconnectTask?.cancel()
        stopDirect()
        closeTransport()
        state = .idle
        for (_, c) in pending { c.resume(throwing: RpcError(code: "closed", message: "connection closed")) }
        pending.removeAll()
    }

    private func open(viaRelay: Bool = false) {
        guard wantConnected else { return }
        state = .connecting
        let keys = DeviceKeys(secret: machine.secret, machineId: machine.id)
        sealer = Sealer(key: keys.p2m, aad: aad(machineId: machine.id, direction: .p2m))
        opener = Opener(key: keys.m2p, aad: aad(machineId: machine.id, direction: .m2p))
        for k in transcripts.keys { transcripts[k]?.subscribed = false }
        resubscribing.removeAll()
        // One socket at a time, and only its events count.
        closeTransport()
        let gen = generation
        // On the Mac's own Wi-Fi, where the direct link worked last time: straight there. Anything
        // wrong with it and the relay is dialled at once.
        let near = viaRelay ? nil : directHost(first: true)
        route = near == nil ? .relay : .sameWiFi
        direct.ready = false
        let (t, reading) = link(gen) { handler in
            if let near { return self.makeDirect(near, handler) }
            return self._makeTransport?(handler) ?? RelayTransport(handler: handler)
        }
        transport = t
        eventTask = reading
        // The socket opening proves the relay is there, not the Mac. With no
        // limit on the wait for its welcome, a hello that got no answer left
        // the phone on "Connecting" until the app was closed.
        let limit = near == nil ? _handshakeTimeout : _directTimeout
        handshakeTask = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self, self.generation == gen, self.transport != nil,
                  self.state != .connected else { return }
            // The share sheet's photo may be on this very line: hanging up would throw it away, and
            // dialling again asks a slow Mac for everything once more.
            if self.sendOnly && self.lineOpen { return }
            self.dropAndRetry("the Mac did not answer")
        }
        t.connect(relay: machine.relay, machineId: machine.id)
    }

    /// A socket and the task that reads it. Its events go to whatever it is at that moment: the
    /// link in use, one being tried beside it, or one being left once its last answers are in.
    private func link(_ gen: Int, _ make: (@escaping @Sendable (RelayTransport.Event) -> Void) -> any Transport) -> (any Transport, Task<Void, Never>) {
        // Through one stream, read by one task: a task per event did not
        // promise their order, and a frame handled ahead of the one before it
        // is refused as a replay, which reads as a gap in the chat.
        let (events, feed) = AsyncStream<RelayTransport.Event>.makeStream()
        let t = make { feed.yield($0) }
        let reading = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                if self.generation == gen { self.handle(event) }
                else if self.direct.trying?.gen == gen { self.handleTrying(event) }
                else if self.direct.leaving?.gen == gen { self.handleLeaving(event) }
                else { return }
            }
        }
        return (t, reading)
    }

    /// Let go of the socket in use, if any, and stop listening to it.
    private func closeTransport() {
        lineOpen = false
        generation = newGeneration()
        stopTrying()
        endLeaving()
        // Nothing sent on this socket will be answered now: say so at once rather than after
        // the 30 s time-out (a message cut off mid-send goes again on the next welcome).
        let cut = pending
        pending.removeAll()
        for (_, c) in cut { c.resume(throwing: RpcError(code: RpcError.dropped, message: "the link dropped")) }
        eventTask?.cancel()
        eventTask = nil
        handshakeTask?.cancel()
        handshakeTask = nil
        pingTask?.cancel()
        transport?.close()
        transport = nil
    }

    /// The socket is no good (silent, or never answered): drop it and try again.
    private func dropAndRetry(_ reason: String) {
        if route == .sameWiFi { return leaveDirect(-1, reason) }
        closeTransport()
        lastError = reason
        if state != .machineOffline && state != .quotaExhausted {
            state = wantConnected ? .connecting : .idle
        }
        scheduleReconnect()
    }

    /// A link that was up before the app left the front may have died since,
    /// and says nothing until something is sent: ask now and give it a moment,
    /// instead of showing "connected" for a minute to a Mac that cannot hear.
    private func checkAlive() {
        let asked = Date()
        let gen = generation
        let limit = route == .sameWiFi ? min(_aliveTimeout, .seconds(2)) : _aliveTimeout
        send(.ping)
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, self.generation == gen, self.state == .connected,
                  self.lastPong < asked else { return }
            self.dropAndRetry("the relay stopped answering")
        }
    }

    private func handle(_ event: RelayTransport.Event) {
        switch event {
        case .opened:
            // Do NOT reset the backoff here. A socket that opens and is
            // immediately closed — the relay kicking us for quota, or the relay
            // itself blocked/erroring — would otherwise reconnect at the minimum
            // delay forever, because every open zeroed the counter. That is a
            // ~3s reconnect storm, and each reconnect is a Durable Object
            // request on the relay; two devices stuck in it exceed the free
            // tier's whole daily request budget on their own. The backoff is
            // reset only once the connection proves good (welcome received).
            if route == .sameWiFi {
                // The Mac has proved itself; this connection's own keys from here on.
                guard let keys = (transport as? any DirectLink)?.keys else { return leaveDirect(-1, "no keys") }
                (sealer, opener) = directSeal(keys)
                direct.ready = true
            }
            send(hello)
            lineOpen = true
        case .text(let text):
            if text.hasPrefix("{") {
                // Relay's own frames arrive in the clear.
                if let offline = RelayLimitPrompt.offlineState(text) {
                    lineOpen = false
                    state = offline
                    if let usage = RelayLimitPrompt.offlineUsage(text) { relayUsage = usage }
                }
                if text.contains("\"usage\"") { readUsage(text) }
                return
            }
            guard let plain = opener.open(text) else {
                // Sealed by the Mac but not for this link: another of the Mac's
                // links (its side came back after sleep, an unlock or a network
                // change, and the relay kept this socket). Nothing it sends will
                // open from now on, and what this phone sends may still run
                // there. Waiting for the ping to give up showed "Live" over a
                // dead chat for a minute; start again now, from the shortest wait.
                if state == .connected {
                    attempt = 0
                    dropAndRetry("the Mac's side of the link restarted")
                }
                return
            }
            // Anything the Mac sealed for this link proves the link, not only a pong.
            // A ping can sit behind a long upload or be one of the frames the relay
            // drops over its byte rate; a link that is answering upload slices is
            // alive, and tearing it down failed the upload with "the link dropped".
            lastPong = Date()
            // The Mac's screen: decoded and drawn on its own queue, never parsed here.
            if plain.hasPrefix("{\"t\":\"screen\"") { remoteScreen.ingest(plain); return }
            guard let data = plain.data(using: .utf8), let frame = try? JSONDecoder().decode(ServerFrame.self, from: data) else { return }
            apply(frame)
        case .closed(let code, let reason):
            if route == .sameWiFi { return leaveDirect(code, reason) }
            closeTransport()
            if state != .machineOffline && state != .quotaExhausted {
                state = wantConnected ? .connecting : .idle
            }
            if !reason.isEmpty { lastError = reason }
            if code == 4404 { state = .machineOffline }
            if code == 4413 { state = .quotaExhausted }
            scheduleReconnect()
        }
    }

    private func scheduleReconnect() {
        guard wantConnected else { return }
        reconnectTask?.cancel()
        // The phone only reconnects while the app is in front (it lets go of the
        // socket in the background), so these waits are what someone looking at
        // "Connecting" sits through. They used to reach 90 s after the Mac app
        // restarted; a Mac back in seconds then looked dead for a minute and a
        // half. Short caps still back off, at a few hundred relay requests an
        // hour at most while the app is open and the Mac is away.
        let base = pow(2.0, Double(min(attempt, 5)))
        let delay: Double
        switch state {
        case .quotaExhausted: delay = min(60, base * 3)
        case .machineOffline: delay = min(15, base * 3)
        default: delay = min(10, base)
        }
        attempt += 1
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.open()
        }
    }

    /// The older, shorter list: a push reads its project's name here, and a share sheet newer than the app's last
    /// run starts from it (loadKeptList). The sheet's own list is what OfflineCache keeps.
    private func writeShareSnapshot() {
        lendList()
        let projectGroups = tree.filter { $0.id != "computer" }
        let workspaces = projectGroups.flatMap { group in
            group.workspaces.map {
                ShareSnapshot.Workspace(id: $0.id, name: $0.name, groupId: group.id, spaceId: $0.spaceId, kind: $0.kind)
            }
        }
        let snapChats = chats.map {
            ShareSnapshot.Chat(id: $0.id, workspaceId: $0.workspaceId, title: $0.title,
                               updatedAt: $0.updatedAt, pinned: $0.pinned, conductor: $0.conductor)
        }
        let snapSpaces = spaces.map {
            ShareSnapshot.Space(id: $0.id, name: $0.name, position: $0.position, iconKind: $0.icon.kind,
                                iconText: $0.icon.text, iconColor: $0.icon.color, iconDataUri: $0.icon.dataUri)
        }
        let snapshot = ShareSnapshot.Machine(
            id: machine.id, name: machine.name, workspaces: workspaces, chats: snapChats,
            groups: projectGroups.map { .init(id: $0.id, name: $0.name) },
            spaces: snapSpaces.isEmpty ? nil : snapSpaces
        )
        // Read, decode, encode and write of a file shared with the extension: not on the main thread, and
        // one at a time, so two writes cannot overtake each other.
        Self.shareQueue.async { ShareSnapshot.update(machine: snapshot) }
    }
    private static let shareQueue = DispatchQueue(label: "share-snapshot", qos: .utility)
    /// Called each time a Mac's link comes up (welcome): the app sends shares that waited for it.
    static var onConnected: ((Connection) -> Void)?

    /// Tests: a frame as if it had arrived from the Mac.
    func _applyForTests(_ frame: ServerFrame) { apply(frame) }
    /// Tests and the harness's stand-in Mac: what would go to the Mac, and the link dropping under it.
    @ObservationIgnored var frameHook: ((ClientFrame) -> Void)?
    func _connectForTests() {
        state = .connected
        flushOutbox()
        flushAsks()
        flushSaved()
    }
    func _dropForTests() {
        closeTransport()
        state = .connecting
    }

    private func clearChangedAgentMetadata(_ incoming: [WireChat]) {
        let previous = Dictionary(chats.map { ($0.id, $0.provider ?? "claude") }, uniquingKeysWith: { _, last in last })
        for chat in incoming {
            guard let old = previous[chat.id], old != (chat.provider ?? "claude") else { continue }
            transcripts[chat.id]?.model = nil
            transcripts[chat.id]?.models = []
            transcripts[chat.id]?.contextTokens = nil
            accounts[chat.id] = nil
        }
    }

    /// `moving`: a welcome on the direct link while the relay one was up; nothing on screen changes.
    private func apply(_ frame: ServerFrame, moving: Bool = false) {
        switch frame {
        case let .welcome(machineInfo, tree, chats):
            // The connection is proven good: NOW reset the backoff. (Moved here
            // from .opened — see the note there. A storm of reconnects that
            // never reach welcome must keep backing off.)
            attempt = 0
            if sendOnly {
                // Nothing in it is for the sheet, and its empty lists must never replace the kept ones.
                info = machineInfo
                state = .connected
                everConnected = true
                lastError = nil
                handshakeTask?.cancel()
                startPing()
                return
            }
            if !moving {
                remote = nil
                battery = nil
            }
            info = machineInfo
            self.tree = tree
            wireChats = chats
            clearChangedAgentMetadata(chats)
            self.chats = chats.filter { !$0.isClosedSession }
            unread.note(self.chats)
            OfflineCache.save(machine.id, "machine", machineInfo)
            OfflineCache.save(machine.id, "tree", tree)
            OfflineCache.save(machine.id, "chats", chats)
            writeShareSnapshot()
            onChatsChanged?()
            Task { await loadSplits() }
            Task { try? await enrollApprovalKey() }
            Task { await loadSpaces(force: true) }
            Task { await uploadDiagnostics() }
            state = .connected
            everConnected = true
            lastError = nil
            handshakeTask?.cancel()
            if unsentUnread { loadUnsent() }
            // Resubscribe to whatever we were watching, from where we left off.
            for chatId in watching {
                guard let t = transcripts[chatId], !t.subscribed else { continue }
                resubscribe(chatId)
                transcripts[chatId]?.subscribed = true
            }
            startPing()
            // The Mac keeps this per connection; without it a phone in use was sent banners.
            if let p = direct.presence { reportPresence(active: p.active, pushToken: p.token) }
            if route == .sameWiFi { directWorks() }
            flushOutbox()
            flushAsks()
            flushSaved()
            // Shares queued while this Mac was away go now (SuperAgentApp sets it; the share sheet does not).
            Self.onConnected?(self)
            #if !SHARE_EXTENSION
            // The copy for reading without the Mac, once the chats have had the line; "the same" costs nothing.
            if promptLibraryOn, Self.onConnected != nil {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    await self?.library.refresh()
                }
            }
            #endif
        case .paired:
            break // pairing is handled by PairFlow, not here
        case .bye(let reason):
            lastError = reason
            state = .failed(reason)
            wantConnected = reason == "version" ? false : wantConnected
        case .direct(let offer):
            take(offer)
        case .event(let e):
            // Not applied one by one. A catch-up arrives as one frame per event
            // — hundreds of them for a long conversation — and every apply is a
            // mutation the chat view lays itself out again for. Held for a
            // tick and applied together, the view sees one change, not four
            // hundred. A delta arriving meanwhile applies what is held first
            // (see below), so the order on screen is the order on the wire.
            pendingEvents.append(e)
            if eventFlush == nil {
                eventFlush = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(30))
                    self?.flushEvents()
                }
            }
        case .reset(let chatId):
            // Whatever is held for it arrived before this did and belongs to
            // the conversation that is gone.
            pendingEvents.removeAll { $0.chatId == chatId }
            resetTranscript(chatId)
            // What follows may start anywhere in the conversation: the Mac sends only the end of
            // a long one when this phone was far behind, not everything from the first event.
            transcripts[chatId]?.startsAnywhere = true
        case let .draft(chatId, text):
            remoteDrafts[chatId] = RemoteDraft(text: text, n: (remoteDrafts[chatId]?.n ?? 0) + 1)
        case let .delta(chatId, text):
            guard watching.contains(chatId) else { break }
            flushEvents()
            pendingDeltas[chatId, default: ""] += text
            if deltaFlush == nil {
                deltaFlush = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(33))
                    self?.flushDeltas()
                }
            }
        case let .status(workspaceId, status):
            guard tree.contains(where: { $0.workspaces.contains { $0.id == workspaceId && $0.status != status } }) else { break }
            tree = tree.map { g in
                var g = g
                g.workspaces = g.workspaces.map { w in
                    var w = w
                    if w.id == workspaceId { w.status = status }
                    return w
                }
                return g
            }
        case .browser(let b):
            if b.open { browsers[b.chatId] = b } else { browsers[b.chatId] = nil }
        case .simulator(let sim):
            if sim.open { simulators[sim.chatId] = sim } else { simulators[sim.chatId] = nil }
        case .battery(let b):
            battery = b
        case let .saved(chatId, prompts):
            takeSaved(chatId, prompts)
        case let .history(chatId):
            historyState.changes[chatId, default: 0] += 1
        case let .prompts(rev):
            #if !SHARE_EXTENSION
            library.heard(rev: rev)
            #else
            _ = rev
            #endif
        case .remote(let r):
            remote = r
            if r.state != .active || r.paused != nil { remoteScreen.forgetPicture() }
        case .screen(let f):
            remoteScreen.ingest(f)
        case .bulkDelete(let e):
            bulkDelete.apply(e)
        case .macAsks(let a):
            macAsks = a
        case let .openFile(workspaceId, path, chatId):
            openFileRequest = OpenFileRequest(workspaceId: workspaceId, path: path, chatId: chatId)
        case .tree(let t):
            // A project renamed or given a new icon on the Mac: the sidebar, the Conductor rows
            // and the icon (keyed on iconRev) follow now, not at the next reconnect.
            tree = t
            OfflineCache.save(machine.id, "tree", t)
            Task { await loadSpaces() }
        case .chatsDelta(let changed):
            // Nothing to patch until a whole list has arrived (the welcome always sends one first).
            guard !wireChats.isEmpty else { break }
            wireChats = Self.merged(wireChats, with: changed)
            applyChatList(wireChats)
        case .chats(let list):
            wireChats = list
            applyChatList(list)
        case let .res(id, result):
            if let c = pending.removeValue(forKey: id) {
                switch result {
                case .success(let d): c.resume(returning: d)
                case .failure(let e): c.resume(throwing: e)
                }
            }
        case .pong:
            lastPong = Date()
        case .unknown:
            break
        }
    }

    /// The chat list as the Mac last sent it, closed sessions and all: what a delta is patched into.
    private var wireChats: [WireChat] = []

    /// `changed` replaces the chats with the same ids; the order of `list` is kept.
    static func merged(_ list: [WireChat], with changed: [WireChat]) -> [WireChat] {
        let byId = Dictionary(changed.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        return list.map { byId[$0.id] ?? $0 }
    }

    private func applyChatList(_ list: [WireChat]) {
        clearChangedAgentMetadata(list)
        // Assigned only when something a view shows changed: with dozens of agents working the Mac sends
        // the list several times a second, and every assignment redrew everything that reads `chats`.
        let open = list.filter { !$0.isClosedSession }
        if open != chats {
            chats = open
            unread.note(open)
            onChatsChanged?()
        }
        scheduleChatListSideEffects()
    }

    /// What follows a new chat list and is not on screen: the offline copy, the share sheet's copy and the
    /// splits. Done once a second at most from the newest list, not once per frame.
    private func scheduleChatListSideEffects() {
        guard chatSideEffects == nil else { return }
        chatSideEffects = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            self.chatSideEffects = nil
            OfflineCache.save(self.machine.id, "chats", self.wireChats)
            self.writeShareSnapshot()
            if !self.sendOnly { await self.loadSplits() }
        }
    }
    @ObservationIgnored private var chatSideEffects: Task<Void, Never>?

    private func startPing() {
        pingTask?.cancel()
        lastPong = Date()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                // Often on the direct link: it costs the relay nothing, and a Wi-Fi that stopped
                // passing traffic is left for the relay sooner.
                let near = self?.route == .sameWiFi
                try? await Task.sleep(for: .seconds(near ? 10 : 25))
                guard let self, !Task.isCancelled else { return }
                // Two unanswered pings: the socket is half-open (relay restarted,
                // network changed). Drop it and reconnect instead of waiting forever.
                if Date().timeIntervalSince(self.lastPong) > (near ? 22 : 60) {
                    self.dropAndRetry(near ? "the Mac stopped answering" : "the relay stopped answering")
                    return
                }
                self.send(.ping)
            }
        }
    }

    // MARK: Sending

    func send(_ frame: ClientFrame) {
        if let hook = frameHook { hook(frame); return }
        // Not before the Mac has proved itself (what matters is said again after the welcome).
        if route == .sameWiFi, !direct.ready { return }
        guard let transport, let text = sealed(frame) else { return }
        transport.send(text)
    }
    private func sealed(_ frame: ClientFrame) -> String? {
        guard let json = try? JSONEncoder().encode(frame), let text = String(data: json, encoding: .utf8) else { return nil }
        return try? sealer.seal(text)
    }

    /// A view showing this chat appeared. Every call is matched by one
    /// `unsubscribe` when that view goes.
    func subscribe(chatId: String) {
        let n = (viewers[chatId] ?? 0) + 1
        viewers[chatId] = n
        log.info("watch \(chatId, privacy: .public) (views: \(n))")
        watching.insert(chatId)
        catchUp(chatId: chatId)
    }

    /// Make sure a chat something is showing is subscribed on the Mac — after
    /// the link comes back, say. Counts no viewer: asking twice is harmless.
    func catchUp(chatId: String) {
        guard watching.contains(chatId) else { return }
        var t = transcripts[chatId] ?? cachedTranscript(chatId) ?? Transcript()
        let catchUp = state == .connected && !t.subscribed
        if catchUp { t.subscribed = true }
        transcripts[chatId] = t
        if catchUp { resubscribe(chatId) }
    }

    /// A view showing this chat went. When it was the last one, stop the Mac
    /// streaming it here. Its events stay, so coming back is a catch-up from
    /// `lastSeq`, not a reload — the half-streamed reply is dropped, since the
    /// finished message replaces it anyway.
    func unsubscribe(chatId: String) {
        let n = max(0, (viewers[chatId] ?? 0) - 1)
        log.info("unwatch \(chatId, privacy: .public) (views left: \(n))")
        if n > 0 {
            viewers[chatId] = n
            return
        }
        viewers[chatId] = nil
        watching.remove(chatId)
        // The Mac said yes to these; the echo that would retire them no longer comes here.
        if transcripts[chatId]?.outbox.contains(where: { $0.status == .sent }) == true {
            transcripts[chatId]?.outbox.removeAll { $0.status == .sent }
        }
        pendingDeltas[chatId] = nil
        streams[chatId]?.clear()
        guard let t = transcripts[chatId], t.subscribed else { return }
        if state == .connected { send(.unsubscribe(chatId: chatId)) }
        transcripts[chatId]?.subscribed = false
    }

    /// A chat's recent events from the last time it was open; the Mac fills in
    /// everything after `lastSeq` on subscribe.
    func cachedTranscript(_ chatId: String) -> Transcript? {
        guard let events = OfflineCache.load(machine.id, "chat-" + chatId, as: [WireEvent].self), !events.isEmpty else { return nil }
        var t = Transcript()
        t.events = events
        t.lastSeq = events.last?.seq ?? 0
        return t
    }

    /// Call a method on the Mac and decode its result.
    func rpc<T: Decodable>(_ method: String, _ params: JSONValue? = nil, as type: T.Type = JSONValue.self) async throws -> T {
        let data = try await rpcData(method, params)
        if T.self == JSONValue.self, data.isEmpty { return JSONValue.null as! T }
        return try JSONDecoder().decode(T.self, from: data.isEmpty ? Data("null".utf8) : data)
    }

    /// The answer as it came, for a caller that decodes it itself.
    func rpcData(_ method: String, _ params: JSONValue?) async throws -> Data {
        guard canAsk else { throw RpcError.notConnected }
        let id = UUID().uuidString
        return try await withCheckedThrowingContinuation { c in
            pending[id] = c
            send(.req(id: id, method: method, params: params))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                self?.timeOut(id)
            }
        }
    }

    func waitUntilConnected(timeout: TimeInterval = 8) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if canAsk { return true }
            if case .failed = state { return false }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return false
    }

    private func timeOut(_ id: String) {
        if let c = pending.removeValue(forKey: id) {
            c.resume(throwing: RpcError(code: "timeout", message: "the Mac did not answer"))
        }
    }

    // MARK: Convenience

    /// Queue a message for the Mac. Returns at once; the bubble appears in the
    /// transcript's outbox and is delivered now or as soon as the link is back.
    @discardableResult
    func sendMessage(chatId: String, text: String, images: [(mediaType: String, data: Data)] = [],
                     model: String? = nil, mode: String? = nil, replyTo: ReplyQuote? = nil,
                     route: AgentRoute? = nil, edits: Int? = nil) -> String {
        var msg = Outgoing(id: MessageOrigin.newId(), chatId: chatId, text: text,
                           images: images.map { Outgoing.Image(mediaType: $0.mediaType, data: $0.data) },
                           ts: Date().timeIntervalSince1970 * 1000, model: model, mode: mode,
                           replyTo: replyTo)
        msg.route = route
        msg.edits = edits
        // The bytes go to the agent and not into the log. Keep a thumbnail here
        // so the message can show what you sent, now and after the round trip.
        SentImages.keep(messageId: msg.id, images: images.map(\.data))
        var t = transcripts[chatId] ?? cachedTranscript(chatId) ?? Transcript()
        t.outbox.append(msg)
        transcripts[chatId] = t
        syncUnsent(chatId)
        Task { await deliver(chatId: chatId, id: msg.id) }
        return msg.id
    }

    /// Words (and pictures) for an agent from its sheet: a message in its chat's outbox, as if typed in
    /// that chat, so it waits for the Mac, says why it failed and goes again under the same id.
    /// `workspaceId`: the agent's project, to look up the question it waits on.
    func sendToAgent(chatId: String, text: String, images: [(mediaType: String, data: Data)] = [], workspaceId: String? = nil) {
        agentSends.insert(sendMessage(chatId: chatId, text: text, images: images,
                                      route: workspaceId.map { AgentRoute(workspaceId: $0) }))
    }

    /// Send and wait until the Mac accepts the message. Share extensions can
    /// be terminated as soon as they complete, so an unobserved delivery Task
    /// is not sufficient there.
    func sendMessageNow(chatId: String, text: String,
                        images: [(mediaType: String, data: Data)] = [], localId: String? = nil) async throws {
        // A fixed id (a queued share) makes a second attempt a no-op on the Mac: it was already taken.
        var params: [String: JSONValue] = [
            "chatId": .string(chatId), "text": .string(text),
            "localId": .string(localId ?? "S-" + UUID().uuidString.prefix(8))
        ]
        if !images.isEmpty {
            params["images"] = .array(images.map {
                .object(["mediaType": .string($0.mediaType), "data": .string($0.data.base64EncodedString())])
            })
        }
        _ = try await rpc("chat.send", .object(params))
    }

    func retry(chatId: String, id: String) {
        changeOutgoing(chatId: chatId, id: id) {
            $0.status = .queued
            $0.drops = 0
            $0.unconfirmed = false
            if $0.triedAt != nil { $0.triedAt = Date().timeIntervalSince1970 * 1000 }
            $0.route?.again = true
        }
        Task { await deliver(chatId: chatId, id: id) }
    }

    func discard(chatId: String, id: String) {
        dropOutgoing(chatId: chatId, id: id)
        noteAskMessage(chatId: chatId, id: id, discarded: true)
    }

    func outgoing(chatId: String, id: String) -> Outgoing? { transcripts[chatId]?.outbox.first { $0.id == id } }

    private func setOutgoing(chatId: String, id: String, status: Outgoing.Status) {
        changeOutgoing(chatId: chatId, id: id) { $0.status = status }
    }

    /// Every change of a waiting message goes through here, and so to the disk.
    func changeOutgoing(chatId: String, id: String, _ change: (inout Outgoing) -> Void) {
        guard let i = transcripts[chatId]?.outbox.firstIndex(where: { $0.id == id }) else { return }
        change(&transcripts[chatId]!.outbox[i])
        syncUnsent(chatId)
    }

    func dropOutgoing(chatId: String, id: String) {
        transcripts[chatId]?.outbox.removeAll { $0.id == id }
        agentSends.remove(id)
        syncUnsent(chatId)
    }

    /// Times a message goes again by itself after the link went under it; then the person decides.
    static let dropLimit = 5
    /// How long a message that went unanswered may go again by itself. The Mac takes a repeated id once,
    /// but after a restart it only looks at the chat's last messages for it.
    static let repeatWindow: Double = 3_600_000

    private func deliver(chatId: String, id: String) async {
        // Not connected: it stays queued and goes out on the next welcome.
        // Queued only: the welcome's flush and the send's own task can both reach here.
        guard state == .connected, let msg = transcripts[chatId]?.outbox.first(where: { $0.id == id }),
              msg.status == .queued else { return }
        if let t = msg.triedAt, Date().timeIntervalSince1970 * 1000 - t > Self.repeatWindow {
            failUnconfirmed(chatId: chatId, id: id, "it may have arrived, so look at the chat first")
            return
        }
        if msg.route?.pending == true {
            // "Sign in" that went unanswered may have opened the window on the Mac: not again by itself.
            if msg.route?.signInUnsure == true, msg.route?.again != true {
                failUnconfirmed(chatId: chatId, id: id, "look at your Mac first, the sign-in may be open there")
                return
            }
            // One at a time: the first answers the question, the next is an ordinary message.
            if transcripts[chatId]?.outbox.contains(where: { $0.id != id && $0.status == .sending && $0.route != nil }) == true { return }
        }
        setOutgoing(chatId: chatId, id: id, status: .sending)
        defer {
            noteAskMessage(chatId: chatId, id: id)
            if msg.route != nil { deliverNext(chatId: chatId, after: id) }
        }
        var params: [String: JSONValue] = [
            "chatId": .string(chatId),
            "text": .string(msg.text),
            "localId": .string(msg.id)
        ]
        if let m = msg.model { params["model"] = .string(m) }
        if let m = msg.mode { params["permissionMode"] = .string(m) }
        // The Mac builds the blockquote the agent reads from this; what we send
        // as `text` stays exactly what was typed.
        if let r = msg.replyTo?.forWire {
            params["replyTo"] = .object(["role": .string(r.role.rawValue), "text": .string(r.text)])
        }
        if !msg.images.isEmpty {
            params["images"] = .array(msg.images.map { .object(["mediaType": .string($0.mediaType), "data": .string($0.data.base64EncodedString())]) })
        }
        do {
            let fromSheet = agentSends.contains(id)
            if machine.id == "harness", fromSheet { try await conductorSend(chatId: chatId, text: msg.text) }
            else {
                guard try await answersFirst(chatId: chatId, id: id) else {
                    // The Mac did all of it: the sign-in is open there, or it sent the answer on itself.
                    dropOutgoing(chatId: chatId, id: id)
                    return
                }
                // Discarded while its question was looked up.
                guard outgoing(chatId: chatId, id: id)?.status == .sending else { return }
                changeOutgoing(chatId: chatId, id: id) { if $0.triedAt == nil { $0.triedAt = Date().timeIntervalSince1970 * 1000 } }
                if let seq = msg.edits { try await sendEdit(chatId: chatId, seq: seq, params) }
                else { _ = try await rpc("chat.send", .object(params)) }
            }
            flushEvents()
            setOutgoing(chatId: chatId, id: id, status: .sent)
            // No echo comes from a chat nobody watches: the Mac's yes retires it.
            if fromSheet {
                agentSends.remove(id)
                if !watching.contains(chatId) || machine.id == "harness" { dropOutgoing(chatId: chatId, id: id) }
            }
            if transcripts[chatId]?.outbox.contains(where: { $0.id == id }) == true,
               watching.contains(chatId) {
                resubscribe(chatId)
            }
        } catch let e as RpcError where e == .notConnected {
            setOutgoing(chatId: chatId, id: id, status: .queued)
        } catch let e as RpcError where e.code == RpcError.dropped || e.code == "closed" {
            // The link went mid-send. The Mac may have taken it or not; either way it goes again
            // once the link is back, under the same id, and the Mac takes it once (it answers a
            // repeat id with "already have it"). Before, it sat as "Not delivered" with a Retry,
            // or "Sending" for half a minute, while the link had long come back.
            // Not for ever: a message that takes the link down each time would go round and round.
            changeOutgoing(chatId: chatId, id: id) {
                $0.drops += 1
                $0.status = $0.drops < Self.dropLimit ? .queued : .failed("the link dropped each time")
                $0.unconfirmed = $0.drops >= Self.dropLimit && $0.triedAt != nil
            }
            if state == .connected { Task { await deliver(chatId: chatId, id: id) } }
        } catch {
            // The Mac answered no ("unavailable" among them, which used to go again at once, without
            // end), or did not answer on a live link: the person decides.
            setOutgoing(chatId: chatId, id: id, status: .failed(error.localizedDescription))
        }
    }

    private func failUnconfirmed(chatId: String, id: String, _ why: String) {
        changeOutgoing(chatId: chatId, id: id) { $0.status = .failed(why); $0.unconfirmed = true }
    }

    private func deliverNext(chatId: String, after id: String) {
        guard state == .connected,
              let next = transcripts[chatId]?.outbox.first(where: { $0.id != id && $0.status == .queued }) else { return }
        Task { await deliver(chatId: chatId, id: next.id) }
    }

    private func flushOutbox() {
        for (chatId, t) in transcripts {
            for m in t.outbox where m.status == .queued {
                Task { await deliver(chatId: chatId, id: m.id) }
            }
        }
    }

    /// A typed `/loop …`: the Mac starts, stops or explains it, and says so in
    /// the conversation. The loop itself runs on the Mac.
    func loopCommand(chatId: String, text: String) async throws {
        _ = try await rpc("chat.loop", .object(["chatId": .string(chatId), "text": .string(text)]))
    }

    func interrupt(chatId: String) async throws {
        _ = try await rpc("chat.interrupt", .object(["chatId": .string(chatId)]))
    }

    // MARK: Save for later

    /// A chat's saved prompts, asked for when it opens (later changes are pushed).
    func loadSaved(chatId: String) async {
        if machine.id == "harness" { return }
        if let list = try? await rpc("saved.list", .object(["chatId": .string(chatId)]), as: [WireSavedPrompt].self) {
            takeSaved(chatId, list)
        }
    }

    /// The skills and slash commands an agent on the Mac can run.
    func listSkills(provider: String) async throws -> [WireSkill] {
        if machine.id == "harness" {
            return [
                WireSkill(name: "pdf", description: "Read, fill and make PDFs", scope: "claude.ai", kind: "skill"),
                WireSkill(name: "release", description: "Cut a beta of the Mac app", scope: "global", kind: "skill"),
                WireSkill(name: "review", description: "Review the current branch", scope: "global", kind: "command")
            ]
        }
        return try await rpc("skills.list", .object(["provider": .string(provider)]), as: [WireSkill].self)
    }

    /// Approvals this phone checked with Face ID (or the passcode) just now. The
    /// Mac takes a phone's yes to "use your Mac" only with that, and only for the
    /// one it was asked for.
    private var faceIdChecked: Set<String> = []
    func noteFaceIdChecked(_ id: String) { faceIdChecked.insert(id) }

    func answerApproval(id: String, approve: Bool, trustRest: Bool = false) async throws {
        #if DEBUG
        if TapWatch.on || TapWatch.arrive != nil { return TapWatch.shared.answered(id) }
        if machine.id == "harness", id.hasPrefix("plain-") { return try HarnessPlainAsk.answer(id, approve, self) }
        if machine.id == "harness", HarnessApprovals.decisions { HarnessApprovals.over.insert(id); return }
        #endif
        var params: [String: JSONValue] = ["id": .string(id), "approve": .bool(approve), "trustRest": .bool(trustRest)]
        if approve, faceIdChecked.remove(id) != nil { params["faceId"] = .bool(true) }
        _ = try await rpc("approval.answer", .object(params))
    }

    /// This phone's half of the signed answers (ApprovalKey), filled in by the app. The share sheet leaves
    /// it empty: it neither keeps a key with the Mac nor answers.
    nonisolated(unsafe) static var approvalPublicKey: ((String) -> String?)?
    nonisolated(unsafe) static var approvalSign: ((Data, String, String) async throws -> String)?

    /// Give the Mac the key this phone will sign with. The first one after pairing is kept; again is nothing.
    func enrollApprovalKey() async throws {
        guard info?.approvals != nil, let key = Connection.approvalPublicKey?(machine.id) else { return }
        _ = try await rpc("approval.enroll", .object(["key": .string(key)]))
    }

    /// Answer for a key or a login. A yes is signed after Face ID, over what the card showed; the Mac decides.
    func answerSecure(_ ask: SecureAsk, approve: Bool) async throws {
        #if DEBUG
        if machine.id == "harness" { HarnessApprovals.over.insert(ask.id); return harnessEnd(ask.id, approve ? .approved : .denied) }
        #endif
        guard info?.approvals != nil else { throw RpcError(code: "unavailable", message: "Answer this one on your Mac.") }
        let digest = SecureAnswer.digest(ask)
        var params: [String: JSONValue] = ["id": .string(ask.id), "approve": .bool(approve), "digest": .string(digest)]
        if approve {
            guard let sign = Connection.approvalSign else { throw RpcError(code: "unavailable", message: "Open Superagent to answer this.") }
            // A phone that got its passcode after it connected has not given its key yet.
            try await enrollApprovalKey()
            let bytes = SecureAnswer.bytes(machineId: machine.id, deviceId: machine.deviceId, id: ask.id, digest: digest, approve: true)
            params["sig"] = .string(try await sign(bytes, machine.id, ask.what == "key" ? "Allow this command to use a key, once" : "Allow this sign-in, once"))
        }
        _ = try await rpc("approval.secure", .object(params))
    }

    /// The card that waits, from the Mac itself (`approvals` 2). Throws what to say when it is no longer waiting.
    func secureCard(id: String) async throws -> SecureAsk {
        #if DEBUG
        if machine.id == "harness" { return try await HarnessApprovals.card(id) }
        #endif
        struct Card: Decodable { var ask: SecureAsk }
        let card = try await rpc("approval.card", .object(["id": .string(id)]), as: Card.self)
        guard card.ask.id == id else { throw RpcError(code: "gone", message: "This request is no longer waiting.") }
        return card.ask
    }

    /// A question nobody answered in time, put up once more.
    func askAgain(id: String) async throws {
        #if DEBUG
        if machine.id == "harness", id.hasPrefix("plain-") { return HarnessPlainAsk.again(self) }
        if machine.id == "harness" { return try await harnessAgain() }
        #endif
        _ = try await rpc("approval.again", .object(["id": .string(id)]))
    }

    /// The app's freeze log, filled in by the app (not the share extension,
    /// which compiles this file without it): a breadcrumb per event, and the
    /// reports waiting for the Mac.
    nonisolated(unsafe) static var trail: ((String) -> Void)?
    nonisolated(unsafe) static var diagnosticsDirectory: URL?

    /// Drain newest first in the background, once acknowledged by the Mac.
    func uploadDiagnostics() async {
        guard let directory = Connection.diagnosticsDirectory else { return }
        await DiagnosticDelivery.shared.upload(from: directory) { [weak self] kind, id, body in
            guard let self else { throw CancellationError() }
            do {
                _ = try await self.rpc("diagnostics.report", .object([
                    "kind": .string(kind), "id": .string(id), "body": .string(body)
                ]))
            } catch let error as RpcError where error.code == "bad-params" {
                throw DiagnosticDelivery.Failure.rejected
            }
        }
    }

    func reportPresence(active: Bool, pushToken: String? = nil) {
        direct.presence = (active, pushToken ?? direct.presence?.token)
        var params: [String: JSONValue] = ["active": .bool(active)]
        if let pushToken {
            params["pushToken"] = .string(pushToken)
            #if DEBUG
            params["pushEnv"] = .string("sandbox")
            #else
            params["pushEnv"] = .string("production")
            #endif
        }
        send(.req(id: UUID().uuidString, method: "device.presence", params: .object(params)))
    }

    /// Move a conversation to the other agent. The Mac drops the session id with
    /// it — it belongs to the one being left — and hands the incoming agent a
    /// recap, so the conversation continues rather than starting blank.
    func setAgent(chatId: String, provider: String) async throws {
        _ = try await rpc("chat.setAgent", .object([
            "chatId": .string(chatId), "provider": .string(provider)
        ]))
    }

    func renameChat(chatId: String, title: String) async throws {
        if machine.id == "harness" {
            chats = chats.map { var c = $0; if c.id == chatId { c.title = title }; return c }
            return
        }
        _ = try await rpc("chat.rename", .object(["chatId": .string(chatId), "title": .string(title)]))
        chats = chats.map { var c = $0; if c.id == chatId { c.title = title }; return c }
    }

    /// Ask which browser this conversation's agent drives and which the Mac
    /// could offer. Quiet on failure: an older Mac has no such choice, and the
    /// pill simply is not shown.
    /// Every agent's accounts on the Mac with their usage, keyed by chat ("" for
    /// none). Quiet on failure: an older Mac has no accounts to show.
    private(set) var accounts: [String: WireAccounts] = [:]

    func loadAccounts(chatId: String? = nil) async {
        #if DEBUG
        if machine.id == "harness", ProcessInfo.processInfo.arguments.contains("-composerStudy"), accounts[chatId ?? ""] != nil { return }
        #endif
        if machine.id == "harness" { accounts[chatId ?? ""] = Self.harnessAccounts(current: accounts[chatId ?? ""]?.current); return }
        let params: JSONValue = chatId.map { .object(["chatId": .string($0)]) } ?? .object([:])
        guard let a = try? await rpc("accounts.list", params, as: WireAccounts.self) else { return }
        let key = chatId ?? ""
        if accounts[key] != a { accounts[key] = a }
    }

    /// Move a conversation to another account. A Mac with it open restarts its
    /// agent on it when idle; otherwise its next start uses it.
    func pickAccount(chatId: String, accountId: String) async throws {
        if machine.id == "harness" { accounts[chatId]?.current = accountId; return }
        _ = try await rpc("accounts.pick", .object(["chatId": .string(chatId), "accountId": .string(accountId)]))
        accounts[chatId]?.current = accountId
    }

    func loadBrowserChoices(chatId: String) async {
        guard let c = try? await rpc("browser.choices", .object(["chatId": .string(chatId)]), as: BrowserChoices.self)
        else { return }
        if browserChoices[chatId] != c { browserChoices[chatId] = c }
    }

    /// Move this conversation's agent to another browser on the Mac. It is
    /// started there on the agent's next step, not now.
    func setBrowser(chatId: String, id: String) async throws {
        _ = try await rpc("browser.set", .object(["chatId": .string(chatId), "id": .string(id)]))
        browserChoices[chatId]?.current = id
    }

    /// Tell the Mac what is typed and unsent here. False when it did not get
    /// there (offline, or a Mac too old to keep drafts) — the words stay on
    /// this phone either way.
    func pushDraft(chatId: String, text: String) async -> Bool {
        (try? await rpc("chat.draft", .object(["chatId": .string(chatId), "text": .string(text)]))) != nil
    }

    /// A copy of a conversation (transcript, agent and model; pinned when it is).
    /// Returns the copy's id once it is in the list, ready to open.
    func duplicateChat(chatId: String) async throws -> String {
        struct R: Decodable { var chatId: String; var workspaceId: String }
        if machine.id == "harness" {
            guard let src = chats.first(where: { $0.id == chatId }) else { throw RpcError(code: "not-found", message: "no such chat") }
            var copy = src
            copy.id = "\(chatId)-copy"
            copy.title = src.title.map { $0 + " (copy)" }
            chats.append(copy)
            return copy.id
        }
        let r = try await rpc("chat.duplicate", .object(["chatId": .string(chatId)]), as: R.self)
        if !chats.contains(where: { $0.id == r.chatId }) {
            let src = chats.first(where: { $0.id == chatId })
            var copy = WireChat(id: r.chatId, workspaceId: r.workspaceId, title: src?.title.map { $0 + " (copy)" },
                                updatedAt: Date().timeIntervalSince1970 * 1000, live: false)
            copy.pinned = src?.pinned ?? false
            chats.append(copy)
        }
        return r.chatId
    }

    func pinChat(chatId: String, pinned: Bool) async throws {
        if machine.id == "harness" {
            chats = chats.map { var c = $0; if c.id == chatId { c.pinned = pinned }; return c }
            return
        }
        _ = try await rpc("chat.pin", .object(["chatId": .string(chatId), "pinned": .bool(pinned)]))
        chats = chats.map { var c = $0; if c.id == chatId { c.pinned = pinned }; return c }
    }

    /// Save the Pinned list's order, top first. Mirrors the Mac's rule — the
    /// list sorts by pinnedAt, newest first — so the order shows at once.
    func reorderPinned(chatIds: [String]) async throws {
        let base = Date().timeIntervalSince1970 * 1000
        let stamps = Dictionary(uniqueKeysWithValues: chatIds.enumerated().map { ($1, base - Double($0)) })
        chats = chats.map { var c = $0; if let t = stamps[c.id] { c.pinnedAt = t }; return c }
        _ = try await rpc("chat.reorderPinned", .object(["chatIds": .array(chatIds.map { .string($0) })]))
    }

    /// Deletes a conversation, or says what stands in the way: changes that were not kept go only with an answer.
    /// A Mac from before that question deletes whatever it is sent, so for it the phone stops here and asks itself.
    func deleteChat(chatId: String, changes: ChangesAnswer) async throws -> ChatDeleteOutcome {
        let chat = chats.first { $0.id == chatId }
        let project = tree.flatMap(\.workspaces).first { $0.id == chat?.workspaceId }
        if changes != .throwAway,
           ChangesQuestion.mustWarn(chat: chat, inBrowserProject: project?.kind == "browser", level: conductorLevel) {
            return .question(.macTooOld)
        }
        let outcome: ChatDeleteOutcome
        #if DEBUG
        if machine.id == "harness" { outcome = harnessDelete(changes) } else { outcome = try await askToDelete(chatId, changes) }
        #else
        outcome = try await askToDelete(chatId, changes)
        #endif
        guard outcome == .deleted else { return outcome }
        chats.removeAll { $0.id == chatId }
        transcripts[chatId] = nil
        OfflineCache.removeTranscript(machine.id, chatId: chatId)
        forgetUnsent(chatId)
        return .deleted
    }

    private func askToDelete(_ chatId: String, _ changes: ChangesAnswer) async throws -> ChatDeleteOutcome {
        let params: JSONValue = .object(["chatId": .string(chatId), "changes": .string(changes.rawValue)])
        guard conductorLevel >= ChangesQuestion.level else {
            _ = try await rpc("chat.delete", params)
            return .deleted
        }
        return ChatDeleteOutcome(try await rpc("chat.delete", params, as: WireChatDelete.self))
    }

    #if DEBUG
    /// `-chatUnkept changes|repos|unreadable|baseGone|clash` with `-sidebarHarness -macConductor 16`: what the stand-in Mac finds.
    private func harnessDelete(_ changes: ChangesAnswer) -> ChatDeleteOutcome {
        let args = ProcessInfo.processInfo.arguments
        guard let found = args.firstIndex(of: "-chatUnkept").map({ args[$0 + 1] }), changes != .throwAway else { return .deleted }
        if changes == .keep {
            return found == "clash"
                ? .notKept("These changes clash with the project as it is now: the same lines were changed there, by other work or by an earlier Keep from this chat. Ask the agent in this chat to resolve it, then keep again. Nothing was changed.")
                : .deleted
        }
        return .question(found == "unreadable" ? .unreadable(why: nil) : found == "baseGone" ? .unreadable(why: "The branch this chat was started from, \"footer\", no longer exists, so the Mac can't tell what is new in the chat or add it to the project.") : .changes(repos: found == "repos" ? ["api", "web"] : []))
    }
    #endif

    /// A new conversation in this project. `root` is the one that lives in the
    /// project folder — the chat the project row opens. Every other chat gets
    /// its own copy of the project on its first message, and the Mac needs to
    /// be told which kind this is: both look identical to it otherwise, and it
    /// used to branch the folder's chat too, which moved the conversation out
    /// from under the project row and left an empty one in its place.
    ///
    /// A chat with no project belongs to the workspace on the phone's screen when it was asked for
    /// (`space`, when the caller read it earlier), which the Mac is told: the Mac may show another
    /// one, and used to file the chat there.
    func createChat(workspaceId: String, root: Bool = false, space: String? = nil, requestId: String? = nil) async throws -> String {
        struct R: Decodable { var chatId: String; var spaceId: String? }
        let space = workspaceId == Self.computerRow ? (space ?? currentSpaceId) : nil
        // One made earlier whose move failed: it is moved now, rather than another made beside it.
        if let space, let left = unmovedChat {
            unmovedChat = nil
            let row = chats.first { $0.id == left }
            if row == nil || (row?.title == nil && (row?.preview ?? "").isEmpty && row?.live == false) {
                do { try await moveNewChat(left, toSpace: space); return left }
                catch let e as RpcError where e.code == "not-found" {} // deleted on the Mac meanwhile
            }
        }
        var params: [String: JSONValue] = ["workspaceId": .string(workspaceId)]
        if root { params["root"] = .bool(true) }
        if let space { params["spaceId"] = .string(space) }
        // Asked again under the same id (its answer was lost), the Mac gives the chat it made. An older one ignores it.
        if let requestId { params["requestId"] = .string(requestId) }
        let r: R
        if machine.id == "harness" { r = R(chatId: "new-" + UUID().uuidString, spaceId: space) }
        else { r = try await rpc("chat.create", .object(params), as: R.self) }
        let id = r.chatId
        // A Mac from before does not say where it put the chat: it is wherever that Mac is, so it is
        // moved. A move that fails is an error, never a chat opened as if it were here.
        if let space, r.spaceId == nil { try await moveNewChat(id, toSpace: space); return id }
        showNewChat(id, workspaceId: workspaceId, space: r.spaceId)
        return id
    }

    private func moveNewChat(_ id: String, toSpace space: String) async throws {
        do { try await moveChat(chatId: id, toSpace: space) }
        catch {
            if (error as? RpcError)?.code != "not-found" { unmovedChat = id }
            throw error
        }
        showNewChat(id, workspaceId: Self.computerRow, space: space)
    }

    /// Show it at once; the Mac's `chats` frame will confirm shortly.
    private func showNewChat(_ id: String, workspaceId: String, space: String?) {
        guard !chats.contains(where: { $0.id == id }) else { return }
        var chat = WireChat(id: id, workspaceId: workspaceId, title: nil, updatedAt: Date().timeIntervalSince1970 * 1000, live: false)
        chat.spaceId = space
        chats.append(chat)
    }
}

// MARK: - The same Wi-Fi

/// What a Connection needs of a direct socket beyond a relay one: the keys its handshake gave.
protocol DirectLink: Transport {
    var keys: DeviceKeys? { get }
}
extension DirectTransport: DirectLink {}

/// Straight to the Mac when both are on one Wi-Fi, the relay otherwise. The Mac says where it
/// listens over the link that is already up (`direct` frame); this phone checks that the address is
/// on its own network, and only then tries, beside the link in use. The move happens once the Mac
/// has welcomed the new link: new frames go there, and the old socket stays only for the answers
/// still owed on it. A direct link that fails is left for the relay at once; a message cut off
/// goes again under the same id and the Mac takes it once.
struct DirectState {
    struct Trying { var gen: Int; var transport: any Transport; var reading: Task<Void, Never>; var limit: Task<Void, Never>
                    var sealer: Sealer?; var opener: Opener? }
    struct Leaving { var gen: Int; var transport: any Transport; var reading: Task<Void, Never>?; var limit: Task<Void, Never>?
                     var opener: Opener; var owed: Set<String> }
    var offer: DirectOffer?
    /// It worked with this offer: the next connection starts there.
    var worked = false
    /// The link in use is direct and its handshake is done.
    var ready = false
    var trying: Trying?
    var leaving: Leaving?
    var failures = 0
    var notBefore = Date.distantPast
    var since: Date?
    var again: Task<Void, Never>?
    var watch: NWPathMonitor?
    var presence: (active: Bool, token: String?)?
}

extension Connection {
    /// On in the app; never in the share sheet, where iOS could not even ask.
    static var directEnabled = false
    /// In use, with no system question over it: iOS asks about the local network at the first try, and
    /// that must not land on top of (or be timed out behind) the one about notifications.
    static var inFront: () -> Bool = { true }
    private static let cacheName = "direct"

    /// `direct` says what this app can do, so the share sheet says it too though it stays on the relay:
    /// it speaks as the same phone, and a hello without it tells the Mac to stop listening for us.
    private var hello: ClientFrame {
        .hello(device: machine.deviceId, token: machine.token, app: "ios/\(Bundle.main.shortVersion)",
               // The share sheet only sends: it has no library to keep fresh.
               caps: ["chats-delta", "direct", "agent-page"] + (sendOnly ? ["send-only"] : ["bulk-delete", "prompts", "mac-asks"]))
    }
    private func directSeal(_ keys: DeviceKeys) -> (Sealer, Opener) {
        (Sealer(key: keys.p2m, aad: aad(machineId: machine.id, direction: .p2m)),
         Opener(key: keys.m2p, aad: aad(machineId: machine.id, direction: .m2p), gapless: true))
    }
    private func makeDirect(_ host: String, _ handler: @escaping @Sendable (RelayTransport.Event) -> Void) -> any Transport {
        _makeDirect?(host, handler) ?? DirectTransport(host: host, port: direct.offer?.port ?? 0, secret: machine.secret,
                                                       machineId: machine.id, handler: handler)
    }

    /// The Mac's address to try now, or nil: not on its network, or it failed a moment ago.
    /// `first`: to open with, before any link is up; only where it has worked.
    private func directHost(first: Bool) -> String? {
        guard Self.directEnabled else { return nil }
        if first, direct.offer == nil, let kept = OfflineCache.load(machine.id, Self.cacheName, as: DirectOffer.self), kept.v == directVersion {
            direct.offer = kept
            direct.worked = true
        }
        guard let offer = direct.offer, !first || direct.worked, Date() >= direct.notBefore else { return nil }
        let near = _near(offer.hosts)
        return near.isEmpty ? nil : near[direct.failures % near.count]
    }

    /// The Mac said where it listens (or that it does not any more).
    private func take(_ offer: DirectOffer) {
        guard Self.directEnabled else { return }
        guard offer.v == directVersion, !offer.hosts.isEmpty, (1...65535).contains(offer.port) else {
            direct.offer = nil
            direct.worked = false
            OfflineCache.save(machine.id, Self.cacheName, nil as DirectOffer?)
            return
        }
        if direct.offer != offer {
            direct.offer = offer
            direct.failures = 0
            direct.notBefore = .distantPast
            if route == .sameWiFi { OfflineCache.save(machine.id, Self.cacheName, offer) }
        }
        tryDirect()
    }

    /// Nothing is being typed out in a chat on screen and no remote control is going on: both
    /// belong to one connection, so the move waits for them. And no message is without its answer: the
    /// next one would go by the new link and could reach the agent first.
    private var calm: Bool {
        if let r = remote?.state, r != .idle { return false }
        if transcripts.values.contains(where: { $0.outbox.contains { $0.status == .sending } }) { return false }
        return !watching.contains { streams[$0]?.active == true || pendingDeltas[$0] != nil }
    }

    /// On the relay, connected, and the Mac may be on this very network: try beside the link in use.
    private func tryDirect() {
        guard route == .relay, state == .connected, wantConnected, direct.trying == nil, direct.leaving == nil,
              direct.offer != nil else { return }
        guard Date() >= direct.notBefore else { return tryDirect(in: direct.notBefore.timeIntervalSinceNow) }
        guard let host = directHost(first: false) else { return }
        guard calm, Self.inFront() else { return tryDirect(in: 2) }
        let gen = newGeneration()
        let (t, reading) = link(gen) { self.makeDirect(host, $0) }
        let wait = _directTimeout
        let limit = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.direct.trying?.gen == gen else { return }
            self.stopTrying()
            self.directFailed(-1)
        }
        direct.trying = .init(gen: gen, transport: t, reading: reading, limit: limit)
        t.connect(relay: "", machineId: machine.id)
    }
    private func tryDirect(in seconds: TimeInterval) {
        guard seconds < 3600 else { return }
        direct.again?.cancel()
        direct.again = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, seconds)))
            guard !Task.isCancelled else { return }
            self?.tryDirect()
        }
    }
    /// The app came to the front, or the network changed: what failed before may work now.
    private func tryDirectAgain() {
        direct.failures = 0
        direct.notBefore = .distantPast
        tryDirect()
    }

    private func handleTrying(_ event: RelayTransport.Event) {
        guard let trying = direct.trying else { return }
        switch event {
        case .opened:
            guard let keys = (trying.transport as? any DirectLink)?.keys else { return }
            guard calm else { stopTrying(); return tryDirect(in: 2) }
            let (s, o) = directSeal(keys)
            direct.trying?.sealer = s
            direct.trying?.opener = o
            guard let json = try? JSONEncoder().encode(hello),
                  let sealed = try? direct.trying?.sealer?.seal(String(decoding: json, as: UTF8.self)) else { return }
            trying.transport.send(sealed)
        case .text(let text):
            guard let plain = direct.trying?.opener?.open(text),
                  let frame = try? JSONDecoder().decode(ServerFrame.self, from: Data(plain.utf8)),
                  case .welcome = frame else { stopTrying(); return directFailed(-1) }
            // A reply began meanwhile: later, on another try.
            guard calm, state == .connected else { stopTrying(); return tryDirect(in: 2) }
            move(welcome: frame)
        case .closed(let code, _):
            stopTrying()
            directFailed(code)
        }
    }

    /// The Mac welcomed the direct link: it is the link now.
    private func move(welcome: ServerFrame) {
        guard let new = direct.trying, let s = new.sealer, let o = new.opener, let old = transport else { return }
        flushEvents()
        new.limit.cancel()
        direct.trying = nil
        // The relay's socket stays only for answers still owed on it.
        direct.leaving = .init(gen: generation, transport: old, reading: eventTask, opener: opener, owed: Set(pending.keys))
        if pending.isEmpty { endLeaving() } else {
            let gen = generation
            direct.leaving?.limit = Task { [weak self] in
                // As long as any request waits for its answer (`rpc`).
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self, self.direct.leaving?.gen == gen else { return }
                self.endLeaving()
            }
        }
        generation = new.gen
        transport = new.transport
        eventTask = new.reading
        (sealer, opener) = (s, o)
        direct.ready = true
        route = .sameWiFi
        for k in transcripts.keys { transcripts[k]?.subscribed = false }
        resubscribing.removeAll()
        apply(welcome, moving: true)
    }

    private func handleLeaving(_ event: RelayTransport.Event) {
        guard case .text(let text) = event else {
            if case .closed = event { endLeaving() }
            return
        }
        // Answers only: everything else is sent on the new link too, from where the chats stood.
        guard !text.hasPrefix("{"), let plain = direct.leaving?.opener.open(text), plain.hasPrefix("{\"t\":\"res\""),
              let frame = try? JSONDecoder().decode(ServerFrame.self, from: Data(plain.utf8)), case .res(let id, _) = frame else { return }
        direct.leaving?.owed.remove(id)
        apply(frame)
        if direct.leaving?.owed.isEmpty == true { endLeaving() }
    }

    private func endLeaving() {
        guard let l = direct.leaving else { return }
        direct.leaving = nil
        l.limit?.cancel()
        l.reading?.cancel()
        l.transport.close()
        for id in l.owed { pending.removeValue(forKey: id)?.resume(throwing: RpcError(code: RpcError.dropped, message: "the link dropped")) }
    }
    private func stopTrying() {
        guard let t = direct.trying else { return }
        direct.trying = nil
        t.limit.cancel()
        t.reading.cancel()
        t.transport.close()
    }

    private func directWorks() {
        direct.since = Date()
        direct.worked = true
        if let offer = direct.offer { OfflineCache.save(machine.id, Self.cacheName, offer) }
    }
    /// Tried and it did not work, or it worked and stopped: longer and longer until the next try,
    /// so a network that keeps its devices apart is asked a few times and then left alone.
    private func directFailed(_ code: Int) {
        direct.worked = false
        OfflineCache.save(machine.id, Self.cacheName, nil as DirectOffer?)
        if let since = direct.since, Date().timeIntervalSince(since) > 60 { direct.failures = 0 }
        direct.since = nil
        direct.failures += 1
        // Not allowed onto the local network: iOS does not ask twice, so neither is it tried again
        // until the app comes back to the front (from Settings, perhaps).
        direct.notBefore = code == DirectTransport.deniedCode ? .distantFuture
            : Date().addingTimeInterval(min(600, _directBackoff * pow(2, Double(min(direct.failures, 10) - 1))))
        tryDirect(in: direct.notBefore.timeIntervalSinceNow)
    }
    /// The direct link in use is no good: the relay, now.
    private func leaveDirect(_ code: Int, _ reason: String) {
        closeTransport()
        direct.ready = false
        route = .relay
        lastError = reason
        directFailed(code)
        guard wantConnected else { state = .idle; return }
        state = .connecting
        attempt = 0
        reconnectTask?.cancel()
        open(viaRelay: true)
    }

    private func watchNetwork() {
        guard Self.directEnabled, direct.watch == nil, _makeDirect == nil else { return }
        let m = NWPathMonitor()
        direct.watch = m
        let first = OSAllocatedUnfairLock(initialState: true)
        m.pathUpdateHandler = { [weak self] _ in
            if first.withLock({ let was = $0; $0 = false; return was }) { return }
            Task { @MainActor [weak self] in self?.tryDirectAgain() }
        }
        m.start(queue: DispatchQueue(label: "direct-watch"))
    }
    private func stopDirect() {
        direct.again?.cancel()
        direct.watch?.cancel()
        direct.watch = nil
        direct.ready = false
        route = .relay
    }
}

// MARK: - Projects, files, board, routines, browser, search

extension Connection {
    /// Re-read the sidebar (after a checkout, say); `tree` updates in place.
    func refreshTree() async {
        if let t: [WireGroup] = try? await rpc("tree.list", as: [WireGroup].self) { tree = t; OfflineCache.save(machine.id, "tree", t) }
    }

    func searchChats(_ query: String) async throws -> [WireSearchHit] {
        if machine.id == "harness" {
            let words = query.lowercased().split(separator: " ")
            let said = ["The login page lost its session after the deploy, so I signed in again and it held.",
                        "Checked the header at 390 px: nothing overlaps now, light and dark."]
            return zip(visibleChats.filter { $0.conductor == nil }, said).enumerated().compactMap { n, pair in
                guard words.allSatisfy({ pair.1.lowercased().contains($0) }) else { return nil }
                return WireSearchHit(chatId: pair.0.id, workspaceId: pair.0.workspaceId, title: pair.0.title,
                                     ts: pair.0.updatedAt - Double(n) * 3_600_000, role: "assistant", snippet: pair.1)
            }
        }
        return try await rpc("chat.search", .object(["query": .string(query), "limit": .number(40)]), as: [WireSearchHit].self)
    }

    /// `chatId` matters on a git project: a conversation with its own worktree
    /// writes there and nowhere else, so asking for the project's files would
    /// show main and none of what the agent just made.
    func listFiles(workspaceId: String, chatId: String? = nil) async throws -> WireFileList {
        if machine.id == "harness" { return WireFileList(root: "/harness", files: [Self.harnessFile]) }
        return try await rpc("files.list", fileParams(workspaceId, chatId), as: WireFileList.self)
    }

    func readFile(workspaceId: String, path: String, chatId: String? = nil) async throws -> WireFileContent {
        // One small file, so the viewer and its Save can be driven without a Mac.
        if machine.id == "harness" {
            if path.hasSuffix(".png") {
                let png = Self.harnessPicture(tall: path.hasSuffix("full-page.png"))
                return .image(path: path, size: png.count, mediaType: "image/png", data: png.base64EncodedString())
            }
            if path.hasSuffix(".pdf"), let d = Self.harnessPDF(path) {
                return .pdf(path: path, size: d.count, chunks: max(1, (d.count + 479_999) / 480_000))
            }
            return .text(path: path, size: Self.harnessFileText.utf8.count, text: Self.harnessFileText, truncated: false)
        }
        let p = fileParams(workspaceId, chatId, extra: ["path": .string(path)])
        return try await rpc("files.read", p, as: WireFileContent.self)
    }

    /// Three Claude accounts and a Codex login, one of them nearly out.
    static func harnessAccounts(current: String?) -> WireAccounts {
        let soon = (Date.now.timeIntervalSince1970 + 2 * 3600) * 1000
        func usage(_ a: Int, _ b: Int) -> WireAccount.Usage {
            .init(windows: [.init(label: "5-hour", percent: a, resetsAt: soon),
                            .init(label: "Weekly", percent: b, resetsAt: soon + 3 * 86_400_000)],
                  at: Date.now.timeIntervalSince1970 * 1000)
        }
        func account(_ id: String, _ provider: String, _ name: String, _ kind: String, _ detail: String,
                     _ u: WireAccount.Usage?) -> WireAccount {
            .init(id: id, provider: provider, name: name, kind: kind, detail: detail,
                  limitedUntil: nil, needsAuth: nil, usage: u)
        }
        return WireAccounts(
            claude: [account("claude:login", "claude", "Your Claude login", "login", "you@example.com · Max plan",
                             { var u = usage(13, 99)
                               u.windows.append(.init(label: "Weekly Fable", percent: 100, resetsAt: soon + 86_400_000, model: "fable"))
                               return u }()),
                     account("a0", "claude", "studio@", "token", "Token", usage(100, 99)),
                     account("a1", "claude", "campaigns@", "token", "Token", usage(41, 22)),
                     account("a2", "claude", "admin@", "token", "Token", usage(0, 7))],
            codex: [account("codex:login", "codex", "Your Codex login", "login", "ChatGPT", usage(27, 14))],
            antigravity: [],
            current: current ?? "claude:login")
    }

    static let harnessFile = "notes.md"
    /// Made-up PDFs for the card and viewer: `ok.pdf` (3 pages), `big.pdf`
    /// (200 pages, padded past 20 MB), `fake.pdf` (text named .pdf) and
    /// `missing.pdf` (not there). Cached: the 20 MB one takes a moment to make.
    nonisolated(unsafe) private static var harnessPDFs: [String: Data] = [:]
    static func harnessPDF(_ path: String) -> Data? {
        let name = (path as NSString).lastPathComponent
        if let d = harnessPDFs[name] { return d }
        let pages: Int
        switch name {
        case "ok.pdf": pages = 3
        case "big.pdf": pages = 200
        default: return nil
        }
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        var data = r.pdfData { ctx in
            for i in 1...pages {
                ctx.beginPage()
                UIColor(red: 0.95, green: 0.97, blue: 1, alpha: 1).setFill()
                UIRectFill(CGRect(x: 0, y: 0, width: 612, height: 120))
                ("Quarterly report" as NSString).draw(at: CGPoint(x: 48, y: 40),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 30)])
                ("Page \(i) of \(pages)" as NSString).draw(at: CGPoint(x: 48, y: 160),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
                ("Search me: needle-\(i)" as NSString).draw(at: CGPoint(x: 48, y: 200),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }
        if name == "big.pdf" {
            // Junk after %%EOF keeps it a valid PDF but makes it 22 MB.
            data.append(Data(repeating: 0x20, count: 22_000_000))
        }
        harnessPDFs[name] = data
        return data
    }

    static func harnessPDFInfo(_ path: String) throws -> WirePdfInfo {
        let name = (path as NSString).lastPathComponent
        if name == "fake.pdf" { return WirePdfInfo(path: path, size: 15, state: .invalid, pages: nil, mtime: 1, thumb: nil) }
        guard let d = harnessPDF(path), let doc = PDFDocument(data: d), let page = doc.page(at: 0) else {
            throw RpcError(code: "not-found", message: "that file is not there")
        }
        let img = page.thumbnail(of: CGSize(width: 300, height: 400), for: .mediaBox)
        return WirePdfInfo(path: path, size: d.count, state: .ok, pages: doc.pageCount, mtime: 1,
                           thumb: img.jpegData(compressionQuality: 0.8)?.base64EncodedString())
    }

    static let harnessFileText = "# Notes\n\nThe headline holds at two lines down to 320pt.\n"

    /// Send a file to the Mac for the agent, in relay-sized slices. Returns the
    /// absolute path the Mac wrote — which travels to the agent as text, the
    /// same way the desktop hands over its own attachments.
    /// `frames` are stills the Mac pulled from a video when it has ffmpeg.
    func uploadFile(name: String, data: Data,
                    progress: @MainActor (Double) -> Void = { _ in }) async throws -> (path: String, frames: [String]) {
        struct UploadResult: Decodable { var path: String?; var frames: [String]? }
        let chunkSize = 480_000
        let chunks = max(1, (data.count + chunkSize - 1) / chunkSize)
        guard chunks <= 64 else { throw RpcError(code: "bad-params", message: "That file is too big to send (25 MB is the ceiling).") }
        let id = UUID().uuidString
        var done: UploadResult?
        var last = Date.distantPast
        for i in 0..<chunks {
            let slice = data[(i * chunkSize)..<min(data.count, (i + 1) * chunkSize)]
            let b64 = Data(slice).base64EncodedString()
            let r = try await uploadSlice(["uploadId": .string(id), "name": .string(name),
                                           "index": .number(Double(i)), "chunks": .number(Double(chunks)),
                                           "data": .string(b64)],
                                          wireBytes: b64.utf8.count * 4 / 3, since: &last, as: UploadResult.self)
            if r.path != nil { done = r }
            progress(Double(i + 1) / Double(chunks))
        }
        guard let path = done?.path else { throw RpcError(code: "internal", message: "The Mac never finished assembling the file.") }
        return (path, done?.frames ?? [])
    }

    /// One slice of an upload, paced and retried. The relay lets a Mac move 2 MB a
    /// second in both directions and silently drops a frame beyond that, which
    /// surfaced as "Couldn't send — the link dropped" half way through a
    /// 10 MB video. So slices go out no faster than ~1 MB/s of wire bytes (room
    /// left for the Mac's mirrors), and
    /// a slice that times out or meets a dropped link is sent again (the Mac
    /// keeps slices by index, so a repeat is harmless).
    private func uploadSlice<T: Decodable>(_ params: [String: JSONValue], wireBytes: Int, since last: inout Date, as type: T.Type) async throws -> T {
        let minGap = Double(wireBytes) / 1_000_000
        let wait = minGap - Date().timeIntervalSince(last)
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        var attempt = 0
        while true {
            last = Date()
            do {
                return try await rpc("chat.upload", .object(params), as: type)
            } catch let e as RpcError where [RpcError.dropped, "timeout", "closed", "unavailable"].contains(e.code) && attempt < 4 {
                attempt += 1
                // Let the relay's bucket refill, and the link come back if it fell.
                try await Task.sleep(for: .seconds(2 * Double(attempt)))
                _ = await waitUntilConnected(timeout: 20)
            }
        }
    }

    func backgroundTasks(chatId: String) async throws -> [WireBackgroundTask] {
        try await rpc("background.list", .object(["chatId": .string(chatId)]), as: [WireBackgroundTask].self)
    }

    func stopBackgroundTask(chatId: String, toolUseId: String) async throws {
        _ = try await rpc("background.stop", .object(["chatId": .string(chatId), "toolUseId": .string(toolUseId)]))
    }

    /// The Mac's thumbnail for one picture on a message this phone did not send.
    /// The bytes of an attachment never enter the event log, so a message from
    /// the Mac (or one whose local cache was reclaimed) has to ask for them.
    func chatImage(messageId: String, index: Int) async throws -> WireImage {
        try await rpc("chat.image",
                      .object(["messageId": .string(messageId), "index": .number(Double(index))]),
                      as: WireImage.self)
    }

    /// A manual override if one was set on the Mac, else whatever's detected
    /// in the project's own folder — same detection desktop's sidebar uses.
    /// The Mac takes a project icon from the phone (`project.setLook`, Conductor level 13).
    var canSetProjectIcon: Bool { machine.id == "harness" || conductorLevel >= 13 }

    /// A project's icon: a PNG data URI, nil = back to the folder's own, or `undo` the last change.
    func setProjectIcon(workspaceId: String, dataUri: String?, undo: Bool = false) async throws {
        if machine.id == "harness" {
            harnessIcons[workspaceId] = undo ? nil : dataUri
            let rev = String(UUID().uuidString.prefix(8))
            tree = tree.map { g in var g = g; g.workspaces = g.workspaces.map { var w = $0; if w.id == workspaceId { w.iconRev = rev }; return w }; return g }
            return
        }
        var p: [String: JSONValue] = ["id": .string(workspaceId)]
        if undo { p["undo"] = .bool(true) } else { p["icon"] = dataUri.map(JSONValue.string) ?? .null }
        applyTree(try await rpc("project.setLook", .object(p), as: TreeResult.self))
    }

    func projectIcon(workspaceId: String, path: String) async throws -> ProjectIconResult? {
        if machine.id == "harness", let d = harnessIcons[workspaceId] { return .image(dataUri: d) }
        return try await rpc("project.icon",
                      .object(["workspaceId": .string(workspaceId), "path": .string(path)]),
                      as: ProjectIconResult?.self)
    }

    /// A PDF's page count, size and first page, for its card in the chat.
    func pdfInfo(workspaceId: String, path: String, chatId: String? = nil) async throws -> WirePdfInfo {
        #if DEBUG
        if machine.id == "harness" { return try Self.harnessPDFInfo(path) }
        #endif
        let p = fileParams(workspaceId, chatId, extra: ["path": .string(path)])
        return try await rpc("files.pdfinfo", p, as: WirePdfInfo.self)
    }

    /// One slice of a file's bytes. `files.read` says how many there are.
    func readFileChunk(workspaceId: String, path: String, index: Int, chatId: String? = nil) async throws -> WireFileChunk {
        if machine.id == "harness" {
            if let d = Self.harnessPDF(path) {
                let n = max(1, (d.count + 479_999) / 480_000)
                return WireFileChunk(path: path, index: index, chunks: n,
                                     data: d[(index * 480_000)..<min(d.count, (index + 1) * 480_000)].base64EncodedString())
            }
            return WireFileChunk(path: path, index: 0, chunks: 1,
                                 data: Data(Self.harnessFileText.utf8).base64EncodedString())
        }
        let p = fileParams(workspaceId, chatId,
                           extra: ["path": .string(path), "index": .number(Double(index))])
        return try await rpc("files.chunk", p, as: WireFileChunk.self)
    }

    private func fileParams(_ workspaceId: String, _ chatId: String?,
                            extra: [String: JSONValue] = [:]) -> JSONValue {
        var o: [String: JSONValue] = ["workspaceId": .string(workspaceId)]
        if let chatId { o["chatId"] = .string(chatId) }
        for (k, v) in extra { o[k] = v }
        return .object(o)
    }

    /// Every copy of a project: the folder itself and each branch cut from it,
    /// with the conversation in each. The Mac's sidebar is a row per one of
    /// these, and asks git rather than trusting what it recorded.
    func worktrees(workspaceId: String) async throws -> [WireWorktree] {
        try await rpc("worktrees.list", .object(["workspaceId": .string(workspaceId)]), as: [WireWorktree].self)
    }

    func branches(workspaceId: String) async throws -> [WireBranch] {
        try await rpc("git.branches", .object(["workspaceId": .string(workspaceId)]), as: [WireBranch].self)
    }

    func checkout(workspaceId: String, branch: String) async throws {
        _ = try await rpc("git.checkout", .object(["workspaceId": .string(workspaceId), "branch": .string(branch)]))
        await refreshTree()
    }

    func listCards(workspaceId: String) async throws -> [WireCard] {
        try await rpc("board.list", .object(["workspaceId": .string(workspaceId)]), as: [WireCard].self)
    }

    func addCard(workspaceId: String, title: String, body: String, status: CardStatus) async throws -> WireCard {
        try await rpc("board.add", .object(["workspaceId": .string(workspaceId), "title": .string(title), "body": .string(body), "status": .string(status.rawValue)]), as: WireCard.self)
    }

    func updateCard(id: String, title: String? = nil, body: String? = nil, status: CardStatus? = nil) async throws -> WireCard {
        var p: [String: JSONValue] = ["id": .string(id)]
        if let title { p["title"] = .string(title) }
        if let body { p["body"] = .string(body) }
        if let status { p["status"] = .string(status.rawValue) }
        return try await rpc("board.update", .object(p), as: WireCard.self)
    }

    func moveCard(id: String, to status: CardStatus) async throws -> WireCard {
        try await rpc("board.move", .object(["id": .string(id), "status": .string(status.rawValue), "beforeId": .null]), as: WireCard.self)
    }

    // MARK: Conductor

    /// A project's Conductor: its sessions and how Main routes. Throws when the project has none
    /// (or the Mac is too old to know of it).
    func conductorState(workspaceId: String) async throws -> WireConductorState {
        if machine.id == "harness" {
            var st = try await harnessConductorState(workspaceId: workspaceId)
            #if DEBUG
            st = harnessBeside(st)
            HarnessApprovals.addFeed(&st)
            #endif
            let groups = (harnessGroups[workspaceId] ?? []).filter { g in g.members.contains { m in st.sessions.contains { $0.chatId == m } } }
            st.groups = groups
            st.selfAnswer = harnessSelfAnswer[workspaceId] ?? false
            noteAnswers(workspaceId, st.selfAnswer)
            noteAskCards(st.sessions)
            return st
        }
        var state = try await rpc("conductor.get", .object(["workspaceId": .string(workspaceId), "decisions": .number(Double(WireDecisions.version))]), as: WireConductorState.self)
        state.sessions = state.sessions.map { $0.normalized() }.filter { !bulkDelete.hiddenIds.contains($0.chatId) }
        state.decisions?.open.removeAll { bulkDelete.hiddenIds.contains($0.chatId) }
        noteAnswers(workspaceId, state.selfAnswer)
        noteAskCards(state.sessions)
        return state
    }

    private func noteAnswers(_ workspaceId: String, _ on: Bool?) {
        guard let on, conductorAnswers[workspaceId] != on else { return }
        conductorAnswers[workspaceId] = on
    }

    /// The Mac answers this Conductor's Answers switch (level 14).
    var conductorAnswersSupported: Bool { machine.id == "harness" || conductorLevel >= 14 }

    /// Read one Conductor's Answers (Off / Obvious) without its whole state: Settings' list.
    @discardableResult
    func conductorSelfAnswer(workspaceId: String) async -> Bool? {
        if machine.id == "harness" {
            let on = harnessSelfAnswer[workspaceId] ?? false
            noteAnswers(workspaceId, on)
            return on
        }
        guard conductorLevel >= 14 else { return nil }
        struct R: Decodable { var on: Bool }
        guard let r = try? await rpc("conductor.selfAnswer", .object(["workspaceId": .string(workspaceId)]), as: R.self) else { return nil }
        noteAnswers(workspaceId, r.on)
        return r.on
    }

    /// Set one Conductor's Answers: the same value as the Mac's pill beside Routing, so the Mac follows at once.
    /// Shows the new value straight away and goes back to what the Mac says if it refuses.
    func conductorSetSelfAnswer(workspaceId: String, on: Bool) async {
        let was = conductorAnswers[workspaceId]
        conductorAnswers[workspaceId] = on
        if machine.id == "harness" { harnessSelfAnswer[workspaceId] = on; return }
        struct R: Decodable { var on: Bool }
        do {
            let r = try await rpc("conductor.selfAnswer", .object(["workspaceId": .string(workspaceId), "on": .bool(on)]), as: R.self)
            conductorAnswers[workspaceId] = r.on
        } catch {
            conductorAnswers[workspaceId] = was
        }
    }

    /// A real harness agent after the person's moves: an answered question makes it work, and the entries in the
    /// file `CONDUCTOR_MOVE_FILE` (comma separated, written while the app runs: `id` reads as finished, `id:waiting`
    /// / `id:ready` / `id:working`… as that state) so the list's glide between sections can be seen on real-shaped data.
    private func harnessMoved(_ s: WireConductorSession) -> WireConductorSession {
        var s = s
        if harnessConductorSent[s.chatId] != nil { s.ask = nil; if s.approval == nil { s.status = "working"; s.state = "working" } }
        if let f = ProcessInfo.processInfo.environment["CONDUCTOR_MOVE_FILE"], let text = try? String(contentsOfFile: f, encoding: .utf8) {
            for entry in text.split(separator: ",") {
                let parts = entry.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard parts.first == s.chatId else { continue }
                let to = parts.count > 1 ? parts[1] : "done"
                s.status = to == "working" ? "working" : "idle"
                s.state = to
                if to == "working" { s.ask = nil }  // an answered ask: the agent carries on
            }
        }
        return s
    }

    private func harnessConductorState(workspaceId: String) async throws -> WireConductorState {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-paletteScope") {
            let own = chats.filter { $0.workspaceId == workspaceId }
            return WireConductorState(chatId: own.first { $0.isConductorMain }?.id ?? "",
                routing: "confirm", sessions: own.filter { $0.conductor == "session" }.map {
                    WireConductorSession(chatId: $0.id, title: $0.title ?? "Agent", ticket: $0.ticket,
                                         summary: "", status: "idle", updatedAt: $0.updatedAt)
                })
        }
        #endif
        #if DEBUG
        if TapWatch.on { return WireConductorState(chatId: "cm", routing: "confirm", sessions: TapWatch.sessions) }
        #endif
        // `CONDUCTOR_STATES`: a JSON file of real agents per harness project ({"w-site": [...], "w-api": [...]}),
        // taken read-only from a Mac's store, so the page can be checked against real titles, counts and states.
        if let real = Self.harnessRealAgents?[workspaceId] {
            // `CONDUCTOR_CLEANUP_DAYS` / `CONDUCTOR_CLEANUP_ASKS`: the Mac's "delete closed agents after" setting.
            let env = ProcessInfo.processInfo.environment
            return WireConductorState(chatId: Self.harnessMainChat(workspaceId), routing: "confirm",
                                      sessions: real.map { harnessMoved($0).normalized() },
                                      cleanupDays: env["CONDUCTOR_CLEANUP_DAYS"].flatMap { Int($0) },
                                      cleanupAsks: env["CONDUCTOR_CLEANUP_ASKS"] == "1" ? true : nil)
        }
        // The second project has its own, different agents: switching Conductor must show them, not the first's.
        if workspaceId == "w-api" {
            return WireConductorState(chatId: "cm-api", routing: "auto", sessions: Self.harnessApiAgents.map { $0.normalized() },
                                      autoAllow: harnessAutoAllow[workspaceId] ?? WireAutoAllow(on: false, keep: false))
        }
        // `-realShape`: each project owns its own agents (every agent belongs to exactly one project), as on a real Mac.
        var pool = Self.harnessAgents
        var mainChat = "cm"
        if ProcessInfo.processInfo.arguments.contains("-realShape"), let at = Self.realShapeOwners.firstIndex(where: { $0.id == workspaceId }) {
            pool = pool.enumerated().filter { $0.offset % Self.realShapeOwners.count == at }.map(\.element)
            mainChat = "m-" + workspaceId
        }
        let sessions = pool.map { s in
            var s = s
            if harnessConductorSent[s.chatId] != nil { s.ask = nil; if s.approval == nil { s.status = "working" } }
            s = harnessAgentEdit(s)
            #if DEBUG
            s = HarnessApprovals.asks(s)
            #endif
            return s.normalized()
        }
        #if DEBUG
        // `-conductorChurn`: what a busy real Conductor does between two loads: summaries grow and shrink
        // (cards change height) and agents change state (cards change place).
        if ProcessInfo.processInfo.arguments.contains("-conductorChurn") {
            harnessChurn += 1
            let n = harnessChurn
            var churned = sessions
            for i in churned.indices where churned[i].status != "closed" {
                let words = (n + i) % 3 == 0 ? "Short." : String(repeating: "Checked the build and the screenshots again. ", count: 1 + (n + i) % 4)
                churned[i].summary = words
                if let p = churned[i].progress { churned[i].progress = WireProgress(pct: min(100, p.pct + n * 3), approx: p.approx, source: p.source, detail: p.detail) }
                if i % 4 == n % 4, churned[i].approval == nil, churned[i].ask == nil {
                    churned[i].status = churned[i].status == "working" ? "idle" : "working"
                    churned[i].state = churned[i].status == "working" ? "working" : "waiting"
                }
            }
            return WireConductorState(chatId: "cm", routing: "confirm", sessions: churned,
                                      autoAllow: harnessAutoAllow[workspaceId] ?? WireAutoAllow(on: false, keep: false))
        }
        #endif
        return WireConductorState(chatId: mainChat, routing: "confirm", sessions: sessions,
                                  autoAllow: harnessAutoAllow[workspaceId] ?? WireAutoAllow(on: false, keep: false))
    }

    /// The Mac answers `conductor.group` (its Conductor level 11 and up).
    var conductorGroupsSupported: Bool { machine.id == "harness" || conductorLevel >= 11 }

    /// The person's change to the list's custom groups: `create` (name, members), `add` (id, members),
    /// `remove` (members), `rename` (id, name), `delete` (id). The Mac answers with the groups after it.
    func conductorGroup(workspaceId: String, action: [String: JSONValue]) async throws {
        if machine.id == "harness" {
            harnessGroups[workspaceId] = harnessApply(harnessGroups[workspaceId] ?? [], action)
            return
        }
        _ = try await rpc("conductor.group", .object(["workspaceId": .string(workspaceId), "action": .object(action)]))
    }

    /// The Mac's `applyGroupAction` for a person, enough for the harness.
    private func harnessApply(_ groups: [WireAgentGroup], _ a: [String: JSONValue]) -> [WireAgentGroup] {
        func str(_ k: String) -> String? { if case .string(let v)? = a[k] { return v }; return nil }
        func list(_ k: String) -> [String] { if case .array(let v)? = a[k] { return v.compactMap { if case .string(let s) = $0 { return s }; return nil } }; return [] }
        var g = groups
        let members = list("members")
        func without(_ ids: [String]) { g = g.map { var x = $0; x.members.removeAll { ids.contains($0) }; return x } }
        switch str("kind") {
        case "create":
            guard let name = str("name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return groups }
            without(members)
            if let i = g.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) { g[i].members += members }
            else { g.append(WireAgentGroup(id: UUID().uuidString.prefix(8).lowercased(), name: String(name.prefix(32)), by: "person", at: Date().timeIntervalSince1970 * 1000, members: members)) }
        case "add":
            without(members)
            if let i = g.firstIndex(where: { $0.id == str("id") }) { g[i].members += members }
        case "remove": without(members)
        case "rename":
            if let i = g.firstIndex(where: { $0.id == str("id") }), let n = str("name"), !n.isEmpty { g[i].name = String(n.prefix(32)) }
        case "delete": g.removeAll { $0.id == str("id") }
        default: break
        }
        return g.filter { !$0.members.isEmpty }
    }

    /// What the Mac's Conductor answers: 0 from a Mac from before, 2 with overview and images.
    var conductorLevel: Int { ConductorGate.support(info)?.level ?? 0 }

    /// Every project's Conductor row. A Mac that answers it gives agent counts and who needs you;
    /// an older one is read from its chat list (Main chats and their open sessions, no "needs you").
    func conductorOverview() async -> [WireConductorOverview] {
        inCurrentSpace(await conductorOverviewAll())
    }

    /// Only the Conductors of projects in the workspace on screen (the Mac answers for every workspace).
    /// Nothing is hidden when the Mac has no workspaces.
    func inCurrentSpace(_ rows: [WireConductorOverview]) -> [WireConductorOverview] {
        guard currentSpaceId != nil || !archivedProjects.isEmpty else { return rows }
        let mine = Set(visibleTree.flatMap(\.workspaces).map(\.id))
        return rows.filter { mine.contains($0.workspaceId) }
    }

    func conductorOverviewAll() async -> [WireConductorOverview] {
        if machine.id == "harness" {
            // A harness Mac has a Conductor project only when asked for one (-withConductor), or once one was started.
            guard ProcessInfo.processInfo.arguments.contains("-withConductor") else { return conductorRowsFromChats(allSpaces: true) }
            if ProcessInfo.processInfo.arguments.contains("-realShape") {
                var out: [WireConductorOverview] = []
                for o in Self.realShapeOwners where harnessRemoved[o.id] == nil {
                    let open = ((try? await harnessConductorState(workspaceId: o.id))?.sessions ?? []).filter { $0.status != "closed" && $0.state != "closed" }
                    let st = open.map { $0.status == "needs-you" || $0.status == "working" ? $0.status : ($0.state ?? "idle") }
                    let n = { (k: String) in st.filter { $0 == k }.count }
                    var r = WireConductorOverview(workspaceId: o.id, name: o.name, mainChatId: "m-" + o.id, total: open.count,
                                                  needsYou: n("needs-you"), working: n("working"))
                    r.waiting = n("waiting"); r.later = n("later"); r.ready = n("ready"); r.idle = n("idle"); r.done = n("done")
                    r.agents = open.map { WireOverviewAgent(chatId: $0.chatId, title: $0.title, ticket: $0.ticket, key: $0.key, state: $0.status == "needs-you" || $0.status == "working" ? $0.status : ($0.state ?? "idle"), icon: $0.icon) }
                    out.append(r)
                }
                return out
            }
            let many = ProcessInfo.processInfo.arguments.contains("-conductorMany")
            if ProcessInfo.processInfo.arguments.contains("-conductorNone") { return [WireConductorOverview(workspaceId: "w-site", name: "landing-page", mainChatId: "cm", total: 0, needsYou: 0, working: 0)] }
            var rows = [WireConductorOverview(workspaceId: "w-site", name: "landing-page", mainChatId: "cm", total: many ? 18 : 8, needsYou: 2, working: many ? 3 : 2, waiting: many ? 4 : 2, idle: 0, done: many ? 9 : 2),
                        WireConductorOverview(workspaceId: "w-api", name: "api", mainChatId: "cm-api", total: 2, needsYou: 0, working: 1)]
                .filter { harnessRemoved[$0.workspaceId] == nil }
            rows += Self.harnessMoreProjects.filter { harnessRemoved[$0] == nil }.map {
                WireConductorOverview(workspaceId: $0, name: Self.harnessProjectName($0), mainChatId: Self.harnessMainChat($0), total: 0, needsYou: 0, working: 0)
            }
            // `-conductorOneNeeds`: one decision waits, not two.
            if ProcessInfo.processInfo.arguments.contains("-conductorOneNeeds"), !rows.isEmpty { rows[0].needsYou = 1 }
            // The row's stack of agent cards, as the Mac sends it; with real agents (CONDUCTOR_STATES) the counts too.
            for i in rows.indices {
                let open = ((try? await harnessConductorState(workspaceId: rows[i].workspaceId))?.sessions ?? [])
                    .filter { $0.status != "closed" && $0.state != "closed" }
                let agents = open.map { a in
                    let state = a.status == "needs-you" || a.status == "working" ? a.status : (a.state ?? "idle")
                    return (WireOverviewAgent(chatId: a.chatId, title: a.title, ticket: a.ticket, key: a.key, state: state, icon: a.icon), a.updatedAt)
                }
                let order = ["needs-you", "working", "later", "waiting", "ready", "done", "idle"]
                let rank = { (s: String) in order.firstIndex(of: s) ?? order.count }
                rows[i].agents = Array(agents.sorted { (rank($0.0.state), -$0.1) < (rank($1.0.state), -$1.1) }.map(\.0).prefix(24))
                if Self.harnessRealAgents?[rows[i].workspaceId] != nil {
                    let n = { (k: String) in agents.filter { $0.0.state == k }.count }
                    rows[i].total = agents.count; rows[i].needsYou = n("needs-you"); rows[i].working = n("working")
                    rows[i].waiting = n("waiting"); rows[i].later = n("later"); rows[i].ready = n("ready")
                    rows[i].idle = n("idle"); rows[i].done = n("done")
                }
            }
            #if DEBUG
            if Self.stormOn { rows[0].total = 64; rows[0].needsYou = 3; rows[0].working = 40; rows[0].idle = 15; rows[0].done = 0 }
            #endif
            return rows
        }
        return await askOverview() ?? conductorRowsFromChats(allSpaces: true)
    }

    /// nil from an older Mac, and when it did not answer.
    private func askOverview() async -> [WireConductorOverview]? {
        guard conductorLevel >= 2 else { return nil }
        struct R: Decodable { var projects: [WireConductorOverview] }
        return (try? await rpc("conductor.overview", as: R.self))?.projects
    }

    /// The rows read from the chat list alone: what the phone knows without asking (and while the Mac is away).
    func conductorRowsFromChats(allSpaces: Bool = false) -> [WireConductorOverview] {
        let names = Dictionary((allSpaces ? tree : visibleTree).flatMap(\.workspaces).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let knownChats = (allSpaces ? chats : visibleChats).filter { names[$0.workspaceId] != nil }
        return ConductorGate.rows(fromChats: knownChats, names: names)
    }

    /// A picture an agent sent, as the Mac's phone-sized JPEG; nil when this Mac cannot give it.
    func conductorImage(workspaceId: String, chatId: String, path: String) async -> Data? {
        if machine.id == "harness" { return Self.harnessPicture(path) }
        guard conductorLevel >= 2 else { return nil }
        if let hit = AgentImageCache.shared.get(path) { return hit }
        guard let file = try? await rpc("conductor.image", .object(["workspaceId": .string(workspaceId), "chatId": .string(chatId), "path": .string(path)]), as: WireFileContent.self),
              case let .image(_, _, _, b64) = file, let data = Data(base64Encoded: b64) else { return nil }
        AgentImageCache.shared.set(path, data)
        return data
    }

    // MARK: One question wherever it shows (AskLink, `conductor: 6`)

    /// What each copy of these questions shows, as the Mac knows it; nil from a Mac before it.
    func askViews(chatId: String, asks: [AskLink.Ask]) async -> [AskLink.View]? {
        guard conductorLevel >= 6, !asks.isEmpty, machine.id != "harness" else { return nil }
        struct R: Decodable { var views: [AskLink.View] }
        let list = JSONValue.array(asks.map { AskLink.request(chatId: chatId, at: $0.at, choices: $0.choices, open: $0.open) })
        return try? await rpc("asks.views", .object(["asks": list]), as: R.self).views
    }

    /// Answer a question through the Mac, which claims it first. "agent": the Mac sent it to the
    /// agent (a relayed copy in Main's chat); "self": send it into this chat as before; nil from a
    /// Mac before it (send as before). Throws RpcError `gone` when any copy was answered already.
    ///
    /// `deliver`: answered from a notification's button (Shared/AskActions.swift), with no chat open
    /// to send it in: the Mac sends it to the agent itself. Only a Mac that put the question in its
    /// push is asked this, so a Mac from before never sees it. The level is not checked then: the
    /// app may not have heard the Mac's hello yet when iOS wakes it for a button.
    func askAnswer(chatId: String, at: Double?, choices: AskChoices, text: String, deliver: Bool = false, open: Bool = false) async throws -> String? {
        if machine.id == "harness" {
            try await Self.harnessAskMac()
            #if DEBUG
            HarnessApprovals.over.insert(chatId)
            #endif
            return nil
        }
        guard deliver || conductorLevel >= 6 else { return nil }
        // No route: the Mac did something else with it (it opened a sign-in window) and has it.
        struct R: Decodable { var route: String? }
        guard case var .object(o) = AskLink.request(chatId: chatId, at: at, choices: choices, open: open) else { return nil }
        o["text"] = .string(text)
        if deliver { o["deliver"] = .bool(true) }
        return try await rpc("asks.answer", .object(o), as: R.self).route ?? "agent"
    }

    private static var harnessRefused = false
    /// `-askMac slow | timeout | fail`: the harness's Mac never answers, the 30 s are up, or it refuses
    /// the first one and is slow about the next.
    static func harnessAskMac() async throws {
        switch UserDefaults.standard.string(forKey: "askMac") {
        case "slow": try await Task.sleep(for: .seconds(600))
        case "timeout": throw RpcError(code: "timeout", message: "the Mac did not answer")
        case "fail":
            if harnessRefused { try await Task.sleep(for: .seconds(600)) }
            harnessRefused = true
            try await Task.sleep(for: .seconds(1))
            throw RpcError(code: "unavailable", message: "the agent could not be reached")
        default: break
        }
    }

    // MARK: Dictation cleanup (`conductor: 8`)

    /// What the phone heard, tidied by the Mac's Claude Haiku (fillers out, corrections applied,
    /// punctuation, lists, the names spelled as `words` spell them). Text only, never audio.
    /// nil when the Mac cannot (a Mac before level 8, no link, no answer) or changed nothing:
    /// the words stay as heard.
    ///
    /// Apple's models on the phone come around it (Intelligence/PhoneModel.swift): Private Cloud
    /// Compute first when this build may use it (no Mac round trip, works while the Mac sleeps),
    /// then the Mac, then the phone's on-device model when no Mac can answer at all.
    func dictationCleanup(raw: String, words: [String], before: String, context: String) async -> String? {
        if machine.id == "harness" { return Self.harnessTidy(raw) }
        guard !raw.isEmpty else { return nil }
        let prompt = DictationTidy.prompt(raw: raw, words: words, before: before, context: context)
        if let a = await PhoneModel.shared.respond(prompt, instructions: DictationTidy.instructions, preferPCC: true,
                                                   pccOnly: true, maxTokens: 1024, timeout: .milliseconds(2500)),
           let t = DictationTidy.cleaned(raw: raw, answer: a.text) {
            return t == raw ? nil : t
        }
        struct R: Decodable { var text: String; var cleaned: Bool }
        if conductorLevel >= 8 {
            let params = JSONValue.object([
                "raw": .string(raw),
                "words": .array(words.map { .string($0) }),
                "before": .string(String(before.suffix(600))),
                "context": .string(context),
            ])
            // The Mac answered: its word stands (cleaned, or kept as heard on purpose).
            if let r = try? await rpc("dictation.cleanup", params, as: R.self) { return r.cleaned ? r.text : nil }
        }
        // No Mac could answer: the phone's own model, on the device.
        guard let a = await PhoneModel.shared.respond(prompt, instructions: DictationTidy.instructions, preferPCC: false,
                                                      maxTokens: 1024, timeout: .milliseconds(2000)),
              let t = DictationTidy.cleaned(raw: raw, answer: a.text), t != raw else { return nil }
        return t
    }

    /// The UI tests' stand-in Mac: a plain tidy (fillers out, capital, full stop) so the dictation
    /// flow can be seen end to end without a Claude account.
    nonisolated static func harnessTidy(_ raw: String) -> String? {
        let fillers: Set<String> = ["um", "uh", "er", "like"]
        let words = raw.split(separator: " ").filter { !fillers.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        var out = words.joined(separator: " ")
        guard !out.isEmpty else { return nil }
        out = out.prefix(1).uppercased() + out.dropFirst()
        if let last = out.last, !".?!".contains(last) { out += "." }
        return out == raw ? nil : out
    }

    /// The harness's card actions, per agent (hand state, keep switches).
    func harnessAgentEdit(_ s: WireConductorSession) -> WireConductorSession {
        guard let e = harnessAgentEdits[s.chatId] else { return s }
        var s = s
        if let h = e.hand, s.status != "closed" {
            s.hand = h
            // What the Mac's agentStatus gives a hand mark: Later, Waiting · not finished, Done.
            s.state = h.state == "idle" ? "waiting" : h.state
            s.stateWhy = h.state == "idle" ? "not finished" : nil
            if s.approval == nil { s.ask = nil; s.status = "idle" }
        }
        if let k = e.keepOff { s.keepOff = k }
        if let k = e.keepUntilDone { s.keepUntilDone = k; s.keepRunCount = k ? 0 : nil }
        return s
    }

    /// The agent card's ⋯ actions (Mac level 13): mark (idle | later | done + note), keepGoing, keepUntilDone,
    /// startNow (held for the load), runNow (waiting for a build slot).
    func conductorAgent(workspaceId: String, chatId: String, action: String, state: String? = nil, note: String? = nil, on: Bool? = nil) async throws {
        if machine.id == "harness" {
            var e = harnessAgentEdits[chatId] ?? HarnessAgentEdit()
            switch action {
            case "mark": e.hand = .init(at: Date().timeIntervalSince1970 * 1000, state: state, by: "person", note: note)
            case "keepGoing": e.keepOff = on == false
            case "keepUntilDone": e.keepUntilDone = on == true
            default: break
            }
            harnessAgentEdits[chatId] = e
            return
        }
        var p: [String: JSONValue] = ["workspaceId": .string(workspaceId), "chatId": .string(chatId), "action": .string(action)]
        if let state { p["state"] = .string(state) }
        if let note, !note.isEmpty { p["note"] = .string(note) }
        if let on { p["on"] = .bool(on) }
        _ = try await rpc("conductor.agent", .object(p))
    }

    /// The Mac does the card's ⋯ actions from the phone (Conductor level 13).
    var conductorAgentActions: Bool { machine.id == "harness" || conductorLevel >= 13 }

    /// Turn a Conductor's Auto-allow on or off (Mac level 13); `keep` left out keeps the earlier choice.
    func conductorSetAutoAllow(workspaceId: String, on: Bool, keep: Bool? = nil) async throws {
        if machine.id == "harness" {
            let was = harnessAutoAllow[workspaceId]?.keep ?? false
            harnessAutoAllow[workspaceId] = WireAutoAllow(on: on, keep: on ? (keep ?? was) : false)
            return
        }
        var p: [String: JSONValue] = ["workspaceId": .string(workspaceId), "on": .bool(on)]
        if let keep { p["keep"] = .bool(keep) }
        _ = try await rpc("conductor.autoAllow", .object(p))
    }

    func conductorSetRouting(workspaceId: String, routing: String) async throws {
        _ = try await rpc("conductor.routing", .object(["workspaceId": .string(workspaceId), "routing": .string(routing)]))
    }

    // MARK: Conductor controls

    struct ConductorMessage: Decodable, Hashable, Identifiable {
        var role: String
        var text: String
        var failed: Bool?
        var id: String { role + text }
    }
    private struct ConductorMessages: Decodable { var messages: [ConductorMessage] }

    func conductorMessages(chatId: String) async throws -> [ConductorMessage] {
        if machine.id == "harness" {
            return [.init(role: "user", text: "Darken the footer", failed: nil),
                    .init(role: "tool", text: "Edit footer.css", failed: nil),
                    .init(role: "agent", text: "Footer is now #111; waiting to run the build.", failed: nil)]
        }
        return try await rpc("conductor.messages", .object(["chatId": .string(chatId)]), as: ConductorMessages.self).messages
    }

    func conductorSend(chatId: String, text: String) async throws {
        if machine.id == "harness" {
            try await Self.harnessAskMac()
            harnessConductorSent[chatId] = text
            return
        }
        _ = try await rpc("conductor.send", .object(["chatId": .string(chatId), "text": .string(text)]))
    }

    /// The Mac takes pictures in `conductor.send` (Conductor level 12): the card's photo button shows only then.
    var conductorTakesPictures: Bool { machine.id == "harness" || conductorLevel >= 12 }

    /// The person looked at this Conductor chat (an agent they opened or kept open a few seconds, or
    /// Main): the Mac then lets a finished agent close. Quiet: an older Mac does not know it (conductor < 9).
    func conductorSeen(chatId: String) async {
        if machine.id == "harness" { return }
        guard conductorLevel >= 9 else { return }
        _ = try? await rpc("conductor.seen", .object(["chatId": .string(chatId)]))
    }

    /// "close", "reopen", "connect" or "disconnect".
    func conductorSession(workspaceId: String, chatId: String, action: String) async throws {
        #if DEBUG
        if machine.id == "harness", action == "connect" { agentsState.harness.connected.insert(chatId); return }
        #endif
        _ = try await rpc("conductor.session", .object(["workspaceId": .string(workspaceId), "chatId": .string(chatId), "action": .string(action)]))
    }

    private struct MemoryEntries: Decodable { var entries: [WireMemoryEntry] }

    /// What Main has saved to remember; `forget` removes one entry first.
    func conductorMemory(workspaceId: String, forget: String? = nil) async throws -> [WireMemoryEntry] {
        if machine.id == "harness" {
            return [.init(key: "footer-colour", kind: "decision", text: "Footer is #111 on every page.", updatedAt: 0),
                    .init(key: "session-record", kind: "structure", text: "conductor_memory(workspaceId, key, kind, text, updatedAt)", updatedAt: 0)]
        }
        var params: [String: JSONValue] = ["workspaceId": .string(workspaceId)]
        if let forget { params["forget"] = .string(forget) }
        return try await rpc("conductor.memory", .object(params), as: MemoryEntries.self).entries
    }

    private struct RuleList: Decodable { var rules: [WireConductorRule] }

    /// The Mac answers `conductor.rules` (its Conductor level 7 and up).
    var conductorRulesSupported: Bool { machine.id == "harness" || conductorLevel >= 7 }

    /// The person's Conductor rules for a project (global first, then the project's), after one change if given.
    func conductorRules(workspaceId: String, action: String? = nil, id: String? = nil, scope: String? = nil,
                        text: String? = nil, enabled: Bool? = nil) async throws -> [WireConductorRule] {
        #if DEBUG
        if machine.id == "harness" {
            if let action { harnessConductorRule(action, id: id, scope: scope, text: text, enabled: enabled) }
            return agentsState.harness.conductorRules
        }
        #endif
        var params: [String: JSONValue] = ["workspaceId": .string(workspaceId)]
        if let action { params["action"] = .string(action) }
        if let id { params["id"] = .string(id) }
        if let scope { params["scope"] = .string(scope) }
        if let text { params["text"] = .string(text) }
        if let enabled { params["enabled"] = .bool(enabled) }
        return try await rpc("conductor.rules", .object(params), as: RuleList.self).rules
    }

    /// Lands a session's commits in the project's main branch; the session stays open.
    func conductorMerge(workspaceId: String, chatId: String) async throws {
        _ = try await rpc("conductor.merge", .object(["workspaceId": .string(workspaceId), "chatId": .string(chatId)]))
    }

    /// Turns a project's Main on; with `adopt` the project's existing chats become sessions.
    func conductorEnable(workspaceId: String, adopt: [String] = []) async throws {
        if machine.id == "harness" {
            chats.append(WireChat(id: "cm-\(workspaceId)", workspaceId: workspaceId, title: nil, updatedAt: Date().timeIntervalSince1970 * 1000,
                                  live: false, preview: nil, conductor: "main"))
            return
        }
        _ = try await rpc("conductor.enable", .object(["workspaceId": .string(workspaceId), "adopt": .array(adopt.map { .string($0) })]))
    }

    // MARK: Deleting agents: the Mac's confirmation (`conductor: 15`, BulkDelete.swift)

    enum BulkAnswer: Equatable { case sent, gone, checking, failed(String) }

    /// Has the Mac check the agents and save their work; what it finds arrives as frames. Asked again it only repeats.
    func bulkDeleteCheck(_ requestId: String) async {
        #if DEBUG
        if machine.id == "harness" { return await harnessBulkCheck(requestId) }
        #endif
        _ = try? await rpc("conductor.bulkDelete", .object(["triage": .string(requestId)]))
    }

    /// The person's answer: the agents that needed a look and may go, or nil for Cancel.
    func bulkDeleteAnswer(_ requestId: String, ids: [String]?) async -> BulkAnswer {
        bulkDelete.answering(requestId)
        #if DEBUG
        if machine.id == "harness" { return harnessBulkAnswer(requestId, ids: ids) }
        #endif
        struct R: Decodable { var answer: String }
        do {
            let r = try await rpc("conductor.bulkDelete", .object(["answer": .string(requestId),
                                                                   "ids": ids.map { .array($0.map { .string($0) }) } ?? .null]), as: R.self)
            switch r.answer {
            case "ok": return .sent
            case "checking": bulkDelete.notAnswered(requestId); return .checking
            default: bulkDelete.drop(requestId); return .gone
            }
        } catch {
            bulkDelete.notAnswered(requestId)
            return .failed("Your Mac did not answer. Nothing was sent: try again.")
        }
    }

    /// Undo. False when it was too late.
    @discardableResult
    func bulkDeleteUndo(_ batchId: String) async -> Bool {
        #if DEBUG
        if machine.id == "harness" { return harnessBulkUndo(batchId) }
        #endif
        struct R: Decodable { var ok: Bool }
        return (try? await rpc("conductor.bulkDelete", .object(["undo": .string(batchId)]), as: R.self).ok) ?? false
    }

    // MARK: Removing a Conductor (`conductor: 10`)

    /// The Mac removes a Conductor for the phone: offer it only then.
    var canRemoveConductor: Bool { machine.id == "harness" || conductorLevel >= ConductorRemove.level }

    func conductorRemovePreview(workspaceId: String) async throws -> WireRemovePreview {
        if machine.id == "harness" {
            // The same agents the harness's Conductor page shows (real ones with CONDUCTOR_STATES).
            let name = tree.flatMap(\.workspaces).first { $0.id == workspaceId }?.name ?? "this project"
            let open = ((try? await conductorState(workspaceId: workspaceId))?.sessions ?? []).filter { $0.status != "closed" && $0.state != "closed" }
            let running = open.filter { ($0.state ?? $0.status) == "working" }.map {
                WireRemoveAgent(chatId: $0.chatId, title: $0.title, ref: $0.ref ?? $0.ticket.map { "#\($0)" } ?? "")
            }
            return WireRemovePreview(workspaceId: workspaceId, name: name, agents: open.count, running: running)
        }
        return try await rpc("conductor.removePreview", .object(["workspaceId": .string(workspaceId)]), as: WireRemovePreview.self)
    }

    func conductorRemove(workspaceId: String) async throws {
        if machine.id == "harness" {
            var was: [(id: String, mark: String?)] = []
            for i in chats.indices where chats[i].workspaceId == workspaceId && chats[i].conductor != nil {
                was.append((chats[i].id, chats[i].conductor))
                chats[i].conductor = nil
            }
            harnessRemoved[workspaceId] = was
            return
        }
        _ = try await rpc("conductor.remove", .object(["workspaceId": .string(workspaceId)]))
    }

    /// Undo. False when the Mac can no longer put it back (a new Conductor was started, or too late).
    @discardableResult
    func conductorRestore(workspaceId: String) async throws -> Bool {
        if machine.id == "harness" {
            guard let was = harnessRemoved.removeValue(forKey: workspaceId) else { return false }
            for (id, mark) in was { if let i = chats.firstIndex(where: { $0.id == id }) { chats[i].conductor = mark } }
            return true
        }
        struct R: Decodable { var restored: Bool }
        return try await rpc("conductor.restore", .object(["workspaceId": .string(workspaceId)]), as: R.self).restored
    }

    // MARK: Today

    /// The day's calendar and every project's open to-dos, from the Mac.
    func loadToday(date: String) async throws -> WireToday {
        if machine.id == "harness" { return Self.harnessToday(date: date) }
        return try await rpc("today.get", .object(["date": .string(date)]), as: WireToday.self)
    }

    private struct StartedChat: Decodable { var chatId: String; var workspaceId: String }

    private func noteStarted(_ r: StartedChat, title: String) -> String {
        if !chats.contains(where: { $0.id == r.chatId }) {
            chats.append(WireChat(id: r.chatId, workspaceId: r.workspaceId, title: title,
                                  updatedAt: Date().timeIntervalSince1970 * 1000, live: true))
        }
        return r.chatId
    }

    /// Hand a to-do to an agent: a chat of its own in its project works on it. Returns that chat.
    func handToAgent(card: WireCard) async throws -> String {
        if machine.id == "harness" { return noteStarted(StartedChat(chatId: "hand-\(card.id)", workspaceId: card.workspaceId), title: card.title) }
        let r = try await rpc("today.hand", .object(["cardId": .string(card.id)]), as: StartedChat.self)
        return noteStarted(r, title: card.title)
    }

    /// Today's ask box: a new chat under Chats with this as its first message.
    func askToday(_ text: String) async throws -> String {
        if machine.id == "harness" { return noteStarted(StartedChat(chatId: "ask-today", workspaceId: Self.computerRow), title: String(text.prefix(60))) }
        let r = try await rpc("today.ask", .object(["text": .string(text)]), as: StartedChat.self)
        return noteStarted(r, title: String(text.prefix(60)))
    }

    static func harnessToday(date: String) -> WireToday {
        func card(_ id: String, _ ws: String, _ title: String) -> WireCard {
            WireCard(id: id, workspaceId: ws, title: title, body: "", status: .todo, chatId: nil, branch: nil,
                     images: [], tags: [], position: 0, createdAt: 0, updatedAt: 0)
        }
        // Times follow the clock, so the demo always has something coming up soon,
        // something later and something this evening, whenever it is opened.
        func hhmm(_ minutes: Int) -> String {
            let m = max(0, min(minutes, 23 * 60 + 30))
            return String(format: "%@T%02d:%02d", date, m / 60, m % 60)
        }
        // `-emptyDay`: nothing on the calendar and no open to-dos.
        if ProcessInfo.processInfo.arguments.contains("-emptyDay") { return WireToday(date: date, events: [], cards: []) }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let now = (c.hour ?? 9) * 60 + (c.minute ?? 0)
        let first = min(((now + 45) / 30 + 1) * 30, 20 * 60)
        return WireToday(date: date, events: [
            WireCalendarEvent(id: "e0", title: "Standup", start: hhmm(9 * 60 + 30), end: hhmm(9 * 60 + 45), allDay: false, notes: "Zoltan, Laci, Ceren", color: nil),
            WireCalendarEvent(id: "e1", title: "Lunch with Devan", start: hhmm(first), end: hhmm(first + 60), allDay: false, notes: "Schwabing", color: "#22b573"),
            WireCalendarEvent(id: "e2", title: "Dashboard review", start: hhmm(first + 150), end: hhmm(first + 195), allDay: false, notes: "Google Meet", color: nil),
            WireCalendarEvent(id: "e3", title: "Festival jury call", start: hhmm(first + 300), end: hhmm(first + 360), allDay: false, notes: "", color: "#a855f7")
        ], cards: [
            card("k1", "w-site", "Fix the header below 400px"),
            card("k2", "w-site", "Reply to Helloprint")
        ] + manyTodos(card))
    }

    /// `-manyTodos`: as many open to-dos as a real Mac sends (390), to measure the Today tab.
    private static func manyTodos(_ card: (String, String, String) -> WireCard) -> [WireCard] {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-manyTodos") else { return [] }
        return (0..<388).map { card("m\($0)", $0 % 2 == 0 ? "w-site" : "w-api", "Backlog item \($0): tidy the settings screen and check it on a phone") }
        #else
        return []
        #endif
    }

    func listRoutines() async throws -> [WireRoutine] {
        try await rpc("routines.list", nil, as: [WireRoutine].self)
    }

    func setRoutineEnabled(id: String, enabled: Bool) async throws {
        _ = try await rpc("routines.setEnabled", .object(["id": .string(id), "enabled": .bool(enabled)]))
    }

    func runRoutineNow(id: String) async throws {
        _ = try await rpc("routines.runNow", .object(["id": .string(id)]))
    }

    private struct TreeResult: Decodable { var workspaceId: String?; var groupId: String?; var tree: [WireGroup] }
    private func applyTree(_ r: TreeResult) { tree = r.tree; OfflineCache.save(machine.id, "tree", r.tree) }

    /// A newly added repo may already be a project in another workspace (or an older Mac
    /// put it in the Mac's workspace). Resolve the returned ID before applying sidebar filters.
    func firstChat(in workspaceId: String) async throws -> WireChat {
        guard let ws = tree.flatMap(\.workspaces).first(where: { $0.id == workspaceId }) else {
            throw RpcError(code: "not-found", message: "The Mac did not return that project. Try Start session again.")
        }
        guard !ws.isArchived else {
            throw RpcError(code: "archived", message: "This project is archived. Restore it from Archive, then try again.")
        }
        if let existing = chats.first(where: { $0.workspaceId == ws.id && !$0.isArchived }) {
            return try chatToOpen(existing.id)
        }
        let id = try await createChat(workspaceId: ws.id, root: true)
        return try chatToOpen(id)
    }

    func chatToOpen(_ id: String) throws -> WireChat {
        guard let chat = selectDestination(chatId: id) else {
            throw RpcError(code: "not-found", message: "The chat was created, but could not be opened. Open it from Chats.")
        }
        return chat
    }

    /// Add a folder as a project, or return the existing project without moving it.
    func addWorkspace(groupId: String, name: String, path: String) async throws -> String {
        var params: [String: JSONValue] = ["groupId": .string(groupId), "name": .string(name), "path": .string(path)]
        if let space = currentSpaceId { params["spaceId"] = .string(space) }
        let r = try await rpc("workspace.add", .object(params), as: TreeResult.self)
        applyTree(r)
        guard let id = r.workspaceId, !id.isEmpty else {
            throw RpcError(code: "missing-project", message: "The Mac did not say which project it added. Try Start session again.")
        }
        return id
    }

    func createBrowserTab(url: String? = nil) async throws -> String {
        var p: [String: JSONValue] = [:]
        if let url { p["url"] = .string(url) }
        let r = try await rpc("workspace.createBrowser", .object(p), as: TreeResult.self)
        applyTree(r)
        return r.workspaceId ?? ""
    }

    func loadSplits() async {
        if machine.id == "harness" { return }
        struct R: Decodable { var splits: [WireSplit] }
        // Asked again until it answers: the first ask can go out before the
        // connection is up, or to a Mac too old to know it, and then the phone
        // showed no splits until something else happened to ask again.
        for attempt in 0..<4 {
            if state == .connected, let r = try? await rpc("splits.list", .object([:]), as: R.self) {
                if r.splits != splits { splits = r.splits }
                OfflineCache.save(machine.id, "splits", r.splits)
                return
            }
            try? await Task.sleep(for: .seconds(attempt == 0 ? 1 : 3))
        }
    }

    func renameWorkspace(id: String, name: String) async throws {
        applyTree(try await rpc("workspace.rename", .object(["id": .string(id), "name": .string(name)]), as: TreeResult.self))
    }

    /// Put a conversation under another project, or into Chats (`__desktop_chat__`).
    /// A chat on its own branch stays with its project: the Mac says so.
    func moveChat(chatId: String, to workspaceId: String) async throws {
        _ = try await rpc("chat.move", .object(["chatId": .string(chatId), "workspaceId": .string(workspaceId)]))
        chats = chats.map { var c = $0; if c.id == chatId { c.workspaceId = workspaceId }; return c }
    }

    func removeWorkspace(id: String) async throws {
        applyTree(try await rpc("workspace.remove", .object(["id": .string(id)]), as: TreeResult.self))
        chats.removeAll { $0.workspaceId == id }
    }

    func createGroup(name: String) async throws {
        applyTree(try await rpc("group.create", .object(["name": .string(name)]), as: TreeResult.self))
    }

    func renameGroup(id: String, name: String) async throws {
        applyTree(try await rpc("group.rename", .object(["id": .string(id), "name": .string(name)]), as: TreeResult.self))
    }

    func deleteGroup(id: String) async throws {
        applyTree(try await rpc("group.delete", .object(["id": .string(id)]), as: TreeResult.self))
    }

    func listDirs(path: String?) async throws -> (path: String, dirs: [WireDir]) {
        struct R: Decodable { var path: String; var dirs: [WireDir] }
        let r = try await rpc("fs.dirs", .object(path.map { ["path": .string($0)] } ?? [:]), as: R.self)
        return (r.path, r.dirs)
    }

    func browserOpen(chatId: String, url: String) async throws -> String {
        struct R: Decodable { var url: String }
        return try await rpc("browser.open", .object(["chatId": .string(chatId), "url": .string(url)]), as: R.self).url
    }

    private func readUsage(_ text: String) {
        struct Frame: Decodable {
            var t: String
            var day: String
            var bytes: Int
            var limit: Int
            var tier: String?
            var until: Double?
        }
        guard let data = text.data(using: .utf8),
              let f = try? JSONDecoder().decode(Frame.self, from: data), f.t == "usage" else { return }
        relayUsage = RelayUsage(day: f.day, bytes: f.bytes, limit: f.limit, tier: f.tier ?? "free",
                                until: f.until.map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    func simShot(chatId: String, have: String? = nil) async throws -> WireSimulatorShot {
        // As for the page below: a still dropped into Documents as
        // `harness-sim.jpg` goes through the simulator's mirror as a frame
        // from the Mac would.
        if machine.id == "harness",
           let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let data = try? Data(contentsOf: dir.appendingPathComponent("harness-sim.jpg")) {
            return WireSimulatorShot(udid: "harness", device: "iPhone 17 Pro",
                                     url: "data:image/jpeg;base64," + data.base64EncodedString(), unchanged: false)
        }
        var params: [String: JSONValue] = ["chatId": .string(chatId)]
        if let have, !have.isEmpty { params["have"] = .string(have) }
        return try await rpc("sim.screenshot", .object(params), as: WireSimulatorShot.self)
    }

    /// Tap or swipe the mirrored device. Coordinates are the still's own pixels;
    /// the Mac's injector takes it from there.
    func simInput(chatId: String, action: [String: JSONValue]) async throws {
        _ = try await rpc("sim.input", .object(["chatId": .string(chatId), "action": .object(action)]))
    }

    /// `sharp`: the page is full screen and can be zoomed into, so ask for more of it.
    /// `have`: the digest of the frame we hold, so a still page costs no bytes;
    /// nil when we hold none, and the Mac sends the frame whatever it last sent.
    /// `nudge`: a Mac from before digests cannot be told we hold nothing; asked
    /// for a picture one pixel narrower it makes different bytes, and sends them.
    func browserShot(chatId: String, sharp: Bool = false, have: String? = nil, nudge: Bool = false) async throws -> WireBrowserShot {
        // The harness has no Mac to ask. A real page dropped into the app's
        // Documents as `harness-page.jpg` goes through the mirror exactly as a
        // frame from the Mac would — same decode, same layout, same chrome —
        // which is what makes a screenshot of it worth taking.
        if machine.id == "harness", let shot = Self.harnessShot() { return shot }
        var params: [String: JSONValue] = ["chatId": .string(chatId), "maxWidth": .number(sharp ? (nudge ? 1399 : 1400) : (nudge ? 699 : 700))]
        if let have, !have.isEmpty { params["have"] = .string(have) }
        return try await rpc("browser.screenshot", .object(params), as: WireBrowserShot.self)
    }

    private static func harnessShot() -> WireBrowserShot? {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? Data(contentsOf: dir.appendingPathComponent("harness-page.jpg")),
              let image = UIImage(data: data) else { return nil }
        return WireBrowserShot(url: "https://superagent.computer", title: "Superagent — a home for your agent",
                               canGoBack: false, canGoForward: false,
                               width: Int(image.size.width), height: Int(image.size.height),
                               jpeg: data.base64EncodedString(), unchanged: false)
    }

    /// A picture for `-withImages`: a real screenshot when one has been dropped
    /// into Documents (`harness-wide.png`, `harness-tall.png`), else a drawn one
    /// of the same shape — a wide Mac capture or a tall phone page.
    static func harnessPicture(tall: Bool) -> Data {
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let data = try? Data(contentsOf: dir.appendingPathComponent(tall ? "harness-tall.png" : "harness-wide.png")) {
            return data
        }
        let size = tall ? CGSize(width: 390, height: 1600) : CGSize(width: 1440, height: 900)
        return UIGraphicsImageRenderer(size: size).pngData { ctx in
            UIColor.systemIndigo.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: 60))
            ctx.fill(CGRect(x: 0, y: size.height - 60, width: size.width, height: 60))
        }
    }

    // MARK: Remote control

    /// Ask to control this Mac. The Mac asks someone AT the Mac; nothing here can answer for them.
    func remoteRequest() async throws {
        if machine.id == "harness" { return harnessRemoteRequest() }
        remote = try await rpc("remote.request", .object([:]), as: WireRemote.self)
    }

    /// The code the Mac's second dialog shows.
    func remoteCode(_ code: String) async throws {
        if machine.id == "harness" { return try harnessRemoteCode(code) }
        remote = try await rpc("remote.code", .object(["code": .string(code)]), as: WireRemote.self)
    }

    func remoteEnd() async throws {
        if machine.id == "harness" { return harnessRemoteEnd() }
        remote = try await rpc("remote.end", .object([:]), as: WireRemote.self)
    }

    /// How the phone wants the stream, and "still here": sent every few seconds while it is up.
    func remoteView(visible: Bool? = nil, maxWidth: Int? = nil, key: Bool? = nil) async throws {
        if machine.id == "harness" { return }
        var o: [String: JSONValue] = [:]
        if let visible { o["visible"] = .bool(visible) }
        if let maxWidth { o["maxWidth"] = .number(Double(maxWidth)) }
        if let key { o["key"] = .bool(key) }
        remote = try await rpc("remote.view", .object(o), as: WireRemote.self)
    }

    /// Taps, moves, scrolls, text and keys for the Mac. Applied there in the order sent.
    func remoteInput(_ actions: [RemoteAction]) async throws {
        if machine.id == "harness" {
            harnessRemoteInputs.append(contentsOf: actions)
            // Looked at from outside the app, in a simulator that shares /tmp.
            let line = actions.map { "\($0)" }.joined(separator: "\n") + "\n"
            if let h = FileHandle(forWritingAtPath: "/tmp/rc-inputs.log") ?? { FileManager.default.createFile(atPath: "/tmp/rc-inputs.log", contents: nil); return FileHandle(forWritingAtPath: "/tmp/rc-inputs.log") }() {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            }
            return
        }
        _ = try await rpc("remote.input", .object(["actions": .array(actions.map(\.json))]))
    }

    func browserNav(chatId: String, action: String) async throws {
        _ = try await rpc("browser.nav", .object(["chatId": .string(chatId), "action": .string(action)]))
    }

    /// Tap, point, scroll or type into the page the Mac's pane shows for this
    /// conversation. Frames go out in the order they are called, and the Mac
    /// plays each conversation's input in that order.
    func browserInput(chatId: String, _ input: BrowserInput) async throws {
        if machine.id == "harness" { return }
        _ = try await rpc("browser.input", .object(["chatId": .string(chatId), "action": input.json]))
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    /// The build number (CFBundleVersion). Xcode Cloud bumps it per build, so it
    /// is what tells two TestFlight builds apart when the marketing version has
    /// not changed — e.g. "am I on the build with the fix?".
    var buildNumber: String { infoDictionary?["CFBundleVersion"] as? String ?? "0" }
}

// MARK: - Scroll harness
//
// Debug-only scaffolding so the transcript's scrolling can be exercised in the
// simulator without pairing a Mac. Launch with `-scrollHarness`. Lives in this
// file because `transcripts` has a private setter, and because the project file
// is checked in: a new source file would not be compiled without xcodegen.

extension Connection {
    /// A real transcript, if one has been dropped into the app's Documents as
    /// `realchat.json`. Exported from the Mac's own `chat_events`, so the rows
    /// are the shapes the renderer actually meets: long tool runs, thinking,
    /// diffs, the odd very long reply. The synthetic fixture is all user and
    /// assistant bubbles, which is not the same view at all.
    @MainActor
    static func realTranscript() -> [WireEvent]? {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let url = dir.appendingPathComponent("realchat.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([WireEvent].self, from: data)
    }

    /// The sidebar with a Mac's worth of rows behind it, for looking at the two
    /// modes without pairing anything. Launch with `-sidebarHarness`.
    @MainActor
    static func sidebarHarness() -> Connection {
        let machine = PairedMachine(id: "harness", name: "MacBook Pro", relay: "wss://example.invalid",
                                    deviceId: "harness-device", secret: Data(repeating: 7, count: 32),
                                    token: "harness", pairedAt: .now)
        let c = Connection(machine: machine)
        #if DEBUG
        // Screenshot-only route, confined to the stand-in Mac; never changes a real link.
        if ProcessInfo.processInfo.arguments.contains("-sameWiFiIcon") { c.route = .sameWiFi }
        #endif
        // The fake Mac's build: `-macVersion 2.1.3-beta.70` and `-macConductor 2` say what it reports (neither: a
        // current Mac, level 3). Level 0 and 1 are a Mac that reports no level, read from its version.
        let args = ProcessInfo.processInfo.arguments
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        // `-relayUsage free|near|over|plus|plusbusy` and `-plusForSale`: what the Relay section looks like in each state.
        // `-relayTierKnown plus|free|forget`: the plan remembered from an earlier session (forget: none).
        if let t = arg("-relayTierKnown") { RelayLimitPrompt.rememberTier(t == "forget" ? nil : t, machineId: c.machine.id) }
        if let u = arg("-relayUsage") {
            let day = "2026-12-12"
            switch u {
            case "near": c.relayUsage = RelayUsage(day: day, bytes: 431_000_000, limit: 500_000_000)
            case "over": c.relayUsage = RelayUsage(day: day, bytes: 500_000_000, limit: 500_000_000)
            case "plus": c.relayUsage = RelayUsage(day: day, bytes: 612_000_000, limit: 5_000_000_000, tier: "plus",
                                                    until: Date(timeIntervalSince1970: 1_798_761_600))
            // `none`: a cold start at the limit; the relay's quota frame brings no usage and no plan.
            case "none": c.relayUsage = nil
            // A number is the bytes used on a free day: `-relayUsage 382000000`.
            default: c.relayUsage = RelayUsage(day: day, bytes: Int(u) ?? 38_000_000, limit: 500_000_000)
            }
        }
        if args.contains("-plusForSale") { RelayUsage.plusForSale = true }
        #if DEBUG
        // `-macUpdate ready`: a Mac whose Superagent update stands there (UpdateHarness).
        defer { c.seedHarnessUpdate() }
        // `-macLists 1`: a Mac that answers package C (ListsHarness); without it, one from before.
        // `-macHistory 1`: package B (HistoryHarness). First, so it runs last: the lists' harness sets the packages anew.
        defer { if let n = arg("-macHistory").flatMap(Int.init) { c.seedHarnessHistory(level: n) } }
        defer { if let n = arg("-macLists").flatMap(Int.init) { c.seedHarnessLists(level: n) } }
        // `-macAgents 1`: the same for package A (AgentsHarness).
        defer { if let n = arg("-macAgents").flatMap(Int.init) { c.seedHarnessAgents(level: n) } }
        // `-macPanels 1`: the same for package D (PanelsHarness).
        defer {
            if let n = arg("-macPanels").flatMap(Int.init) {
                var p = c.info?.packages ?? WireMachine.Packages()
                p.panels = n
                c.info?.packages = p
            }
        }
        // `-macBuilds 1`: a Mac with Builds pages (BuildsHarness).
        defer {
            if let n = arg("-macBuilds").flatMap(Int.init) {
                var p = c.info?.packages ?? WireMachine.Packages()
                p.builds = n
                c.info?.packages = p
            }
        }
        #endif
        c.info = WireMachine(name: "MacBook Pro", appVersion: arg("-macVersion") ?? "2.1.3-beta.79", protocolVersion: 1,
                             conductor: arg("-macConductor").flatMap(Int.init) ?? (arg("-macVersion") == nil ? 3 : nil))
        c.info?.approvals = 2
        #if !SHARE_EXTENSION
        // `-withPrompts`: a Mac with a prompt library (PromptHarnessMac); without it, a Mac from before.
        if args.contains("-withPrompts") {
            c.info?.promptLibrary = 1
            c.harnessPrompts = PromptHarnessMac(arg("-withPrompts") ?? "many")
            // `-promptsNeverRead`: this phone has no copy yet (with `-macAsleep`: nothing to show).
            if args.contains("-promptsNeverRead") { c.harnessPrompts?.keptBefore = nil }
            // `-macGoesOlder <seconds>`: then the Mac is one from before the library (2.1.37-beta.22), as after a step back.
            if let after = arg("-macGoesOlder").flatMap(Double.init) {
                Task { [weak c] in
                    try? await Task.sleep(for: .seconds(after))
                    c?.info?.promptLibrary = nil
                    c?.harnessPrompts = nil
                }
            }
        }
        #endif
        let ws: [(String, String, String)] = [
            // `-siteName <name>`: the first project under another name (a long one, to see the header give way).
            ("w-site", arg("-siteName") ?? "landing-page", "app"),
            ("w-ios", "mobile-app", "app"),
            ("w-api", "api", "app"),
            ("w-tab", "superagent.computer", "browser")
        ]
        c.tree = [
            WireGroup(id: "computer", name: "Computer", color: "#fff", workspaces: [
                WireWorkspace(id: "__desktop_chat__", name: "Computer", path: "/", kind: "desktop",
                              status: .idle, branch: nil, browserUrl: nil, subrepos: [])
            ]),
            // Ungrouped projects, one holding several repos (one still cloning),
            // to see the merged Projects section and the row's own repos caret.
            WireGroup(id: "flat", name: "__flat", color: "#fff", workspaces: [
                WireWorkspace(id: "w-hobby", name: "HOBBY", path: "/Users/you/HOBBY", kind: "app",
                              status: .idle, branch: nil, browserUrl: nil, subrepos: [
                                WireSubrepo(name: "landing", path: "/Users/you/HOBBY/landing", branch: "main"),
                                WireSubrepo(name: "big-repo", path: "/Users/you/HOBBY/big-repo", branch: nil, cloning: true)
                              ])
            ]),
            WireGroup(id: "g1", name: "Superagent", color: "#fff", workspaces: ws.map { id, name, kind in
                WireWorkspace(id: id, name: name, path: "/Users/you/" + name, kind: kind,
                              status: .idle, branch: kind == "browser" ? nil : "main",
                              browserUrl: kind == "browser" ? "https://superagent.computer" : nil, subrepos: [])
            })
        ]
        c.tree[2].workspaces += harnessMoreProjects.map {
            WireWorkspace(id: $0, name: harnessProjectName($0), path: "/Users/you/" + harnessProjectName($0), kind: "app",
                          status: .idle, branch: "main", browserUrl: nil, subrepos: [])
        }
        let now = Date().timeIntervalSince1970 * 1000
        let rows: [(String, String, String, String, Double, Bool)] = [
            ("c1", "w-site", "Tighten the hero copy", "Two lines instead of three — the middle one was doing nothing.", now - 60_000, true),
            // A second conversation on the same project, so the sidebar grows
            // the nested tree — the rows a context menu must preview one of.
            ("c6", "w-site", "Darken the footer", "Same ink as the header now; the grey read as disabled.", now - 300_000, false),
            ("c2", "w-ios", "Fix the flaky auth test", "It was the clock, not the code. Frozen now, and green ten times running.", now - 900_000, false),
            ("c3", "w-api", "Why is the staging deploy slow?", "The image rebuilds from scratch every time. Here is the layer cache fix.", now - 5_400_000, false),
            ("c4", "w-tab", "Read the pricing page back to me", "Three tiers, and the middle one is the only one with SSO.", now - 26_000_000, false),
            ("c5", "__desktop_chat__", "Rename the screenshots on my desktop", "All 34, by the date they were taken.", now - 90_000_000, false)
        ]
        // `-manyChats`: more loose conversations than the sidebar lists, for "Show all".
        var allRows = rows
        if ProcessInfo.processInfo.arguments.contains("-manyChats") {
            for i in 1...8 {
                allRows.append(("cc\(i)", "__desktop_chat__", "Loose chat \(i)", "About nothing in particular.",
                                now - Double(i) * 3_600_000, false))
            }
        }
        // c3 and c4 pinned, c4 first: the pin order, not last activity (c3 is newer).
        let pinOrder: [String: Double] = ["c4": now, "c3": now - 1]
        c.chats = allRows.map { id, wsId, title, preview, at, live in
            WireChat(id: id, workspaceId: wsId, title: title, updatedAt: at,
                     pinned: pinOrder[id] != nil ? true : nil, pinnedAt: pinOrder[id],
                     live: live, preview: preview, provider: id == "c2" ? "codex" : nil)
        }
        // `-ownCopies`: every conversation works in its own copy of the project, as "+ New chat" makes them.
        // None is working: a spinner on screen keeps a UI test waiting a minute at every step.
        if args.contains("-ownCopies") {
            for i in c.chats.indices { c.chats[i].cwd = "/Users/you/p/.worktrees/" + c.chats[i].id; c.chats[i].live = false }
        }
        // `-withSpaces`: three workspaces, the projects and loose chats spread over them, a few favorites.
        if ProcessInfo.processInfo.arguments.contains("-withSpaces") { c.seedHarnessSpaces(now: now) }
        // `SA_REAL_SHAPE=<file>`: the person's own workspaces, projects and recent chats, exported from a
        // read-only copy of the Mac's data (names, which workspace, Conductor mains, favorites; no messages).
        if let path = ProcessInfo.processInfo.environment["SA_REAL_SHAPE"] { c.seedRealShapeFile(path) }
        // `-withConductor`: a Main chat and two numbered sessions in the first project.
        if ProcessInfo.processInfo.arguments.contains("-withConductor") {
            for (id, n) in [("c1", 101), ("c6", 102)] {
                if let i = c.chats.firstIndex(where: { $0.id == id }) { c.chats[i].conductor = "session"; c.chats[i].ticket = n }
            }
            // `-realShape` has its own projects and Conductors; these two belong to the made-up ones.
            if !ProcessInfo.processInfo.arguments.contains("-realShape") {
                c.chats.append(WireChat(id: "cm", workspaceId: "w-site", title: "Conductor", updatedAt: now - 5_000,
                                        live: false, preview: "Started #102 for the footer.", conductor: "main"))
                c.chats.append(WireChat(id: "cm-api", workspaceId: "w-api", title: "Conductor", updatedAt: now - 9_000,
                                        live: false, preview: "Started #201 for the rate limiter.", conductor: "main"))
                for id in harnessMoreProjects {
                    c.chats.append(WireChat(id: harnessMainChat(id), workspaceId: id, title: "Conductor", updatedAt: now - 12_000,
                                            live: false, preview: nil, conductor: "main"))
                }
            }
            // `CONDUCTOR_STATES`: the real agents are conversations too (the Mac lists them), so a card opens its
            // session, not the quick look; `CONDUCTOR_AGENT_EVENTS=<dir>` holds their transcripts (<chatId>.json).
            for (wsId, sessions) in Self.harnessRealAgents ?? [:] {
                for s in sessions where !c.chats.contains(where: { $0.id == s.chatId }) {
                    var chat = WireChat(id: s.chatId, workspaceId: wsId, title: s.title, updatedAt: s.updatedAt,
                                        live: s.status == "working", preview: s.summary, conductor: "session")
                    chat.ticket = s.ticket
                    c.chats.append(chat)
                    if let dir = ProcessInfo.processInfo.environment["CONDUCTOR_AGENT_EVENTS"],
                       let data = FileManager.default.contents(atPath: dir + "/" + s.chatId + ".json"),
                       let events = try? JSONDecoder().decode([WireEvent].self, from: data) {
                        var t = Transcript()
                        t.events = events
                        c.transcripts[s.chatId] = t
                    }
                }
            }
        }
        // `-withLoop`: the first conversation has a /loop running, for its bar.
        if ProcessInfo.processInfo.arguments.contains("-withLoop"), let i = c.chats.firstIndex(where: { $0.id == "c1" }) {
            let held = ProcessInfo.processInfo.arguments.contains("-loopPaused")
            c.chats[i].loop = WireLoop(prompt: "Check the hero on a phone and tighten anything that wraps",
                                       intervalMs: 300_000, count: 3,
                                       nextAt: held ? nil : now + 240_000, paused: held)
        }
        // Two of them have moved since this phone last looked.
        // `-withSplit`: one of the Mac's splits, so the grid can be looked at.
        if ProcessInfo.processInfo.arguments.contains("-withSplit") {
            // `-splitTwice`: the first conversation in two windows.
            let ids = ProcessInfo.processInfo.arguments.contains("-splitTwice") ? [c.chats[0], c.chats[0]] : Array(c.chats.prefix(4))
            c.splits = [WireSplit(id: "s1", name: nil, tiles: ids.map { WireSplit.Tile(workspaceId: $0.workspaceId, chatId: $0.id) })]
        }
        c.unread.note(c.chats.map { var x = $0; if x.id == "c1" || x.id == "c3" { x.updatedAt -= 600_000 }; return x })
        // Enough of a conversation in the first one to see the chat itself.
        var t = Transcript()
        let lines: [(Bool, String)] = [
            (true, "Make the headline shorter, keep the tone."),
            (false, "Two lines instead of three. I cut \"for teams of any size\" — it was doing nothing, and the sentence lands harder without it.\n\nIt's live in the pane next door; have a look."),
            (true, "Better. Now check it on a phone."),
            (false, "Narrow, the headline holds at two lines down to 320pt and the buttons stack rather than shrink. The subhead was the only thing that needed a smaller step.")
        ]
        var seq = 0
        let at = Date().timeIntervalSince1970 * 1000
        for (mine, text) in lines {
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at,
                                      data: mine ? .user(id: "u\(seq)", text: text, images: [], from: .ios, replyTo: nil)
                                                 : .assistant(id: "a\(seq)", text: text)))
        }
        // `-conductorBrief`: the Conductor's brief to this agent, then the person's own follow-up.
        if ProcessInfo.processInfo.arguments.contains("-conductorBrief") {
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at, data: .user(
                id: "u\(seq)", text: "Fix the header wrap below 400px (WD-284). Check it at 320, 375 and 430 points, light and dark, then report back.",
                images: [], from: .conductor, replyTo: nil)))
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at, data: .assistant(id: "a\(seq)", text: "On it. Reading the header first.")))
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at, data: .user(
                id: "u\(seq)", text: "Keep the logo on one line too.", images: [], from: .ios, replyTo: nil)))
        }
        // `-storeChat`: one conversation as it looks when it has gone well (the
        // store screenshots): a request, the work, the answer, and a question.
        if ProcessInfo.processInfo.arguments.contains("-storeChat") {
            t.events = []
            seq = 0
            func add(_ data: WireEventData) {
                seq += 1
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at - Double(40 - seq) * 20_000, data: data))
            }
            add(.user(id: "u1", text: "The header on the landing page collapses below 400px. Can you fix it and check it on a phone?", images: [], from: .ios, replyTo: nil))
            add(.assistant(id: "a1", text: "On it. Reading the header first."))
            for (i, (name, file)) in [("Read", "src/components/Header.tsx"), ("Read", "src/styles/header.css"),
                                      ("Edit", "src/styles/header.css"), ("Edit", "src/components/Header.tsx")].enumerated() {
                add(.tool(id: "t\(i)", name: name, detail: file, task: nil))
                add(.toolResult(toolId: "t\(i)", ok: true, summary: name == "Read" ? "Read \(file)" : "Edited \(file)", images: []))
            }
            add(.assistant(id: "a2", text: """
            Fixed. The nav wrapped under 400 px and pushed the logo off the screen. Three changes:

            - **Logo** has a fixed width, so it is never squeezed
            - **Links** shrink instead of wrapping
            - **Buttons** stack below 360 px

            ```css
            .nav { flex-wrap: nowrap; min-width: 0; }
            .logo { flex: 0 0 120px; }
            ```

            It is open in the pane next door. I checked it at 320, 375 and 430 points.
            """))
            if !ProcessInfo.processInfo.arguments.contains("-toolApproval") {
                add(.assistant(id: "a3", text: "Ready when you are.\n\n```ask\n{\"question\":\"What next?\",\"multiple\":false,\"options\":[{\"label\":\"Open a pull request\",\"hint\":\"fix/header-collapse into main\"},{\"label\":\"Check the footer too\"},{\"label\":\"Not now\"}]}\n```"))
            }
            if let i = c.chats.firstIndex(where: { $0.id == "c1" }) { c.chats[i].live = false }
        }
        // `-withLoop`: and a round the loop sent, with the instructions that
        // go to the agent on the end of it, as the Mac records one.
        if ProcessInfo.processInfo.arguments.contains("-withLoop") {
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at, data: .user(
                id: "u\(seq)",
                text: "Check the hero on a phone and tighten anything that wraps\n\n(/loop 5m: this repeats on a timer until it is stopped. Each round, do the next useful thing.)",
                images: [], from: .desktop, replyTo: nil)))
        }
        // `-withAsk`: the agent's last word is a question with options, and it
        // is waiting on the answer. `-askLate`: it is at work on something
        // else by now, so an answer arrives out of place.
        if ProcessInfo.processInfo.arguments.contains("-withAsk") {
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at, data: .assistant(
                id: "a\(seq)",
                text: "It is narrow enough now.\n\n```ask\n{\"question\":\"Ship the hero tonight?\",\"multiple\":false,\"options\":[{\"label\":\"Ship it\"},{\"label\":\"Wait\"}]}\n```")))
            if let i = c.chats.firstIndex(where: { $0.id == "c1" }) {
                c.chats[i].live = ProcessInfo.processInfo.arguments.contains("-askLate")
            }
        }
        // `-withAskMulti`: a question that takes several answers.
        if ProcessInfo.processInfo.arguments.contains("-withAskMulti") {
            seq += 1
            t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at, data: .assistant(
                id: "a\(seq)",
                text: "Which should I build?\n\n```ask\n{\"question\":\"What next?\",\"multiple\":true,\"options\":[{\"label\":\"Build iOS for TestFlight\"},{\"label\":\"Check the failing tests\",\"hint\":\"The three that fail on main\"},{\"label\":\"Move board cards to done\"}]}\n```")))
        }
        // `-longTranscript`: the Mac's 400-event cap worth of turns, tool steps
        // and Markdown, to measure what opening a real conversation costs.
        if ProcessInfo.processInfo.arguments.contains("-longTranscript") {
            let reply = """
            Done. Three things changed:

            - **Header**: the nav collapses at 640pt, not 720pt
            - **Hero**: the headline holds at two lines down to 320pt
            - **Buttons**: they stack instead of shrinking

            ```swift
            let width = geo.size.width
            if width < 640 { collapsed = true }
            ```

            Have a look in the pane; the old layout is in `git stash` if you want it back.
            """
            while seq < 400 {
                seq += 1
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                          data: .user(id: "u\(seq)", text: "Round \(seq): check the layout again and fix anything that wraps.", images: [], from: .ios, replyTo: nil)))
                for step in 0..<4 where seq < 400 {
                    seq += 1
                    t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                              data: .tool(id: "t\(seq)", name: step % 2 == 0 ? "Read" : "Edit",
                                                          detail: "Sources/Features/Home/Hero.swift", task: nil)))
                }
                if seq < 400 {
                    seq += 1
                    t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                              data: .assistant(id: "a\(seq)", text: "Round \(seq). " + reply)))
                }
            }
        }
        // `-heavyTranscript`: what a real working session looks like: long replies
        // with headings, tables, lists full of inline code and links, code blocks.
        if ProcessInfo.processInfo.arguments.contains("-heavyTranscript") {
            func reply(_ n: Int) -> String {
                var r = "## Round \(n): findings\n\n"
                r += "I read **`Sources/Features/Home/Hero.swift`** and *three* neighbours. The header collapses below 400 pt because the nav wraps, see [the design note](https://example.com/design/\(n)) and `HeroView.body`.\n\n"
                r += "| File | Lines | Change |\n|---|---|---|\n"
                for i in 0..<8 { r += "| `Hero\(i).swift` | \(i * 12 + 40) | Tighten **padding** and drop the `fixedSize` on row \(i) |\n" }
                r += "\n| Device | Width | Class | Header | Buttons | Notes |\n|---|---|---|---|---|---|\n"
                for i in 0..<6 { r += "| iPhone \(i + 13) | \(320 + i * 20) | compact | one line | stacked | the *subhead* wraps at \(i + 2) lines |\n" }
                r += "\n"
                for i in 0..<7 { r += "- Item \(i): change `padding(\(i))` to **\(i + 1)** in [Hero\(i)](https://example.com/\(i)), then re-run `swift test --filter Hero\(i)Tests`\n" }
                r += "\n```swift\nstruct Hero: View {\n    var body: some View {\n        VStack(spacing: 12) {\n            Text(\"Round \(n)\").font(.largeTitle)\n            Button(\"Start\") { start() }\n        }\n        .padding(24)\n    }\n}\n```\n\n"
                r += "The first paragraph explains why the nav wrapped: the logo took a fixed width and the links had no room to shrink, so the last link wrapped onto a second line and pushed the buttons down. The second paragraph explains the fix: let the links shrink first, then truncate. Nothing else needed to change, and the screenshots in the pane next door show the result at 320, 375 and 430 points.\n\n"
                for i in 0..<4 { r += "\(i + 1). Step \(i + 1): open `Hero\(i).swift`, make the change, build, and look at the pane.\n" }
                r += "\n```json\n{\"width\": 320, \"header\": \"one line\", \"buttons\": \"stacked\", \"round\": \(n)}\n```\n"
                return r
            }
            while seq < 400 {
                seq += 1
                // `-imageHistory`: every third message carries two pictures, and a long tool output
                // follows every second turn, the way a real working chat does.
                var pics: [ImageMeta] = []
                if ProcessInfo.processInfo.arguments.contains("-imageHistory"), seq % 3 == 0 {
                    let sent = [Self.harnessPicture(tall: seq % 2 == 0), Self.harnessPicture(tall: seq % 2 != 0)]
                    SentImages.keep(messageId: "u\(seq)", images: sent)
                    pics = sent.map { ImageMeta(mediaType: "image/png", size: $0.count) }
                }
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                          data: .user(id: "u\(seq)", text: "Round \(seq): check the layout again and fix anything that wraps.", images: pics, from: .ios, replyTo: nil)))
                for step in 0..<6 where seq < 400 {
                    seq += 1
                    t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                              data: .tool(id: "t\(seq)", name: step % 2 == 0 ? "Read" : "Edit",
                                                          detail: "Sources/Features/Home/Hero.swift", task: nil)))
                }
                if seq < 400 {
                    seq += 1
                    t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                              data: .assistant(id: "a\(seq)", text: reply(seq))))
                }
            }
        }
        // `-toolWorkTranscript`: the shape of the conversations that froze build 201
        // and 202 — five turns and about 450 events, nearly all of them tool calls
        // and their results between short replies, and little text (16 KB).
        if ProcessInfo.processInfo.arguments.contains("-toolWorkTranscript") {
            let tools = ["Read", "Edit", "Bash", "Grep", "Glob", "Write"]
            for turn in 0..<5 {
                seq += 1
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                          data: .user(id: "u\(seq)", text: "Round \(turn): keep going on the layout.", images: [], from: .ios, replyTo: nil)))
                seq += 1
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                          data: .session(claudeSessionId: "s\(turn)", model: "claude-opus-5-5", commands: [], models: [])))
                for cycle in 0..<9 {
                    seq += 1
                    t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                              data: .assistant(id: "a\(seq)", text: "Step \(cycle) of round \(turn): checking the files that changed and what they touch next. " + String(repeating: "More detail on what was found. ", count: 6))))
                    for step in 0..<5 {
                        seq += 1
                        let id = "t\(seq)"
                        t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                                  data: .tool(id: id, name: tools[step % tools.count],
                                                              detail: "Sources/Features/Home/Hero\(step).swift", task: nil)))
                        seq += 1
                        t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                                  data: .toolResult(toolId: id, ok: true, summary: "ok, 42 lines", images: [])))
                    }
                }
                seq += 1
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                          data: .assistant(id: "a\(seq)", text: "Done with round \(turn). The header holds at two lines and the buttons stack.")))
                seq += 1
                t.events.append(WireEvent(chatId: "c1", seq: seq, ts: at + Double(seq) * 1000,
                                          data: .turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: 1000, contextTokens: 5000)))
            }
        }
        // `-transcriptFile <path>`: wire events as the Mac sends them (a JSON array), in place of
        // the made-up ones: a real conversation that froze, replayed on the simulator.
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-transcriptFile"),
           i + 1 < ProcessInfo.processInfo.arguments.count,
           let data = try? Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.arguments[i + 1])),
           let events = try? JSONDecoder().decode([WireEvent].self, from: data) {
            t.events = events
            seq = events.last?.seq ?? seq
        }
        t.lastSeq = seq
        // Claude's line-up as the Mac sends it: the current versions, then the
        // older ones the CLI still offers, marked for the picker to fold away.
        t.models = [
            .init(id: "", label: "Default", hint: "Opus 5.5 · Best for everyday, complex tasks"),
            .init(id: "opus", label: "Opus 5.5", hint: "For complex work and everyday tasks"),
            .init(id: "claude-fable-5-1", label: "Fable 5.1", hint: "For your toughest challenges"),
            .init(id: "sonnet", label: "Sonnet 5", hint: "Efficient for routine tasks"),
            .init(id: "claude-opus-5", label: "Opus 5", hint: "Best for everyday, complex tasks", older: true),
            .init(id: "claude-opus-4-6", label: "Opus 4.6", hint: "Best for everyday, complex tasks", older: true)
        ]
        // `-realChat`: the events in Documents/realchat.json (rows for chat "c1") instead.
        if ProcessInfo.processInfo.arguments.contains("-realChat"), let real = realTranscript(), !real.isEmpty {
            var r = Transcript()
            for e in real { _ = r.apply(e) }
            r.models = t.models
            t = r
        }
        // `-withImages`: every way a picture reaches a conversation — two the
        // phone sent, a screenshot the agent wrote into its reply, and one it
        // handed over as a file — to open each one full screen and leave again.
        if ProcessInfo.processInfo.arguments.contains("-withImages") {
            seq = t.lastSeq + 1
            let sent = [Self.harnessPicture(tall: false), Self.harnessPicture(tall: true)]
            SentImages.keep(messageId: "u\(seq)", images: sent)
            _ = t.apply(WireEvent(chatId: "c1", seq: seq, ts: at, data: .user(
                id: "u\(seq)", text: "This is what it looks like on my phone.",
                images: sent.map { ImageMeta(mediaType: "image/png", size: $0.count) }, from: .ios, replyTo: nil)))
            seq = t.lastSeq + 1
            _ = t.apply(WireEvent(chatId: "c1", seq: seq, ts: at, data: .assistant(
                id: "a\(seq)", text: "Here is the hero after the fix:\n\n![The hero at 390pt](/Users/you/landing-page/.superagent/hero.png)\n\nThe headline holds at two lines.")))
            seq = t.lastSeq + 1
            _ = t.apply(WireEvent(chatId: "c1", seq: seq, ts: at, data: .file(
                id: "f\(seq)", path: "/Users/you/landing-page/.superagent/full-page.png", name: "full-page.png",
                workspaceId: "w-site", size: 120_000, mediaType: "image/png")))
        }
        // `-withPdf`: a reply that points at a PDF, for its card (first page, pages, size).
        if ProcessInfo.processInfo.arguments.contains("-withPdf") {
            seq = t.lastSeq + 1
            _ = t.apply(WireEvent(chatId: "c1", seq: seq, ts: at, data: .assistant(
                id: "a\(seq)", text: "The report is ready:\n\n[Quarterly report](/Users/you/landing-page/ok.pdf)")))
        }
        c.transcripts["c1"] = t
        // `-withConductor`: Main's own conversation: a request, its routing, a status.
        if ProcessInfo.processInfo.arguments.contains("-withConductor") {
            var m = Transcript()
            var n = 0
            func put(_ d: WireEventData) { n += 1; m.events.append(WireEvent(chatId: "cm", seq: n, ts: at - Double(30 - n) * 30_000, data: d)) }
            put(.user(id: "m1", text: "Fix the header wrap on phones (WD-284), and darken the footer.", images: [], from: .ios, replyTo: nil))
            put(.assistant(id: "m2", text: "Two separate pieces of work, so two sessions."))
            put(.tool(id: "mt1", name: "mcp__cove-browser__conductor_spawn_session", detail: "Fix the hero copy wrap on phones", task: nil, route: ToolRoute(ticket: 101, title: "WD-284 Tighten the hero copy")))
            put(.toolResult(toolId: "mt1", ok: true, summary: "Started a session.", images: []))
            put(.tool(id: "mt2", name: "mcp__cove-browser__conductor_spawn_session", detail: "Make the footer #111 on every page", task: nil, route: ToolRoute(ticket: 102, title: "Darken the footer")))
            put(.tool(id: "mt3", name: "mcp__cove-browser__conductor_send_to_session", detail: "Also check it at 320pt", task: nil, route: ToolRoute(ticket: 101)))
            put(.assistant(id: "m5", text: "Sent the 320pt check to WD-284 (#101). Want me to merge it when it is done?\n\n```ask\n{\"question\":\"Merge WD-284 when it finishes?\",\"multiple\":false,\"options\":[{\"label\":\"Yes, merge it\",\"hint\":\"Lands in main\"},{\"label\":\"Not yet\"}]}\n```"))
            put(.toolResult(toolId: "mt2", ok: true, summary: "Started a session.", images: []))
            put(.assistant(id: "m3", text: "WD-284 is working on the header. Darken the footer is waiting for you to allow `npm run build`."))
            // `-conductorMac`: the chat comes from a stand-in Mac, over the wire's decoder.
            if ProcessInfo.processInfo.arguments.contains("-conductorMac") {
                c.harnessConductorMac = ConductorHarnessMac(connection: c)
            } else {
                // `-conductorAsked`: your own messages are the last thing in it, still being answered.
                if args.contains("-conductorAsked") {
                    put(.user(id: "m6", text: "How is the 320pt check doing?", images: [], from: .ios, replyTo: nil))
                    put(.tool(id: "mt4", name: "mcp__cove-browser__conductor_list_sessions", detail: "", task: nil))
                    put(.user(id: "m7", text: "Still running?", images: [], from: .ios, replyTo: nil))
                }
                c.transcripts["cm"] = m
            }
        }
        c.transcripts["c2"] = Transcript(models: [
            .init(id: "gpt-5.6-codex", label: "GPT-5.6 Codex", hint: "Best coding model"),
            .init(id: "gpt-5.6-mini", label: "GPT-5.6 Mini", hint: "Fast and efficient")
        ])
        // Connected, without a socket: the harness is for looking at the app as
        // it is when everything is working.
        c.state = .connected
        // `-macAsleep`: the Mac is not answering (asleep, off the network), for the offline states.
        if ProcessInfo.processInfo.arguments.contains("-macAsleep") { c.state = .machineOffline }
        if args.contains("-relayQuota") { c.state = .quotaExhausted }
        // `-withPage` puts a page on that conversation, to see the mirror
        // beside it rather than only reasoning about the layout.
        if ProcessInfo.processInfo.arguments.contains("-withPage") {
            c.browsers["c1"] = WireBrowser(chatId: "c1", open: true, url: "https://superagent.computer",
                                           title: "Superagent", canGoBack: false, canGoForward: false, loading: false)
        }
        // `-streamReply`: the agent is writing an answer, in bursts as a real
        // one arrives: a few words, a pause, a long run at once.
        if ProcessInfo.processInfo.arguments.contains("-streamReply") {
            let reply = "The header was the problem. It collapsed below 400 points because the nav wrapped, so I gave the logo a fixed width and let the links shrink instead. The buttons stack rather than shrink, and the subhead takes a smaller step on a narrow screen."
            let live = c.stream("c1")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1200))
                var rest = Substring(reply)
                for size in [22, 6, 90, 4, 60, 500] {
                    guard !rest.isEmpty else { break }
                    live.append(String(rest.prefix(size)))
                    rest = rest.dropFirst(size)
                    try? await Task.sleep(for: .milliseconds(450))
                }
            }
        }
        // `-withBattery`: the Mac says its battery level.
        if ProcessInfo.processInfo.arguments.contains("-withBattery") {
            // `-batteryCharging 100`: that level, on power.
            let level = UserDefaults.standard.integer(forKey: "batteryCharging")
            c.battery = level > 0 ? WireBattery(percent: level, pluggedIn: true) : WireBattery(percent: 83, pluggedIn: false)
        }
        // `-withSaved`: two prompts set aside in the first chat.
        if ProcessInfo.processInfo.arguments.contains("-withSaved") {
            c.savedPrompts["c1"] = [
                WireSavedPrompt(id: "s1", text: "Make the pricing cards yearly by default", at: 2),
                WireSavedPrompt(id: "s2", text: "Check the sign-up form on a phone", at: 1)
            ]
        }
        // `-chatTitle "A long one"`: the first chat's title, to see the bar with real ones.
        if let title = UserDefaults.standard.string(forKey: "chatTitle"),
           let i = c.chats.firstIndex(where: { $0.id == "c1" }) { c.chats[i].title = title }
        // `-planAt 6`: the agent writes its to-do list 6 s after launch, so the bar gets its Tasks button while you
        // look at (or have open) something in it. `-planFlips 2` goes on emptying and refilling it every 2 s.
        let planAt = UserDefaults.standard.double(forKey: "planAt")
        if planAt > 0 {
            let flips = UserDefaults.standard.double(forKey: "planFlips")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(planAt))
                var filled = true
                while true {
                    let todos = filled ? [TaskInfo.Todo(text: "Check the review states", status: "in_progress"),
                                          TaskInfo.Todo(text: "Send the build", status: "completed")] : []
                    let seq = (c.transcripts["c1"]?.lastSeq ?? 0) + 1
                    c.apply(.event(WireEvent(chatId: "c1", seq: seq, ts: Date().timeIntervalSince1970 * 1000,
                                             data: .tool(id: "plan\(seq)", name: "TodoWrite", detail: "", task: TaskInfo(todos: todos)))))
                    guard flips > 0 else { return }
                    try? await Task.sleep(for: .seconds(flips))
                    filled.toggle()
                }
            }
        }
        // `-finishTurn`: a whole turn, the way the Mac sends one, over and
        // over: text streams in, the agent works with tools, streams again,
        // and the turn ends — every other round on an ask block. The moment a
        // reply finishes is what this is for (a stray dot moved on it).
        if ProcessInfo.processInfo.arguments.contains("-finishTurn") {
            c.watching.insert("c1")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                for round in 0..<(ProcessInfo.processInfo.arguments.contains("-once") ? 1 : 1000) {
                    @MainActor func event(_ data: WireEventData) {
                        let seq = (c.transcripts["c1"]?.lastSeq ?? 0) + 1
                        c.apply(.event(WireEvent(chatId: "c1", seq: seq, ts: Date().timeIntervalSince1970 * 1000, data: data)))
                    }
                    @MainActor func live(_ on: Bool) {
                        if let i = c.chats.firstIndex(where: { $0.id == "c1" }) { c.chats[i].live = on }
                    }
                    @MainActor func stream(_ text: String) async {
                        var rest = Substring(text)
                        for size in [18, 7, 70, 5, 40, 400] where !rest.isEmpty {
                            c.apply(.delta(chatId: "c1", text: String(rest.prefix(size))))
                            rest = rest.dropFirst(size)
                            try? await Task.sleep(for: .milliseconds(260))
                        }
                    }
                    event(.user(id: "fu\(round)", text: "Round \(round + 1): check the header on a phone.", images: [], from: .ios, replyTo: nil))
                    live(true)
                    try? await Task.sleep(for: .milliseconds(700))
                    let first = "Looking at the header first. It wraps below 400 points because the nav links do not shrink."
                    await stream(first)
                    event(.assistant(id: "fa\(round)", text: first))
                    for (n, tool) in ["Read", "Edit", "Bash"].enumerated() {
                        try? await Task.sleep(for: .milliseconds(500))
                        event(.tool(id: "ft\(round)-\(n)", name: tool, detail: "Sources/Features/Home/Header.swift", task: nil))
                    }
                    try? await Task.sleep(for: .milliseconds(600))
                    let ask = round % 2 == 1
                    let last = "Fixed: the logo has a fixed width now and the links shrink instead, so the header holds one line down to 320 points."
                        + (ask ? "\n\n```ask\n{\"question\":\"Ship it tonight?\",\"multiple\":false,\"options\":[{\"label\":\"Ship it\"},{\"label\":\"Wait\"}]}\n```" : "")
                    await stream(last)
                    event(.assistant(id: "fb\(round)", text: last))
                    // The Mac sends the turn's end a moment after its last
                    // message, and says the process stopped after that.
                    try? await Task.sleep(for: .milliseconds(300))
                    event(.turnEnd(ok: true, subtype: "success", costUsd: 0.02, tokens: 1200, contextTokens: 52_000))
                    try? await Task.sleep(for: .milliseconds(200))
                    live(false)
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
        // `-withSim`: and the simulator, for its picture in picture.
        if ProcessInfo.processInfo.arguments.contains("-withSim") {
            c.simulators["c1"] = WireSimulator(chatId: "c1", open: true,
                                               udid: "harness", device: "iPhone 17 Pro")
        }
        // `-agentReplies`: the agent answers the two messages one at a time,
        // each under a quote of the one it answers.
        if ProcessInfo.processInfo.arguments.contains("-agentReplies"), var t = c.transcripts["c1"] {
            let at = Date().timeIntervalSince1970 * 1000
            for text in ["> Make the headline shorter\n\nTwo lines now, same tone.",
                         "> error: ENOENT\n\nThat line is the cause."] {
                t.lastSeq += 1
                t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: at, data: .assistant(id: "r\(t.lastSeq)", text: text)))
            }
            c.transcripts["c1"] = t
        }
        // `-imageReply`: a reply with a picture in it — a tall screenshot, the
        // shape that used to sit as a sliver in a wide empty box.
        if ProcessInfo.processInfo.arguments.contains("-imageReply"), var t = c.transcripts["c1"] {
            t.lastSeq += 1
            t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: Date().timeIntervalSince1970 * 1000,
                                      data: .assistant(id: "img\(t.lastSeq)", text:
                                        "Here it is on the phone:\n\n![The app on a phone](https://superagent.computer/phone-app.png)\n\nThe header holds.")))
            c.transcripts["c1"] = t
        }
        // `-imageReply2`: a second reply with another picture, so the viewer has
        // a next one to swipe to.
        if ProcessInfo.processInfo.arguments.contains("-imageReply2"), var t = c.transcripts["c1"] {
            t.lastSeq += 1
            t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: Date().timeIntervalSince1970 * 1000,
                                      data: .assistant(id: "img\(t.lastSeq)", text:
                                        "And the settings:\n\n![The sidebar](https://superagent.computer/sidebar.png)\n\nSame look.")))
            c.transcripts["c1"] = t
        }
        // `-macApproval` / `-toolApproval`: the agent is waiting on a yes, to see
        // the card: one only the Mac can allow (using the Mac itself), and an
        // ordinary one the phone can answer.
        for (flag, tool, preview) in [
            ("-macApproval", "mcp__cove-browser__computer_use", "Use this Mac: see the screen, move the pointer, click and type in your apps, for this task."),
            ("-toolApproval", "Bash", "rm -rf build"),
            ("-longApproval", "Bash", HarnessApprovals.script)
        ] where ProcessInfo.processInfo.arguments.contains(flag) {
            guard var t = c.transcripts["c1"] else { continue }
            let at = Date().timeIntervalSince1970 * 1000
            t.lastSeq += 1
            t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: at,
                                      data: .approval(id: "gate-\(t.lastSeq)", toolName: tool, preview: preview,
                                                      approvalKind: flag == "-longApproval" ? "guardrail" : "permission", expiresAt: at + 600_000,
                                                      line: flag == "-longApproval" ? "Wants to run: git push --force-with-lease origin main" : nil,
                                                      risk: flag == "-longApproval" ? "force push" : nil)))
            c.transcripts["c1"] = t
        }
        HarnessApprovals.add(to: c)
        #if DEBUG
        TapWatch.startArriving(c)
        #endif
        // What a Mac with Brave installed answers, so the pill has something to show.
        c.browserChoices["c1"] = BrowserChoices(current: "builtin", browsers: [
            .init(id: "builtin", name: "Superagent"), .init(id: "brave", name: "Brave"), .init(id: "chrome", name: "Chrome")
        ])
        // `-macDraft`: the Mac reports words in its composer a moment after
        // the chat opens, and different ones a while later — to see the field
        // take the first and, once typed in, refuse the second.
        // The harness starts with empty composers: a draft left by the last
        // run would otherwise still be in the field (drafts are kept), and
        // tests that look for the empty field by its placeholder miss it.
        for key in ["draft:c1", "draftSynced:c1"] { UserDefaults.standard.removeObject(forKey: key) }
        if ProcessInfo.processInfo.arguments.contains("-macDraft") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                c.apply(.draft(chatId: "c1", text: "started on the Mac"))
                try? await Task.sleep(for: .seconds(10))
                c.apply(.draft(chatId: "c1", text: "older words from the Mac"))
            }
        }
        #if DEBUG
        if stormOn { c.chats.append(contentsOf: stormChats()); c.startStorm() }
        c.startLiveChat()
        if args.contains("-paletteScope"),
           let url = Bundle.main.url(forResource: "PaletteScopeFixture", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            struct Fixture: Decodable { var spaces: [WireSpace]; var tree: [WireGroup]; var chats: [WireChat] }
            if let fixture = try? JSONDecoder().decode(Fixture.self, from: data) {
                c.spaces = fixture.spaces; c.macActiveSpace = fixture.spaces.first?.id; c.pickedSpace = nil
                c.tree = fixture.tree; c.chats = fixture.chats
            }
        }
        #endif
        #if DEBUG
        if let scenario = arg("-sessionStartScenario") {
            c.seedSessionStartHarness(scenario, tag: arg("-sessionStartTag") ?? scenario)
        }
        #endif
        return c
    }

    @MainActor
    static func scrollHarness(chatId: String = "harness", turns: Int = 60) -> Connection {
        let machine = PairedMachine(id: "harness", name: "Harness", relay: "wss://example.invalid",
                                    deviceId: "harness-device", secret: Data(repeating: 7, count: 32),
                                    token: "harness", pairedAt: .now)
        let c = Connection(machine: machine)
        c.chats = [WireChat(id: chatId, workspaceId: "w", title: "Scroll harness", updatedAt: 0, live: false, preview: nil)]
        if ProcessInfo.processInfo.arguments.contains("-composerStudy") {
            c.state = .connected
            c.chats = (0..<18).map { index in
                WireChat(id: index == 0 ? chatId : "study-\(index)", workspaceId: "w",
                         title: "Sample conversation \(index + 1)", updatedAt: 0,
                         live: index == 0 && !ProcessInfo.processInfo.arguments.contains("-studyIdle"), preview: nil)
            }
            var choices = harnessAccounts(current: nil)
            choices.claude = choices.claude.enumerated().map { index, account in
                var account = account
                account.name = index == 0 ? "Personal" : "Sample account \(index + 1)"
                account.detail = "Sample account"
                return account
            }
            c.accounts[chatId] = choices
        }
        var t = Transcript()
        var seq = 0
        let now = Date().timeIntervalSince1970 * 1000
        for i in 0..<turns {
            seq += 1
            t.events.append(WireEvent(chatId: chatId, seq: seq, ts: now,
                                      data: .user(id: "u\(i)", text: "Question \(i + 1). Does the transcript stay at the end?",
                                                  images: [], from: .ios, replyTo: nil)))
            seq += 1
            // Deliberately uneven heights: a LazyVStack estimating uniform rows
            // is exactly what made the old scrollTo land on blank space.
            let body = String(repeating: "Reply \(i + 1) line. ", count: 3 + (i % 9) * 7)
            t.events.append(WireEvent(chatId: chatId, seq: seq, ts: now,
                                      data: .assistant(id: "a\(i)", text: body)))
            seq += 1
            t.events.append(WireEvent(chatId: chatId, seq: seq, ts: now,
                                      data: .turnEnd(ok: true, subtype: "success", costUsd: 0.0123, tokens: 900 + i, contextTokens: 40_000 + i * 800)))
        }
        if ProcessInfo.processInfo.arguments.contains("-pdfHarness") {
            seq += 1
            t.events.append(WireEvent(chatId: chatId, seq: seq, ts: now,
                data: .user(id: "updf", text: "Send me the report as a PDF", images: [], from: .ios, replyTo: nil)))
            seq += 1
            t.events.append(WireEvent(chatId: chatId, seq: seq, ts: now, data: .assistant(id: "apdf", text: """
            Here is the quarterly report.

            [Quarterly report](/tmp/harness/ok.pdf)

            And the long one, plus two that will not open:

            [Full archive (200 pages)](/tmp/harness/big.pdf)

            [Notes](/tmp/harness/fake.pdf)

            [Gone](/tmp/harness/missing.pdf)
            """)))
            seq += 1
            t.events.append(WireEvent(chatId: chatId, seq: seq, ts: now,
                data: .turnEnd(ok: true, subtype: "success", costUsd: 0.01, tokens: 900, contextTokens: 40_000)))
        }
        var replayEvents: [WireEvent]?
        if let real = realTranscript(), !real.isEmpty {
            replayEvents = real
            t = Transcript()
            for e in real { _ = t.apply(e) }
            seq = t.lastSeq
        }
        if ProcessInfo.processInfo.arguments.contains("-composerStudy") {
            // A readable fictional tail also makes the UI checks self-contained
            // on CI, where there is deliberately no private store export.
            let end: [WireEventData] = [
                .user(id: "study-user", text: "Please review the layout on a narrow screen, including long replies and attachments.", images: [], from: .ios, replyTo: nil),
                .assistant(id: "study-assistant", text: "The message stays readable, and the controls keep their space.\n\n- Attach and dictate are on the left.\n- Stop and send stay together.\n- Settings continue horizontally.\n\nThe conversation scrolls beneath the floating dock."),
                .tool(id: "study-tool", name: "Read", detail: "Sources/Layout.swift", task: nil),
                .toolResult(toolId: "study-tool", ok: false, summary: "The sample file is unavailable. The draft stays here so you can try again.", images: [])
            ]
            for data in end {
                seq += 1
                let event = WireEvent(chatId: chatId, seq: seq, ts: now, data: data)
                t.events.append(event)
                replayEvents?.append(event)
            }
        }
        t.lastSeq = max(t.lastSeq, seq)
        // Transcript.apply retains a bounded tail. Replay the original event sequence,
        // not that trimmed tail, so the receiver sees every sequence number.
        let incoming = replayEvents ?? t.events
        if ProcessInfo.processInfo.arguments.contains("-composerStudy") {
            print("[composer-study] source \(incoming.count) events; \(c.chats.count) chats; retained \(t.events.count)")
        }
        // Delivered after the view appears, the way the Mac's replay actually
        // arrives. Handing the transcript over before first layout hid the
        // exact bug this harness is for.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            // In batches, the way the Mac's replay actually lands: session.ts
            // sends one `event` frame per event and the phone appends them as
            // they arrive. Handing the whole transcript over in one assignment
            // is not the same thing, and hid the bug this harness exists for.
            // Static layout comparisons reuse the full transcript. The default
            // harness still tests incremental arrival, separately.
            if ProcessInfo.processInfo.arguments.contains("-studySnapshot") {
                c.transcripts[chatId] = t
                return
            }
            var live = Transcript()
            var i = 0
            while i < incoming.count {
                let end = min(i + 9, incoming.count)
                for e in incoming[i..<end] { _ = live.apply(e) }
                c.transcripts[chatId] = live
                i = end
                try? await Task.sleep(for: .milliseconds(40))
            }
            if ProcessInfo.processInfo.arguments.contains("-composerStudy") {
                print("[composer-study] replay complete: \(incoming.count) delivered, \(live.events.count) retained")
            }

        }
        // Pretend the Mac has a page open for this chat, so the docked mirror
        // above the transcript can be exercised too.
        if ProcessInfo.processInfo.arguments.contains("-withSim") {
            c.simulators[chatId] = WireSimulator(chatId: chatId, open: true,
                                                 udid: "harness", device: "iPhone 17 Pro · iOS 26.5")
        }
        if ProcessInfo.processInfo.arguments.contains("-withPage") {
            c.browsers[chatId] = WireBrowser(chatId: chatId, open: true,
                                         url: "https://superagent.computer", title: "Superagent",
                                             canGoBack: false, canGoForward: false, loading: false)
        }
        return c
    }
}


/// A file the agent asked to show, from the Mac's `open_file` tool.
struct OpenFileRequest: Identifiable, Equatable, Sendable {
    var workspaceId: String
    var path: String
    /// The conversation that asked. nil means the workspace's own agent, which
    /// any of its chats may show.
    var chatId: String?
    var id: String { "\(workspaceId)|\(path)|\(chatId ?? "")" }
}

// MARK: - Remote control harness
//
// A Mac that is not there: asks, shows a code (123456), then a drawn desktop,
// so the whole flow and both layouts can be looked at and tested without one.
// Launch with `-remoteHarness` (and `-remoteState idle|asking|code|active|paused|ended`).
extension Connection {
    func harnessRemoteRequest() {
        remote = WireRemote(available: true, state: .asking)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            if self?.remote?.state == .asking { self?.remote = WireRemote(available: true, state: .code, triesLeft: 3) }
        }
    }

    func harnessRemoteCode(_ code: String) throws {
        guard code == "123456" else {
            let left = max(0, (remote?.triesLeft ?? 3) - 1)
            remote = WireRemote(available: true, state: .code, triesLeft: left)
            throw RpcError(code: "bad-params", message: "That is not the code on the Mac. \(left) tries left.")
        }
        harnessStartScreen()
    }

    func harnessRemoteEnd() {
        harnessFeeder?.cancel()
        remote = WireRemote(available: true, state: .idle, ended: "stopped-on-phone")
    }

    func harnessSetRemote(_ r: WireRemote) { remote = r }
    func harnessConnected() { state = .connected }

    func harnessStartScreen(paused: Bool = false) {
        remote = WireRemote(available: true, state: .active,
                            display: .init(name: "Built-in Retina Display", width: 1512, height: 982),
                            paused: paused ? "secret" : nil, pausedBy: paused ? "1Password" : nil)
        harnessFeeder?.cancel()
        let pipe = remoteScreen
        harnessFeeder = Task.detached(priority: .utility) {
            let desktop = Self.harnessDesktop(blink: false)
            func frame(_ jpeg: Data, key: Bool, x: Int, y: Int, w: Int, h: Int, seq: Int, cursor: (Double, Double)) -> WireScreenFrame {
                WireScreenFrame(seq: seq, w: 1440, h: 900, x: x, y: y, rw: w, rh: h, key: key,
                                jpeg: jpeg.base64EncodedString(), cursor: .init(x: cursor.0, y: cursor.1))
            }
            var seq = 1
            var tick = 0
            while !Task.isCancelled {
                if tick < 3 || tick % 40 == 0 {
                    // A whole picture, now and then, as the Mac sends.
                    if !paused { pipe.ingest(frame(desktop, key: true, x: 0, y: 0, w: 1440, h: 900, seq: seq, cursor: (0.5, 0.45))) }
                } else if !paused {
                    // A piece: the text cursor blinking in the note.
                    let on = tick % 2 == 0
                    let piece = Self.harnessBlink(on: on)
                    pipe.ingest(frame(piece, key: false, x: 640, y: 312, w: 16, h: 32, seq: seq,
                                      cursor: (0.5 + 0.04 * sin(Double(tick) / 6), 0.45)))
                }
                seq += 1; tick += 1
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    nonisolated static func harnessDesktop(blink: Bool) -> Data {
        let size = CGSize(width: 1440, height: 900)
        let r = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let img = r.image { g in
            let c = g.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let grad = CGGradient(colorsSpace: space, colors: [UIColor(red: 0.98, green: 0.62, blue: 0.5, alpha: 1).cgColor,
                                                               UIColor(red: 0.35, green: 0.3, blue: 0.62, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            c.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: 900), options: [])
            // menu bar
            UIColor(white: 1, alpha: 0.55).setFill(); c.fill(CGRect(x: 0, y: 0, width: 1440, height: 30))
            let bar: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UIColor.black]
            "  Notes    File    Edit    View    Window    Help".draw(at: CGPoint(x: 12, y: 6), withAttributes: bar)
            "Sun 1 Nov  11:57".draw(at: CGPoint(x: 1290, y: 6), withAttributes: bar)
            // a window
            let w = CGRect(x: 360, y: 150, width: 720, height: 480)
            UIColor.black.withAlphaComponent(0.25).setFill(); c.fill(w.offsetBy(dx: 0, dy: 14).insetBy(dx: 6, dy: 0))
            UIColor(white: 0.97, alpha: 1).setFill(); UIBezierPath(roundedRect: w, cornerRadius: 12).fill()
            UIColor(white: 0.9, alpha: 1).setFill(); c.fill(CGRect(x: w.minX, y: w.minY + 12, width: w.width, height: 28))
            for (i, col) in [UIColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                col.setFill(); c.fillEllipse(in: CGRect(x: w.minX + 14 + CGFloat(i) * 22, y: w.minY + 16, width: 13, height: 13))
            }
            let h1: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: UIColor.black]
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor(white: 0.2, alpha: 1)]
            "Shopping list".draw(at: CGPoint(x: w.minX + 40, y: w.minY + 70), withAttributes: h1)
            for (i, line) in ["Oat milk", "Coffee beans", "Lemons", "Superagent stickers"].enumerated() {
                line.draw(at: CGPoint(x: w.minX + 40, y: w.minY + 140 + CGFloat(i) * 38), withAttributes: body)
            }
            // dock
            UIColor(white: 1, alpha: 0.45).setFill()
            UIBezierPath(roundedRect: CGRect(x: 470, y: 820, width: 500, height: 70), cornerRadius: 22).fill()
            for i in 0..<8 {
                UIColor(hue: CGFloat(i) / 8, saturation: 0.55, brightness: 0.95, alpha: 1).setFill()
                UIBezierPath(roundedRect: CGRect(x: 488 + CGFloat(i) * 60, y: 832, width: 48, height: 48), cornerRadius: 11).fill()
            }
        }
        return img.jpegData(compressionQuality: 0.8) ?? Data()
    }

    nonisolated static func harnessBlink(on: Bool) -> Data {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 32), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        return r.image { g in
            UIColor(white: 0.97, alpha: 1).setFill(); g.fill(CGRect(x: 0, y: 0, width: 16, height: 32))
            if on { UIColor.systemBlue.setFill(); g.fill(CGRect(x: 7, y: 2, width: 2, height: 28)) }
        }.jpegData(compressionQuality: 0.9) ?? Data()
    }
}


/// Pictures agents sent, kept while the app runs so a list does not fetch one twice.
final class AgentImageCache: @unchecked Sendable {
    static let shared = AgentImageCache()
    private let cache = NSCache<NSString, NSData>()
    func get(_ k: String) -> Data? { cache.object(forKey: k as NSString) as Data? }
    func set(_ k: String, _ v: Data) { cache.setObject(v as NSData, forKey: k as NSString, cost: v.count) }
}
