import SwiftUI

/// The Conductor's own page, as on the Mac with the chat on the left and the agents on the right: on the phone the
/// chat comes first, and this card sits under its title. "Conducting 9 agents", what state they are in, the first
/// few of them, and an amber badge when one needs you, even with the list closed. Tapping it pushes the Agents list.
struct ConductorSummary: View {
    let connection: Connection
    let workspace: WireWorkspace
    /// Push the Agents list (cued on an agent, when one is named).
    /// The tallest the card may be (40% of the chat column); nil: 40% of the screen.
    var maxHeight: CGFloat? = nil
    /// The column is short (the keyboard up on a folded iPhone Duo's outer screen): only the card, so the message
    /// box keeps room to grow. Its amber badge still says something needs you; the question is back with the keyboard gone.
    var condensed: Bool = false
    /// The "Conducting 13 agents" card in the page. Off where the navigation bar carries it (ConductorNavTitle):
    /// then this view is only the question that waits for you.
    var showsCard: Bool = true
    /// Hands each new state up, for the navigation bar's summary; one poll serves both.
    var onState: (WireConductorState?) -> Void = { _ in }
    let showAgents: (String?) -> Void
    @State private var state: WireConductorState?
    @State private var expandedCommand: Set<String> = []
    @State private var contentHeight: CGFloat = 0
    /// Agents whose question is opened out; the rest show a one-line row so the chat keeps the room.
    @State private var approvalProblem: String?
    @State private var answering: RequestToAnswer?
    @State private var answerRest = AnswerRest()
    @State private var openedAsk: Set<String> = []
    /// A column narrower than the composer's `tightWidth` (a folded iPhone Duo's outer screen, an iPhone mini):
    /// smaller margins, the counts and the agent's title wrap instead of cutting off, Answer goes under the question.
    @State private var tight = false

    private var live: [WireConductorSession] { (state?.sessions ?? []).filter { $0.status != "closed" } }
    private func count(_ g: AgentGroup) -> Int { live.filter { $0.group == g }.count }
    /// Who to show first: needs you, then working, then the most recent.
    private var ordered: [WireConductorSession] {
        live.sorted {
            SessionLook.rank($0) != SessionLook.rank($1) ? SessionLook.rank($0) < SessionLook.rank($1) : WireConductorSession.newerActivity($0, $1)
        }
    }
    private var asking: [WireConductorSession] {
        ordered.filter {
            guard $0.status == "needs-you" && $0.hasRequest else { return false }
            // A question put aside with "Not now" leaves this card (a permission never can).
            if $0.approval == nil, let c = $0.ask?.choices, AskDismissals.shared.isDismissed($0.chatId, c) { return false }
            return true
        }
    }

    /// The Mac sent the whole list: this only leads to it, and nothing is answered here.
    private var points: Bool { state?.oneByOne == true }
    private var decisions: [Decision] { state.map(Decision.open) ?? [] }
    /// Who the amber line speaks of. The Conductor's own question alone needs no line: it is right there in its chat.
    private var waiting: [WireConductorSession] {
        guard points else { return asking }
        return decisions.contains { !$0.main } ? decisions.map(\.session) : []
    }

    /// The header strip, the agent's title row with its ✕ and the "more waiting" line always stay
    /// in view; only the question and its options scroll (escalation), so a long question never
    /// cuts the card off or hides the ✕.
    var body: some View {
        stack
        .answersRequest($answering, on: connection)
        .animation(AppMotion.animation(.navigation), value: live.map(\.chatId))
        // One agent's question takes the place of the last one's here: never while a finger can still be on its way to it.
        .modifier(StandsWhileAsking(asking: !asking.isEmpty))
        // Per project: a reused view that is handed another Conductor forgets the last one's agents at once.
        .task(id: workspace.id) {
            state = nil
            onState(nil)
            let id = workspace.id
            while !Task.isCancelled {
                if let next = try? await connection.conductorState(workspaceId: id), !Task.isCancelled, next != state { state = next; onState(next) }
                try? await Task.sleep(for: Self.poll)
            }
        }
    }

    private static var poll: Duration {
        #if DEBUG
        if TapWatch.on { return .milliseconds(300) }
        #endif
        return .seconds(3)
    }

    private var stack: some View {
        VStack(spacing: 8) {
            if state != nil {
                if showsCard { card }
                if !condensed && (points || !showsCard) && !waiting.isEmpty {
                    // The Conductor's page reads as the Conductor: who waits for you is one quiet line, never an
                    // agent's own Allow/Deny card on top of the chat (2026-12-13: it looked like landing in that agent).
                    // The tap goes through them one after another (2026-12-30).
                    Button { Haptics.tap(); decide(nil) } label: {
                        HStack(spacing: 8) {
                            Circle().fill(CD.needsYou).frame(width: 7, height: 7)
                            Text(Self.needsLine(count: waiting.count, first: waiting.first?.titleWithoutKey))
                                .superFont(13, weight: .medium).foregroundStyle(CD.needsYou).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(waiting.count == 1 ? "Decide" : "One by one").superFont(13, weight: .semibold).foregroundStyle(CD.needsYou).fixedSize()
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(CD.needsYou.opacity(0.7))
                        }
                        .frame(minHeight: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("conductor-needs-line")
                    .accessibilityHint("Shows what waits for you, one after another")
                } else if !condensed && !points { ForEach(asking.prefix(1)) { s in
                    escalation(s).modifier(AnswerPlace(rest: answerRest, key: s.chatId, request: s.requestKey))
                    #if DEBUG
                    .background { if TapWatch.on { TapWatch.Mark(id: s.chatId) } }
                    #endif
                } }
                if !condensed && !points && showsCard && asking.count > 1 {
                    Button { showAgents(asking[1].chatId) } label: {
                        Text("\(asking.count - 1) more waiting for you").superFont(12, weight: .medium).foregroundStyle(CD.needsYou)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, tight ? 8 : 14).padding(.vertical, !showsAnything ? 0 : (tight ? 6 : 8))
        .background(Theme.content)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > 0 && proxy.size.width < Composer.tightWidth
        } action: { if tight != $0 { tight = $0 } }
    }

    private var showsAnything: Bool { state != nil && (showsCard || (!condensed && !waiting.isEmpty)) }

    // MARK: The card

    private var card: some View {
        let needs = count(.needsYou)
        return Button { Haptics.tap(); showAgents(nil) } label: {
            HStack(spacing: tight ? 10 : 12) {
                avatars
                    .overlay(alignment: .topLeading) {
                        if needs > 0 {
                            Text("\(needs)").superFont(12, weight: .bold).foregroundStyle(.black)
                                .frame(minWidth: 20, minHeight: 20).padding(.horizontal, 2)
                                .background(CD.needsYou, in: Capsule())
                                .overlay(Capsule().stroke(Theme.panel, lineWidth: 2))
                                .offset(x: -8, y: -9)
                                .accessibilityIdentifier("conductor-badge")
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(live.isEmpty ? "No agents yet" : "Conducting \(live.count) \(live.count == 1 ? "agent" : "agents")")
                        .superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1).minimumScaleFactor(0.85)
                    if live.isEmpty {
                        Text("Tell the Conductor what you want done").superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    } else {
                        counts
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
            }
            .padding(.horizontal, tight ? 10 : 12).padding(.vertical, 6).frame(minHeight: 56)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(needs > 0 ? CD.needsYou.opacity(0.45) : Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conducting \(live.count) agents. \(countWords)")
        .accessibilityHint("Opens the list of agents")
        .accessibilityIdentifier("conductor-summary")
    }

    /// "1 needs you · 2 working · 6 done", each in its status colour, empty ones left out.
    private var counts: some View {
        let parts = Self.parts(live)
        var t = Text("")
        for (i, p) in parts.enumerated() {
            if i > 0 { t = t + Text(" · ").foregroundStyle(Theme.textTertiary) }
            t = t + Text("\(p.0) \(p.1)").foregroundStyle(p.2)
        }
        // Wraps onto a second line rather than cutting "3 to check" off mid-word.
        return t.superFont(12).lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
    private var countWords: String { Self.words(live) }
    /// "2 needs you", "4 working"…, each with its status colour, empty ones left out: the card's and the navigation bar's.
    /// The one amber line under the Conductor's bar: "Darken the footer needs you", or "3 agents need you".
    static func needsLine(count: Int, first: String?) -> String {
        if count == 1, let first, !first.isEmpty { return "\(first) needs you" }
        return count == 1 ? "1 needs your decision" : "\(count) need your decision"
    }

    static func parts(_ live: [WireConductorSession]) -> [(Int, String, Color)] {
        func n(_ g: AgentGroup) -> Int { live.filter { $0.group == g }.count }
        return [
            (n(.needsYou), "needs you", CD.needsYou), (n(.working), "working", CD.working),
            (n(.idle), "waiting", CD.idle), (n(.later), "later", CD.idle), (n(.ready), "to check", CD.ready), (n(.done), "done", CD.done), (n(.stopped), "stopped", CD.idle),
        ].filter { $0.0 > 0 }
    }
    static func words(_ live: [WireConductorSession]) -> String {
        parts(live).map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    /// The first few agents as overlapping topic tiles, each with its status dot; "+N" for the rest.
    private var avatars: some View {
        let shown = Array(ordered.prefix(3))
        return HStack(spacing: -10) {
            ForEach(Array(shown.enumerated()), id: \.element.chatId) { i, s in
                AgentTile(topic: s.topic, size: 26)
                    .padding(2).background(Theme.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(CD.color(s)).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Theme.panel, lineWidth: 1.5)).offset(x: 1, y: 1)
                    }
                    .zIndex(Double(shown.count - i))
            }
            if live.count > shown.count {
                // Its own room past the overlap, so the last tile never covers the "+".
                Text("+\(live.count - shown.count)").superFont(10.5, weight: .semibold).foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 8).frame(minWidth: 38).frame(height: 30).background(Theme.hover, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.panel, lineWidth: 2))
            }
        }
        .frame(minWidth: 32)
        .accessibilityHidden(true)
    }

    // MARK: An agent that needs you, inline

    /// Fix the header #101 wants to run a command · Allow · Deny — the Mac's escalation card, in the chat.
    private func escalation(_ s: WireConductorSession) -> some View {
        let human = HumanApproval.of(s.approval?.preview ?? "")
        let asked = s.approval == nil ? s.ask?.choices : nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Button { showAgents(s.chatId) } label: {
                    HStack(spacing: 8) {
                        AgentTile(topic: s.topic, size: 22)
                        // Its id (ticket key, else #N) after the tile, as on the Mac; the title gives way.
                        AgentRefPill(session: s)
                        Text(s.titleWithoutKey.isEmpty ? "Untitled" : s.titleWithoutKey).superFont(14, weight: .semibold)
                            .foregroundStyle(Theme.textPrimary).lineLimit(tight ? 2 : 1)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: tight)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Always in view, however long the question: put it aside without answering.
                if asked != nil {
                    Button { Haptics.tap(); withAnimation(AppMotion.animation(.change)) { if openedAsk.contains(s.chatId) { openedAsk.remove(s.chatId) } else { openedAsk.insert(s.chatId) } } } label: {
                        Image(systemName: openedAsk.contains(s.chatId) ? "chevron.up" : "chevron.down").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 40, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, -6)
                    .accessibilityLabel(openedAsk.contains(s.chatId) ? "Collapse the question" : "Show the question")
                    .accessibilityIdentifier("ask-toggle")
                }
                if let asked {
                    Button { Haptics.tap(); AskDismissals.shared.dismiss(s.chatId, asked) } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, -10)
                    .accessibilityLabel("Not now")
                    .accessibilityHint("Hides this question. Nothing is sent; the agent keeps waiting and you can answer it later from the agent.")
                    .accessibilityIdentifier("ask-close")
                }
            }
            if s.approval == nil, let c = s.ask?.choices, !openedAsk.contains(s.chatId) {
                // Collapsed: the question in a line or two; one tap opens it out.
                Button { Haptics.tap(); withAnimation(AppMotion.animation(.change)) { _ = openedAsk.insert(s.chatId) } } label: {
                    let question = Text(c.question.isEmpty ? "Needs your answer" : c.question).superFont(13).foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    let answerWord = Text("Answer").superFont(13, weight: .semibold).foregroundStyle(CD.needsYou)
                    Group {
                        if tight {
                            // Narrow: the question gets the whole width, Answer under it.
                            VStack(alignment: .leading, spacing: 4) {
                                question.lineLimit(3).fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                answerWord.frame(minHeight: 24)
                            }
                            .padding(.vertical, 2)
                        } else {
                            HStack(spacing: 6) {
                                question.lineLimit(2)
                                Spacer(minLength: 4)
                                answerWord
                            }
                        }
                    }
                    .frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask-collapsed")
            } else if s.approval == nil, let c = s.ask?.choices {
                // A ScrollView is greedy: left to the column it split the height with the chat and cut
                // the card at half. So its height is stated: its content's, up to what is left of the cap
                // (two fifths of the chat column, less the header strip and the title row).
                let room = max(130, (maxHeight ?? UIScreen.main.bounds.height * 0.4) - 150)
                ScrollView {
                    ChoicesView(choices: c, shown: AskShown(hold: connection.askCardHold(chatId: s.chatId, c)),
                                retry: { connection.retryAsk(chatId: s.chatId, choices: c) },
                                choose: { picked in send(s, c, picked) },
                                dismiss: { AskDismissals.shared.dismiss(s.chatId, c) }, compact: true)
                        .id("\(s.chatId):\(c.question)")
                        .padding(.bottom, contentHeight > room ? 22 : 0)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { contentHeight = $1 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.visible)
                .scrollIndicatorsFlash(onAppear: true)
                .frame(height: min(max(contentHeight, 1), room))
                .mask(alignment: .top) {
                    VStack(spacing: 0) {
                        Rectangle()
                        if contentHeight > room { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 22) }
                    }
                }
                .accessibilityIdentifier("conductor-card-scroll")
                if c.fromText {
                    Button { showAgents(s.chatId) } label: {
                        Text("Reply…").superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary).frame(minHeight: 30)
                    }
                    .buttonStyle(.plain)
                }
            } else {
            let layout = tight ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.approval?.words ?? human.line).superFont(13).foregroundStyle(Theme.textPrimary).lineLimit(tight ? 3 : 2)
                    if let risk = s.approval?.risk, !risk.isEmpty { CarefulTag(risk: risk) }
                }
                if !tight { Spacer(minLength: 4) }
                if let a = s.approval, AgentApproval.opensChat(a) {
                    Button { Haptics.tap(); decide(s.chatId) } label: {
                        Text("Open to answer").superFont(13, weight: .semibold).foregroundStyle(CD.accentText)
                            .padding(.horizontal, 14).frame(minHeight: 34).background(CD.accent, in: Capsule())
                    }
                } else {
                AnswerRow {
                Button { answer(s, false) } label: {
                    Text("Deny").superFont(13, weight: .semibold).foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 14).frame(minHeight: 34).overlay(Capsule().stroke(Theme.borderStrong))
                }
                } yes: {
                Button { answer(s, true) } label: {
                    Text("Allow").superFont(13, weight: .semibold).foregroundStyle(CD.accentText)
                        .padding(.horizontal, 14).frame(minHeight: 34).background(CD.accent, in: Capsule())
                }
                }
                // Under the words on a narrow card: on the right there too.
                .frame(maxWidth: tight ? .infinity : nil, alignment: .trailing)
                }
            }
            .buttonStyle(.plain)
            if human.command != nil {
                Button { if expandedCommand.contains(s.chatId) { expandedCommand.remove(s.chatId) } else { expandedCommand.insert(s.chatId) } } label: {
                    Text(expandedCommand.contains(s.chatId) ? "Hide command" : "Show command").superFont(12).underline()
                        .foregroundStyle(Theme.textSecondary).frame(minHeight: 26)
                }
                .buttonStyle(.plain)
                if expandedCommand.contains(s.chatId), let command = human.command {
                    ScrollView { Text(command).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 110).padding(8)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            }
        }
        .padding(.horizontal, tight ? 10 : 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CD.needsYou.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CD.needsYou.opacity(0.35)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conductor-escalation")
        .approvalProblem($approvalProblem)
    }

    private func decide(_ chatId: String?) {
        answering = RequestToAnswer(in: workspace, open: decisions, at: chatId)
    }

    /// An option of an agent's question, sent to it as your reply.
    private func send(_ s: WireConductorSession, _ c: AskChoices, _ picked: [String]) {
        guard answerRest.takesAnswer(s.chatId) else { return }
        connection.answerAsk(chatId: s.chatId, choices: c, picked: picked, askedAt: s.askAt, route: .card) { ok in
            if ok { Haptics.success() }
            Task { if let next = try? await connection.conductorState(workspaceId: workspace.id) { state = next } }
        }
    }

    private func answer(_ s: WireConductorSession, _ approve: Bool) {
        guard let a = s.approval, answerRest.takesAnswer(s.chatId) else { return }
        Haptics.tap()
        Task {
            approvalProblem = await AgentApproval.answer(a, approve: approve, on: connection)
            if let next = try? await connection.conductorState(workspaceId: workspace.id) { state = next }
        }
    }
}

/// Questions the person put aside with "Not now", per agent and question. Local to this phone:
/// nothing is sent, the agent still waits, and the agent's own card offers the question again.
@MainActor @Observable
final class AskDismissals {
    static let shared = AskDismissals()
    private let store = "askDismissed"
    private(set) var keys: Set<String>
    private init() { keys = Set(UserDefaults.standard.stringArray(forKey: "askDismissed") ?? []) }
    static func key(_ chatId: String, _ c: AskChoices) -> String { "\(chatId):\(c.question):\(c.options.count)" }
    func isDismissed(_ chatId: String, _ c: AskChoices) -> Bool { keys.contains(Self.key(chatId, c)) }
    func dismiss(_ chatId: String, _ c: AskChoices) { set(Self.key(chatId, c), true) }
    func restore(_ chatId: String, _ c: AskChoices) { set(Self.key(chatId, c), false) }
    private func set(_ k: String, _ on: Bool) {
        if on { keys.insert(k) } else { keys.remove(k) }
        // Keep it short: only the latest hundred.
        UserDefaults.standard.set(Array(keys.suffix(100)), forKey: store)
    }
}

/// The Conductor's chat on a phone: the project and its agents in the navigation bar, where the page used to hold a
/// "Conducting 13 agents" card (2026-12-02: the card took a fifth of a folded iPhone Duo's outer screen). The project's
/// name and how many agents, their states underneath in their colours (words when they fit, else coloured numbers),
/// the first agents' tiles with an amber badge when one needs you. A tap opens the Agents list.
struct ConductorNavTitle: View, Equatable {
    let projectName: String
    let state: WireConductorState?
    let showAgents: () -> Void

    nonisolated static func == (a: ConductorNavTitle, b: ConductorNavTitle) -> Bool {
        a.projectName == b.projectName && a.state == b.state
    }

    private var live: [WireConductorSession] { (state?.sessions ?? []).filter { $0.status != "closed" } }
    private var needs: Int { live.filter { $0.group == .needsYou }.count }
    private var ordered: [WireConductorSession] {
        live.sorted {
            SessionLook.rank($0) != SessionLook.rank($1) ? SessionLook.rank($0) < SessionLook.rank($1) : WireConductorSession.newerActivity($0, $1)
        }
    }
    private var agentsLine: String {
        state == nil ? "Conductor" : live.isEmpty ? "No agents yet" : "\(live.count) \(live.count == 1 ? "agent" : "agents")"
    }

    var body: some View {
        Button { Haptics.tap(); showAgents() } label: {
            // The fullest that fits: the project's name is the last thing to give way.
            ViewThatFits(in: .horizontal) {
                content(tiles: true, count: true, words: true)
                content(tiles: true, count: true, words: false)
                content(tiles: false, count: true, words: false)
                content(tiles: false, count: false, words: false)
                content(tiles: false, count: false, words: false, squeezed: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(projectName) Conductor, \(agentsLine). \(ConductorSummary.words(live))")
        .accessibilityHint("Opens the list of agents")
        .accessibilityIdentifier("conductor-summary")
    }

    private func content(tiles: Bool, count: Bool, words: Bool, squeezed: Bool = false) -> some View {
        HStack(spacing: 8) {
            if tiles && !live.isEmpty { self.tiles }
            VStack(alignment: .leading, spacing: 1) {
                (Text(projectName).foregroundStyle(Theme.textPrimary)
                 + Text(count || live.isEmpty ? " · \(agentsLine)" : "").foregroundStyle(Theme.textSecondary))
                    .superFont(14, weight: .semibold).lineLimit(1).truncationMode(.middle)
                    .fixedSize(horizontal: !squeezed, vertical: false)
                if !live.isEmpty { line(words: words) }
            }
        }
    }

    /// "2 needs you · 4 working · …", or where that does not fit "● 2  ● 4  ● 1": the colour says which.
    private func line(words: Bool) -> some View {
        let parts = ConductorSummary.parts(live)
        var t = Text("")
        for (i, p) in parts.enumerated() {
            if words {
                if i > 0 { t = t + Text(" · ").foregroundStyle(Theme.textTertiary) }
                t = t + Text("\(p.0) \(p.1)").foregroundStyle(p.2)
            } else {
                if i > 0 { t = t + Text("  ") }
                t = t + Text("● ").foregroundStyle(p.2) + Text("\(p.0)").foregroundStyle(p.2)
            }
        }
        return t.superFont(11).lineLimit(1).fixedSize()
    }

    private var tiles: some View {
        let shown = Array(ordered.prefix(2))
        return HStack(spacing: -7) {
            ForEach(Array(shown.enumerated()), id: \.element.chatId) { i, s in
                AgentTile(topic: s.topic, size: 20)
                    .padding(1.5).background(Theme.content, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .zIndex(Double(shown.count - i))
            }
        }
        .overlay(alignment: .topLeading) {
            if needs > 0 {
                Text("\(needs)").superFont(10, weight: .bold).foregroundStyle(.black)
                    .frame(minWidth: 16, minHeight: 16).padding(.horizontal, 1)
                    .background(CD.needsYou, in: Capsule())
                    .overlay(Capsule().stroke(Theme.content, lineWidth: 1.5))
                    .offset(x: -7, y: -7)
                    .accessibilityIdentifier("conductor-badge")
            }
        }
        .accessibilityHidden(true)
    }
}
