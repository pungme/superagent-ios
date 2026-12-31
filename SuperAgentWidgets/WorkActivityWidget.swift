import ActivityKit
import SwiftUI
import WidgetKit

struct WorkActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            let glance = WorkGlance(context.state, context.attributes, stale: context.isStale)
            // Its own colours: left to iOS, an updated card could get a white background under white text.
            WorkActivityView(glance: glance).padding(16).environment(\.colorScheme, .dark).foregroundStyle(.white)
                .activityBackgroundTint(.black).activitySystemActionForegroundColor(.white)
                .widgetURL(glance.url)
        } dynamicIsland: { context in
            let glance = WorkGlance(context.state, context.attributes, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading, priority: 1) {
                    Label("Superagent", systemImage: "sparkles").font(.footnote.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WorkTimer(glance: glance).font(.footnote).padding(.trailing, 8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    WorkState(glance: glance).padding(.horizontal, 8).padding(.bottom, 6)
                }
            } compactLeading: {
                WorkCompactLeading(glance: glance)
            } compactTrailing: {
                WorkCompactTrailing(glance: glance)
            } minimal: {
                WorkMinimal(glance: glance)
            }.widgetURL(glance.url).keylineTint(glance.tint)
        }
    }
}

extension WorkGlance {
    var tint: Color {
        switch phase {
        case .working: .blue
        case .needsYou: .orange
        case .finished: .green
        case .away, .lastSeen: .secondary
        }
    }
}

/// How long it has been working. Stops by itself where the Mac's last word ends.
struct WorkTimer: View {
    var glance: WorkGlance
    var body: some View {
        if let range = glance.timer {
            Text(timerInterval: range, countsDown: false).monospacedDigit().multilineTextAlignment(.trailing)
                // A timer text claims all the width it can get, and the dimmed screen says "10 minutes".
                .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 76, alignment: .trailing)
        }
    }
}

struct WorkState: View {
    var glance: WorkGlance
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: glance.symbol).font(.title2).foregroundStyle(glance.tint).frame(width: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(glance.headline).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Text(glance.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}

/// The Lock Screen card.
struct WorkActivityView: View {
    var glance: WorkGlance
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Superagent", systemImage: "sparkles").font(.footnote.weight(.semibold))
                Spacer()
                if let asOf = glance.asOf { Text(asOf).font(.caption).foregroundStyle(.secondary) }
            }
            HStack {
                WorkState(glance: glance)
                WorkTimer(glance: glance).font(.title3.weight(.medium))
            }
        }
    }
}

struct WorkCompactLeading: View {
    var glance: WorkGlance
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: glance.symbol).foregroundStyle(glance.tint)
            if let count = glance.count { Text(count).monospacedDigit().fontWeight(.semibold) }
        }.font(.footnote).padding(.leading, 2)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(glance.headline), \(glance.detail)")
    }
}

struct WorkCompactTrailing: View {
    var glance: WorkGlance
    var body: some View {
        Text(glance.word).font(.caption.weight(.medium)).foregroundStyle(glance.tint)
            .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 60).accessibilityHidden(true)
    }
}

struct WorkMinimal: View {
    var glance: WorkGlance
    var body: some View {
        Image(systemName: glance.symbol).font(.footnote).foregroundStyle(glance.tint)
            .accessibilityLabel("\(glance.headline), \(glance.detail)")
    }
}
