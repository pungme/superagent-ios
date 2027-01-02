import SwiftUI
import WidgetKit

struct SummaryEntry: TimelineEntry {
    var date: Date
    var snapshot: CompanionSummary
    var facts: [String: WorkFacts] = [:]
    var projectKey: String? = nil
    /// "Show projects", the card's own switch: icons and names are in a widget only while they are on the card.
    var projects = CardProjects.shown
    var presentation: SummaryPresentation { .init(snapshot: snapshot, date: date, projectKey: projectKey) }
    var overview: SummaryOverview { .init(presentation, facts: facts, projects: projects) }
}

/// The Live Activity's overview as a widget (2027-01-01, version E): how many agents work, what needs the person, each
/// project by its icon, and the Mac. Plain words and numbers, no dots or bars. Both widgets carry the same; "Needs you"
/// begins with what waits, "Agents" with who works. Nobody renews a widget while the app is closed, so most of the time
/// it is old: then it speaks in the past tense, without colour, and the time stands where "Mac online" was.
struct SummaryWidgetView: View {
    var entry: SummaryEntry
    var needs: Bool
    var previewFamily: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.dynamicTypeSize) private var textSize
    private var family: WidgetFamily { previewFamily ?? systemFamily }

    var body: some View {
        let o = entry.overview
        Group {
            if [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family) {
                SummaryAccessory(o: o, needs: needs, family: family)
            } else {
                home(o)
            }
        }
        .accessibilityElement(children: family == .systemLarge ? .contain : .ignore).accessibilityLabel(o.spoken)
        .containerBackground(for: .widget) { SummaryGround(asks: asks(o), look: look) }
        .widgetURL(o.url(needs: needs))
    }
    private var look: CardLook { CardLook(dark: scheme == .dark) }
    private func asks(_ o: SummaryOverview) -> Bool { o.live && o.glance?.phase == .needsYou }

    @ViewBuilder private func home(_ o: SummaryOverview) -> some View {
        let parts = SummaryParts(o: o, p: entry.presentation, needs: needs, look: look, type: CardType(textSize), full: rendering == .fullColor, named: entry.projects)
        Group {
            if o.busy, o.state != .offline {
                switch family {
                case .systemSmall: SummarySmall(parts: parts)
                case .systemLarge: SummaryLarge(parts: parts)
                default: SummaryMedium(parts: parts)
                }
            } else { SummaryPlain(parts: parts, family: family) }
        }
        .lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// The card's ground: amber at the edge while something waits for the person.
struct SummaryGround: View {
    var asks: Bool
    var look: CardLook
    var body: some View {
        look.ground
            .overlay { if asks { look.askEdge.opacity(look.dark ? 0.07 : 0.09) } }
            .overlay(alignment: .leading) {
                if asks {
                    UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                        .fill(look.askEdge.opacity(0.8)).frame(width: 3).padding(.vertical, 26)
                }
            }
    }
}

/// The pieces every size is put together from.
@MainActor struct SummaryParts {
    var o: SummaryOverview
    var p: SummaryPresentation
    var needs: Bool
    var look: CardLook
    var type: CardType
    /// Not tinted and not clear.
    var full: Bool
    /// The card's switch: projects by name and icon, or not at all.
    var named: Bool
    func at(_ size: DynamicTypeSize) -> SummaryParts { var p = self; p.type = CardType(size); return p }
    /// What stands in the headline: who waits, if that is what the widget is for or if nobody works.
    private var asksFirst: Bool { !o.asks.isEmpty && (needs || o.facts?.working == 0) }

    func headline(_ usual: CGFloat = 20, _ largest: CGFloat = 31, small: Bool = false) -> some View {
        let calm = !asksFirst && needs && o.live
        let words = asksFirst ? o.asks : calm ? ["Nothing needs you"] : o.working
        return Fits(words: small && words.count > 1 ? Array(words.dropFirst()) : words)
            .font(type.font(small && calm ? 16 : usual, small && calm ? 16 : largest, .bold)).foregroundStyle(asksFirst && o.live ? look.ask : look.text).widgetAccentable()
    }
    /// The other number.
    @ViewBuilder func aside(_ usual: CGFloat = 13, _ largest: CGFloat = 21) -> some View {
        if asksFirst || needs {
            // In the past without a question there is nothing to add to the headline, which then has the agents.
            if (o.facts?.working ?? 0) > 0, asksFirst || o.live { Fits(words: o.working).font(type.font(usual, largest)).foregroundStyle(look.quiet) }
        } else if !o.asks.isEmpty {
            pill(usual, largest)
        } else if o.live {
            Fits(words: ["Nothing needs you"]).font(type.font(usual, largest)).foregroundStyle(look.quiet)
        }
    }
    @ViewBuilder private func pill(_ usual: CGFloat, _ largest: CGFloat) -> some View {
        let it = Fits(words: o.pill).font(type.font(usual, largest, .semibold))
        if o.live, full {
            let amber = it.foregroundStyle(.black.opacity(0.85)).padding(.horizontal, type.size(10, 12)).padding(.vertical, type.size(3.5, 2))
                .background(Capsule().fill(CardLook(dark: true).askEdge))
            if let url = o.needsURL { Link(destination: url) { amber } } else { amber }
        } else { it.foregroundStyle(o.live ? look.text : look.quiet).widgetAccentable(o.live) }
    }

    func icon(_ project: WorkFacts.ByProject.Project, _ size: CGFloat, badge: Bool = true) -> some View {
        SummaryIcon(project: badge ? project : .init(id: project.id, n: project.n, q: 0), size: size, look: look, full: full, live: o.live)
    }
    /// The card's own rows. A tap goes to the Conductor, as from its icon.
    func conductors(_ plan: WorkConductors.Plan) -> some View {
        WorkConductors(rows: plan.rows, more: plan.more, look: look, type: type, behind: look.ground, roomy: plan.roomy, old: !o.live || !full, icon: { AnyView(icon($0, $1)) },
                       link: { o.url(project: $0.id, in: p) })
    }
    /// Each project by its icon, with what waits there as its badge, and how many agents work.
    @ViewBuilder func projects(_ size: CGFloat = 36, top: CGFloat = 3, lines: Int = 2) -> some View {
        let g = o.glance!
        if g.projects.count <= 2, g.others == 0 {
            HStack(spacing: 8) {
                ForEach(g.projects, id: \.id) { one in
                    Link(destination: o.url(project: one.id, in: p)) {
                        HStack(spacing: 12) {
                            icon(one, size)
                            VStack(alignment: .leading, spacing: 0) {
                                if let name = CardProject.name(one.id) { 
                                    // A long name takes a second line, then gets a little smaller, before it is cut.
                                    Text(name).font(type.font(14, 16, .semibold)).foregroundStyle(look.text).lineLimit(lines).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text(agents(one)).font(type.font(12.5, 15)).foregroundStyle(look.quiet)
                            }
                            Spacer(minLength: 0)
                        }
                    }.frame(maxWidth: .infinity)
                }
            }.padding(.top, top)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(g.projects, id: \.id) { one in
                    Link(destination: o.url(project: one.id, in: p)) {
                        VStack(spacing: 5) { icon(one, size); label(agents(one)) }
                    }.frame(maxWidth: .infinity)
                }
                if g.others > 0 {
                    VStack(spacing: 5) { rest(g.others, size); label("more") }.frame(maxWidth: .infinity)
                }
            }.padding(.top, top)
        }
    }
    /// The icons with their numbers, in one line: those at work or, when nobody works, those waiting. As on the card.
    func row(_ size: CGFloat, _ font: Font, gap: CGFloat) -> some View {
        let g = o.glance!, works = g.projects.filter { $0.n > 0 }, shown = works.isEmpty ? g.projects : works
        let others = g.others + g.projects.count - shown.count
        return HStack(spacing: gap) {
            ForEach(shown, id: \.id) { one in
                HStack(spacing: 7) {
                    icon(one, size, badge: false)
                    Text("\(works.isEmpty ? one.q : one.n)").font(font).foregroundStyle(!o.live ? look.quiet : works.isEmpty ? look.ask : look.text)
                }
            }
            if others > 0 { Text(WorkProjects.further(others)).font(font).foregroundStyle(look.quiet) }
        }.fixedSize()
    }
    func rest(_ n: Int, _ size: CGFloat) -> some View {
        Text(WorkProjects.further(n)).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(look.text)
            .frame(width: size, height: size).background(look.text.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
    }
    private func agents(_ one: WorkFacts.ByProject.Project) -> String {
        if o.live, let steps = o.glance?.steps { return steps }
        return one.n == 0 ? (o.live ? "Needs you" : "Needed you") : one.n == 1 ? "1 agent" : "\(one.n) agents"
    }
    private func label(_ t: String) -> some View {
        Text(t).font(type.font(12.5, 12.5, .medium)).foregroundStyle(look.text.opacity(0.85)).minimumScaleFactor(0.8)
    }
    func line(_ t: String) -> some View {
        Text(t).font(type.font(14, 19)).foregroundStyle(look.text.opacity(0.85)).minimumScaleFactor(0.7)
    }
    var rule: some View { Rectangle().fill(look.text.opacity(0.12)).frame(height: 0.5) }

    /// The computer: there or not, its battery, how busy, and when it said so. Of old news the time comes first, so that
    /// the numbers behind it are read as that time's.
    func mac(_ usual: CGFloat = 12.5, _ largest: CGFloat = 16.5, cpu: Bool = true) -> some View {
        ViewThatFits(in: .horizontal) {
            if !type.large { macRow("Mac online", cpu ? "CPU " : nil, 16) }
            macRow("Online", cpu ? "CPU " : nil, 10)
            macRow("Online", cpu ? "" : nil, 9)
            macRow("Online", cpu ? "" : nil, 6, laptop: false)
            macRow(nil, cpu ? "" : nil, 6)
            // Smaller as a whole, before one number is cut off.
            macRow(nil, cpu ? "" : nil, 5).font(type.font(usual * 0.9, largest * 0.86, .medium))
            macRow(nil, cpu ? "" : nil, 4).font(type.font(usual * 0.8, largest * 0.74, .medium))
            // Never without its sign: that it is there is the first thing to know.
            macRow(nil, cpu ? "" : nil, 5, whole: false).minimumScaleFactor(0.6)
        }
        .font(type.font(usual, largest, .medium)).foregroundStyle(look.quiet)
    }
    /// Nil instead of "Online": its sign alone, where the word has no room.
    private func macRow(_ online: String?, _ cpu: String?, _ gap: CGFloat, laptop: Bool = true, whole: Bool = true) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: gap) {
                sign("laptopcomputer", o.live ? o.macWords ?? online : "At \(o.time ?? "")", laptop)
                if o.macs.count == 1 {
                    let mac = o.macs[0]
                    if let b = mac.battery { sign(WorkMac.sign(b), "\(b.percent)%", true).foregroundStyle(b.low && o.live ? look.danger : look.quiet) }
                    if let cpu, let percent = mac.cpu { sign("cpu", "\(cpu)\(percent)%", true) }
                }
            }.fixedSize(horizontal: whole, vertical: false).layoutPriority(1)
            Spacer(minLength: o.live ? gap : 0)
            if o.live, let time = o.time { Text(time).fixedSize(horizontal: whole, vertical: false).layoutPriority(1) }
        }
    }
    private func sign(_ name: String, _ words: String?, _ shown: Bool) -> some View {
        HStack(spacing: type.size(3.5, 4)) { if shown { Image(systemName: name).imageScale(.medium) }; if let words { Text(words) } }
    }
}

/// The longest words that fit, and the last of them smaller before it is cut off.
struct Fits: View {
    var words: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(words.enumerated()), id: \.offset) { Text($0.element) }
            Text(words.last ?? "").minimumScaleFactor(0.55)
        }
    }
}

/// The card's project icon. iOS draws a tinted or clear widget in one colour and would make of it a white square: there
/// the picture keeps its shades, and letter and badge are cut out of their grounds.
struct SummaryIcon: View {
    var project: WorkFacts.ByProject.Project
    var size: CGFloat
    var look: CardLook
    var full: Bool
    var live: Bool
    var body: some View {
        if full { CardProjectIcon(project: project, size: size, look: look, behind: look.ground).saturation(live ? 1 : 0.35).opacity(live ? 1 : 0.8) }
        else {
            let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            Group {
                if project.id.isEmpty { SuperagentMark(size: size, cutOut: true) }
                else if let picture = CardProject.picture(project.id, side: size) {
                    Image(uiImage: picture).resizable().widgetAccentedRenderingMode(.desaturated).scaledToFit()
                } else {
                    ZStack {
                        shape.opacity(0.25)
                        if let letter = CardProject.name(project.id).flatMap(PushAvatar.initial) { Text(letter).font(.system(size: size * 0.5, weight: .semibold)) }
                        else { Image(systemName: "folder.fill").font(.system(size: size * 0.42)) }
                    }
                }
            }
            .frame(width: size, height: size).clipShape(shape)
            // The number is cut out of its badge: behind it has to be the ground, not a bright icon.
            .mask { Rectangle().overlay(alignment: .topTrailing) { badge(hole: true).blendMode(.destinationOut) }.compositingGroup() }
            .overlay(alignment: .topTrailing) { badge(hole: false).widgetAccentable() }
        }
    }
    @ViewBuilder private func badge(hole: Bool) -> some View {
        if project.q > 0 {
            Text(project.q > 99 ? "99+" : "\(project.q)").font(.system(size: size * 0.37, weight: .bold)).monospacedDigit().fixedSize()
                .blendMode(.destinationOut).opacity(hole ? 0 : 1).padding(.horizontal, size * 0.11)
                .frame(minWidth: size * 0.53).frame(height: size * 0.53)
                .background(Capsule().padding(hole ? -size * 0.05 : 0)).compositingGroup()
                .offset(x: size * 0.24, y: -size * 0.2)
        }
    }
}

/// The card itself, in a widget's height.
struct SummaryMedium: View {
    var parts: SummaryParts
    var body: some View {
        let type = parts.type
        // The heights differ by device (141 to 170 points). The rule goes first, then the icons get smaller.
        ViewThatFits(in: .vertical) {
            if !type.large { layout(36, rule: true, 10); layout(34, rule: false, 9); layout(28, rule: false, 6); layout(28, rule: false, 6, lines: 1) }
            slim(parts)
            // Before a question or a project goes, the text gets smaller.
            slim(parts.at(.accessibility1))
            slim(parts.at(.xxxLarge))
        }
    }
    private func layout(_ size: CGFloat, rule: Bool, _ gap: CGFloat, lines: Int = 2) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SummaryTop(parts: parts)
            Spacer(minLength: gap)
            SummaryWhere(parts: parts, size: size, lines: lines)
            Spacer(minLength: gap)
            if rule { parts.rule.padding(.bottom, gap) }
            parts.mac()
        }
    }
    /// Larger text: one thing below the other, as on the card.
    private func slim(_ parts: SummaryParts) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            parts.headline()
            Spacer(minLength: 3)
            parts.aside()
            Spacer(minLength: 3)
            if parts.o.glance?.projects.isEmpty == false { parts.row(parts.type.size(24, 27), parts.type.font(15, 22, .semibold), gap: parts.type.size(14, 15)) }
            else if let line = parts.o.line { parts.line(line) }
            Spacer(minLength: 3)
            parts.mac()
        }
    }
}
/// The two numbers side by side.
struct SummaryTop: View {
    var parts: SummaryParts
    var body: some View {
        HStack(spacing: 8) {
            parts.headline().layoutPriority(parts.o.live ? 1 : 0)
            Spacer(minLength: 0)
            parts.aside().layoutPriority(parts.o.live ? 0 : 1)
        }
    }
}
/// The projects, or without them how many there are.
struct SummaryWhere: View {
    var parts: SummaryParts
    var size: CGFloat = 36
    var lines = 2
    var body: some View {
        if parts.o.glance?.projects.isEmpty == false { parts.projects(size, lines: lines) }
        else if let line = parts.o.line { parts.line(line) }
    }
}

/// One square: the two numbers, the icons, the Mac. The CPU has no room here.
struct SummarySmall: View {
    var parts: SummaryParts
    var body: some View {
        ViewThatFits(in: .vertical) {
            if !parts.type.large { layout(25, counts: true) }
            layout(22, counts: false)
            layout(nil, counts: false)
        }
    }
    private func layout(_ size: CGFloat?, counts: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            parts.headline(20, 24, small: true)
            Spacer(minLength: 3).frame(maxHeight: 7)
            parts.aside(12.5, 17)
            Spacer(minLength: 6)
            if let size {
                if parts.o.glance?.projects.isEmpty == false { icons(size, counts) }
                else if let line = parts.o.line { Text(line).font(parts.type.font(12, 15)).foregroundStyle(parts.look.text.opacity(0.85)).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 6)
            }
            parts.mac(11, 11.5, cpu: false)
        }
    }
    private func icons(_ size: CGFloat, _ counts: Bool) -> some View {
        let g = parts.o.glance!
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(g.projects.enumerated()), id: \.element.id) { i, one in
                if i > 0 { Spacer(minLength: 4).frame(maxWidth: 12) }
                VStack(spacing: 2) { parts.icon(one, size, badge: counts); if counts { number(one.n > 0 ? "\(one.n)" : " ") } }
            }
            if g.others > 0 { Spacer(minLength: 4).frame(maxWidth: 12); VStack(spacing: 2) { parts.rest(g.others, size); if counts { number("more") } } }
        }
    }
    private func number(_ t: String) -> some View {
        Text(t).font(parts.type.font(11.5, 11.5, .semibold)).foregroundStyle(parts.look.text.opacity(0.85)).fixedSize()
    }
}

/// The card, and under it who does what. The number of rows follows the height.
struct SummaryLarge: View {
    var parts: SummaryParts
    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach([5, 4, 3, 2, 1, 0], id: \.self) { layout($0) }
        }
    }
    private func layout(_ limit: Int) -> some View {
        let rows = parts.o.rows(parts.p, limit: limit), type = parts.type
        return VStack(alignment: .leading, spacing: 0) {
            if type.large { parts.headline(); parts.aside().padding(.top, 4) } else { SummaryTop(parts: parts) }
            if let plan = WorkConductors.plan(parts.o.glance!, rows: parts.type.rows > 2 ? 4 : parts.type.rows) { parts.conductors(plan).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }
            else { SummaryWhere(parts: parts).fixedSize(horizontal: false, vertical: true).padding(.top, 11) }
            parts.rule.padding(.vertical, 11)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Link(destination: CompanionSummary.route(machineId: row.machine.id, item: row.item)) { SummaryAgent(parts: parts, row: row) }
                    .frame(minHeight: type.size(38, 50), maxHeight: 50)
            }
            // The count came without a list to go with it.
            if limit > 0, rows.isEmpty { parts.line("Open to see each agent") }
            Spacer(minLength: 0)
            parts.rule.padding(.vertical, 11)
            parts.mac()
        }
    }
}
/// One agent: whose it is, and what it does. Without its project and title only the latter.
struct SummaryAgent: View {
    var parts: SummaryParts
    var row: SummaryPresentation.Row
    var body: some View {
        let item = row.item, look = parts.look, type = parts.type, live = parts.o.live
        let project = parts.named ? CardProject.name(item.projectId) ?? row.machine.projects.first { $0.id == item.projectId }?.name : nil
        let titled = parts.p.titlesShown, state = parts.p.detail(item, live: live)
        let title = titled ? item.title : project ?? state
        let under = title == state ? nil : state
        let asks = live && item.state == .needsYou
        HStack(spacing: 10) {
            if project != nil { parts.icon(.init(id: item.projectId, n: 0, q: 0), 26) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(type.font(14, 19, .semibold)).foregroundStyle(asks && under == nil ? look.ask : look.text)
                if let under {
                    // A long project name is cut, never what the agent does.
                    HStack(spacing: 3.5) {
                        if titled, let project { Text(project); Text("·").fixedSize() }
                        Text(under).layoutPriority(1)
                    }.font(type.font(12.5, 16)).foregroundStyle(asks ? look.ask : look.quiet)
                }
            }.privacySensitive(titled)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(look.quiet.opacity(0.7))
        }.accessibilityElement(children: .combine)
    }
}

/// Nothing runs, the Mac is gone, or there is no Mac yet.
struct SummaryPlain: View {
    var parts: SummaryParts
    var family: WidgetFamily
    var body: some View {
        let o = parts.o, type = parts.type, look = parts.look, small = family == .systemSmall
        let (title, note) = o.plain
        let words = VStack(alignment: .leading, spacing: 2) {
            Text(title).font(type.font(small ? 17 : 22, small ? 22 : 31, .bold)).foregroundStyle(look.text).minimumScaleFactor(0.6)
            Text(note).font(type.font(small ? 13 : 15, small ? 16 : 22)).foregroundStyle(look.text.opacity(0.85)).lineLimit(small ? 2 : 1).minimumScaleFactor(0.7)
            if let left = o.left { Text(left).font(type.font(small ? 12 : 13, small ? 15 : 19)).foregroundStyle(look.quiet).lineLimit(small ? 2 : 1).minimumScaleFactor(0.7).padding(.top, small ? 2 : 6) }
        }
        let side: CGFloat = small ? 30 : 40
        let mark = Group {
            if parts.full, let glance = o.glance, o.state != .offline { MarkWithState(glance: glance, size: side, look: look, behind: look.ground) }
            else { SuperagentMark(size: side, cutOut: !parts.full) }
        }.widgetAccentable()
        // After "offline" its battery says nothing; without news there is none.
        let rows = family == .systemLarge && o.glance != nil ? parts.o.rows(parts.p, limit: type.large ? 3 : 4) : []
        let computer = o.glance != nil && o.state != .offline
        VStack(alignment: .leading, spacing: 0) {
            // Alone it stands in the middle.
            if !small, !computer, rows.isEmpty { Spacer(minLength: 0) }
            if small { mark; Spacer(minLength: 6); words }
            else { HStack(alignment: .top, spacing: 14) { mark.padding(.top, 4); words } }
            if !rows.isEmpty {
                parts.rule.padding(.vertical, 12)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Link(destination: CompanionSummary.route(machineId: row.machine.id, item: row.item)) { SummaryAgent(parts: parts, row: row) }
                        .frame(height: type.size(42, 50))
                }
            }
            Spacer(minLength: small ? 4 : 8)
            if computer { if !small { parts.rule.padding(.bottom, 10) }; parts.mac(small ? 11 : 12.5, small ? 13.5 : 16.5, cpu: !small) }
        }
    }
}
/// The Lock Screen: numbers, words and the time. Never a project or a title.
struct SummaryAccessory: View {
    var o: SummaryOverview
    var needs: Bool
    var family: WidgetFamily
    private var n: Int { o.facts?.needsYou ?? 0 }
    private var w: Int { o.facts?.working ?? 0 }
    private var known: Bool { o.busy && o.state != .offline }
    var body: some View {
        switch family {
        case .accessoryInline:
            // One line that iOS cuts off on the right: what matters most is first.
            if known, o.live { Text([n > 0 ? o.pill.first { $0.count < 15 } ?? o.pill.last : nil, w > 0 ? "\(w) working" : nil, o.time].compactMap(\.self).joined(separator: " · ")) }
            else if known { Text("At \(o.time ?? ""): " + [n > 0 ? "\(n) waiting" : nil, w > 0 ? "\(w) working" : nil].compactMap(\.self).joined(separator: " · ")) }
            else if o.state == .offline { Text(["Mac offline", o.time].compactMap(\.self).joined(separator: " · ")) }
            else { Text([o.plain.title, o.glance == nil ? nil : o.time].compactMap(\.self).joined(separator: " · ")) }
        case .accessoryCircular:
            // The word under the number says what it counts, the time when that was so.
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -1) {
                    if known {
                        Text("\(n > 0 ? n : w)").font(.system(size: 22, weight: .bold)).monospacedDigit().minimumScaleFactor(0.6).widgetAccentable()
                        Text(n > 0 ? "for you" : "working").font(.system(size: 10.5, weight: .medium))
                    } else {
                        Image(systemName: o.state == .offline ? "laptopcomputer.slash" : o.live ? "checkmark" : "laptopcomputer").font(.system(size: 17, weight: .semibold)).widgetAccentable()
                        Text(o.state == .offline ? "Offline" : o.live ? o.glance!.word : "Open").font(.system(size: 11, weight: .semibold)).padding(.top, 2)
                    }
                    if let time = o.time { Text(known && !o.live ? "at \(time)" : time).font(.system(size: 10)).monospacedDigit() }
                }.lineLimit(1).minimumScaleFactor(0.7).padding(4)
            }
        default:
            VStack(alignment: .leading, spacing: 1) {
                if known {
                    Fits(words: n > 0 ? o.asks : o.working).font(.headline).widgetAccentable()
                    if n > 0, w > 0 { Fits(words: o.working).font(.system(size: 14)) }
                    else if n == 0 { Text(o.live ? "Nothing needs you" : "Nothing needed you").font(.system(size: 14)) }
                    mac
                } else {
                    Text(o.plain.title).font(.headline).widgetAccentable()
                    Text(o.plain.note).font(.system(size: 14))
                    if let left = o.left { Text(left).font(.system(size: 12)).opacity(0.8) } else if o.glance != nil { mac }
                }
            }.lineLimit(1).minimumScaleFactor(0.7).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// The laptop's sign alone is "online"; old news begins with its time.
    private var mac: some View {
        ViewThatFits(in: .horizontal) { row("Online", 6); row(nil, 6); row(nil, 4).minimumScaleFactor(0.7) }.font(.system(size: 12)).opacity(0.85)
    }
    private func row(_ online: String?, _ gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            HStack(spacing: 2) { Image(systemName: "laptopcomputer"); if let t = o.live ? o.macWords ?? online : "At \(o.time ?? "")" { Text(t) } }
            if o.macs.count == 1 {
                if let b = o.macs[0].battery { HStack(spacing: 2) { Image(systemName: WorkMac.sign(b)); Text("\(b.percent)%") } }
                if let cpu = o.macs[0].cpu { HStack(spacing: 2) { Image(systemName: "cpu"); Text("\(cpu)%") } }
            }
            if o.live, let time = o.time { Text(time) }
        }.fixedSize()
    }
}
