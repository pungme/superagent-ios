import SwiftUI
import WidgetKit

func summaryTimeline(projectKey: String? = nil) -> Timeline<SummaryEntry> {
    let now = Date()
    CompanionSummaryStore.cleanUp()
    let snapshot = CompanionSummaryStore.load()
    let expiry = snapshot.machines.map { $0.observedAt.addingTimeInterval(120) }.filter { $0 > now }.min()
    var entries = [SummaryEntry(date: now, snapshot: snapshot, projectKey: projectKey)]
    if let expiry { entries.append(.init(date: expiry, snapshot: snapshot, projectKey: projectKey)) }
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
}
struct NeedsProvider: TimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { .init(date: Date(), snapshot: SummaryFixtures.make(count: 1)) }
    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) {
        completion(.init(date: Date(), snapshot: context.isPreview ? SummaryFixtures.make(count: 1) : CompanionSummaryStore.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) { completion(summaryTimeline()) }
}
struct AgentsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { .init(date: Date(), snapshot: SummaryFixtures.make(count: 17)) }
    func snapshot(for configuration: AgentsIntent, in context: Context) async -> SummaryEntry {
        .init(date: Date(), snapshot: context.isPreview ? SummaryFixtures.make(count: 17) : CompanionSummaryStore.load(), projectKey: configuration.project?.id)
    }
    func timeline(for configuration: AgentsIntent, in context: Context) async -> Timeline<SummaryEntry> { summaryTimeline(projectKey: configuration.project?.id) }
}
struct NeedsYouWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SuperagentNeedsYou", provider: NeedsProvider()) { entry in
            SummaryWidgetView(entry: entry, needs: true)
        }.configurationDisplayName("Needs you")
            .description("Decisions waiting on your Mac. Tap to review safely in Superagent.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
struct AgentsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SuperagentAgents", intent: AgentsIntent.self, provider: AgentsProvider()) { entry in
            SummaryWidgetView(entry: entry, needs: false)
        }.configurationDisplayName("Agents")
            .description("What is working and ready to check, across your projects or just one.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
