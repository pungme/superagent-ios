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
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let type = CardType(textSize)
        VStack(alignment: .leading, spacing: 1) {
            ViewThatFits(in: .horizontal) {
                Text(glance.headline)
                if let short = glance.short { Text(short) }
                Text(glance.short ?? glance.headline).minimumScaleFactor(0.6)
            }
            .font(type.font(22, 35, .bold)).foregroundStyle(glance.phase == .needsYou ? look.ask : look.text)
            HStack(spacing: 5) {
                Text(glance.note).minimumScaleFactor(glance.tail == nil ? 0.7 : 1).truncationMode(.tail)
                if let tail = glance.tail { Text(tail).fixedSize() }
            }
            .font(type.font(15, 24)).foregroundStyle(look.text.opacity(0.85))
        }
        .monospacedDigit().lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .contentTransition(still ? .identity : .numericText())
    }
}

/// The sizes of the card's words. Fixed steps and not text styles: the whole has to stay under 160 points at each of them.
struct CardType {
    private let step: Int
    init(_ size: DynamicTypeSize) { step = DynamicTypeSize.allCases.firstIndex(of: min(size, .accessibility2)) ?? 3 }
    /// Larger than usual: fewer things side by side, each with more room.
    var large: Bool { step > 3 }
    func size(_ usual: CGFloat, _ largest: CGFloat) -> CGFloat {
        step <= 3 ? usual * (1 - 0.05 * CGFloat(3 - step)) : usual + (largest - usual) * CGFloat(step - 3) / 5
    }
    func font(_ usual: CGFloat, _ largest: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size(usual, largest), weight: weight).monospacedDigit()
    }
}

/// What this phone knows of a project: the picture and the name it keeps for notifications. They never travel with the card.
enum CardProject {
    /// For pictures and tests.
    nonisolated(unsafe) static var samples: [String: (name: String, picture: UIImage?)] = [:]
    static func name(_ id: String) -> String? { id.isEmpty ? "Chats" : samples[id]?.name ?? PushAvatar.projectName(workspaceId: id) }
    /// No larger than it is drawn: a card's pictures have to be small.
    static func picture(_ id: String, side: CGFloat) -> UIImage? {
        if let s = samples[id] { return s.picture }
        return PushAvatarStore.png(workspaceId: id).flatMap(UIImage.init(data:))?.preparingThumbnail(of: CGSize(width: side * 3, height: side * 3))
    }
}

/// A project's picture, framed as in the app; without one its initial on its colour, as in a notification. What waits
/// for the person there is its badge, as on the Home Screen.
struct CardProjectIcon: View {
    var project: WorkFacts.ByProject.Project
    var size: CGFloat
    var look: CardLook
    var behind: Color
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        Group {
            if project.id.isEmpty { SuperagentMark(size: size) }
            else if let picture = CardProject.picture(project.id, side: size) { Image(uiImage: picture).resizable().scaledToFit() }
            else {
                ZStack {
                    Color(hue: PushAvatar.hue(for: project.id), saturation: 0.62, brightness: 0.82)
                    if let letter = CardProject.name(project.id).flatMap(PushAvatar.initial) { Text(letter).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white) }
                    else { Image(systemName: "folder.fill").font(.system(size: size * 0.42)).foregroundStyle(.white) }
                }
            }
        }
        .frame(width: size, height: size).clipShape(shape)
        .overlay(shape.strokeBorder(look.dark ? Color.white.opacity(0.12) : .black.opacity(0.12), lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {
            if project.q > 0 {
                let side = size * 0.53
                Text(project.q > 99 ? "99+" : "\(project.q)").font(.system(size: size * 0.37, weight: .bold)).monospacedDigit().foregroundStyle(.black.opacity(0.85))
                    .fixedSize().padding(.horizontal, size * 0.11).frame(minWidth: side).frame(height: side)
                    .background(Capsule().fill(CardLook(dark: true).askEdge)).background(Capsule().fill(behind).padding(-1.5))
                    .offset(x: size * 0.24, y: -size * 0.2)
            }
        }
    }
}

/// Every project with something running or waiting, and how many agents work there.
struct WorkProjects: View {
    var glance: WorkGlance
    var look: CardLook
    var type: CardType
    var behind: Color
    /// One line only: the largest text, or an agent's title needs the room.
    var slim = false
    private func agents(_ p: WorkFacts.ByProject.Project) -> String {
        glance.steps ?? (p.n == 0 ? "Needs you" : p.n == 1 ? "1 agent" : "\(p.n) agents")
    }
    var body: some View {
        if slim || type.large {
            // Who works; where nobody does, who waits. A project with nothing of it counts as one more.
            let waits = glance.running == nil, here = glance.projects.filter { (waits ? $0.q : $0.n) > 0 }
            let others = glance.others + glance.projects.count - here.count, side = type.size(24, 27)
            HStack(spacing: type.size(14, 15)) {
                ForEach(here, id: \.id) { p in
                    HStack(spacing: 7) {
                        // No badge: beside the number it would be a second one.
                        CardProjectIcon(project: .init(id: p.id, n: p.n, q: 0), size: side, look: look, behind: behind)
                        Text(verbatim: "\(waits ? p.q : p.n)").font(type.font(15, 22, .semibold)).foregroundStyle(waits ? look.ask : look.text)
                    }
                }
                if others > 0 { Text(Self.further(others)).font(type.font(15, 22, .semibold)).foregroundStyle(look.quiet) }
            }.lineLimit(1).fixedSize()
        } else if glance.projects.count <= 2, glance.others == 0 {
            HStack(spacing: 8) {
                ForEach(glance.projects, id: \.id) { p in
                    HStack(spacing: 10) {
                        CardProjectIcon(project: p, size: 36, look: look, behind: behind)
                        VStack(alignment: .leading, spacing: 0) {
                            if let name = CardProject.name(p.id) { Text(name).font(type.font(14, 14, .semibold)).foregroundStyle(look.text) }
                            Text(agents(p)).font(type.font(12.5, 12.5)).foregroundStyle(look.quiet)
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity)
                }
            }.padding(.top, 3)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(glance.projects, id: \.id) { p in
                    VStack(spacing: 5) { CardProjectIcon(project: p, size: 36, look: look, behind: behind); label(agents(p)) }.frame(maxWidth: .infinity)
                }
                if glance.others > 0 {
                    VStack(spacing: 5) {
                        Text(Self.further(glance.others)).font(type.font(15, 15, .semibold)).foregroundStyle(look.text)
                            .frame(width: 36, height: 36).background(look.text.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        label("more")
                    }.frame(maxWidth: .infinity)
                }
            }.padding(.top, 3)
        }
    }
    /// "+6"; from a hundred on "99+", as on the badges: the tile has no room for more.
    static func further(_ n: Int) -> String { n > 99 ? "99+" : "+\(n)" }
    private func label(_ t: String) -> some View {
        Text(t).font(type.font(12.5, 12.5, .medium)).foregroundStyle(look.text.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// The Mac in one row: there, its battery, how busy, and when it said so.
struct WorkMac: View {
    var glance: WorkGlance
    var look: CardLook
    var type: CardType
    var body: some View {
        if glance.online {
            ViewThatFits(in: .horizontal) {
                if !type.large { row("Mac online", "CPU ", 16) }
                row("Online", "CPU ", 10)
                row("Online", "", 10)
                row("Online", "", 8).minimumScaleFactor(0.6)
            }
            .font(type.font(12.5, 16.5, .medium)).foregroundStyle(look.quiet).lineLimit(1)
        }
    }
    private func row(_ online: String, _ cpu: String, _ gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            one("laptopcomputer", online)
            if let b = glance.battery { one(Self.sign(b), "\(b.percent)%").foregroundStyle(b.low ? look.danger : look.quiet) }
            if let percent = glance.cpu { one("cpu", "\(cpu)\(percent)%") }
            Spacer(minLength: 0)
            if let at = glance.asOf { Text(at) }
        }
    }
    private func one(_ sign: String, _ words: String) -> some View {
        HStack(spacing: 5) { Image(systemName: sign).imageScale(.medium); Text(words) }
    }
    static func sign(_ b: WorkFacts.Battery) -> String {
        if b.pluggedIn { return "battery.100percent.bolt" }
        return switch b.percent { case 88...: "battery.100percent"; case 63...: "battery.75percent"; case 38...: "battery.50percent"; case 13...: "battery.25percent"; default: "battery.0percent" }
    }
}

/// While something runs or waits: how many agents work, what needs the person, where, and the Mac.
struct WorkOverview: View {
    var glance: WorkGlance
    var look: CardLook
    var type: CardType
    var behind: Color
    /// In the Island the first line stands beside the camera.
    var island = false
    var body: some View {
        let asks = glance.phase == .needsYou
        VStack(alignment: .leading, spacing: type.size(11, 6)) {
            if !island || type.large {
                ViewThatFits(in: .horizontal) {
                    if !type.large { first(asks, short: false); first(asks, short: true) }
                    else { top }
                    top.minimumScaleFactor(0.6)
                }
            }
            if type.large, !island { aside(asks, short: false).minimumScaleFactor(0.7) }
            if let line {
                HStack(spacing: 5) {
                    Text(line).minimumScaleFactor(glance.titled ? 1 : 0.7).truncationMode(.tail)
                    if glance.titled, asks, let tail = glance.tail { Text(tail).fixedSize() }
                }.font(type.font(14, 19)).foregroundStyle(look.text.opacity(0.85))
            }
            if !glance.projects.isEmpty, !(type.large && line != nil) { WorkProjects(glance: glance, look: look, type: type, behind: behind, slim: line != nil) }
            if !type.large, glance.online { Rectangle().fill(look.text.opacity(0.12)).frame(height: 0.5) }
            WorkMac(glance: glance, look: look, type: type)
        }.lineLimit(1)
    }
    /// An agent's title, or, without the projects, what else there is to know.
    private var line: String? {
        if glance.titled { return glance.phase == .needsYou ? glance.note : glance.quiet }
        guard glance.projects.isEmpty else { return nil }
        return glance.phase == .needsYou ? glance.note : glance.quiet
    }
    private var top: some View {
        Text(glance.running ?? glance.headline).font(type.font(20, 31, .bold)).foregroundStyle(glance.running == nil ? look.ask : look.text)
    }
    private func first(_ asks: Bool, short: Bool) -> some View {
        HStack(spacing: 8) { top.fixedSize(); Spacer(minLength: 0); aside(asks, short: short).fixedSize() }
    }
    @ViewBuilder private func aside(_ asks: Bool, short: Bool) -> some View {
        if !asks { Text(glance.note).font(type.font(13, 21)).foregroundStyle(look.quiet) }
        // Without anybody at work it is the headline itself.
        else if glance.running != nil {
            Text(short ? "\(glance.word) for you" : glance.short ?? glance.headline).font(type.font(13, 21, .semibold)).foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, type.size(10, 12)).padding(.vertical, type.size(3.5, 2)).background(Capsule().fill(CardLook(dark: true).askEdge))
        }
    }
}

/// The foot where nothing runs, or the Mac is gone: what else there is to know.
struct WorkQuiet: View {
    var glance: WorkGlance
    var look: CardLook
    var type: CardType
    var body: some View {
        if let quiet = glance.quiet {
            ViewThatFits(in: .horizontal) {
                Text(quiet)
                Text(glance.quietShort ?? quiet).minimumScaleFactor(0.7)
            }
            .font(type.font(13, 18)).lineLimit(1).foregroundStyle(look.quiet)
        }
    }
}

extension WorkGlance {
    /// Something runs or waits, and it is true now.
    var overview: Bool { phase == .working || phase == .needsYou }
    /// With the projects by name, as the card shows them.
    var told: String {
        ([spoken] + projects.map { p in
            [CardProject.name(p.id) ?? "A project", p.n == 0 ? nil : p.n == 1 ? "1 agent" : "\(p.n) agents", p.q > 0 ? "\(p.q) waiting for you" : nil].compactMap(\.self).joined(separator: " ")
        } + (others > 0 ? ["\(others) more projects"] : [])).joined(separator: ", ")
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
        let look = CardLook(dark: scheme == .dark || dimmed), type = CardType(textSize)
        let asks = glance.phase == .needsYou
        Group {
            if glance.overview { WorkOverview(glance: glance, look: look, type: type, behind: look.ground) }
            else {
                VStack(alignment: .leading, spacing: type.size(11, 6)) {
                    HStack(alignment: .top, spacing: 14) {
                        MarkWithState(glance: glance, size: type.large ? 34 : 40, look: look, behind: look.ground).padding(.top, 4)
                        VStack(alignment: .leading, spacing: type.size(10, 4)) {
                            WorkWords(glance: glance, look: look)
                            WorkQuiet(glance: glance, look: look, type: type)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    WorkMac(glance: glance, look: look, type: type)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, type.size(13, 11))
        .accessibilityElement(children: .ignore).accessibilityLabel(glance.told)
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

/// The open Island under its top row.
struct WorkIsland: View {
    var glance: WorkGlance
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let look = CardLook(dark: true), type = CardType(textSize)
        Group {
            if glance.overview { WorkOverview(glance: glance, look: look, type: type, behind: .black, island: true) }
            else {
                VStack(alignment: .leading, spacing: type.size(9, 4)) {
                    WorkWords(glance: glance, look: look)
                    WorkMac(glance: glance, look: look, type: type)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 12, alignment: .leading) // never empty: VoiceOver reads the Island here
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .ignore).accessibilityLabel(glance.told)
    }
}

/// Beside the camera: how many work on the left, what needs the person on the right.
struct IslandTop: View {
    var glance: WorkGlance
    var body: some View {
        HStack(spacing: 7) {
            SuperagentMark(size: 22)
            Text(glance.overview ? glance.runningShort ?? "Needs you" : "Superagent")
                .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).padding(.leading, 11).padding(.top, 3).accessibilityHidden(true) // clear of the Island's curve
    }
}
struct IslandAside: View {
    var glance: WorkGlance
    var body: some View {
        let look = CardLook(dark: true), asks = glance.phase == .needsYou
        Group {
            if glance.overview {
                ViewThatFits(in: .horizontal) {
                    Text(asks ? glance.short ?? glance.headline : glance.note)
                    Text(asks ? "\(glance.word) for you" : "").minimumScaleFactor(0.7)
                }.foregroundStyle(asks ? look.ask : look.quiet)
            }
        }
        .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).frame(minHeight: 22)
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
