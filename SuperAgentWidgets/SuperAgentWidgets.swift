import SwiftUI
import WidgetKit

@main
struct SuperAgentWidgets: WidgetBundle {
    var body: some Widget {
        NeedsYouWidget()
        AgentsWidget()
        WorkActivityWidget()
    }
}

#Preview("Needs you", as: .systemSmall) { NeedsYouWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 1))
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 0))
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17, stale: true))
}
#Preview("Agents", as: .systemMedium) { AgentsWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17))
}
#Preview("Needs you large", as: .systemLarge) { NeedsYouWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17))
}
#Preview("Lock Screen", as: .accessoryRectangular) { NeedsYouWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 1))
}

#Preview("Lock Screen circle", as: .accessoryCircular) { NeedsYouWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17))
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17, offline: true))
}
#Preview("Lock Screen line", as: .accessoryInline) { NeedsYouWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 1))
}
#Preview("Agents small", as: .systemSmall) { AgentsWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 0))
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17))
}
#Preview("Agents large", as: .systemLarge) { AgentsWidget() } timeline: {
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17))
    SummaryEntry(date: Date(), snapshot: SummaryFixtures.make(count: 17, stale: true))
}

private let sampleActivity = WorkActivityAttributes(startedAt: Date().addingTimeInterval(-600))
private let sampleActivityState = WorkActivityAttributes.ContentState(
    needsYou: 1, working: 12, ready: 4, observedAt: Date(), completedSteps: 3, totalSteps: 7,
    route: URL(string: "superagent://summary?machine=sample-mac&chat=sample-chat-0"))

#Preview("Activity", as: .content, using: sampleActivity) { WorkActivityWidget() } contentStates: {
    sampleActivityState
}
#Preview("Island expanded", as: .dynamicIsland(.expanded), using: sampleActivity) { WorkActivityWidget() } contentStates: {
    sampleActivityState
}
#Preview("Island compact", as: .dynamicIsland(.compact), using: sampleActivity) { WorkActivityWidget() } contentStates: {
    sampleActivityState
}
#Preview("Island minimal", as: .dynamicIsland(.minimal), using: sampleActivity) { WorkActivityWidget() } contentStates: {
    sampleActivityState
}
