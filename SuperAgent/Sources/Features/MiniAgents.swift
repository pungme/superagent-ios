import SwiftUI

/// Every agent of a Conductor, small, beside its chat (the desktop's narrow "AGENTS N" column).
/// Same order and elements as the desktop: topic icon, id chip, then the title, grouped by state
/// (Needs you, Working, Waiting, Ready to check, Done). A tap opens the agent; Back returns to the Conductor.
/// Wide enough: a slim column on the right (`MiniAgentsColumn`). A phone, a folded Duo: a strip on top (`MiniAgentsStrip`).
extension EnvironmentValues {
    /// Open an agent on top of the Conductor's chat, so Back returns to the Conductor (a mini card's tap).
    @Entry var openAgentOnTop: ((WireChat) -> Void)? = nil
}

enum MiniAgents {
    /// Width below which the chat gets the strip instead of the column.
    static let columnMinWidth: CGFloat = 560
    static let columnWidth: CGFloat = 184

    /// The live agents in the desktop's order: state group first, the most recently active first inside each.
    static func ordered(_ state: WireConductorState?) -> [WireConductorSession] {
        let order = AgentGroup.allCases
        return (state?.sessions ?? []).filter { $0.status != "closed" }.sorted {
            let a = order.firstIndex(of: $0.group) ?? 99, b = order.firstIndex(of: $1.group) ?? 99
            return a != b ? a < b : WireConductorSession.newerActivity($0, $1)
        }
    }

    /// The runs of one state, in order, for the column's headers.
    static func sections(_ list: [WireConductorSession]) -> [(AgentGroup, [WireConductorSession])] {
        var out: [(AgentGroup, [WireConductorSession])] = []
        for s in list {
            if let i = out.indices.last, out[i].0 == s.group { out[i].1.append(s) } else { out.append((s.group, [s])) }
        }
        return out
    }

    /// Match the full card: stale progress on waiting/finished or queued agents is not shown.
    static func progress(_ s: WireConductorSession) -> WireProgress? {
        guard (s.group == .working || s.group == .needsYou), !s.isQueued else { return nil }
        return s.progress
    }

    static func accessibilityLabel(_ s: WireConductorSession) -> String {
        let state = s.reviewOutcome?.label ?? s.group.label
        let progress = progress(s).map { ", \($0.words)" } ?? ""
        return "\(s.ref.map { "\($0), " } ?? "")\(title(s)), \(state)\(progress)"
    }

    static func title(_ s: WireConductorSession) -> String { s.titleWithoutKey.isEmpty ? "Untitled" : s.titleWithoutKey }
}

/// An agent's id as a chip, never cut; the title gives way.
private struct MiniRef: View {
    let session: WireConductorSession
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let ref = session.ref {
            let tint = session.refIsKey ? session.topic.tint : nil
            Text(ref)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced)).monospacedDigit()
                .lineLimit(1).fixedSize()
                .foregroundStyle(tint ?? Theme.textSecondary)
                .brightness(tint == nil ? 0 : (scheme == .dark ? 0.12 : -0.16))
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill((tint ?? Color.gray).opacity(tint == nil ? 0.14 : (scheme == .dark ? 0.18 : 0.13))))
        }
    }
}

private func a11y(_ s: WireConductorSession) -> String {
    "\(s.ref.map { "\($0), " } ?? "")\(MiniAgents.title(s)), \(s.reviewOutcome?.label ?? s.group.label)"
}

// MARK: Column (wide)

struct MiniAgentsColumn: View, Equatable {
    /// Only the agents decide what it draws. Its chat redraws with every streamed word, and cards redrawn that often
    /// under a resting finger missed the lift of a drag (2026-12-22).
    nonisolated static func == (a: Self, b: Self) -> Bool { a.state == b.state }

    // At the largest text sizes, leave room for the scaled compact pill and its icon even after the key wraps below.
    @ScaledMetric(relativeTo: .caption) private var progressUnit: CGFloat = 1

    let state: WireConductorState?
    let open: (String) -> Void
    let showAll: () -> Void

    var body: some View {
        let list = MiniAgents.ordered(state)
        VStack(spacing: 0) {
            Button { Haptics.tap(); showAll() } label: {
                HStack(spacing: 6) {
                    Text("AGENTS").superFont(11, weight: .semibold).tracking(0.8).foregroundStyle(Theme.textSecondary)
                    Text("\(list.count)").superFont(11, weight: .semibold).foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.hover, in: Capsule())
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(list.count) agents, open the full list")
            .accessibilityIdentifier("mini-agents-all")
            Divider().overlay(Theme.border)
            if state == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if list.isEmpty {
                Text("No agents yet").superFont(12).foregroundStyle(Theme.textTertiary).padding(14)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(MiniAgents.sections(list), id: \.0) { group, items in
                            HStack(spacing: 6) {
                                Circle().fill(CD.color(group)).frame(width: 6, height: 6)
                                Text("\(group.label) \(items.count)").superFont(11, weight: .semibold)
                                    .foregroundStyle(group == .needsYou ? CD.needsYou : Theme.textSecondary).lineLimit(1)
                            }
                            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                            ForEach(items) { s in card(s) }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(width: max(MiniAgents.columnWidth, 60 + 52 * progressUnit))
        .background(Theme.panel)
        .accessibilityIdentifier("mini-agents-column")
    }

    @ViewBuilder
    private func indicator(_ s: WireConductorSession) -> some View {
        if let progress = MiniAgents.progress(s) {
            StatusPill(group: s.group, progress: progress, compact: true)
        } else {
            Circle().fill(CD.color(s)).frame(width: 7, height: 7)
        }
    }

    func card(_ s: WireConductorSession) -> some View {
        Button { Haptics.tap(); open(s.chatId) } label: {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        AgentTile(topic: s.topic, size: 20)
                        MiniRef(session: s)
                        Spacer(minLength: 0)
                        indicator(s)
                    }
                    // Keep the key intact when Larger Text leaves too little room beside the meter.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            AgentTile(topic: s.topic, size: 20)
                            Spacer(minLength: 0)
                            indicator(s)
                        }
                        MiniRef(session: s)
                    }
                }
                Text(MiniAgents.title(s)).superFont(12.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                    .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.content, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(s.group == .needsYou ? CD.needsYou.opacity(0.5) : Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Hold and drag it onto the chat beside it: it goes in the message box as a chip.
        .modifier(AgentCardDrag(session: s, small: true))
        .padding(.horizontal, 8).padding(.vertical, 2)
        .accessibilityLabel(MiniAgents.accessibilityLabel(s))
        .accessibilityIdentifier("mini-agent")
    }
}

// MARK: Strip (compact)

struct MiniAgentsStrip: View, Equatable {
    /// As the column: not redrawn with every streamed word. (The header's icon is the project's own, told by its name.)
    nonisolated static func == (a: Self, b: Self) -> Bool { a.state == b.state && a.header?.projectName == b.header?.projectName }

    let state: WireConductorState?
    let open: (String) -> Void
    let showAll: () -> Void
    /// The page's header row under the system bar (a phone, a folded Duo, a narrow split): the project icon with its
    /// counts in place of "34 AGENTS", then the cards. Back and ⋯ are the navigation bar's own (2026-12-21: "native
    /// back button"); nil keeps the plain strip.
    var header: Header? = nil
    /// A trailing safe area with nothing at the leading edge is the side status column. `-backOnRight` forces it (harness).
    static func hasSideStatusColumn() -> Bool {
        if ProcessInfo.processInfo.arguments.contains("-backOnRight") { return true }
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return false }
        return w.safeAreaInsets.right > 24 && w.safeAreaInsets.left < 8
    }

    /// This phone puts its bar in a side status column (an iPhone Duo). Once seen it stays true: the insets come and go
    /// while the screen folds, and a bar decided by them would change its items in the middle of that.
    static func phoneHasSideColumn() -> Bool {
        if !seenSideColumn, UIDevice.current.userInterfaceIdiom == .phone { seenSideColumn = hasSideStatusColumn() }
        return seenSideColumn
    }
    private static var seenSideColumn = false

    /// The project icon's side in the header row.
    static let iconBox: CGFloat = 34

    struct Header {
        let projectName: String
        /// The project's own icon: all the left block shows now (2026-12-13: "just the project icon", more room for agents).
        var icon: AnyView = AnyView(EmptyView())
    }

    var body: some View {
        let list = MiniAgents.ordered(state)
        if let header {
            // Also before the first state arrives and with no agents: this row is the page's Back now.
            row(list, header)
        } else if state != nil && !list.isEmpty {
            row(list, nil)
        }
    }

    private func row(_ list: [WireConductorSession], _ header: Header?) -> some View {
        let needs = list.filter { $0.group == .needsYou }.count
        return HStack(spacing: 0) {
            if let header {
                Button { Haptics.tap(); showAll() } label: {
                    header.icon
                        .frame(width: MiniAgentsStrip.iconBox, height: MiniAgentsStrip.iconBox)
                        // Back and ⋯ are the system navigation bar's, above the strip (ChatView.stripIsHeader).
                        .padding(.leading, 14).padding(.trailing, 6)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(header.projectName) Conductor, \(list.count) \(list.count == 1 ? "agent" : "agents"). \(ConductorSummary.words(list))")
                .accessibilityHint("Opens the list of agents")
                .accessibilityIdentifier("conductor-summary")
                // The counts the block used to print: a long press says them.
                .contextMenu {
                    Text(header.projectName)
                    Text(state == nil ? "Conductor" : list.isEmpty ? "No agents yet" : "\(list.count) \(list.count == 1 ? "agent" : "agents"). \(ConductorSummary.words(list))")
                }
            } else {
                Button { Haptics.tap(); showAll() } label: {
                    VStack(spacing: 1) {
                        Text("\(list.count)").superFont(15, weight: .bold)
                            .foregroundStyle(needs > 0 ? CD.needsYou : Theme.textPrimary)
                        Text("AGENTS").font(.system(size: 8.5, weight: .semibold)).tracking(0.4).foregroundStyle(Theme.textSecondary)
                            .lineLimit(1).fixedSize()
                    }
                    .frame(width: 54, height: 60).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(list.count) agents\(needs > 0 ? ", \(needs) need you" : ""). Open the full list")
                .accessibilityIdentifier("mini-agents-all")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(list) { s in chip(s) }
                }
                .padding(.trailing, 10).padding(.vertical, 6)
            }
            // The cards slide under the ⋯ with a soft edge, not a cut.
            .mask(alignment: .trailing) {
                HStack(spacing: 0) {
                    Rectangle()
                    if header != nil { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 10) }
                }
            }
        }
        .frame(height: 78)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
        // A container, so Back, the counts and ⋯ keep their own ids under it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mini-agents-strip")
    }

    /// One agent as a small rectangular card, drawn as the sidebar's Conductor card is (ConductorSidebarRow.card): the
    /// same raised face, hairline edge and radius 12, an amber edge and tint when it needs you, the state dot after the id.
    private func chip(_ s: WireConductorSession) -> some View {
        MiniStripCard(session: s) { Haptics.tap(); open(s.chatId) }
    }
}

private struct MiniStripCard: View {
    let session: WireConductorSession
    let tap: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = session
        let dark = scheme == .dark
        let needs = s.group == .needsYou
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    AgentTile(topic: s.topic, size: 20)
                    MiniRef(session: s)
                    Spacer(minLength: 0)
                    Circle().fill(CD.color(s)).frame(width: 7, height: 7)
                }
                Text(MiniAgents.title(s)).superFont(12.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                    .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, needs ? 12 : 10).padding(.trailing, 9).padding(.vertical, 7)
            .frame(width: 164, height: 68, alignment: .topLeading)
            .background {
                shape.fill(dark ? .white.opacity(0.045) : .white.opacity(0.55))
                    .overlay { if needs { shape.fill(ConductorSidebarRow.amberEdge.opacity(dark ? 0.05 : 0.045)) } }
                    .overlay(shape.strokeBorder(dark ? .white.opacity(0.07) : .black.opacity(0.07), lineWidth: 0.5))
                    .shadow(color: .black.opacity(dark ? 0.3 : 0.05), radius: 1, y: 1)
            }
            .overlay(alignment: .leading) {
                if needs {
                    UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                        .fill(ConductorSidebarRow.amberEdge.opacity(dark ? 0.7 : 0.75))
                        .frame(width: 3).padding(.vertical, 10)
                }
            }
            .opacity(s.group == .done ? 0.7 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .modifier(AgentCardDrag(session: s, small: true))
        .accessibilityLabel(a11y(s))
        .accessibilityIdentifier("mini-agent")
    }
}



/// A header row at the top of a wide screen, clear of the phone's own clock and Wi-Fi: an unfolded Duo with the sidebar
/// open runs its panes to the window's edge, and iOS keeps every touch in that corner (measured: 71 pt from the edge,
/// 105 pt down), so a ⋯ at the row's end was dead (2026-12-25). Such a row starts lower.
struct ClearOfClock: ViewModifier {
    @State private var under = false
    func body(content: Content) -> some View {
        content
            .padding(.top, under ? 24 : 0)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX.rounded() } action: { maxX in
                let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
                guard UIDevice.current.userInterfaceIdiom == .phone, let w = windows.first?.bounds.width else { return }
                under = w >= 700 && w - maxX < 72
            }
    }
}
