import SwiftUI

// What the Live Activity draws. In Shared so the tests can measure it: iOS cuts a card off at 160 points.

extension WorkGlance {
    var tint: Color {
        switch phase {
        case .working: CardLook.working
        case .needsYou: CardLook(dark: true).askEdge
        case .finished: CardLook.done
        case .quiet, .away, .lastSeen: CardLook.idle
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
        // Only "working" has a plain dot: a colour alone does not reach everybody.
        let sign: String? = switch glance.phase {
        case .needsYou: "exclamationmark"
        case .finished: "checkmark"
        case .quiet: "minus"
        default: nil
        }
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
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                words(figuresBelow: false)
                HStack(spacing: 12) { ForEach(glance.figures, id: \.label) { figure($0) } }
            }
            words(figuresBelow: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(look.text)
        // Text that is offered too little height gets smaller; the lines below give way instead (room).
        .fixedSize(horizontal: false, vertical: true)
        .contentTransition(still ? .identity : .numericText())
        .accessibilityElement(children: .ignore).accessibilityLabel(glance.spoken)
    }
    private func words(figuresBelow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(glance.headline).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(figuresBelow ? 0.7 : 1)
                .foregroundStyle(glance.phase == .needsYou ? look.ask : look.text)
            if figuresBelow, !island, !textSize.isAccessibilitySize, glance.strip != nil, !glance.figures.isEmpty, glance.timer == nil, let asOf = glance.asOf {
                // On one line: three lines here and three below are more than the 160 points.
                Text("As of \(asOf) · \(glance.detail)").font(.subheadline).monospacedDigit().foregroundStyle(look.quiet).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                clock(figuresBelow)
            }
        }
    }
    @ViewBuilder private func clock(_ figuresBelow: Bool) -> some View {
        // A running clock asks for all the width there is; this is what it is given at least.
        WorkLine(glance: glance, island: island).foregroundStyle(look.quiet)
            .frame(minWidth: 0, idealWidth: island ? 90 : glance.timer == nil ? 110 : 150, maxWidth: .infinity, alignment: .leading)
        if figuresBelow, !glance.figures.isEmpty {
            Text(glance.detail).font(.subheadline).monospacedDigit().foregroundStyle(look.quiet).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
    private func figure(_ f: WorkGlance.Figure) -> some View {
        VStack(spacing: 1) {
            Text(f.value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(glance.old ? look.quiet : look.text)
            Text(f.label).font(.caption2.weight(.medium)).foregroundStyle(look.quiet)
        }.lineLimit(1).fixedSize()
    }
}

/// What is happening, under the state: a tile per agent (or the steps of the only one) and a few lines.
struct WorkSummary: View {
    var glance: WorkGlance
    var look: CardLook
    var island = false
    @Environment(\.dynamicTypeSize) private var textSize
    /// iOS cuts a card and the open Island off at 160 points, so larger text gets fewer lines (WorkCardTests).
    static func room(_ size: DynamicTypeSize, island: Bool) -> Int {
        if island { return size <= .large ? 1 : 0 }
        return size <= .large ? 3 : size <= .xLarge ? 2 : size <= .xxxLarge ? 1 : 0
    }
    /// The lines there is room for. Above xxLarge the figures stand on a line of their own under a running clock or
    /// steps, and with the tiles or the bar that is all the 160 points hold.
    static func lines(_ glance: WorkGlance, _ size: DynamicTypeSize, island: Bool) -> [WorkGlance.Line] {
        if size > .xxLarge, !glance.figures.isEmpty, glance.timer != nil || glance.progress != nil { return [] }
        return Array(glance.lines.prefix(room(size, island: island)))
    }
    var body: some View {
        let lines = Self.lines(glance, textSize, island: island)
        let bar = !textSize.isAccessibilitySize && (glance.strip != nil || glance.progress != nil)
        if bar || !lines.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                if bar {
                    if let done = glance.progress { WorkProgress(done: done, look: look) }
                    if let strip = glance.strip { WorkStrip(strip: strip, unnamed: glance.unnamed(lines.count), look: look) }
                }
                if !lines.isEmpty {
                    VStack(spacing: 2) { ForEach(Array(lines.enumerated()), id: \.offset) { WorkSummaryLine(line: $1, look: look) } }
                }
            }
            // The state above says all of it to VoiceOver.
            .accessibilityHidden(true)
        }
    }
}

struct WorkSummaryLine: View {
    var line: WorkGlance.Line
    var look: CardLook
    var body: some View {
        if line.short == nil { row(tight: false) } else { ViewThatFits(in: .horizontal) { row(tight: false); row(tight: true) } }
    }
    private func row(tight: Bool) -> some View {
        let (sign, colour): (String, Color) = switch line.state {
        case .needsYou: ("exclamationmark.circle.fill", look.askEdge)
        case .finished: ("checkmark.circle.fill", CardLook.done)
        case .quiet: ("minus.circle.fill", CardLook.idle)
        default: ("circle.fill", CardLook.working)
        }
        return HStack(spacing: 7) {
            Image(systemName: sign).font(.system(size: line.state == .working ? 7 : 11, weight: .semibold)).foregroundStyle(colour).frame(width: 12)
            // A title gives way, the time never does.
            Text(line.text).fontWeight(.medium).foregroundStyle(look.text).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            Text(tight ? line.short ?? line.value : line.value).monospacedDigit().foregroundStyle(line.state == .needsYou ? look.ask : look.quiet).lineLimit(1).fixedSize()
        }.font(.footnote)
    }
}

/// The agents as tiles in their state's colour, those that ask first. The words above and below say the same.
struct WorkStrip: View {
    static let most = 24
    var strip: WorkGlance.Strip
    var unnamed = 0
    var look: CardLook
    var body: some View {
        let colours = Array(repeating: look.askEdge, count: min(strip.asks, Self.most))
            + Array(repeating: CardLook.working, count: min(strip.working, Self.most)) + Array(repeating: CardLook.done, count: min(strip.ready, Self.most))
        HStack(spacing: 3) {
            ForEach(Array(colours.prefix(Self.most).enumerated()), id: \.offset) { _, colour in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(colour).frame(maxWidth: 22).frame(height: 7)
            }
            if unnamed > 0 { Spacer(minLength: 0) }
            if unnamed > 0 || strip.total > Self.most {
                Text(unnamed > 0 ? "\(unnamed) not listed" : "+\(strip.total - Self.most)").font(.caption2.weight(.medium)).monospacedDigit()
                    .foregroundStyle(look.quiet).fixedSize().padding(.leading, 4).frame(height: 7)
            }
            if unnamed == 0 { Spacer(minLength: 0) }
        }
    }
}

struct WorkProgress: View {
    var done: Double
    var look: CardLook
    var body: some View {
        Capsule().fill(look.quiet.opacity(0.25)).frame(height: 5).overlay(alignment: .leading) {
            GeometryReader { Capsule().fill(CardLook.working).frame(width: max(5, $0.size.width * done)) }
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
        let tall = glance.strip != nil || glance.progress != nil || !glance.lines.isEmpty
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 14) {
                MarkWithState(glance: glance, size: textSize.isAccessibilitySize ? 34 : tall ? 38 : 42, look: look, behind: look.ground)
                WorkRow(glance: glance, look: look)
            }
            WorkSummary(glance: glance, look: look)
        }
        .padding(.horizontal, 16).padding(.vertical, tall || textSize.isAccessibilitySize ? 13 : 15)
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
