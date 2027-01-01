import SwiftUI
import WidgetKit

struct SummaryEntry: TimelineEntry {
    var date: Date
    var snapshot: CompanionSummary
    var projectKey: String? = nil
    var presentation: SummaryPresentation { .init(snapshot: snapshot, date: date, projectKey: projectKey) }
}
struct SummaryWidgetView: View {
    var entry: SummaryEntry
    var needs: Bool
    var previewFamily: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var systemFamily
    private var family: WidgetFamily { previewFamily ?? systemFamily }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.dynamicTypeSize) private var textSize
    private var p: SummaryPresentation { entry.presentation }
    private var widgetBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
    private var accentNeeds: Color { CardLook(dark: colorScheme == .dark).ask }
    private var isAccessory: Bool {
        #if os(iOS)
        [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family)
        #else
        false
        #endif
    }
    private var count: Int { p.count(needs ? .needsYou : .working) }
    var body: some View {
        Group {
            if isAccessory { accessory } else if family == .systemLarge && p.fresh && !textSize.isAccessibilitySize { large } else { home }
        }
        .containerBackground(for: .widget) { widgetBackground }
        .widgetURL(p.route(needs: needs))
    }
    @ViewBuilder private var accessory: some View {
        #if os(iOS)
        if family == .accessoryInline {
            Text(p.fresh ? "\(count) \(count == 1 ? "needs" : "need") you · as of \(p.observedAt.formatted(date: .omitted, time: .shortened))" : p.status)
        } else if family == .accessoryCircular {
            VStack(spacing: 0) {
                Image(systemName: p.fresh ? "hand.raised" : "arrow.clockwise")
                Text(p.fresh ? "\(count)" : "—").font(.title2.bold())
                Text(p.fresh ? "at \(p.observedAt.formatted(date: .omitted, time: .shortened))" : (p.machines.contains { $0.connection == .offline } ? "Offline" : "Open app")).font(.system(size: 9))
            }.widgetAccentable()
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label(p.fresh ? (count == 0 ? "All clear" : "\(count) \(count == 1 ? "needs" : "need") you") : p.status,
                      systemImage: !p.fresh ? "arrow.clockwise" : count == 0 ? "checkmark" : "hand.raised").font(.headline).lineLimit(1)
                Text(p.fresh ? "\(p.count(.working)) working · \(p.count(.ready)) ready" : "Tap to reconnect").font(.caption)
                if p.observedAt != .distantPast { Text("As of \(p.observedAt.formatted(date: p.fresh ? .omitted : .abbreviated, time: .shortened))").font(.caption2) }
            }
        }
            #else
        EmptyView()
        #endif
    }
    /// The app's mark and what the widget is about, as the Live Activity begins.
    private var header: some View {
        HStack(spacing: 6) {
            SuperagentMark(size: 18, cutOut: rendering != .fullColor).widgetAccentable()
            Text(needs ? "Needs you" : "Agents").font(.caption.weight(.semibold))
                .foregroundStyle(needs && p.fresh && count > 0 ? AnyShapeStyle(CardLook(dark: colorScheme == .dark).ask) : AnyShapeStyle(.primary))
            Spacer(minLength: 0)
        }
    }
    /// The large widget: how many of each, then one row per agent. The number of rows follows the
    /// height, which differs by device; what does not fit is counted at the bottom.
    private var large: some View {
        ViewThatFits(in: .vertical) {
            largeLayout(5)
            largeLayout(4)
            largeLayout(3)
            largeLayout(2)
        }
    }
    private func largeLayout(_ limit: Int) -> some View {
        let rows = p.agentRows(needs: needs, limit: limit)
        let more = p.more(than: rows)
        return VStack(alignment: .leading, spacing: 10) {
            header
            HStack(spacing: 8) {
                ForEach(p.stateOrder(needs: needs), id: \.self) { tile($0) }
            }
            .frame(height: 58)
            // With few agents each gets a card that shares the free height, so nothing looks unfinished.
            let cards = rows.count < 3
            if rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "moon.zzz").font(.title2)
                    Text("Nothing running right now").font(.subheadline)
                }
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(spacing: cards ? 8 : 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Link(destination: CompanionSummary.route(machineId: row.machine.id, item: row.item)) {
                        if cards { agentCard(row.machine, row.item) }
                        else { agentRow(row.machine, row.item).frame(minHeight: 40, maxHeight: .infinity) }
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text("As of \(p.observedAt.formatted(date: .omitted, time: .shortened))")
                Spacer(minLength: 8)
                if let more { Text(more) }
            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    @ViewBuilder private func tile(_ state: CompanionSummary.WorkState) -> some View {
        let number = p.count(state)
        let content = VStack(alignment: .leading, spacing: 0) {
            Text("\(number)").font(.system(size: 28, weight: .semibold, design: .rounded))
                .foregroundStyle(number == 0 ? .secondary : .primary)
            Text(state == .needsYou ? (number == 1 ? "needs you" : "need you") : state == .working ? "working" : "ready")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        if let first = p.items.first(where: { $0.item.state == state }) {
            Link(destination: CompanionSummary.route(machineId: first.machine.id, item: first.item)) { content }.buttonStyle(.plain)
        } else { content }
    }
    private func agentCard(_ machine: CompanionSummary.Machine, _ item: CompanionSummary.Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            agentRow(machine, item)
            if item.state != .done, let done = item.completedSteps, let total = item.totalSteps, total > 0 {
                HStack(spacing: 4) {
                    ForEach(0..<min(total, 20), id: \.self) { i in
                        Capsule().fill(Double(i) < Double(done) / Double(total) * Double(min(total, 20)) ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                            .frame(height: 5)
                    }
                }.accessibilityHidden(true)
            }
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
    private func agentRow(_ machine: CompanionSummary.Machine, _ item: CompanionSummary.Item) -> some View {
        let project = machine.projects.first { $0.id == item.projectId }
        let detail = [p.titlesShown ? project?.name : nil, p.detail(item)].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 9) {
            stateTile(item.state).foregroundStyle(item.state == .needsYou ? accentNeeds : .primary)
            VStack(alignment: .leading, spacing: 1) {
                // Already a generic sentence unless the person chose titles.
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1).privacySensitive(p.titlesShown)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive(p.titlesShown)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        }
    }
    /// Small, medium, and large with accessibility text. Widget heights differ by device (141 to 170
    /// points for the small one), so the detail line goes first and the title is cut last.
    private var home: some View {
        ViewThatFits(in: .vertical) {
            homeLayout(.full)
            homeLayout(.noDetail)
            homeLayout(.oneLine)
        }
    }
    private enum Room { case full, noDetail, oneLine }
    private func homeLayout(_ room: Room) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 12 : family == .systemSmall ? 0 : 3) {
            header
            if p.fresh {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(count)").font(.system(size: family == .systemLarge ? 42 : 32, weight: .semibold, design: .rounded))
                    Text(needs ? "at last sync" : "working").font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    if family != .systemSmall {
                        Spacer()
                        Text(needs ? "\(p.count(.working)) working" : "\(p.count(.ready)) ready").font(.subheadline.weight(.medium))
                    }
                }
                let rows = p.titlesShown ? p.rows(needs: needs) : []
                let others = p.titlesShown || needs || family != .systemSmall ? [] : p.groups(needs: false).filter { $0.item.state != .working }
                if count > 0, !others.isEmpty {
                    // The number above already says how many work.
                    ForEach(Array(others.prefix(room == .oneLine ? 1 : 2).enumerated()), id: \.offset) { _, group in
                        Text(group.text).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                } else if !p.titlesShown, !p.groups(needs: needs).isEmpty {
                    ForEach(Array(shownGroups.enumerated()), id: \.offset) { _, group in
                        Link(destination: CompanionSummary.route(machineId: group.machine.id, item: group.item)) {
                            groupView(group, room)
                        }.buttonStyle(.plain)
                    }
                } else if rows.isEmpty {
                    Text("Nothing running right now").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(rows.prefix(1).enumerated()), id: \.offset) { _, row in
                        Link(destination: CompanionSummary.route(machineId: row.machine.id, item: row.item)) {
                            rowView(row.machine, row.item, room)
                        }.buttonStyle(.plain)
                    }
                }
            } else {
                if family == .systemLarge { Spacer(minLength: 0) }
                Image(systemName: p.snapshot.machines.isEmpty ? "laptopcomputer" : "arrow.clockwise")
                    .font(family == .systemLarge ? .title : .title3).foregroundStyle(.secondary)
                Text(p.status).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                if family != .systemSmall, room == .full { Text("Open Superagent for the latest from your Mac.").font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if p.observedAt != .distantPast {
                Text("As of \(p.observedAt.formatted(date: p.fresh ? .omitted : .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else { Text("Open Superagent to connect").font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
        }
    }
    /// The small widget is one tap target, so its line is what that tap opens. The medium one
    /// has room for one line too: the one its header does not already count.
    private var shownGroups: [SummaryPresentation.Group] {
        let groups = p.groups(needs: needs)
        if !needs, family == .systemMedium, let waiting = groups.first(where: { $0.item.state == .needsYou }) { return [waiting] }
        return Array(groups.prefix(1))
    }
    /// Work in progress wears the app's mark; the other states have a sign.
    @ViewBuilder private func stateTile(_ state: CompanionSummary.WorkState) -> some View {
        switch state {
        case .working: SuperagentMark(size: 28, cutOut: rendering != .fullColor).widgetAccentable()
        case .needsYou: signTile("hand.raised")
        case .ready, .done: signTile("checkmark")
        case .waiting: signTile("clock")
        }
    }
    private func signTile(_ name: String) -> some View {
        Image(systemName: name)
            .font(.subheadline).frame(width: 28, height: 28)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).widgetAccentable()
    }
    private func groupView(_ group: SummaryPresentation.Group, _ room: Room) -> some View {
        HStack(spacing: 9) {
            if family != .systemSmall {
                stateTile(group.item.state)
            }
            VStack(alignment: .leading, spacing: family == .systemSmall ? 0 : 2) {
                Text(group.text).font((family == .systemSmall ? Font.footnote : .subheadline).weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                if family != .systemMedium, room == .full, let detail = group.detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            // The medium widget is wide, not high: its steps go beside the text.
            if family == .systemMedium, let detail = group.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if family != .systemSmall { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
    private func rowView(_ machine: CompanionSummary.Machine, _ item: CompanionSummary.Item, _ room: Room) -> some View {
        let project = machine.projects.first { $0.id == item.projectId }
        return HStack(alignment: .top, spacing: 9) {
            if family != .systemSmall {
                Image(systemName: project?.symbol ?? "folder")
                    .font(.subheadline).frame(width: 28, height: 28)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).widgetAccentable()
            }
            VStack(alignment: .leading, spacing: family == .systemSmall ? 0 : 2) {
                Text(item.title).font((family == .systemSmall ? Font.footnote : .subheadline).weight(.medium)).lineLimit(family == .systemSmall && room != .oneLine ? 2 : 1).fixedSize(horizontal: false, vertical: true).privacySensitive()
                if room == .full {
                    Text(item.state == .done ? "Finished · \(item.updatedAt.formatted(date: .omitted, time: .shortened))" : (project?.name ?? "Project"))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                }
            }
            Spacer(minLength: 0)
            if family != .systemSmall { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}
