import ActivityKit
import SwiftUI
import WidgetKit

struct WorkActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            WorkActivityView(state: context.state, startedAt: context.attributes.startedAt, stale: context.isStale)
                .padding(16).widgetURL(context.state.route)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading, priority: 1) {
                    Label("Superagent", systemImage: "sparkles").font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale && !context.state.ended {
                        Text(context.attributes.startedAt, style: .timer).monospacedDigit().multilineTextAlignment(.trailing).font(.caption)
                            .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 76, alignment: .trailing).padding(.trailing, 8)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    WorkActivityView(state: context.state, startedAt: context.attributes.startedAt, stale: context.isStale, compact: true)
                        .padding(.horizontal, 8).padding(.bottom, 6)
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "arrow.clockwise" : context.state.needsYou > 0 ? "hand.raised.fill" : "sparkles")
            } compactTrailing: {
                Text(context.isStale ? "—" : "\(context.state.needsYou > 0 ? context.state.needsYou : context.state.working)")
                    .monospacedDigit()
            } minimal: {
                Image(systemName: context.isStale ? "arrow.clockwise" : context.state.needsYou > 0 ? "hand.raised.fill" : "sparkles")
            }.widgetURL(context.state.route)
        }
    }
}
struct WorkActivityView: View {
    var state: WorkActivityAttributes.ContentState
    var startedAt: Date
    var stale: Bool
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if !compact { Label("Superagent", systemImage: "sparkles").font(.subheadline.weight(.semibold)) }
                Spacer()
                if !compact && !stale && !state.ended { HStack(spacing: 4) {
                    Text("Tracking")
                    // A timer text claims all the width it can get, which pushed it to the middle.
                    Text(startedAt, style: .timer).monospacedDigit().multilineTextAlignment(.trailing)
                        // The dimmed screen says "10 minutes" instead of 10:06.
                        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 76, alignment: .trailing)
                }.font(.caption) }
            }
            Text(state.ended ? "Work settled" : stale ? "Open to refresh" : state.needsYou > 0 ? "\(state.needsYou) \(state.needsYou == 1 ? "needs" : "need") you" : "\(state.working) working")
                .font(.headline)
            if !stale && !state.ended {
                HStack {
                    Text(state.needsYou > 0 ? "\(state.working) working" : "\(state.ready) ready to check")
                    Spacer()
                    if let done = state.completedSteps, let total = state.totalSteps, total > 0 {
                        Text("\(done) of \(total) steps")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Text("As of \(state.observedAt.formatted(date: .omitted, time: .shortened))")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
