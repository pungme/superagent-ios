import ActivityKit
import SwiftUI
import WidgetKit

/// The sidebar's Conductor card on the Lock Screen: the mark as its tile, the state in bold, one quiet line,
/// a dot in the state's colour, and the amber edge when somebody waits for the person.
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
                    if let asOf = glance.asOf {
                        Text("As of \(asOf)").font(.footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(CardLook(dark: true).quiet).frame(minHeight: 22).padding(.trailing, 11).padding(.top, 3).accessibilityHidden(true)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        WorkRow(glance: glance, look: .init(dark: true), island: true)
                        WorkSummary(glance: glance, look: .init(dark: true), island: true)
                    }.padding(.horizontal, 11).padding(.bottom, 6).padding(.top, 4)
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
            }.widgetURL(glance.url).keylineTint(glance.tint)
        }
    }
}
