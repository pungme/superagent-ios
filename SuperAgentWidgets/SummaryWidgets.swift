import SwiftUI
import WidgetKit

func summaryTimeline(projectKey: String? = nil) -> Timeline<SummaryEntry> {
    let now = Date()
    CompanionSummaryStore.cleanUp()
    let snapshot = CompanionSummaryStore.load(), facts = WidgetFacts.load()
    // Each Mac's count and list grow old by themselves, without the app.
    let ends = Set((facts.values.map { Date(timeIntervalSince1970: $0.at / 1000) } + snapshot.machines.map(\.observedAt)).map { $0 + WidgetFacts.current }).filter { $0 > now }.sorted()
    let entries = ([now] + ends).map { SummaryEntry(date: $0, snapshot: snapshot, facts: facts, projectKey: projectKey) }
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
}
/// The gallery shows made-up work.
func summarySnapshot(_ preview: Bool, projectKey: String? = nil) -> SummaryEntry {
    preview ? .init(date: Date(), snapshot: SummaryFixtures.make(), facts: SummaryFixtures.facts())
        : .init(date: Date(), snapshot: CompanionSummaryStore.load(), facts: WidgetFacts.load(), projectKey: projectKey)
}
struct NeedsProvider: TimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { .init(date: Date(), snapshot: SummaryFixtures.make(), facts: SummaryFixtures.facts()) }
    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) {
        completion(summarySnapshot(context.isPreview))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) { completion(summaryTimeline()) }
}
struct AgentsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { .init(date: Date(), snapshot: SummaryFixtures.make(), facts: SummaryFixtures.facts()) }
    func snapshot(for configuration: AgentsIntent, in context: Context) async -> SummaryEntry {
        summarySnapshot(context.isPreview, projectKey: configuration.project?.id)
    }
    func timeline(for configuration: AgentsIntent, in context: Context) async -> Timeline<SummaryEntry> { summaryTimeline(projectKey: configuration.project?.id) }
}
struct NeedsYouWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SuperagentNeedsYou", provider: NeedsProvider()) { entry in
            SummaryWidgetView(entry: entry, needs: true)
        }.configurationDisplayName("Needs you")
            .description("What waits for you first, then your agents by project and your Mac. Tap to answer in Superagent.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
struct AgentsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SuperagentAgents", intent: AgentsIntent.self, provider: AgentsProvider()) { entry in
            SummaryWidgetView(entry: entry, needs: false)
        }.configurationDisplayName("Agents")
            .description("How many agents work, by project or in just one, what needs you, and your Mac.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
