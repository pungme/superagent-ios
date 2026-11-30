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
    let showAgents: (String?) -> Void
    @State private var state: WireConductorState?
    @State private var expandedCommand: Set<String> = []
    @State private var contentHeight: CGFloat = 0
    /// Agents whose question is opened out; the rest show a one-line row so the chat keeps the room.
    @State private var openedAsk: Set<String> = []

    private var live: [WireConductorSession] { (state?.sessions ?? []).filter { $0.status != "closed" } }
    private func count(_ g: AgentGroup) -> Int { live.filter { $0.group == g }.count }
    /// Who to show first: needs you, then working, then the most recent.
    private var ordered: [WireConductorSession] {
        live.sorted {
            SessionLook.rank($0) != SessionLook.rank($1) ? SessionLook.rank($0) < SessionLook.rank($1) : $0.updatedAt > $1.updatedAt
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

    /// The header strip, the agent's title row with its ✕ and the "more waiting" line always stay
    /// in view; only the question and its options scroll (escalation), so a long question never
    /// cuts the card off or hides the ✕.
    var body: some View {
        stack
        .animation(.snappy(duration: 0.25), value: live.map(\.chatId))
        // Per project: a reused view that is handed another Conductor forgets the last one's agents at once.
        .task(id: workspace.id) {
            state = nil
            let id = workspace.id
            while !Task.isCancelled {
                if let next = try? await connection.conductorState(workspaceId: id), !Task.isCancelled, next != state { state = next }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var stack: some View {
        VStack(spacing: 8) {
            if state != nil {
                card
                ForEach(asking.prefix(1)) { s in escalation(s) }
                if asking.count > 1 {
                    Button { showAgents(asking[1].chatId) } label: {
                        Text("\(asking.count - 1) more waiting for you").superFont(12, weight: .medium).foregroundStyle(CD.needsYou)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, state == nil ? 0 : 8)
        .background(Theme.content)
    }

    // MARK: The card

    private var card: some View {
        let needs = count(.needsYou)
        return Button { Haptics.tap(); showAgents(nil) } label: {
            HStack(spacing: 12) {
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
                        .superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if live.isEmpty {
                        Text("Tell the Conductor what you want done").superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    } else {
                        counts
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
            }
            .padding(.horizontal, 12).frame(minHeight: 56)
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
        let parts: [(Int, String, Color)] = [
            (count(.needsYou), "needs you", CD.needsYou), (count(.working), "working", CD.working),
            (count(.done), "done", CD.done), (count(.idle), "idle", CD.idle),
        ].filter { $0.0 > 0 && ($0.1 != "idle" || count(.needsYou) + count(.working) + count(.done) == 0) }
        var t = Text("")
        for (i, p) in parts.enumerated() {
            if i > 0 { t = t + Text(" · ").foregroundStyle(Theme.textTertiary) }
            t = t + Text("\(p.0) \(p.1)").foregroundStyle(p.2)
        }
        return t.superFont(12).lineLimit(1)
    }
    private var countWords: String {
        [(count(.needsYou), "needs you"), (count(.working), "working"), (count(.idle), "idle"), (count(.done), "done")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    /// The first few agents as overlapping topic tiles, each with its status dot; "+N" for the rest.
    private var avatars: some View {
        let shown = Array(ordered.prefix(3))
        return HStack(spacing: -10) {
            ForEach(Array(shown.enumerated()), id: \.element.chatId) { i, s in
                AgentTile(topic: s.topic, size: 26)
                    .padding(2).background(Theme.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(CD.color(s.group)).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Theme.panel, lineWidth: 1.5)).offset(x: 1, y: 1)
                    }
                    .zIndex(Double(shown.count - i))
            }
            if live.count > shown.count {
                Text("+\(live.count - shown.count)").superFont(10.5, weight: .semibold).foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 30).background(Theme.hover, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.panel, lineWidth: 2))
            }
        }
        .frame(minWidth: 32)
        .accessibilityHidden(true)
    }

    // MARK: An agent that needs you, inline

    /// Fix the header #101 wants to run a command · Approve · Deny — the Mac's escalation card, in the chat.
    private func escalation(_ s: WireConductorSession) -> some View {
        let human = HumanApproval.of(s.approval?.preview ?? "")
        let asked = s.approval == nil ? s.ask?.choices : nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Button { showAgents(s.chatId) } label: {
                    HStack(spacing: 8) {
                        AgentTile(topic: s.topic, size: 22)
                        Text(s.titleWithoutKey.isEmpty ? "Untitled" : s.titleWithoutKey).superFont(14, weight: .semibold)
                            .foregroundStyle(Theme.textPrimary).lineLimit(1)
                        // The Conductor's number is never cut: the title gives way first.
                        if let n = s.numberChip {
                            Text(n).superFont(11).monospacedDigit().foregroundStyle(Theme.textSecondary)
                                .fixedSize().accessibilityIdentifier("escalation-number")
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Always in view, however long the question: put it aside without answering.
                if asked != nil {
                    Button { Haptics.tap(); withAnimation(.snappy(duration: 0.2)) { if openedAsk.contains(s.chatId) { openedAsk.remove(s.chatId) } else { openedAsk.insert(s.chatId) } } } label: {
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
                Button { Haptics.tap(); withAnimation(.snappy(duration: 0.2)) { _ = openedAsk.insert(s.chatId) } } label: {
                    HStack(spacing: 6) {
                        Text(c.question.isEmpty ? "Needs your answer" : c.question).superFont(13).foregroundStyle(Theme.textPrimary)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Text("Answer").superFont(13, weight: .semibold).foregroundStyle(CD.needsYou)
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
                    ChoicesView(choices: c, choose: { text in send(s, text) },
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
            HStack(spacing: 8) {
                Text(human.line).superFont(13).foregroundStyle(Theme.textPrimary).lineLimit(2)
                Spacer(minLength: 4)
                Button { answer(s, true) } label: {
                    Text("Approve").superFont(13, weight: .semibold).foregroundStyle(CD.accentText)
                        .padding(.horizontal, 14).frame(minHeight: 34).background(CD.accent, in: Capsule())
                }
                Button { answer(s, false) } label: {
                    Text("Deny").superFont(13, weight: .semibold).foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 14).frame(minHeight: 34).overlay(Capsule().stroke(Theme.borderStrong))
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
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CD.needsYou.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CD.needsYou.opacity(0.35)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conductor-escalation")
    }

    /// An option of an agent's question, sent to it as your reply.
    private func send(_ s: WireConductorSession, _ text: String) {
        Task {
            try? await connection.conductorSend(chatId: s.chatId, text: text)
            Haptics.success()
            if let next = try? await connection.conductorState(workspaceId: workspace.id) { state = next }
        }
    }

    private func answer(_ s: WireConductorSession, _ approve: Bool) {
        guard let id = s.approval?.requestId else { return }
        Haptics.tap()
        Task {
            try? await connection.answerApproval(id: id, approve: approve)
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
