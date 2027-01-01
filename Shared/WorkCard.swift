import SwiftUI

// What the Live Activity draws. In Shared so the tests can measure it: iOS cuts a card off at 160 points.
// Plain words and numbers only: no dots, dashes or bars that stand for agents (2027-01-01).

/// The mark, and a sign at its corner only where one is needed: somebody waits for the person, or all is done.
struct MarkWithState: View {
    var glance: WorkGlance
    var size: CGFloat
    var look: CardLook
    /// What the mark stands on: the sign is cut free from it.
    var behind: Color
    var body: some View {
        let sign: String? = switch glance.phase {
        case .needsYou: "exclamationmark"
        case .finished: "checkmark"
        default: nil
        }
        let dot = max(10, size * 0.36), asks = glance.phase == .needsYou
        SuperagentMark(size: size)
            .overlay(alignment: .bottomTrailing) {
                if let sign {
                    // The one colour on the card is for who waits.
                    Circle().fill(asks ? CardLook(dark: true).askEdge : look.dark ? .white : Color(white: 0.3)).frame(width: dot, height: dot)
                        .overlay { Image(systemName: sign).font(.system(size: dot * 0.62, weight: .black)).foregroundStyle(asks || look.dark ? .black.opacity(0.8) : .white) }
                        .background(Circle().fill(behind).padding(-dot * 0.15)).offset(x: dot * 0.3, y: dot * 0.3)
                }
            }
    }
}

/// The headline and the line under it.
struct WorkWords: View {
    var glance: WorkGlance
    var look: CardLook
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ViewThatFits(in: .horizontal) {
                Text(glance.headline)
                if let short = glance.short { Text(short) }
                Text(glance.short ?? glance.headline).minimumScaleFactor(0.6)
            }
            .font(.title2.weight(.bold)).foregroundStyle(glance.phase == .needsYou ? look.ask : look.text)
            HStack(spacing: 5) {
                Text(glance.note).minimumScaleFactor(glance.tail == nil ? 0.7 : 1).truncationMode(.tail)
                if let tail = glance.tail { Text(tail).fixedSize() }
            }
            .font(.subheadline).foregroundStyle(look.text.opacity(0.85))
        }
        .monospacedDigit().lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .contentTransition(still ? .identity : .numericText())
    }
}

/// The foot of the card: what else there is to know, small, and the Mac itself.
struct WorkQuiet: View {
    var glance: WorkGlance
    var look: CardLook
    var body: some View {
        let cpu = glance.cpu.map { "Mac CPU \($0)%" + (glance.asOf.map { " at \($0)" } ?? "") }
        if glance.quiet != nil || cpu != nil || glance.low != nil {
            ViewThatFits(in: .horizontal) {
                row(glance.quiet, cpu, low: true)
                // A battery that runs out matters more than how busy the Mac is.
                if cpu != nil, glance.low != nil { row(glance.quiet, nil, low: true) }
                row(glance.quietShort, cpu, low: true)
                row(glance.quietShort, glance.low == nil ? cpu : nil, low: true).minimumScaleFactor(0.7)
            }
            .font(.footnote).monospacedDigit().lineLimit(1).foregroundStyle(look.quiet)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the two lines above need the room
        }
    }
    private func row(_ left: String?, _ cpu: String?, low: Bool) -> some View {
        HStack(spacing: 10) {
            if let left { Text(left) }
            if left != nil { Spacer(minLength: 0) }
            if let cpu { Text(cpu) }
            if let percent = glance.low { Text("Battery low \(percent)%").fontWeight(.semibold).foregroundStyle(look.danger) }
            if left == nil { Spacer(minLength: 0) }
        }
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
        HStack(alignment: .top, spacing: 14) {
            MarkWithState(glance: glance, size: textSize.isAccessibilitySize ? 34 : 40, look: look, behind: look.ground).padding(.top, 4)
            VStack(alignment: .leading, spacing: textSize.isAccessibilitySize ? 6 : 10) {
                WorkWords(glance: glance, look: look)
                WorkQuiet(glance: glance, look: look)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .accessibilityElement(children: .ignore).accessibilityLabel(glance.spoken)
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

/// The open Island under its top row: the card's two lines.
struct WorkIsland: View {
    var glance: WorkGlance
    var body: some View {
        WorkWords(glance: glance, look: .init(dark: true)).frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityElement(children: .ignore).accessibilityLabel(glance.spoken)
    }
}

/// The open Island's corner: the Mac.
struct IslandMac: View {
    var glance: WorkGlance
    var body: some View {
        let look = CardLook(dark: true)
        Group {
            if let low = glance.low { Text("Battery low \(low)%").foregroundStyle(look.danger) }
            else if let cpu = glance.cpu { Text("CPU \(cpu)%" + (glance.asOf.map { " at \($0)" } ?? "")).foregroundStyle(look.quiet) }
        }
        .font(.footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 22)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.trailing, 11).padding(.top, 3).accessibilityHidden(true)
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
