import Foundation

/// What each Mac counted last, for the widgets: the very facts the Live Activity card is drawn from, so both say the
/// same numbers in the same words. Never an agent's title. Beside the summary and not in it: the Watch gets the
/// summary, and its targets do not know `WorkFacts`. Only the app writes: a widget that read, and wrote back what it read,
/// could undo what the app saved in between. It leaves out what is too old; the app takes that off the disk.
enum WidgetFacts {
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CompanionSummaryStore.group)?
            .appendingPathComponent("widget-facts-v1.json")
    }
    /// Nobody renews a widget's news while the app is closed: they are called current only this long.
    static let current: TimeInterval = 120

    private static func read(_ file: URL?) -> [String: WorkFacts] {
        guard let file, let data = try? Data(contentsOf: file), data.count < 1_000_000 else { return [:] }
        return (try? JSONDecoder().decode([String: WorkFacts].self, from: data)) ?? [:]
    }
    private static func write(_ all: [String: WorkFacts], _ file: URL?) {
        guard var file else { return }
        guard !all.isEmpty else { try? FileManager.default.removeItem(at: file); return }
        guard let data = try? JSONEncoder().encode(all),
              (try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }
    /// Ids and counts go after the same hours as the summary's names. A time ahead (the clock was changed) counts as old.
    private static func kept(_ all: [String: WorkFacts], _ now: Date) -> [String: WorkFacts] {
        all.filter { let age = now.timeIntervalSince1970 - $0.value.at / 1000; return age < CompanionSummary.keepDetails && age >= -120 }
    }
    static func load(from file: URL? = url, now: Date = Date()) -> [String: WorkFacts] { kept(read(file), now) }
    /// `heard`: when they came, by this phone's clock. The widget measures their age with the same one.
    static func save(_ facts: WorkFacts, machineId: String, heard: Date, to file: URL? = url) {
        var f = facts.untitled
        f.at = heard.timeIntervalSince1970 * 1000
        f.until = f.at + current * 1000
        f.away = nil
        var all = load(from: file, now: heard)
        all[machineId] = f
        write(all, file)
    }
    /// Only these Macs are still paired, and of them only what is not too old.
    static func keep(_ machines: Set<String>, in file: URL? = url, now: Date = Date()) {
        let all = read(file), rest = kept(all, now).filter { machines.contains($0.key) }
        if rest.count != all.count { write(rest, file) }
    }
}

/// What a widget says, in every size: how many agents work, what needs the person, where, and is the Mac there.
/// The words and numbers are the card's (`WorkGlance`).
struct SummaryOverview {
    enum State: Equatable { case unpaired, projectGone, live, old, offline }
    struct Mac: Equatable {
        var id: String
        var online: Bool
        var battery: WorkFacts.Battery?
        var cpu: Int?
    }
    var state: State
    /// True now, or true at `at` when the state is `old` or `offline`. Nil: nothing is known any more.
    var glance: WorkGlance?
    var facts: WorkFacts?
    /// When the Mac last reported.
    var at: Date?
    /// The Macs this widget is about. Their battery and CPU as of `at` too.
    var macs: [Mac] = []
    var machineId: String?
    private var date: Date
    /// The card's own words for what was open when the Mac was last heard.
    private var then: WorkGlance?

    var live: Bool { state == .live }
    /// Something ran or waited: then there are numbers to show.
    var busy: Bool { glance?.overview == true }

    init(_ p: SummaryPresentation, facts all: [String: WorkFacts], projects shown: Bool = CardProjects.shown) {
        date = p.date
        guard !p.snapshot.machines.isEmpty else { state = .unpaired; return }
        guard !p.machines.isEmpty else { state = .projectGone; return }
        typealias Known = (machine: CompanionSummary.Machine, facts: WorkFacts)
        let now = p.date.timeIntervalSince1970 * 1000
        let known: [Known] = p.machines.compactMap { m in all[m.id].map { f in
            (m, Self.scoped(Self.checked(f), m, p))
        } }
        let fresh = known.filter { $0.machine.connection != .offline && now - $0.facts.at < WidgetFacts.current * 1000 && now >= $0.facts.at }
        // Macs that answer count, whatever became of the others: the row about the Macs says who is missing.
        let used = fresh.isEmpty ? known : fresh
        state = !fresh.isEmpty ? .live : p.machines.allSatisfy { $0.connection == .offline } ? .offline : .old
        macs = p.machines.map { m in
            let f = known.first { $0.machine.id == m.id }?.facts
            return Mac(id: m.id, online: fresh.contains { $0.machine.id == m.id }, battery: f?.mac?.battery, cpu: f?.mac?.cpu.map { min(100, max(0, $0)) })
        }
        guard let f = Self.joined(used.map(\.facts)) else {
            machineId = p.machines.first?.id
            at = p.machines.map(\.observedAt).filter { $0 != .distantPast }.max()
            return
        }
        facts = f
        at = Date(timeIntervalSince1970: f.at / 1000)
        machineId = (used.first { $0.facts.needsYou > 0 } ?? used.first { $0.facts.working > 0 } ?? used.first)?.machine.id
        // Old numbers are read as of their own time, and then said in the past tense.
        glance = WorkGlance(f, machineId: machineId ?? "", stale: false, now: fresh.isEmpty ? at! : p.date, projects: shown)
        then = WorkGlance(f, machineId: machineId ?? "", stale: true, now: p.date, projects: false)
    }

    /// What can be true, before anything here counts with it: the card's own check of the projects, and no other count
    /// below zero or so large that adding it up fails.
    private static func checked(_ f: WorkFacts) -> WorkFacts {
        func real(_ n: Int) -> Int { min(max(0, n), WorkFacts.ByProject.most) }
        var f = f
        f.by = f.by?.checked
        (f.needsYou, f.working, f.ready) = (real(f.needsYou), real(f.working), real(f.ready))
        if var more = f.more {
            more.projects = real(more.projects)
            (more.questions, more.permissions, more.signIns) = (more.questions.map(real), more.permissions.map(real), more.signIns.map(real))
            f.more = more
        }
        if let rest = f.rest { f.rest?.waits = real(rest.waits) }
        return f
    }

    /// One project only, for a widget that was set to it.
    private static func scoped(_ f: WorkFacts, _ m: CompanionSummary.Machine, _ p: SummaryPresentation) -> WorkFacts {
        guard let key = p.projectKey else { return f }
        let items = p.items.filter { $0.machine.id == m.id }.map(\.item)
        var one = WorkFacts(needsYou: 0, working: 0, ready: 0, at: f.at, until: f.until)
        if let row = f.by?.list.first(where: { SummaryPresentation.key(m.id, $0.id) == key }) { (one.working, one.needsYou) = (row.n, row.q) }
        else if f.by == nil || f.by!.more > 0 {
            // The Mac names the busiest projects only. Of the others the lists say it.
            one.working = items.filter { $0.state == .working }.count
            one.needsYou = items.filter { $0.state == .needsYou }.count
        }
        let first = items.first { $0.state == .needsYou } ?? items.first { $0.state == .working }
        (one.chat, one.request, one.mac) = (first?.id, first?.requestId, f.mac)
        if one.working == 1, let item = items.first(where: { $0.state == .working }) { (one.done, one.total) = (item.completedSteps, item.totalSteps) }
        // Nothing runs here. That is not the same as "finished".
        if one.idle { one.rest = .init(waits: 0) }
        else if let project = m.projects.first(where: { SummaryPresentation.key(m.id, $0.id) == key }) {
            one.by = .init(list: [.init(id: project.id, n: one.working, q: one.needsYou)], more: 0)
        }
        return one
    }

    /// Several Macs as one: the sums, and the time of the one that spoke first. Only of `checked` facts.
    private static func joined(_ all: [WorkFacts]) -> WorkFacts? {
        guard var f = all.first else { return nil }
        guard all.count > 1 else { return f }
        f.needsYou = all.reduce(0) { $0 + $1.needsYou }
        f.working = all.reduce(0) { $0 + $1.working }
        f.ready = all.reduce(0) { $0 + $1.ready }
        f.at = all.map(\.at).min()!
        f.until = all.map(\.until).min()!
        f.since = all.compactMap(\.since).min()
        let asks = all.first { $0.needsYou > 0 } ?? f
        (f.chat, f.request, f.done, f.total, f.mac) = (asks.chat, asks.request, nil, nil, nil)
        // The parts only when each Mac that waits gave its own; otherwise they would not add up.
        func sum(_ v: (WorkFacts.More) -> Int?) -> Int { all.reduce(0) { $0 + ($1.more.flatMap(v) ?? 0) } }
        f.more = .init(projects: sum(\.projects), questions: sum(\.questions), permissions: sum(\.permissions), signIns: nil,
                       asked: all.compactMap(\.more?.asked).min())
        f.finishedAt = all.compactMap(\.finishedAt).max()
        f.rest = .init(waits: all.reduce(0) { $0 + ($1.rest?.waits ?? 0) },
                       finished: all.allSatisfy { $0.rest?.finished != nil } ? all.compactMap { $0.rest?.finished }.max() : nil)
        let by = all.filter { !$0.idle }.map(\.by)
        // Chats outside any project have the same id on every Mac: they are one place, with both numbers.
        let places = Dictionary(by.flatMap { $0?.list ?? [] }.map { ($0.id, $0) }) { .init(id: $0.id, n: $0.n + $1.n, q: $0.q + $1.q) }
        f.by = by.contains { $0 == nil } ? nil : .init(list: places.values.sorted { ($0.q > 0 ? 1 : 0, $0.n, $0.q, $1.id) > ($1.q > 0 ? 1 : 0, $1.n, $1.q, $0.id) },
                                                       more: by.reduce(0) { $0 + $1!.more })
        return f
    }

    /// Needs the person, where an older Mac's lists are all there is: by project, only if it adds up to the two numbers.
    static func byProject(_ items: [CompanionSummary.Item], _ f: WorkFacts) -> WorkFacts.ByProject? {
        let groups = Dictionary(grouping: items.filter { $0.state == .needsYou || $0.state == .working }, by: \.projectId)
        let list = groups.map { id, of in
            WorkFacts.ByProject.Project(id: id, n: of.filter { $0.state == .working }.count, q: of.filter { $0.state == .needsYou }.count)
        }.sorted { ($0.q > 0 ? 1 : 0, $0.n, $0.q, $1.id) > ($1.q > 0 ? 1 : 0, $1.n, $1.q, $0.id) }
        guard list.reduce(0, { $0 + $1.n }) == f.working, list.reduce(0, { $0 + $1.q }) == f.needsYou else { return nil }
        return .init(list: list, more: 0)
    }

    // MARK: Words

    /// "14:32", with the day when it was not today.
    var time: String? {
        at.map { at in
            (Calendar.current.isDate(at, inSameDayAs: date) ? "" : at.formatted(.dateTime.weekday(.abbreviated)) + " ") + at.formatted(date: .omitted, time: .shortened)
        }
    }
    private func agents(_ n: Int) -> String { n == 1 ? "1 agent" : "\(n) agents" }
    /// "10 agents working", or what was: "10 agents were working". The longest first.
    var working: [String] {
        guard let f = facts else { return [] }
        if live { return ["\(agents(f.working)) working", "\(f.working) working"] }
        let were = f.working == 1 ? "was" : "were"
        return ["\(agents(f.working)) \(were) working", "\(f.working) \(were) working"]
    }
    /// "5 questions for you", "3 questions, 2 approvals", and shorter.
    var asks: [String] {
        guard let f = facts, let glance, f.needsYou > 0 else { return [] }
        guard live else { return [then?.quiet, then?.quietShort, "\(f.needsYou) \(f.needsYou == 1 ? "was" : "were") waiting"].compactMap(\.self) }
        return [glance.headline, glance.short, "\(f.needsYou) for you"].compactMap(\.self)
    }
    /// The same on a pill beside the other number.
    var pill: [String] { live ? Array(asks.dropFirst(asks.count > 2 ? 1 : 0)) : Array(asks.suffix(1)) }
    /// Without the projects, what else there is to know: the card's line.
    var line: String? {
        guard let glance, busy else { return nil }
        return !live ? "Open for the latest" : glance.phase == .needsYou ? glance.note : glance.quiet
    }
    /// Without numbers, or where the Mac is gone: a headline and the line under it.
    var plain: (title: String, note: String) {
        let seen = time.map { "Last seen \($0)" }
        switch state {
        case .unpaired: return ("Pair your Mac", "Open Superagent to connect")
        case .projectGone: return ("Project not found", "Touch and hold to choose another")
        case .offline: return ("Mac offline", seen ?? "Open for the latest")
        case .old where glance == nil: return (seen ?? "No news yet", "Open for the latest")
        // "All done, finished at 14:10" stays true. That nothing runs does not.
        case .old: return glance?.phase == .finished ? (glance!.headline, glance!.note) : ("Nothing was running", "Open for the latest")
        case .live: return (glance?.headline ?? "", glance?.note ?? "")
        }
    }
    /// The quiet third line: what was open when the Mac was last heard, or the card's own.
    var left: String? {
        if state == .offline { return then?.quiet }
        return glance?.overview == false && (live || glance?.phase == .finished) ? glance?.quiet : nil
    }
    /// "2 Macs online", "1 of 2 Macs online"; nil with one Mac.
    var macWords: String? {
        guard macs.count > 1 else { return nil }
        let on = macs.filter(\.online).count
        return on == macs.count ? "\(on) Macs online" : "\(on) of \(macs.count) Macs online"
    }
    /// Everything, for VoiceOver.
    var spoken: String {
        let (title, note) = plain
        guard busy, state != .offline, let f = facts, let glance else {
            return ([title, note, left].compactMap(\.self) + (state == .offline || self.glance == nil ? [] : computer)).joined(separator: ", ")
        }
        var all = [asks.first ?? (live ? "Nothing needs you" : nil), f.working > 0 ? working.first : nil].compactMap(\.self)
        for p in glance.projects {
            all.append([CardProject.name(p.id) ?? "A project", p.n > 0 ? agents(p.n) : nil, p.q > 0 ? "\(p.q) waiting for you" : nil].compactMap(\.self).joined(separator: " "))
        }
        if glance.others > 0 { all.append("\(glance.others) more projects") }
        return (all + computer).joined(separator: ", ")
    }
    private var computer: [String] {
        var all: [String] = live ? [macWords ?? "Mac online"] : []
        if macs.count == 1 {
            if let b = macs[0].battery { all.append("Mac battery \(b.percent) percent" + (b.pluggedIn ? ", charging" : b.low ? ", low" : "")) }
            if let cpu = macs[0].cpu { all.append("Mac CPU \(cpu) percent") }
        }
        if let time { all.append(live ? "as of \(time)" : "this was at \(time)") }
        return all
    }

    // MARK: Where a tap goes. Never an answer, only a place in the app.

    /// What needs the person: all of it when more than one waits.
    var needsURL: URL? { (facts?.needsYou ?? 0) > 0 ? glance?.url : nil }
    func url(needs: Bool) -> URL {
        if needs, let needsURL { return needsURL }
        return machineId.map { CompanionSummary.route(machineId: $0) } ?? URL(string: "superagent://summary")!
    }
    func url(project id: String, in p: SummaryPresentation) -> URL {
        let owner = p.machines.first { m in m.projects.contains { $0.id == id } }?.id ?? machineId ?? ""
        return CompanionSummary.route(machineId: owner, projectId: id.isEmpty ? nil : id)
    }
}
