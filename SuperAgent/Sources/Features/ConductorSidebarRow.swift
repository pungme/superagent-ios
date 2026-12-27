import SwiftUI

/// One project's card in the sidebar's Conductor section, as the Mac draws it (Sidebar.tsx `ConductorRow`,
/// main.css `.sidebar-conductor-row`): a soft raised card with the project's tile beside the name and the total,
/// a ⋯ button with the card's menu, one line on the state ("Needs you · 1 working", only as many counts as fit
/// whole), and the agents themselves as a fanned stack of small cards. The whole card is one tap: the Conductor
/// (its small cards open nothing of their own; a tap on one opening that agent confused, 2026-12-19). Selected (its
/// Main is the open chat): a solid face with a thin accent ring. Needs you: a quiet amber edge on the left.
struct ConductorSidebarRow: View {
    let connection: Connection
    let row: WireConductorOverview
    let workspace: WireWorkspace?
    var selected = false
    var open: () -> Void = {}
    /// The card's menu (the Mac's `conductorCardMenu`): Open Conductor · Remove Conductor…; nil leaves Remove out.
    var remove: (() -> Void)? = nil
    /// The share sheet: its agents are places too, so the total leads to them. The app's card has no such button
    /// (its agents are beside or behind the Conductor's chat).
    var showAgents: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 34
    @State private var hovering = false

    /// The Mac's `overviewParts`: loudest first, empty ones left out.
    struct Part: Identifiable {
        enum Kind { case ask, busy, later, wait, ready, idle, done }
        var kind: Kind; var n: Int; var label: String
        var id: String { label }
    }

    static func parts(_ c: WireConductorOverview) -> [Part] {
        let needs = max(0, c.needsYou), working = max(0, c.working)
        let honest = c.waiting != nil || c.done != nil
        let waiting = max(0, c.waiting ?? 0)
        let stopped = honest ? max(0, c.idle ?? 0) : 0
        let done = max(0, c.done ?? 0)
        let later = max(0, c.later ?? 0)
        let ready = max(0, c.ready ?? 0)
        let idle = honest ? 0 : max(0, c.total - needs - working)
        var out: [Part] = []
        if needs > 0 { out.append(.init(kind: .ask, n: needs, label: "\(needs) \(needs == 1 ? "needs" : "need") you")) }
        if working > 0 { out.append(.init(kind: .busy, n: working, label: "\(working) working")) }
        if later > 0 { out.append(.init(kind: .later, n: later, label: "\(later) later")) }
        if waiting > 0 { out.append(.init(kind: .wait, n: waiting, label: "\(waiting) waiting")) }
        if ready > 0 { out.append(.init(kind: .ready, n: ready, label: "\(ready) to check")) }
        if idle > 0 { out.append(.init(kind: .idle, n: idle, label: "\(idle) idle")) }
        if done > 0 { out.append(.init(kind: .done, n: done, label: "\(done) done")) }
        if stopped > 0 { out.append(.init(kind: .idle, n: stopped, label: "\(stopped) stopped")) }
        return out
    }

    /// The Mac's `leadLine`: the state only, loudest first ("Needs you", "2 need you", "Working"), then the rest.
    static func leadLine(_ c: WireConductorOverview) -> (ask: Bool, parts: [String]) {
        let parts = Self.parts(c)
        guard let first = parts.first else { return (false, ["No agents"]) }
        let bare = first.n == 1 && first.kind == .ask ? "Needs you"
            : first.n == 1 && first.kind == .busy ? "Working" : first.label
        return (first.kind == .ask, [bare] + parts.dropFirst().map(\.label))
    }

    /// The whole line in words, for VoiceOver (the Mac's `overviewText`, its tooltip).
    static func overviewText(_ c: WireConductorOverview) -> String {
        var words = parts(c).map(\.label)
        if let r = c.reviewing, r > 0 { words.append("\(r) in review") }
        if let f = c.needsFixes, f > 0 { words.append("\(f) \(f == 1 ? "needs" : "need") fixes") }
        words.append("\(c.total) \(c.total == 1 ? "agent" : "agents")")
        return words.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ProjectTileView(connection: connection, workspace: workspace, size: tile)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Spacer(minLength: 4)
                    // The total, quiet; ⋯ takes its place under the pointer or on the open card, as on the Mac.
                    // Touch has the same menu on a long press.
                    ZStack(alignment: .trailing) {
                        if showAgents != nil {
                            // Its place only, as the menu's below, in a line as tall as the one with the menu.
                            agentsLabel.hidden().anchorPreference(key: MoreSlot.self, value: .bounds) { $0 }
                            Color.clear.frame(width: 28, height: 22)
                        } else {
                            Text("\(row.total)").superFont(12).monospacedDigit().foregroundStyle(Theme.textTertiary)
                                .opacity(hovering || selected ? 0 : 1)
                                .accessibilityIdentifier("sidebar-conductor-total")
                            // Its place only: the menu itself is laid over the card (below), outside the card's tap.
                            Color.clear.frame(width: 28, height: 22)
                                .anchorPreference(key: MoreSlot.self, value: .bounds) { $0 }
                        }
                    }
                }
                lead
                AgentStack(agents: row.agents ?? [], total: row.total)
                    .padding(.top, 5)
            }
        }
        .padding(.leading, 11).padding(.trailing, 6).padding(.vertical, 9)
        .modifier(ConductorCardFace(needs: row.needsYou > 0, selected: selected, hovering: hovering))
        .onHover { hovering = $0 }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); open() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(row.name) Conductor")
        .accessibilityValue(Self.overviewText(row))
        .accessibilityAction { open() }
        // The ⋯ over the card, not inside it: under the card's tap gesture the tap opened the Conductor instead
        // of the menu, which on an unfolded Duo also put the sidebar away, so ⋯ seemed to do nothing (2026-12-21).
        .overlayPreferenceValue(MoreSlot.self) { slot in
            if let slot, let showAgents {
                GeometryReader { geo in
                    let r = geo[slot]
                    Button { showAgents() } label: { agentsLabel.padding(.horizontal, 10).padding(.vertical, 11).contentShape(Rectangle()) }
                        .buttonStyle(.hoverPlain)
                        .position(x: r.midX, y: r.midY)
                        .accessibilityLabel("Agents of \(row.name)")
                        .accessibilityIdentifier("sidebar-conductor-agents")
                }
            } else if let slot, hovering || selected {
                GeometryReader { geo in
                    let r = geo[slot]
                    moreMenu.position(x: r.midX, y: r.midY)
                }
            }
        }
    }

    @ViewBuilder private var agentsLabel: some View {
        if row.total > 0 {
            HStack(spacing: 4) {
                Text("\(row.total) \(row.total == 1 ? "agent" : "agents")").superFont(12).monospacedDigit()
                Image(systemName: "chevron.right").superFont(10, weight: .semibold)
            }
            .foregroundStyle(Theme.textSecondary).lineLimit(1).fixedSize()
        }
    }

    private struct MoreSlot: PreferenceKey {
        static let defaultValue: Anchor<CGRect>? = nil
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }

    static let amberEdge = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.961, green: 0.722, blue: 0.239, alpha: 1) : UIColor(red: 0.910, green: 0.639, blue: 0.090, alpha: 1) })

    // MARK: The state line (`.sidebar-conductor-count`)

    /// The loudest state always shows; each next one only when it fits whole, never ending in an ellipsis.
    private var lead: some View {
        let line = Self.leadLine(row)
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: line.parts.count, through: 1, by: -1)), id: \.self) { n in
                leadText(line, count: n)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("sidebar-conductor-count")
    }

    /// "Needs you" in words on a card.
    static let askTint = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.961, green: 0.753, blue: 0.290, alpha: 1) : UIColor(red: 0.718, green: 0.475, blue: 0, alpha: 1) })

    private func leadText(_ line: (ask: Bool, parts: [String]), count: Int) -> some View {
        var t = Text(line.parts[0]).foregroundColor(line.ask ? Self.askTint : Theme.textTertiary)
        if line.ask { t = t.fontWeight(.semibold) }
        for p in line.parts.dropFirst().prefix(count - 1) { t = t + Text(" · \(p)").foregroundColor(Theme.textTertiary) }
        return t.superFont(12.5).monospacedDigit().lineLimit(1)
            .fixedSize(horizontal: count > 1, vertical: false)
    }

    // MARK: ⋯ (`.sidebar-conductor-more`)

    private var moreMenu: some View {
        Menu {
            Button { open() } label: { Label("Open Conductor", systemImage: "arrow.up.right.square") }
            if let remove {
                Button(role: .destructive) { remove() } label: { Label("Remove Conductor…", systemImage: "xmark.circle") }
            }
        } label: {
            // A finger-sized target around the small glyph.
            Image(systemName: "ellipsis").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary)
                .frame(width: 28, height: 22)
                .frame(width: 44, height: 40).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain)
        .accessibilityLabel("More for \(row.name)'s Conductor")
        .accessibilityIdentifier("sidebar-conductor-more")
    }
}

/// The face of a card on the panel (`.sidebar-conductor-row`, `.active`, `[data-needs]`): the Projects list's Conductor
/// cards, and Today's agents and projects.
struct ConductorCardFace: ViewModifier {
    var needs = false
    var selected = false
    var hovering = false
    /// The amber mark on the left of a card that needs you; a small card in a strip has only the tint.
    var edge = true
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let face: Color = selected ? (dark ? .white.opacity(0.095) : .white) : (dark ? .white.opacity(0.045) : .white.opacity(0.55))
        let line: Color = selected ? Theme.accent.opacity(dark ? 0.34 : 0.38) : (dark ? .white.opacity(0.07) : .black.opacity(0.07))
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .background {
                shape.fill(face)
                    .overlay { if needs { shape.fill(ConductorSidebarRow.amberEdge.opacity(dark ? 0.05 : 0.045)) } }
                    .overlay(shape.strokeBorder(line, lineWidth: selected ? 1 : 0.5))
                    .shadow(color: .black.opacity(dark ? 0.3 : (selected ? 0.08 : 0.05)), radius: selected ? 4 : 1, y: selected ? 2 : 1)
            }
            .overlay(alignment: .leading) {
                if needs && edge {
                    UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                        .fill(ConductorSidebarRow.amberEdge.opacity(dark ? 0.7 : 0.75))
                        .frame(width: 3).padding(.vertical, 14)
                }
            }
            // A pointer lights the card from inside the row. The system's hover platter (`.hoverEffect(.highlight)`)
            // is a floating copy of the row; in a List that is swiped, scrolled and refreshed it could be left
            // behind, drawn offset over its neighbour with a gap where the row was. This one cannot leave the row.
            .overlay {
                shape.fill(Color.primary.opacity(hovering && !selected ? (dark ? 0.07 : 0.04) : 0))
                    .allowsHitTesting(false)
            }
    }
}

/// A button that is one of those cards.
struct ConductorCardButtonStyle: ButtonStyle {
    var needs = false
    var edge = true

    func makeBody(configuration: Configuration) -> some View { Card(configuration: configuration, needs: needs, edge: edge) }

    private struct Card: View {
        let configuration: ButtonStyleConfiguration
        let needs: Bool
        let edge: Bool
        @State private var hovering = false
        var body: some View {
            configuration.label
                .modifier(ConductorCardFace(needs: needs, hovering: hovering, edge: edge))
                .opacity(configuration.isPressed ? 0.55 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// The project's picture as the Mac's `ProjectTile`: one size and radius, a hairline edge so a white icon on a
/// light sidebar keeps its weight; a project with no picture shows its glyph on a neutral fill.
struct ProjectTileView: View {
    let connection: Connection
    let workspace: WireWorkspace?
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        shape.fill(Theme.hover)
            .frame(width: size, height: size)
            .overlay {
                if let workspace { ProjectGlyph(connection: connection, workspace: workspace, size: size) }
                else { Image(systemName: "folder").superFont(16).foregroundStyle(Theme.textSecondary) }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// A project's agents as a stack of small cards fanned left to right (the Mac's `AgentStack`): each its topic icon,
/// an amber ring when it needs you (the only colour), a small breathing dot when it works, a darker edge for Later,
/// faded when done. As many as fit (at most 8), then "+N". A picture only: a tap goes to the card, the Conductor.
struct AgentStack: View {
    let agents: [WireOverviewAgent]
    let total: Int
    @ScaledMetric(relativeTo: .body) private var cell: CGFloat = 22
    @Environment(\.colorScheme) private var scheme

    /// The Mac's `stripFit`: how many cards fit `width`, leaving room for "+N" when not all show.
    static func fit(count: Int, width: CGFloat, cell: CGFloat, step: CGFloat, plus: CGFloat, max: Int) -> Int {
        guard count > 0 else { return 0 }
        let span = { (n: Int) in cell + CGFloat(n - 1) * step }
        if count <= max && span(count) <= width { return count }
        let withPlus = { (n: Int) in Swift.max(span(n), CGFloat(n) * step + plus) }
        var n = min(max, count - 1)
        while n > 1 && withPlus(n) > width { n -= 1 }
        return Swift.max(1, n)
    }

    var body: some View {
        let step = cell * 0.8, plus = cell * 1.6
        GeometryReader { geo in
            let count = Swift.max(total, agents.count)
            let shown = Self.fit(count: count, width: geo.size.width, cell: cell, step: step, plus: plus, max: 8)
            let visible = Array(agents.prefix(shown))
            let more = count - visible.count
            HStack(spacing: step - cell) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { i, a in
                    StackCard(agent: a, size: cell)
                        .zIndex(Double(visible.count - i))
                        .accessibilityLabel("\(a.title) (\(a.stateWord))")
                        .accessibilityIdentifier("sidebar-conductor-agent")
                }
                if more > 0 {
                    Text("+\(more)").superFont(11, weight: .semibold).monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 5).frame(minWidth: cell, minHeight: cell)
                        .background(Theme.hover, in: RoundedRectangle(cornerRadius: cell * 0.3, style: .continuous))
                        .padding(.leading, cell - step + 4)
                }
                if count == 0 {
                    RoundedRectangle(cornerRadius: cell * 0.3, style: .continuous)
                        .strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12), lineWidth: 1)
                        .frame(width: cell, height: cell)
                }
            }
            .frame(maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: cell + 2)
        // Never a target of its own: the touch lands on the card under it.
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sidebar-conductor-strip")
    }
}

private struct StackCard: View {
    let agent: WireOverviewAgent
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        let face = dark ? Color(red: 0.173, green: 0.176, blue: 0.204) : Theme.content
        let ring: (Color, CGFloat) = switch agent.state {
        case "needs-you": (ConductorSidebarRow.amberEdge, 1.5)
        case "later": (dark ? .white.opacity(0.3) : .black.opacity(0.28), 1)
        default: (dark ? .white.opacity(0.14) : .black.opacity(0.14), 0.5)
        }
        shape.fill(face)
            .overlay {
                AgentTile(topic: agent.topic, size: size)
                    .opacity(agent.state == "done" ? 0.45 : agent.state == "later" ? 0.7 : 1)
                    .saturation(agent.state == "done" ? 0.2 : 1)
            }
            .overlay(shape.strokeBorder(ring.0, lineWidth: ring.1))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(dark ? 0.45 : 0.1), radius: 1.5, x: 1.5)
            .overlay(alignment: .bottomTrailing) {
                if agent.state == "working" { BusyDot(face: face, reduceMotion: reduceMotion).offset(x: 1, y: 1) }
            }
    }
}

/// Working: a small dot in the card's corner that breathes (`.sc-card.busy::after`).
private struct BusyDot: View {
    let face: Color
    let reduceMotion: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.2) / 1.6
            let o = reduceMotion ? 1 : 1 - 0.65 * (t <= 1 ? t : 2 - t)
            Circle().fill(Theme.textPrimary).opacity(o)
                .frame(width: 7, height: 7)
                .background(Circle().fill(face).padding(-1.5))
        }
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    }
}

/// The Conductor's mark: a root with three agents branching off it (the Mac's `ConductorMark`, 12 × 12).
struct ConductorMark: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 12
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                ctx.fill(Path(ellipseIn: CGRect(x: (x - r) * k, y: (y - r) * k, width: 2 * r * k, height: 2 * r * k)), with: .foreground)
            }
            dot(2.4, 6, 1.7)
            var p = Path()
            p.move(to: pt(4.1, 6)); p.addLine(to: pt(8.7, 6))
            p.move(to: pt(5.5, 6)); p.addCurve(to: pt(8.7, 2.6), control1: pt(5.5, 3.4), control2: pt(6.5, 2.6))
            p.move(to: pt(5.5, 6)); p.addCurve(to: pt(8.7, 9.4), control1: pt(5.5, 8.6), control2: pt(6.5, 9.4))
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.1 * k, lineCap: .round))
            dot(10.1, 2.6, 1.1); dot(10.1, 6, 1.1); dot(10.1, 9.4, 1.1)
        }
        .accessibilityHidden(true)
    }
}

/// "3 need you" as a quiet amber pill on the header's right (`.sidebar-conductor-needs`); just the number when the
/// sidebar is narrow.
struct ConductorNeedsBadge: View {
    let needs: Int
    var body: some View {
        let tint = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.961, green: 0.753, blue: 0.290, alpha: 1) : UIColor(red: 0.659, green: 0.435, blue: 0, alpha: 1) })
        let fill = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.961, green: 0.722, blue: 0.239, alpha: 0.16) : UIColor(red: 0.910, green: 0.639, blue: 0.090, alpha: 0.14) })
        ViewThatFits(in: .horizontal) {
            Text("\(needs) \(needs == 1 ? "needs" : "need") you")
            Text("\(needs)")
        }
        .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
        .foregroundStyle(tint).lineLimit(1)
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(fill, in: Capsule())
        .accessibilityIdentifier("sidebar-conductor-needs")
    }
}
