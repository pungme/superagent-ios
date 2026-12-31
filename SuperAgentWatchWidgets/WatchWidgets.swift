import SwiftUI
import WidgetKit

struct WatchEntry: TimelineEntry {
    var date: Date
    var summary: CompanionSummary
}
struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry { .init(date: Date(), summary: .empty) }
    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        completion(.init(date: Date(), summary: WatchCountCache.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        let summary = WatchCountCache.read()
        let now = Date()
        let expires = max(now.addingTimeInterval(1), summary.watchObservedAt.addingTimeInterval(120))
        completion(Timeline(entries: [.init(date: now, summary: summary),
                                     .init(date: expires, summary: summary)], policy: .after(now.addingTimeInterval(900))))
    }
}
struct WatchCountView: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering
    private var fresh: Bool {
        !entry.summary.machines.isEmpty && entry.summary.machines.allSatisfy { $0.isFresh(at: entry.date) }
    }
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) {
                    // An old count is no count: a clock and a dash, never the mark.
                    if fresh { SuperagentMark(size: 17, cutOut: rendering != .fullColor).widgetAccentable() }
                    else { Image(systemName: "clock") }
                    Text(fresh ? "\(entry.summary.needsYouCount)" : "—").font(.title2.bold())
                }
            case .accessoryInline:
                Text(fresh ? "\(entry.summary.needsYouCount) need you" : "Open to refresh")
            default:
                VStack(alignment: .leading) {
                    Text(fresh ? "\(entry.summary.needsYouCount) need you" : "Open to refresh").font(.headline)
                    if entry.summary.machines.isEmpty { Text("Superagent").font(.caption) }
                    else { Text("As of \(WatchDates.label(entry.summary.watchObservedAt, now: entry.date))").font(.caption) }
                }
            }
        }.containerBackground(.fill.tertiary, for: .widget).privacySensitive()
    }
}
@main
struct WatchNeedsYouWidget: Widget {
    let kind = "WatchNeedsYou"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchProvider()) { WatchCountView(entry: $0) }
            .configurationDisplayName("Needs you")
            .description("A dated count of agents waiting for you. Open Superagent to refresh.")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
