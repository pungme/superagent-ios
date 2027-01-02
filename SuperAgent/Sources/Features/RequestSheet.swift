import SwiftUI

/// A key's or a login's request to put before the person, wherever they are.
struct RequestToAnswer: Identifiable, Hashable {
    var machineId: String? = nil
    let chatId: String
    let requestId: String
    var toolName: String?
    /// What the card that led here said, until the request itself is there.
    var words: String = ""
    /// From a Conductor's page or list: everything that waits in that project, one after another, this one first.
    var project: WireWorkspace?
    var open: [Decision] = []
    /// From the Live Activity: everything that waits on this Mac, in every project. `chatId` is where an older Mac leads.
    var everything = false
    var id: String { machineId.map { $0 + ":" + requestId } ?? requestId }

    init(chatId: String, approval a: WireConductorSession.Approval) {
        (self.chatId, requestId, toolName, words) = (chatId, a.requestId, a.toolName, a.words)
    }
    /// `at`: the agent whose decision comes first; without one the first in order. nil when nothing waits.
    init?(in project: WireWorkspace, sessions: [WireConductorSession], at chatId: String? = nil) {
        self.init(in: project, open: Decision.open(sessions), at: chatId)
    }
    init?(in project: WireWorkspace, open: [Decision], at chatId: String? = nil) {
        guard let first = open.first(where: { $0.session.chatId == chatId }) ?? open.first else { return nil }
        self.init(first)
        self.project = project
        self.open = open
    }
    init(everythingOn machineId: String, chatId: String) {
        (self.machineId, self.chatId, requestId, everything) = (machineId, chatId, "everything", true)
    }
    init(_ d: Decision) {
        let a = d.session.approval
        (chatId, requestId, toolName, words) = (d.session.chatId, a?.requestId ?? d.id, a?.toolName, a?.words ?? "")
    }
    init(chatId: String, ask: SecureAsk) {
        (self.chatId, requestId, toolName, words) = (chatId, ask.id, nil, ask.title)
    }

    /// Use of a key or a login: the Mac's own copy by its id is about these.
    var isSecure: Bool { ["__run_with_key", "__sign_in"].contains { (toolName ?? "").hasSuffix($0) } }

    /// The key box: a key is pasted on the Mac only.
    var isKeyBox: Bool { (toolName ?? "").hasSuffix("__ask_for_key") || requestId.hasPrefix("key-") }
}

/// Where a request is among a conversation's events.
enum OpenRequest {
    static func card(_ id: String, in events: [WireEvent]) -> SecureAsk? {
        for e in events.reversed() { if case let .secureAsk(ask, _) = e.data, ask.id == id { return ask } }
        return nil
    }

    /// The newest request still waiting, and whether the agent went on under it: the card outlives the call that
    /// asked (15 minutes), so it is often not the last thing in its chat (2026-12-30).
    static func waiting(in events: [WireEvent], now: Date = .now) -> (ask: SecureAsk, buried: Bool)? {
        var ended = Set<String>(), after = false
        for e in events.reversed() {
            switch e.data {
            case let .approvalEnd(id, _, _, _): ended.insert(id)
            case let .secureAsk(ask, _):
                if !ended.contains(ask.id), ask.expires > now { return (ask, after) }
                after = true
            case .assistant, .user, .notice, .file, .approval: after = true
            default: break
            }
        }
        return nil
    }

    enum Show: Equatable {
        /// Not in what this phone holds of the chat (yet).
        case wait
        /// The end of the chat, as it opens, is the place.
        case here
        case sheet(SecureAsk)
    }

    /// What a chat shows that was opened for a request. `id`: the one that was named (a notification, an agent's card):
    /// that one and no other, also when it is over (its card says so). Without a name (an older Mac): the newest waiting.
    static func show(_ id: String?, in events: [WireEvent], now: Date = .now) -> Show {
        let newest = waiting(in: events, now: now)
        guard let id else { return newest.map { $0.buried ? .sheet($0.ask) : .here } ?? .wait }
        if let ask = card(id, in: events) { return newest?.ask.id == id && newest?.buried == false ? .here : .sheet(ask) }
        let ordinary = events.contains { if case let .approval(a, _, _, _, _, _, _, _) = $0.data { a == id } else { false } }
        return ordinary ? .here : .wait
    }

    /// The card that "Show again" put up in place of `old`: the same question under a new id.
    static func again(_ old: SecureAsk, in events: [WireEvent]) -> SecureAsk? {
        guard let w = waiting(in: events)?.ask, w.id != old.id, w.what == old.what, w.command == old.command else { return nil }
        return w
    }
}

extension View {
    /// "Open to answer": the request itself over whatever is on screen. `done` when it goes.
    func answersRequest(_ request: Binding<RequestToAnswer?>, on connection: Connection, done: @escaping () -> Void = {}) -> some View {
        sheet(item: request, onDismiss: done) { RequestSheet(connection: connection, request: $0).presentationDetents([.large]) }
    }
}

/// "Waiting for you": one request, or, from a Conductor's page, everything that waits in the project, one after another
/// (2026-12-30, "user can go through it one by one"). An answer goes on to the next; Back and Later answer nothing.
struct RequestSheet: View {
    let connection: Connection
    let request: RequestToAnswer
    /// Another Mac is named under this sheet (`WaitingElsewhere`): the way there must outlive the last answer here.
    var moreElsewhere = false
    /// Leads to a chat: the Mac does not know everything that waits (an older one), or it cannot be shown here.
    var openChat: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    /// What waits in all projects, as far as it was read.
    @State private var board = CardBoard()
    /// The Mac said once what waits in all projects.
    private var heard: Bool { board.needs != nil }
    /// A tap that was on its way when a card came, or when another took its place, answers nothing: the one guard for
    /// every step (each request is followed under its own id).
    @State private var answerRest = AnswerRest()
    @State private var walk: DecisionWalk
    @State private var moving: Task<Void, Never>?
    /// What the card on the sheet says of its request, for the title.
    @State private var title = RequestStanding.waiting.title
    /// A swipe to the one beside it only looks.
    @State private var swipe = PageSwipe()
    @State private var width: CGFloat = 0
    /// What the Mac said while a card was under a finger or on its way: taken once it stands.
    @State private var heldBack: [Decision]?
    /// An answer was about to go on to the next when the finger took the card.
    @State private var goesOn = false
    /// Typed or ticked and not sent, by request.
    @State private var drafts: [String: AskDraft] = [:]
    @State private var underWay = AnswersUnderWay()
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(connection: Connection, request: RequestToAnswer, moreElsewhere: Bool = false, openChat: @escaping (String) -> Void = { _ in }) {
        self.connection = connection
        self.moreElsewhere = moreElsewhere
        self.openChat = openChat
        self.request = request
        let open = request.project == nil ? [] : request.open
        let first = open.first { $0.id == "a:" + request.requestId || $0.id == request.requestId }
        _walk = State(initialValue: DecisionWalk(open, at: first?.id))
    }

    private var several: Bool { walk.round.count > 1 }
    private var heading: String {
        let words = walk.round.isEmpty && board.nothing ? "Nothing waiting" : walk.title(card: title)
        return moreElsewhere && words == "Nothing waiting" ? "Nothing waiting here" : words
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if several, !walk.ended { steps }
                ZStack {
                    ForEach(pages, id: \.self) { id in
                        let i = place(id)
                        page(id)
                            .allowsHitTesting(!swipe.active)
                            .accessibilityHidden(i != 0)
                            // The title is about the one on screen.
                            .transformPreference(RequestTitle.self) { if i != 0 { $0 = nil } }
                            .environment(\.layoutDirection, direction)
                            .modifier(PagePlace(swipe: swipe, index: i, width: width, mirrored: direction == .rightToLeft))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.layoutDirection, .leftToRight)
                // The whole sheet wide, with what lies beside the cards (the clock on an open iPhone Duo): a neighbour
                // comes in from its edge.
                .onGeometryChange(for: CGFloat.self) { $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing } action: { width = $0 }
                .contentShape(Rectangle())
                .gesture(SidewaysPan(allowed: { several && !walk.ended && width > 0 }, began: hold,
                                     moved: { swipe.drag(pages($0)) }, ended: { swipe.release(speed: pages($0 ?? 0), goes: look) }))
                .onChange(of: walk.cur) { answerRest.arrived() }
                if several, !walk.ended { moves.allowsHitTesting(!swipe.active) }
            }
            // Nothing glides: what is drawn is where it can be tapped.
            .transaction { $0.animation = nil }
            .background(Theme.content)
            // In the title, so nothing below it moves when the link drops.
            .navigationTitle(connection.state != .connected ? "Not connected to your Mac" : heading)
            .onPreferenceChange(RequestTitle.self) { title = $0 ?? RequestStanding.waiting.title }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close").accessibilityIdentifier("request-close")
                }
            }
        }
        .accessibilityIdentifier("request-sheet")
        .task { await follow() }
        .onChange(of: board.news) { show() }
        // The keyboard of the chat under it would cover the answers. Once: a chat that is only just opening leaves it
        // alone while this is up (ChatView.focusForKeyboard).
        .onAppear { KeyboardRoom.sheetCame() }
        .onDisappear { KeyboardRoom.sheetWent(); moving?.cancel() }
    }

    // MARK: One card beside another

    private static let rest = "rest"
    /// What is drawn: the one on screen, and only while a finger has it the ones beside it. Each by its own id, so a card
    /// that arrives is the very one that came in.
    private var pages: [String] {
        guard !walk.ended, let cur = walk.cur else { return [Self.rest] }
        return swipe.active ? [walk.beside(-1), cur, walk.beside(1)].compactMap { $0 } : [cur]
    }
    private func place(_ id: String) -> Int {
        guard let i = walk.round.firstIndex(of: id) else { return 0 }
        return i + 1 - walk.position
    }

    /// Each opens at its top, however far down the one before was read; nothing moves under who reads or writes.
    private func page(_ id: String) -> some View {
        ScrollView {
            Group {
                if let d = walk.items[id], !walk.ended { step(d) }
                else if walk.ended { end }
                else if request.everything { nothingYet }
                else { RequestCard(connection: connection, request: request) { _ in dismiss() } }
                // Under it, so it moves nothing that can be tapped.
                if connection.state == .connected, !board.unread.isEmpty { unread }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // On the content itself: what a sheet shows gets nothing from the chat's or the list's own guard.
        .environment(\.answerRest, answerRest)
        .environment(\.answersUnderWay, underWay)
        .onScrollPhaseChange { _, phase in
            if place(id) == 0 { answerRest.scrolling = phase == .interacting || phase == .decelerating }
        }
    }

    /// Points to the right, in pages towards the next.
    private func pages(_ x: CGFloat) -> CGFloat { -x / max(width, 1) * (direction == .rightToLeft ? -1 : 1) }

    private func hold() {
        answerRest.held = true
        underWay.moving = true
        if moving != nil { moving?.cancel(); moving = nil; goesOn = true }
        swipe.still = reduceMotion
        swipe.begin(before: walk.beside(-1) != nil, after: walk.beside(1) != nil, stands: stands)
    }
    /// To the one beside it. Nothing is answered, put off or taken off the list.
    private func look(_ step: Int) {
        guard step != 0, let id = walk.beside(step) else { return }
        goesOn = false
        walk.look(at: id)
    }
    /// It stands: what the Mac said meanwhile, and the pause before anything on it takes a tap.
    private func stands() {
        if let now = heldBack { heldBack = nil; take(now) }
        answerRest.arrived()
        answerRest.held = false
        underWay.moving = false
        if goesOn, let id = walk.cur, walk.done[id]?.here == true { goOn(from: id) }
        goesOn = false
    }
    /// What waits now. Never while a card is on its way: it, and the one that comes in, stay what they are.
    private func take(_ now: [Decision]) {
        if swipe.active { heldBack = now; return }
        var next = walk.round.isEmpty ? DecisionWalk(now) : walk
        next.sync(now)
        if next != walk { walk = next }
    }

    // MARK: Where the person is

    private var steps: some View {
        HStack(spacing: 10) {
            Text("\(walk.position) of \(walk.round.count)").superFont(14, weight: .semibold).foregroundStyle(CD.needsYou)
                .monospacedDigit().fixedSize()
                .accessibilityLabel("Decision \(walk.position) of \(walk.round.count)")
                .accessibilityValue(walk.current.map { $0.session.titleWithoutKey } ?? "")
                // What a swipe does, without one.
                .accessibilityAdjustableAction { if !swipe.active { look($0 == .increment ? 1 : -1) } }
                .accessibilityIdentifier("decision-count")
            HStack(spacing: 4) {
                ForEach(walk.round, id: \.self) { id in
                    PageMark(swipe: swipe, index: place(id), color: color(id), current: walk.done[id]?.here == true ? CD.done : CD.needsYou,
                             ring: walk.later.contains(id))
                        .frame(maxWidth: .infinity).frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 8)
    }
    private func color(_ id: String) -> Color {
        if walk.done[id] != nil { return CD.done }
        return walk.later.contains(id) ? .clear : Theme.borderStrong
    }

    private var moves: some View {
        let over = walk.cur.flatMap { walk.done[$0] }
        return HStack {
            Button { moving?.cancel(); moving = nil; walk.back() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(walk.position == 1)
                .accessibilityHint("The one before. Nothing is answered.")
                .accessibilityIdentifier("decision-back")
            Spacer()
            if over == nil {
                Button("Later") { walk.putOff() }
                    .accessibilityHint("Goes on. Nothing is answered, the agent keeps waiting.")
                    .accessibilityIdentifier("decision-later")
            } else if over?.here == false || moving == nil {
                Button("Next") { walk.goOn() }.accessibilityIdentifier("decision-next")
            }
        }
        // The largest text has no room for both words: they get a little smaller, never a second line.
        .lineLimit(1).minimumScaleFactor(0.5)
        .superFont(16, weight: .medium)
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(Theme.textPrimary)
        .padding(.horizontal, 18).padding(.vertical, 8)
    }

    /// Opened from the Live Activity, and the Mac has not said yet what waits, or nothing waits any more.
    @ViewBuilder private var nothingYet: some View {
        // With only unread projects, the lines about them say it all.
        if board.unread.isEmpty || board.nothing || connection.state != .connected { HStack(spacing: 8) {
            if !board.nothing { ProgressView() }
            Text(board.nothing ? "Everything was answered in the meantime."
                 : connection.state == .connected ? "Getting what waits for you…" : "Not connected to your Mac. What waits for you shows here once it is back.")
                .superFont(14).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("request-loading") }
    }

    /// Projects whose list cannot be read now: said in words, with a way to the first chat that waits there.
    private var unread: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(board.unread) { u in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(connection.tree.flatMap(\.workspaces).first { $0.id == u.id }?.name ?? "One project") can’t be read right now")
                            .superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        Text("\(u.waiting == 1 ? "1 thing waits" : "\(u.waiting) things wait") for you there. Trying again.")
                            .superFont(13).foregroundStyle(Theme.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button("Open chat") { lead(to: u.chat) }
                        .superFont(14, weight: .semibold).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.textPrimary).fixedSize()
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .contain).accessibilityIdentifier("needs-unread")
            }
        }
        .padding(.top, 14)
    }

    private func lead(to chat: String) {
        dismiss()
        openChat(chat)
    }

    // MARK: One decision

    @ViewBuilder private func step(_ d: Decision) -> some View {
        let over = walk.done[d.id]
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if let over, !over.here {
                    // Answered elsewhere, or over: what it was, and nothing left to tap.
                    VStack(alignment: .leading, spacing: 10) {
                        who(d)
                        Text(d.session.approval?.words ?? d.session.ask?.choices?.question ?? "")
                            .superFont(15).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 4)
                } else if d.chatOnly {
                    VStack(alignment: .leading, spacing: 12) {
                        who(d)
                        Text("It waits for you. What it asks is shown in its chat.")
                            .superFont(15).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        Button { lead(to: d.session.chatId) } label: { Text("Open chat").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg).controlSize(.large)
                            .accessibilityIdentifier("decision-open-chat")
                    }
                    .padding(.horizontal, 4)
                } else if let a = d.session.approval, d.plain || AgentApproval.opensChat(a) {
                    RequestCard(connection: connection, request: RequestToAnswer(d)) { settle(d, $0) }
                } else if let a = d.session.approval {
                    VStack(alignment: .leading, spacing: 10) {
                        who(d)
                        PlainRequest(connection: connection, approval: a, over: over != nil) { settle(d, $0) }
                    }
                } else if let c = d.session.ask?.choices {
                    QuestionStep(connection: connection, project: d.project ?? request.project, decision: d, choices: c, over: over != nil, who: who(d),
                                 draft: Binding { drafts[d.id] ?? AskDraft() } set: { drafts[d.id] = (drafts[d.id] ?? AskDraft()).taking($0, held: answerRest.held) }) { settle(d, $0) }
                }
            }
            .allowsHitTesting(over == nil)
            if let over {
                Label { Text(over.here ? over.text : "Answered somewhere else, or no longer waiting.") } icon: {
                    if over.here { Image(systemName: "checkmark").foregroundStyle(CD.done) }
                }
                .superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("decision-answered")
            }
        }
    }

    private func who(_ d: Decision) -> some View {
        HStack(spacing: 10) {
            AgentTile(topic: d.session.topic, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(d.session.titleWithoutKey.isEmpty ? "Untitled" : d.session.titleWithoutKey)
                    .superFont(16, weight: .semibold).foregroundStyle(Theme.textPrimary).fixedSize(horizontal: false, vertical: true)
                Text([(d.project ?? request.project)?.name, d.session.ref].compactMap { $0 }.joined(separator: " · "))
                    .superFont(12.5).foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var end: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label { Text(walk.answered == 0 ? "Nothing answered" : moreElsewhere ? "That’s all on this Mac" : "That’s all") } icon: {
                if walk.answered > 0 { Image(systemName: "checkmark").foregroundStyle(CD.done) }
            }
            .superFont(20, weight: .semibold).foregroundStyle(Theme.textPrimary)
            .accessibilityIdentifier("decision-end")
            if walk.answered > 0 {
                Text(sent)
                    .superFont(14).foregroundStyle(Theme.textSecondary)
            }
            ForEach(walk.open.compactMap { walk.items[$0] }) { d in
                HStack(spacing: 10) {
                    who(d)
                    Spacer(minLength: 6)
                    Button("Decide now") { walk.show(d.id) }
                        .superFont(14, weight: .semibold).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.textPrimary)
                        .fixedSize()
                        .accessibilityIdentifier("decision-now")
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Button { dismiss() } label: { Text("Close").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg).controlSize(.large)
                .accessibilityIdentifier("decision-close")
        }
        .padding(.top, 10)
    }

    private var sent: String {
        let all = walk.done.filter(\.value.here).keys, own = all.filter { walk.items[$0]?.main == true }.count
        if own == all.count { return own == 1 ? "Your answer is with the Conductor." : "Your \(own) answers are with the Conductor." }
        if own > 0 { return "Your \(all.count) answers are with the agents and the Conductor." }
        return all.count == 1 ? "Your answer is with its agent." : "Your \(all.count) answers are with their agents."
    }

    // MARK: On to the next

    /// What became of it while it was on screen. Out of time is said on the card.
    static func settled(_ end: ApprovalStates.End?) -> String? {
        RequestStanding.of(end).line()
    }

    /// After an answer. One alone just goes, as ever, unless more waits: here, in a project not read yet, or on another Mac.
    static func stays(several: Bool, incomplete: Bool, moreElsewhere: Bool) -> Bool { several || incomplete || moreElsewhere }

    private func settle(_ d: Decision, _ text: String) {
        walk.settle(d.id, text)
        guard Self.stays(several: several, incomplete: board.incomplete, moreElsewhere: moreElsewhere) else { return dismiss() }
        guard walk.cur == d.id else { return }
        // Under a finger it stays; it goes on once it is let go and still on screen.
        if swipe.active { goesOn = true } else { goOn(from: d.id) }
    }
    private func goOn(from id: String) {
        moving?.cancel()
        moving = Task {
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            moving = nil
            if walk.cur == id { walk.goOn() }
        }
    }

    /// What waits now, as the Mac has it.
    private func follow() async {
        #if DEBUG
        if HarnessApprovals.opened == nil { HarnessApprovals.opened = .now }
        #endif
        if request.everything { return await followEverything() }
        guard let project = request.project else { return }
        while !Task.isCancelled {
            if let now = try? await connection.conductorState(workspaceId: project.id), !Task.isCancelled {
                take(Decision.open(now))
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

extension RequestSheet {
    /// The same over all projects. Until the link is there it waits; a Mac that has no such list leads to the chat.
    /// The projects are read beside it: one that is silent holds up neither the others nor what is new.
    private func followEverything() async {
        await withDiscardingTaskGroup { group in
            while !Task.isCancelled {
                do {
                    try await connection.hearNeeds(board)
                    group.addTask { await connection.readNeeds(board) }
                } catch let e as RpcError where !heard && e.code == "bad-params" {
                    return lead(to: request.chatId)
                } catch {}
                try? await Task.sleep(for: .seconds(heard ? 3 : 1))
            }
        }
    }
    /// What is there so far. The one on screen is never replaced (`DecisionWalk.sync`).
    private func show() {
        guard !Task.isCancelled, heard else { return }
        take(board.decisions(in: connection.tree.flatMap(\.workspaces)))
    }
}

/// An agent's permission with its whole command, answered under the same guard as everywhere (ApprovalCard).
private struct PlainRequest: View {
    let connection: Connection
    let approval: WireConductorSession.Approval
    let over: Bool
    let answered: (String) -> Void
    @State private var problemHere: String?
    @Environment(\.answersUnderWay) private var underWay
    /// Kept by the sheet, so it is said when this request is looked at again; not while it is only coming in.
    private var problem: Binding<String?> {
        guard let underWay else { return $problemHere }
        return Binding { underWay.moving ? nil : underWay.problems[approval.requestId] } set: { underWay.problems[approval.requestId] = $0 }
    }

    var body: some View {
        ApprovalCard(id: approval.requestId, toolName: approval.toolName ?? "",
                     preview: approval.kind == nil ? HumanApproval.of(approval.preview).command ?? approval.preview : approval.preview,
                     kind: approval.kind ?? (approval.turnTrust == true ? "guardrail" : "permission"), line: approval.words, risk: approval.risk, pending: !over,
                     answer: { _, yes, turn in
                         let problem = problem
                         Task {
                             if let why = await AgentApproval.answer(approval, approve: yes, turn: turn, on: connection, cancelled: { cancelled = true }) { problem.wrappedValue = why }
                             else if !cancelled { answered(approval.kind == "handoff" ? (yes ? "Done" : "Skipped") : !yes ? "Not allowed" : turn ? "Allowed for this turn" : "Allowed") }
                             cancelled = false
                         }
                     })
            .approvalProblem(problem)
    }
    @State private var cancelled = false
}

/// An answer that is not sent yet.
struct AskDraft: Equatable {
    var writing = false
    var own = ""
    var picked: Set<String> = []
    /// `held`: the card is moving. Letters still come in (a keyboard, dictation); nothing is ticked or opened.
    func taking(_ new: AskDraft, held: Bool) -> AskDraft {
        held ? AskDraft(writing: writing, own: new.own, picked: picked) : new
    }
}

/// An agent's question: its pictures, its options, an answer of your own.
private struct QuestionStep<Who: View>: View {
    let connection: Connection
    let project: WireWorkspace?
    let decision: Decision
    let choices: AskChoices
    let over: Bool
    let who: Who
    @Binding var draft: AskDraft
    let answered: (String) -> Void
    @Environment(\.answerRest) private var rest
    @FocusState private var typing: Bool

    /// The pictures as they were when this question came on screen.
    @State private var first: [WireConductorSession.AskImage]?

    /// A file changed or gone on the Mac since gives no tile another height: the options stay where they are.
    private var s: WireConductorSession {
        var now = decision.session
        if let first, first.map(\.src) == now.askImages?.map(\.src) { now.askImages = first }
        return now
    }
    private var hold: AskHold? { connection.askCardHold(chatId: s.chatId, choices, askedAt: s.askAt) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            who
            let own = project == nil ? [:] : s.optionImages(choices.options.count)
            let above = own.isEmpty ? s.localAskImages : s.localAskImages.filter { $0.option == nil }
            if let project, !above.isEmpty {
                AskPictures(connection: connection, workspaceId: project.id, chatId: s.chatId, images: above)
            }
            ChoicesView(choices: choices, shown: AskShown(hold: hold),
                        retry: { connection.retryAsk(chatId: s.chatId, choices: choices) }, choose: send,
                        media: own.isEmpty ? nil : { i in
                            AskOptionPicture(connection: connection, workspaceId: project?.id ?? "", chatId: s.chatId,
                                             images: own.keys.sorted().compactMap { own[$0] }, index: i)
                        },
                        tallMedia: own.values.contains(where: \.tall), plain: s.ask?.plainWords, kept: $draft.picked)
            if hold == nil, !over { other }
            if !over, let next = s.ask?.next, !next.isEmpty {
                Text(next).superFont(12.5).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Theme.needsYou.opacity(over ? 0.05 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.needsYou.opacity(over ? 0.15 : 0.5)))
        .modifier(AnswerPlace(rest: rest, key: decision.id, request: over ? nil : decision.id))
        .onAppear { if first == nil { first = decision.session.askImages } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("decision-question")
    }

    @ViewBuilder private var other: some View {
        if draft.writing {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Your own answer", text: $draft.own, axis: .vertical).superFont(15).focused($typing)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.borderStrong))
                    .accessibilityIdentifier("decision-own")
                Button("Send") { send([draft.own.trimmingCharacters(in: .whitespacesAndNewlines)]) }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg).controlSize(.large)
                    .disabled(draft.own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("decision-own-send")
            }
            .padding(.leading, 4)
        } else {
            Button { draft.writing = true; typing = draft.writing } label: {
                Text("Other…").superFont(14, weight: .semibold).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 12)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.borderStrong))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.leading, 4)
            .accessibilityIdentifier("decision-other")
        }
    }

    private func send(_ picked: [String]) {
        // Not while the question only just came under the finger.
        guard rest?.takesAnswer(decision.id) != false else { return }
        connection.answerAsk(chatId: s.chatId, choices: choices, picked: picked, askedAt: s.askAt, route: .card) { ok in
            if ok { Haptics.success(); answered(picked.joined(separator: ", ")) }
        }
    }
}

/// What became of the one request on the sheet, for the sheet's title.
struct RequestTitle: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = value ?? nextValue() }
}

/// The whole request with its answers, or one line that says why it cannot be answered here. It used to be left to
/// the agent's chat, which opens at its end: nothing there once the agent had gone on (2026-12-30).
struct RequestCard: View {
    let connection: Connection
    let request: RequestToAnswer
    /// Answered here, in the words that stand on the sheet for a moment.
    let answered: (String) -> Void
    @State private var ask: SecureAsk?
    /// The card's own time ran out by this device's clock; for the id it was about.
    @State private var clockOver = false
    /// The Mac said that it no longer waits for this one (its place in the chat: an id may come again).
    @State private var refusedHere: Int?
    @Environment(\.answersUnderWay) private var underWay
    private func refused(_ e: WireEvent, _ id: String) -> Bool { (underWay.map { $0.refused[id] } ?? refusedHere) == e.seq }
    /// "Show again" on an ordinary permission: the id it waits under now.
    @State private var newId: String?
    @State private var problem: String?
    /// A key's or a login's: the Mac holds no such request (`problem` says so).
    @State private var gone = false
    /// Looked for, and not in the chat on this device. Nobody knows here whether it waits.
    @State private var notHere = false
    /// "Show again" was tapped: the new card takes this one's place when it comes.
    @State private var shownAgain = false
    @Environment(\.answerRest) private var answerRest

    /// Ordinary permissions also open by their exact ID (a widget, the Watch): their existing card keeps its guard.
    private var normalRequest: WireEvent? { OpenRequest.plain(newId ?? request.requestId, in: events) }

    /// Always from the events as they are now. Kept apart it was only brought up to date when the newest event changed,
    /// so a request that landed anywhere else stood there without its buttons.
    private var states: ApprovalStates { ApprovalStates(events) }

    /// nil while the request itself is not here yet.
    private var standing: RequestStanding? {
        if let e = normalRequest, case let .approval(id, _, _, _, _, _, _, _) = e.data {
            return .of(states.end(id, e.seq), clockOver: clockOver, refused: refused(e, id))
        }
        return ask.map { .of(states.ended[$0.id], clockOver: clockOver) }
    }
    private var until: Date {
        if case let .approval(_, _, _, _, expiresAt, _, _, _) = normalRequest?.data, expiresAt > 0 {
            return Date(timeIntervalSince1970: expiresAt / 1000)
        }
        return normalRequest == nil ? ask?.expires ?? .distantFuture : .distantFuture
    }
    private var over: Bool { standing.map { $0 != .waiting } ?? gone }

    private var linked: Bool { connection.state == .connected }
    private var events: [WireEvent] { connection.transcripts[request.chatId]?.events ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let normalRequest {
                normalCard(normalRequest)
            } else if let ask {
                SecureAskCard(ask: ask, states: states,
                              answer: { try await connection.answerSecure(ask, approve: $0); answered($0 ? "Allowed once" : "Not allowed") },
                              again: {
                                  // Before the call: the Mac sends the new card ahead of its reply.
                                  shownAgain = true
                                  do { try await connection.askAgain(id: ask.id) } catch { shownAgain = false; throw error }
                              })
                    .id(ask)
                if let line = standing?.line() { said(line) }
            } else {
                if !request.words.isEmpty {
                    Text(request.words).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem {
                    said(problem)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(linked ? "Getting the request from your Mac…" : "Not connected to your Mac. The request shows here once it is back.")
                            .superFont(14).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityIdentifier("request-loading")
                }
            }
        }
        .onChange(of: ask) { answerRest?.changed() }
        // Its end, answered on the Mac or out of time, comes with the chat's events.
        .onAppear { connection.subscribe(chatId: request.chatId) }
        .onDisappear { connection.unsubscribe(chatId: request.chatId) }
        .onChange(of: states, initial: true) { look() }
        .modifier(RequestClock(until: until, over: $clockOver))
        // What led here still says that it waits (a widget, the Live Activity): it hears otherwise now.
        .onChange(of: over || notHere, initial: true) { if over || notHere { CompanionSummaryPublisher.shared.readAgain() } }
        .preference(key: RequestTitle.self, value: standing == nil && notHere ? "Not on this device" : (standing ?? (gone ? .gone : .waiting)).title)
        .task(id: linked) { await fetch() }
    }

    @ViewBuilder
    private func normalCard(_ event: WireEvent) -> some View {
        if case let .approval(id, toolName, preview, kind, expiresAt, line, risk, why) = event.data {
            ApprovalCard(id: id, toolName: toolName, preview: preview, kind: kind, line: line, risk: risk, why: why,
                         expiresAt: expiresAt, pending: standing == .waiting, end: states.end(id, event.seq), seq: event.seq,
                         answer: { id, approve, turn in
                             // Another request has the id by now: that one was not read.
                             guard connection.isStillAsked(event) else { return }
                             let underWay = underWay
                             underWay?.problems[id] = nil
                             Task {
                                 do {
                                     try await connection.answerApproval(id: id, approve: approve, trustRest: turn)
                                     CompanionSummaryPublisher.shared.readAgain()
                                     answered(!approve ? "Not allowed" : turn ? "Allowed for this turn" : "Allowed")
                                 } catch let e as RpcError where e.code == "gone" {
                                     if let underWay { underWay.refused[id] = event.seq } else { refusedHere = event.seq }
                                 }
                                 catch {
                                     if let underWay { underWay.problems[id] = error.localizedDescription } else { problem = error.localizedDescription }
                                 }
                             }
                         }, again: {
                             // Before the call: the Mac sends the new card ahead of its reply.
                             shownAgain = true
                             do { try await connection.askAgain(id: id) } catch { shownAgain = false; throw error }
                         }, verify: {
                             let result = await FaceID.confirm(connection: connection, reason: "Let an agent use your Mac")
                             guard case .ok = result else { return false }
                             connection.noteFaceIdChecked(id)
                             return true
                         })
                .id(event.seq)
            if let line = standing?.line(handoff: kind == "handoff") { said(line) }
            else if let problem = underWay?.problems[id] ?? problem, standing == .waiting { said(problem) }
        }
    }

    private func said(_ line: String) -> some View {
        Text(line).superFont(14).foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("request-line")
    }

    private func look() {
        // The fetch by id knows keys and logins only: its "no longer waiting" is not about a permission that is here.
        if normalRequest != nil { problem = nil; gone = false; notHere = false }
        if normalRequest != nil, shownAgain {
            if let new = OpenRequest.plainAgain(newId ?? request.requestId, in: events) { newId = new; shownAgain = false }
        } else if let old = ask, let found = OpenRequest.card(old.id, in: events), found != old {
            // Another request under the same id (a stable Mac that started anew).
            ask = found
        } else if let old = ask {
            if shownAgain, let new = OpenRequest.again(old, in: events) { ask = new; shownAgain = false }
        } else if let found = OpenRequest.card(request.requestId, in: events) {
            ask = found
            problem = nil
            notHere = false
        }
    }

    /// Not in what this phone holds of the chat: the Mac's own copy by its id, or, from an older Mac, what still
    /// arrives with the chat.
    private func fetch() async {
        if request.isKeyBox {
            problem = "A key can only be pasted on your Mac: the box is open there, in this agent's chat."
            return
        }
        guard ask == nil, normalRequest == nil, linked else { return }
        if notHere { (problem, notHere) = (nil, false) }
        if (connection.info?.approvals ?? 0) >= 2 {
            do {
                let got = try await connection.secureCard(id: request.requestId)
                if ask == nil { ask = got }
                return
            } catch let e as RpcError where e.code == "gone" {
                // It knows keys and logins only. Of any other request it says the same, waiting or not.
                if request.isSecure {
                    if ask == nil, normalRequest == nil { problem = e.message; gone = true }
                    return
                }
            } catch let e as RpcError where e.code == "unavailable" && e != .notConnected {
                if ask == nil, normalRequest == nil { problem = e.message }
                return
            } catch {
                if linked, ask == nil, normalRequest == nil { problem = "The request did not come through. Close this and try again, or answer it on your Mac." }
                return
            }
        }
        var search = RequestSearch(events.last?.seq)
        while !search.isOver(events.last?.seq) {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled || ask != nil || normalRequest != nil { return }
        }
        if linked { problem = RequestSearch.notHere; notHere = true }
    }
}
