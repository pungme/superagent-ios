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
    @Environment(\.dynamicTypeSize) private var textSize
    private var p: SummaryPresentation { entry.presentation }
    private var widgetBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
    private var accent: Color { needs ? (colorScheme == .dark ? .orange : Color(red: 0.62, green: 0.28, blue: 0.03)) : .blue }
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
            if isAccessory { accessory } else { home }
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
                Label(p.fresh ? "\(count) \(count == 1 ? "needs" : "need") you" : p.status, systemImage: "hand.raised").font(.headline)
                Text(p.fresh ? "Tap to review in Superagent" : "Tap to reconnect").font(.caption)
                if p.observedAt != .distantPast { Text("As of \(p.observedAt.formatted(date: p.fresh ? .omitted : .abbreviated, time: .shortened))").font(.caption2) }
            }
        }
            #else
        EmptyView()
        #endif
    }
    private var home: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 12) {
            HStack {
                Label(needs ? "Needs you" : "Agents", systemImage: needs ? "hand.raised.fill" : "sparkles")
                    .font(.caption.weight(.semibold)).foregroundStyle(accent).widgetAccentable()
                Spacer(minLength: 0)
                if family != .systemSmall { Text("SUPERAGENT").font(.system(size: 9, weight: .semibold, design: .rounded)).foregroundStyle(.secondary) }
            }
            if p.fresh {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(count)").font(.system(size: family == .systemSmall ? 38 : 42, weight: .semibold, design: .rounded)).minimumScaleFactor(0.65)
                    Text(needs ? "at last sync" : "working").font(.subheadline).foregroundStyle(.secondary)
                    if family != .systemSmall {
                        Spacer()
                        Text(needs ? "\(p.count(.working)) working" : "\(p.count(.ready)) ready").font(.subheadline.weight(.medium))
                    }
                }
                let rows = p.titlesShown ? p.rows(needs: needs) : []
                let others = p.titlesShown || needs || family != .systemSmall ? [] : p.groups(needs: false).filter { $0.item.state != .working }
                if count > 0, !others.isEmpty {
                    // The number above already says how many work.
                    ForEach(Array(others.enumerated()), id: \.offset) { _, group in
                        Text(group.text).font(.caption.weight(.medium)).lineLimit(1)
                    }
                } else if !p.titlesShown, !p.groups(needs: needs).isEmpty {
                    ForEach(Array(shownGroups.enumerated()), id: \.offset) { _, group in
                        Link(destination: CompanionSummary.route(machineId: group.machine.id, item: group.item)) {
                            groupView(group)
                        }.buttonStyle(.plain)
                    }
                } else if rows.isEmpty {
                    Text("Nothing running right now").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(rows.prefix(family == .systemLarge && !textSize.isAccessibilitySize ? 4 : 1).enumerated()), id: \.offset) { _, row in
                        Link(destination: CompanionSummary.route(machineId: row.machine.id, item: row.item)) {
                            rowView(row.machine, row.item)
                        }.buttonStyle(.plain)
                    }
                }
                if p.titlesShown && needs && family == .systemLarge && rows.count < 3 && !textSize.isAccessibilitySize {
                    let working = p.items.filter { candidate in candidate.item.state == .working && !rows.contains(where: { $0.machine.id == candidate.machine.id && $0.item.id == candidate.item.id }) }
                    if !working.isEmpty {
                        Text("WORKING NOW").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                        ForEach(Array(working.prefix(3 - min(3, rows.count)).enumerated()), id: \.offset) { _, row in
                            Link(destination: CompanionSummary.route(machineId: row.machine.id, item: row.item)) {
                                rowView(row.machine, row.item)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Image(systemName: p.snapshot.machines.isEmpty ? "laptopcomputer" : "arrow.clockwise")
                    .font(.title).foregroundStyle(.secondary)
                Text(p.status).font(.headline)
                if family != .systemSmall { Text("Open Superagent for the latest from your Mac.").font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if p.observedAt != .distantPast {
                Text("As of \(p.observedAt.formatted(date: p.fresh ? .omitted : .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else { Text("Open Superagent to connect").font(.caption2).foregroundStyle(.secondary) }
        }
    }
    /// The small widget is one tap target, so its line is what that tap opens. The medium one
    /// has room for one line too: the one its header does not already count.
    private var shownGroups: [SummaryPresentation.Group] {
        let groups = p.groups(needs: needs)
        if family == .systemLarge && !textSize.isAccessibilitySize { return groups }
        if !needs, family == .systemMedium, let waiting = groups.first(where: { $0.item.state == .needsYou }) { return [waiting] }
        return Array(groups.prefix(1))
    }
    private func symbol(_ state: CompanionSummary.WorkState) -> String {
        switch state {
        case .needsYou: "hand.raised"
        case .working: "sparkles"
        case .ready, .done: "checkmark"
        case .waiting: "clock"
        }
    }
    private func groupView(_ group: SummaryPresentation.Group) -> some View {
        HStack(spacing: 9) {
            if family != .systemSmall {
                Image(systemName: symbol(group.item.state))
                    .font(.subheadline).frame(width: 28, height: 28)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).widgetAccentable()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(group.text).font(.subheadline.weight(.medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let detail = group.detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if family != .systemSmall { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
    private func rowView(_ machine: CompanionSummary.Machine, _ item: CompanionSummary.Item) -> some View {
        let project = machine.projects.first { $0.id == item.projectId }
        return HStack(alignment: .top, spacing: 9) {
            if family != .systemSmall {
                Image(systemName: project?.symbol ?? "folder")
                    .font(.subheadline).frame(width: 28, height: 28)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).widgetAccentable()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(family == .systemSmall || family == .systemLarge ? 2 : 1).fixedSize(horizontal: false, vertical: true).privacySensitive()
                Text(item.state == .done ? "Finished · \(item.updatedAt.formatted(date: .omitted, time: .shortened))" : (project?.name ?? "Project"))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
            }
            Spacer(minLength: 0)
            if family != .systemSmall { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}
