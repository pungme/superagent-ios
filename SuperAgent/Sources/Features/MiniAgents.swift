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

    var body: some View {
        let list = MiniAgents.ordered(state)
        if state != nil && !list.isEmpty {
            let needs = list.filter { $0.group == .needsYou }.count
            HStack(spacing: 0) {
                Button { Haptics.tap(); showAll() } label: {
                    VStack(spacing: 1) {
                        Text("\(list.count)").superFont(15, weight: .bold)
                            .foregroundStyle(needs > 0 ? CD.needsYou : Theme.textPrimary)
                        Text("AGENTS").font(.system(size: 8.5, weight: .semibold)).tracking(0.4).foregroundStyle(Theme.textSecondary)
                            .lineLimit(1).fixedSize()
                    }
                    .frame(width: 54, height: 46).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(list.count) agents\(needs > 0 ? ", \(needs) need you" : ""). Open the full list")
                .accessibilityIdentifier("mini-agents-all")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(list) { s in chip(s) }
                    }
                    .padding(.trailing, 10).padding(.vertical, 6)
                }
            }
            .frame(height: 58)
            .background(Theme.panel)
            .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
            .accessibilityIdentifier("mini-agents-strip")
        }
    }

    private func chip(_ s: WireConductorSession) -> some View {
        Button { Haptics.tap(); open(s.chatId) } label: {
            HStack(spacing: 6) {
                AgentTile(topic: s.topic, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        MiniRef(session: s)
                        Circle().fill(CD.color(s.group)).frame(width: 7, height: 7)
                    }
                    // The title is what stays: a width of its own, at most 150, never a letter or two.
                    Text(MiniAgents.title(s)).superFont(11.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                        .lineLimit(1).frame(maxWidth: 124, alignment: .leading)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.content, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(s.group == .needsYou ? CD.needsYou.opacity(0.6) : Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11y(s))
        .accessibilityIdentifier("mini-agent")
    }
}
