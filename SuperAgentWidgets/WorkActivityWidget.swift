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
                    WorkRow(glance: glance, look: .init(dark: true), island: true).padding(.horizontal, 11).padding(.bottom, 6).padding(.top, 4)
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

extension WorkGlance {
    var tint: Color {
        switch phase {
        case .working: CardLook.working
        case .needsYou: CardLook(dark: true).askEdge
        case .finished: CardLook.done
        case .away, .lastSeen: CardLook.idle
        }
    }
}

/// The mark with the state at its corner, as the app puts it on an agent's tile. Old news has no dot:
/// nothing is claimed about now.
struct MarkWithState: View {
    var glance: WorkGlance
    var size: CGFloat
    var look: CardLook
    /// What the mark stands on: the dot is cut free from it.
    var behind: Color
    var body: some View {
        // "Needs you" and "finished" also have a sign: a colour alone does not reach everybody.
        let sign: String? = glance.phase == .needsYou ? "exclamationmark" : glance.phase == .finished ? "checkmark" : nil
        let dot = sign == nil ? max(8, size * 0.27) : max(10, size * 0.36)
        SuperagentMark(size: size)
            .overlay(alignment: .bottomTrailing) {
                if !glance.old {
                    Circle().fill(glance.tint).frame(width: dot, height: dot)
                        .overlay { if let sign { Image(systemName: sign).font(.system(size: dot * 0.62, weight: .black)).foregroundStyle(.black.opacity(0.8)) } }
                        .background(Circle().fill(behind).padding(-dot * 0.15)).offset(x: dot * 0.3, y: dot * 0.3)
                }
            }
    }
}

/// How long it has been working, and when the Mac said so. The clock stops by itself where that word ends.
struct WorkLine: View {
    var glance: WorkGlance
    var island = false
    var body: some View {
        // The Island has the time in its own corner.
        let asOf = island ? nil : glance.asOf
        Group {
            if let range = glance.timer {
                Text("For ") + Text(timerInterval: range, countsDown: false) + Text(asOf.map { " · as of \($0)" } ?? "")
            } else {
                // Where it gets tight the words go, never the time: a cut-off time says nothing about the age.
                ViewThatFits(in: .horizontal) {
                    Text([glance.note, asOf.map { glance.note == nil ? "As of \($0)" : "as of \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    if let asOf { Text("As of \(asOf)") }
                }
            }
        }
        .font(.subheadline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// State and figures. With larger text the figures go under the words instead of beside them.
struct WorkRow: View {
    var glance: WorkGlance
    var look: CardLook
    var island = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                words(figuresBelow: false)
                Spacer(minLength: 0)
                ForEach(glance.figures, id: \.label) { figure($0) }
            }
            words(figuresBelow: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(look.text)
        .contentTransition(still ? .identity : .numericText())
        .accessibilityElement(children: .ignore).accessibilityLabel(glance.spoken)
    }
    private func words(figuresBelow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(glance.headline).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(figuresBelow ? 0.7 : 1)
                .foregroundStyle(glance.phase == .needsYou ? look.ask : look.text)
            // A running clock asks for all the width there is; this is what it is given at least.
            WorkLine(glance: glance, island: island).foregroundStyle(look.quiet)
                .frame(minWidth: 0, idealWidth: island ? 90 : 150, maxWidth: .infinity, alignment: .leading)
            if figuresBelow, !glance.figures.isEmpty {
                Text(glance.detail).font(.subheadline).monospacedDigit().foregroundStyle(look.quiet).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
    }
    private func figure(_ f: WorkGlance.Figure) -> some View {
        VStack(spacing: 1) {
            Text(f.value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(glance.old ? look.quiet : look.text)
            Text(f.label).font(.caption2.weight(.medium)).foregroundStyle(look.quiet)
        }.lineLimit(1).fixedSize()
    }
}

/// The Lock Screen card. It draws its own ground: left to iOS, an updated card could get a light ground
/// under words drawn for a dark one.
struct WorkActivityView: View {
    var glance: WorkGlance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        // The always-on display is dark in light mode too.
        let look = CardLook(dark: scheme == .dark || dimmed)
        let asks = glance.phase == .needsYou
        HStack(spacing: 14) {
            MarkWithState(glance: glance, size: textSize.isAccessibilitySize ? 34 : 42, look: look, behind: look.ground)
            WorkRow(glance: glance, look: look)
        }
        .padding(.horizontal, 16).padding(.vertical, 15)
        .background { if asks, !dimmed { look.askEdge.opacity(look.dark ? 0.07 : 0.09) } }
        .overlay(alignment: .leading) {
            if asks {
                UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                    .fill(look.askEdge.opacity(0.8)).frame(width: 3).padding(.vertical, 18)
            }
        }
        .background(look.ground)
        .environment(\.colorScheme, look.dark ? .dark : .light)
        // iOS cuts a card off at 160 points.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

struct WorkCompactTrailing: View {
    var glance: WorkGlance
    var body: some View {
        let look = CardLook(dark: true)
        Text(glance.word).font(.footnote.weight(.semibold)).monospacedDigit()
            .foregroundStyle(glance.phase == .needsYou ? look.ask : glance.old ? look.quiet : look.text)
            .lineLimit(1).minimumScaleFactor(0.7).padding(.trailing, 3).accessibilityHidden(true)
    }
}

/// Beside another app's activity there is room for one sign: the mark with its state.
struct WorkMinimal: View {
    var glance: WorkGlance
    var body: some View {
        MarkWithState(glance: glance, size: 20, look: .init(dark: true), behind: .black).padding(3)
            .accessibilityElement(children: .ignore).accessibilityLabel(glance.spoken)
    }
}
