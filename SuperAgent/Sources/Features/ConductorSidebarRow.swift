import SwiftUI

/// One project's row in the sidebar's Conductor section, as the Mac draws it (Sidebar.tsx `ConductorRow`,
/// main.css `.sidebar-conductor-*`): the project's own icon as a 30 pt tile with a status dot on its corner, the
/// name over a breakdown of its agents ("2 need you · 3 working"), the total quiet on the name's line, and a short
/// light running along a wire while something works. When the words do not fit the line steps down: the loud
/// "needs you" stays in words, the rest become dots with numbers (the Mac's `data-fit`).
struct ConductorSidebarRow: View {
    let connection: Connection
    let row: WireConductorOverview
    let workspace: WireWorkspace?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 32

    /// The Mac's `overviewParts`: loudest first, empty ones left out.
    struct Part: Identifiable {
        enum Kind { case ask, busy, wait, ready, idle, done }
        var kind: Kind; var n: Int; var label: String
        var id: Int { kind.hashValue }
        var dot: Color {
            switch kind {
            case .ask: Color(red: 0.941, green: 0.706, blue: 0.161)    // #f0b429
            case .busy: Color(red: 0.231, green: 0.510, blue: 0.965)   // #3b82f6
            case .done: CD.done
            case .ready: CD.ready
            case .wait, .idle: Theme.textTertiary.opacity(0.7)
            }
        }
        var text: Color {
            switch kind {
            case .ask: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.961, green: 0.753, blue: 0.290, alpha: 1) : UIColor(red: 0.718, green: 0.475, blue: 0, alpha: 1) })
            case .busy: Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.431, green: 0.659, blue: 1, alpha: 1) : UIColor(red: 0.184, green: 0.435, blue: 0.859, alpha: 1) })
            default: Theme.textTertiary
            }
        }
    }

    static func parts(_ c: WireConductorOverview) -> [Part] {
        let needs = max(0, c.needsYou), working = max(0, c.working)
        let honest = c.waiting != nil || c.done != nil
        let waiting = max(0, c.waiting ?? 0)
        let stopped = honest ? max(0, c.idle ?? 0) : 0
        let done = max(0, c.done ?? 0)
        let ready = max(0, c.ready ?? 0)
        let idle = honest ? 0 : max(0, c.total - needs - working)
        var out: [Part] = []
        if needs > 0 { out.append(.init(kind: .ask, n: needs, label: "\(needs) \(needs == 1 ? "needs" : "need") you")) }
        if working > 0 { out.append(.init(kind: .busy, n: working, label: "\(working) working")) }
        if waiting > 0 { out.append(.init(kind: .wait, n: waiting, label: "\(waiting) waiting")) }
        if ready > 0 { out.append(.init(kind: .ready, n: ready, label: "\(ready) to check")) }
        if idle > 0 { out.append(.init(kind: .idle, n: idle, label: "\(idle) idle")) }
        if done > 0 { out.append(.init(kind: .done, n: done, label: "\(done) done")) }
        if stopped > 0 { out.append(.init(kind: .idle, n: stopped, label: "\(stopped) stopped")) }
        return out
    }

    private var parts: [Part] { Self.parts(row) }

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name).superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(row.total)").superFont(12).monospacedDigit().foregroundStyle(Theme.textTertiary)
                }
                summary
            }
            Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
        }
        .frame(minHeight: 46).contentShape(Rectangle())
    }

    private var icon: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.hover)
                .frame(width: tile, height: tile)
                .overlay {
                    if let workspace { ProjectGlyph(connection: connection, workspace: workspace, size: tile) }
                    else { Image(systemName: "folder").superFont(16).foregroundStyle(Theme.textSecondary) }
                }
            if row.needsYou > 0 || row.working > 0 {
                Circle().fill(row.needsYou > 0 ? parts.first?.dot ?? .clear : Part(kind: .busy, n: 0, label: "").dot)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Theme.panel, lineWidth: 2))
                    .offset(x: 3, y: 3)
            }
        }
        .frame(width: tile, height: tile)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var summary: some View {
        if parts.isEmpty {
            Text("No agents").superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1)
        } else {
            ViewThatFits(in: .horizontal) {
                line(fit: 0)
                line(fit: 1)
                line(fit: 2)
            }
        }
    }

    /// 0: every count in words · 1: "needs you" in words, the rest dots with numbers · 2: all dots.
    private func line(fit: Int) -> some View {
        HStack(spacing: 8) {
            if row.working > 0 { WorkingWire(reduceMotion: reduceMotion) }
            ForEach(parts) { p in
                HStack(spacing: 4) {
                    Circle().fill(p.dot).frame(width: 6, height: 6)
                    if fit == 0 || (fit == 1 && p.kind == .ask) { Text(p.label) } else { Text("\(p.n)") }
                }
                .foregroundStyle(p.text)
                .fontWeight(p.kind == .ask ? .semibold : .regular)
            }
        }
        .superFont(12).monospacedDigit().lineLimit(1).fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something works: a light runs along a short wire, as on the Conductor's own spine (`.sidebar-conductor-live`).
private struct WorkingWire: View {
    let reduceMotion: Bool
    var body: some View {
        let blue = Color(red: 0.231, green: 0.510, blue: 0.965)
        Capsule().fill(blue.opacity(0.22)).frame(width: 12, height: 2)
            .overlay(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
                    let t = reduceMotion ? 0.5 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                    Capsule().fill(blue).frame(width: 5, height: 2).shadow(color: blue, radius: 2)
                        .offset(x: -5 + 17 * t)
                }
            }
            .clipShape(Capsule())
            .accessibilityHidden(true)
    }
}
