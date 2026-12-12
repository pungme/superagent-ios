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
    "\(s.ref.map { "\($0), " } ?? "")\(MiniAgents.title(s)), \(s.group.label)"
}

// MARK: Column (wide)

struct MiniAgentsColumn: View {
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
        .frame(width: MiniAgents.columnWidth)
        .background(Theme.panel)
        .accessibilityIdentifier("mini-agents-column")
    }

    private func card(_ s: WireConductorSession) -> some View {
        Button { Haptics.tap(); open(s.chatId) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AgentTile(topic: s.topic, size: 20)
                    MiniRef(session: s)
                    Spacer(minLength: 0)
                    Circle().fill(CD.color(s.group)).frame(width: 7, height: 7)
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
        .padding(.horizontal, 8).padding(.vertical, 2)
        .accessibilityLabel(a11y(s))
        .accessibilityIdentifier("mini-agent")
    }
}

// MARK: Strip (compact)

struct MiniAgentsStrip: View {
    let state: WireConductorState?
    let open: (String) -> Void
    let showAll: () -> Void
    /// The page's one header row (a phone, a folded Duo; 2026-12-12: "get rid of the top line and combine it with
    /// the second"): Back, the project with its counts in place of "34 AGENTS", the cards, and the chat's ⋯.
    /// The navigation bar is hidden then; nil keeps the plain strip under a bar of its own.
    var header: Header? = nil
    /// The screen keeps its status column at the side (a folded Duo's outer screen): Back goes to the right, where the
    /// thumb is, next to that column (2026-12-12: "back button should be on the right, Duo when folded").
    var backOnRight = false

    /// A trailing safe area with nothing at the leading edge is the side status column. `-backOnRight` forces it (harness).
    static func hasSideStatusColumn() -> Bool {
        if ProcessInfo.processInfo.arguments.contains("-backOnRight") { return true }
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return false }
        return w.safeAreaInsets.right > 24 && w.safeAreaInsets.left < 8
    }

    struct Header {
        let projectName: String
        let back: () -> Void
        let menu: AnyView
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
                if !backOnRight { backButton(header, leading: true) }
                Button { Haptics.tap(); showAll() } label: {
                    MiniAgentsIdentity(projectName: header.projectName, state: state, list: list)
                        .padding(.trailing, 8)
                        .frame(width: 128, alignment: .leading)
                        // With Back at the other end, the name needs the margin Back's padding gave it.
                        .padding(.leading, backOnRight ? 14 : 0)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(header.projectName) Conductor, \(list.count) \(list.count == 1 ? "agent" : "agents"). \(ConductorSummary.words(list))")
                .accessibilityHint("Opens the list of agents")
                .accessibilityIdentifier("conductor-summary")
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
            // With a side status column, Back and ⋯ live in that column (MiniAgentsSideControls), under its 5G block.
            if let header, !backOnRight {
                header.menu
                    .font(.system(size: 19))
                    .frame(width: 42, height: 60).contentShape(Rectangle())
                    .padding(.trailing, 4)
            }
        }
        .frame(height: 78)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
        // A container, so Back, the counts and ⋯ keep their own ids under it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mini-agents-strip")
    }

    private func backButton(_ header: Header, leading: Bool) -> some View {
        MiniAgentsBackButton(header: header)
            .padding(leading ? .leading : .trailing, 4)
    }

    /// One agent as a small rectangular card, drawn as the sidebar's Conductor card is (ConductorSidebarRow.card): the
    /// same raised face, hairline edge and radius 12, an amber edge and tint when it needs you, the state dot after the id.
    private func chip(_ s: WireConductorSession) -> some View {
        MiniStripCard(session: s) { Haptics.tap(); open(s.chatId) }
    }
}

/// The project and its agents where the strip said "34 AGENTS": its name over the total and the states as coloured
/// counts (the navigation bar's title, folded into the strip). Two lines, the second never wrapping.
private struct MiniAgentsIdentity: View {
    let projectName: String
    let state: WireConductorState?
    let list: [WireConductorSession]

    var body: some View {
        let needs = list.filter { $0.group == .needsYou }.count
        VStack(alignment: .leading, spacing: 2) {
            Text(projectName).superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            if state == nil {
                Text("Conductor").superFont(11.5, weight: .medium).foregroundStyle(Theme.textSecondary).lineLimit(1)
            } else if list.isEmpty {
                Text("No agents yet").superFont(11.5, weight: .medium).foregroundStyle(Theme.textSecondary).lineLimit(1)
            } else {
                counts(needs: needs)
            }
        }
    }

    /// One line, never two (2026-12-12: "ONE line"): the total, then "●1 ●1 ●13 ●22 ●1", each in its state's colour. A
    /// dot never parts from its number; a long run (three-digit counts, all seven states) shrinks to fit rather than wrap.
    /// The words ("38 agents, 13 to check…") are the VoiceOver label of the whole block.
    private func counts(needs: Int) -> some View {
        var t = Text("\(list.count)").fontWeight(.bold).foregroundStyle(needs > 0 ? CD.needsYou : Theme.textPrimary)
        for p in ConductorSummary.parts(list) {
            t = t + Text(" \u{200A}") + Text("●\u{2009}").foregroundStyle(p.2) + Text("\(p.0)").foregroundStyle(p.2)
        }
        return t.superFont(11, weight: .medium).lineLimit(1).minimumScaleFactor(0.6)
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
                    Circle().fill(CD.color(s.group)).frame(width: 7, height: 7)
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
        .accessibilityLabel(a11y(s))
        .accessibilityIdentifier("mini-agent")
    }
}


struct MiniAgentsBackButton: View {
    let header: MiniAgentsStrip.Header
    var body: some View {
        Button(action: header.back) {
            Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 34, height: 60).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("[", modifiers: .command)
        .accessibilityLabel("Back")
        .accessibilityIdentifier("conductor-back")
    }
}

/// A folded Duo's outer screen keeps the system's status column at the right (clock, battery, 5G). Back and ⋯ sit in
/// that column, under the 5G block, where a standard Duo app puts its controls (2026-12-12: "like a standard iPhone
/// Duo"). Drawn over the trailing safe area, so the page itself keeps its width.
struct MiniAgentsSideControls: View {
    let header: MiniAgentsStrip.Header
    var body: some View {
        GeometryReader { geo in
            let inset = max(geo.safeAreaInsets.trailing, 56)
            VStack(spacing: 10) {
                MiniAgentsBackButton(header: header)
                header.menu.font(.system(size: 19)).frame(width: 42, height: 60).contentShape(Rectangle())
            }
            .frame(width: inset)
            // The status block (pill, clock, battery, signal) fills about the top third.
            .padding(.top, geo.size.height * 0.38)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .ignoresSafeArea()
    }
}
