import ActivityKit
import SwiftUI
import WidgetKit

/// One strong line, one under it, one quiet line at the foot, and the amber edge when something waits for the person.
struct WorkActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            let glance = WorkGlance(context.state, context.attributes, stale: context.isStale)
            WorkActivityView(glance: glance).widgetURL(glance.url)
                .activityBackgroundTint(Color(uiColor: UIColor { UIColor(CardLook(dark: $0.userInterfaceStyle == .dark).ground) }))
        } dynamicIsland: { context in
            let glance = WorkGlance(context.state, context.attributes, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading, priority: 1) {
                    HStack(spacing: 7) {
                        SuperagentMark(size: 22)
                        Text("Superagent").font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }.padding(.leading, 11).padding(.top, 3).accessibilityHidden(true) // clear of the Island's curve
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandMac(glance: glance)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    WorkIsland(glance: glance).padding(.horizontal, 11).padding(.bottom, 8).padding(.top, 4)
                }
            } compactLeading: {
                MarkWithState(glance: glance, size: 20, look: .init(dark: true), behind: .black)
                    // iOS cuts off what stands outside the frame here (26.7 points high): room for the dot.
                    .padding(.vertical, 3).padding(.trailing, 3).padding(.leading, 2)
                    .accessibilityElement(children: .ignore).accessibilityLabel(glance.spoken)
            } compactTrailing: {
                WorkCompactTrailing(glance: glance)
            } minimal: {
                WorkMinimal(glance: glance)
            }.widgetURL(glance.url).keylineTint(glance.phase == .needsYou ? CardLook(dark: true).askEdge : nil)
        }
    }
}
