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

    private static let largest = 1_000_000
    /// Nil: there is a file, and it is too big or makes no sense. One that iOS still keeps locked is neither.
    private static func contents(_ file: URL) -> [String: WorkFacts]? {
        if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size >= largest { return nil }
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return try? JSONDecoder().decode([String: WorkFacts].self, from: data)
    }
    private static func read(_ file: URL?) -> [String: WorkFacts] {
        file.flatMap(contents)?.mapValues(\.checked) ?? [:]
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
        var f = facts.untitled.checked
        f.at = heard.timeIntervalSince1970 * 1000
        f.until = f.at + current * 1000
        f.away = nil
        var all = load(from: file, now: heard)
        all[machineId] = f
        write(all, file)
    }
    /// Only these Macs are still paired, and of them only what is not too old.
    static func keep(_ machines: Set<String>, in file: URL? = url, now: Date = Date()) {
        // What cannot be read would stay for ever.
        if let file, contents(file) == nil { try? FileManager.default.removeItem(at: file) }
        let all = read(file), rest = kept(all, now).filter { machines.contains($0.key) }
        if rest.count != all.count { write(rest, file) }
    }
}

extension WorkFacts {
    /// What can be true, whatever a Mac sent: the card's own check of the projects, no other count below zero or so large
    /// that adding it up fails, and nothing of a length that makes no sense. For all that a widget keeps or draws.
    var checked: WorkFacts {
        func real(_ n: Int) -> Int { min(max(0, n), ByProject.most) }
        func percent(_ n: Int) -> Int { min(max(0, n), 100) }
        func short(_ id: String?) -> String? { id.flatMap { $0.utf8.count <= 200 ? $0 : nil } }
        var f = self
        (f.needsYou, f.working, f.ready) = (real(needsYou), real(working), real(ready))
        (f.done, f.total, f.chat, f.request) = (done.map(real), total.map(real), short(chat), short(request))
        if let by = by?.checked {
            // What is left out is still counted as a place.
            let list = Array(by.list.filter { short($0.id) != nil }.prefix(48))
            f.by = .init(list: list, more: real(by.more + by.list.count - list.count))
        }
        if var m = more {
            m.projects = real(m.projects)
            (m.questions, m.permissions, m.signIns) = (m.questions.map(real), m.permissions.map(real), m.signIns.map(real))
            m.finished = m.finished.map { .init(n: real($0.n), from: $0.from) }
            f.more = m
        }
        if let rest { f.rest?.waits = real(rest.waits) }
        if let mac {
            f.mac?.cpu = mac.cpu.map(percent)
            if let b = mac.battery { f.mac?.battery?.percent = percent(b.percent) }
        }
        return f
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
    /// Where more waits, when a tap can open only one Mac.
    private var elsewhere: [SummaryRoute.Elsewhere] = []
    /// The Mac where most agents work: what the "Agents" widget opens.
    private var busiest: String?
    /// The one project it was set to.
    private var project: String?
    /// The Macs whose list of agents is as new as their count. Agents from another are not shown.
    private var listed: Set<String> = []
    /// The Mac is heard, but nothing new is known of this one project.
    private var unread = false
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
        project = p.project
        let heard = Set(p.machines.filter { Self.stands($0, all[$0.id], p.date) }.map(\.id))
        listed = heard
        let known: [Known] = p.machines.compactMap { m in
            all[m.id].flatMap { Self.scoped($0.checked, m, p, listed: heard.contains(m.id)) }.map { (m, $0) }
        }
        let fresh = known.filter { $0.machine.connection != .offline && now - $0.facts.at < WidgetFacts.current * 1000 && now >= $0.facts.at }
        // Macs that answer count, whatever became of the others: the row about the Macs says who is missing.
        let used = fresh.isEmpty ? known : fresh
        state = !fresh.isEmpty ? .live : p.machines.allSatisfy { $0.connection == .offline } ? .offline : .old
        macs = p.machines.map { m in
            let f = known.first { $0.machine.id == m.id }?.facts
            return Mac(id: m.id, online: fresh.contains { $0.machine.id == m.id }, battery: f?.mac?.battery, cpu: f?.mac?.cpu)
        }
        guard let f = Self.joined(used.map(\.facts)) else {
            machineId = p.machines.first?.id
            unread = project != nil && p.machines.contains { all[$0.id] != nil }
            at = p.machines.map(\.observedAt).filter { $0 != .distantPast }.max()
            return
        }
        facts = f
        at = Date(timeIntervalSince1970: f.at / 1000)
        let asking = used.filter { $0.facts.needsYou > 0 }.sorted { $0.facts.needsYou > $1.facts.needsYou }
        busiest = used.max { $0.facts.working < $1.facts.working }?.machine.id
        machineId = asking.first?.machine.id ?? busiest
        elsewhere = asking.dropFirst().map { .init(machine: $0.machine.id, n: $0.facts.needsYou, chat: $0.facts.chat) }
        // Old numbers are read as of their own time, and then said in the past tense.
        glance = WorkGlance(f, machineId: machineId ?? "", stale: false, now: fresh.isEmpty ? at! : p.date, projects: shown)
        then = WorkGlance(f, machineId: machineId ?? "", stale: true, now: p.date, projects: false)
    }

    /// One project only, for a widget that was set to it.
    /// `listed`: its list of agents is as new as the count. An older one says nothing about now: nil, if it is all there is.
    private static func scoped(_ f: WorkFacts, _ m: CompanionSummary.Machine, _ p: SummaryPresentation, listed: Bool) -> WorkFacts? {
        guard let key = p.projectKey else { return f }
        let items = listed ? p.items.filter { $0.machine.id == m.id }.map(\.item) : []
        var one = WorkFacts(needsYou: 0, working: 0, ready: 0, at: f.at, until: f.until)
        if let row = f.by?.list.first(where: { SummaryPresentation.key(m.id, $0.id) == key }) { (one.working, one.needsYou) = (row.n, row.q) }
        else if f.by == nil || f.by!.more > 0 {
            // The Mac names the busiest projects only. Of the others the lists say it.
            guard listed else { return nil }
            one.working = items.filter { $0.state == .working }.count
            one.needsYou = items.filter { $0.state == .needsYou }.count
        }
        let first = items.first { $0.state == .needsYou } ?? items.first { $0.state == .working }
        (one.chat, one.request, one.mac) = (first?.id, first?.requestId, f.mac)
        if one.working == 1, let item = items.first(where: { $0.state == .working }) { (one.done, one.total) = (item.completedSteps, item.totalSteps) }
        // Nothing runs here. That is not the same as "finished".
        if one.idle { one.rest = .init(waits: 0) }
        else if let project = p.project { 
            var row = f.by?.list.first { $0.id == project } ?? .init(id: project, n: 0, q: 0)
            (row.n, row.q) = (one.working, one.needsYou)
            one.by = .init(list: [row], more: 0, tap: f.by?.tap)
        }
        return one
    }

    /// Is this Mac's list of agents from when it was counted? One that failed to load, or is of a Mac that is gone, is not.
    /// While the count is current the list has to be too; later both are in the past, from the same minutes.
    private static func stands(_ m: CompanionSummary.Machine, _ f: WorkFacts?, _ date: Date) -> Bool {
        guard let f else { return m.isFresh(at: date) }
        let counted = f.at / 1000, age = date.timeIntervalSince1970 - counted
        if m.connection != .offline, age >= 0, age < WidgetFacts.current { return m.isFresh(at: date) }
        return m.observedAt.timeIntervalSince1970 >= counted - WidgetFacts.current
    }
    /// The large widget's agents: only those its own numbers are about.
    func rows(_ p: SummaryPresentation, limit: Int) -> [SummaryPresentation.Row] {
        let now = live ? Set(macs.filter(\.online).map(\.id)) : Set(macs.map(\.id))
        return p.agentRows(limit: limit, of: listed.intersection(now))
    }

    /// Several Macs as one: the sums, and the time of the one that spoke first. Only of `checked` facts.
    private static func joined(_ all: [WorkFacts]) -> WorkFacts? {
        guard var f = all.first else { return nil }
        guard all.count > 1 else { return f }
        func add(_ v: (WorkFacts) -> Int?) -> Int { min(all.reduce(0) { $0 + (v($1) ?? 0) }, WorkFacts.ByProject.most) }
        (f.needsYou, f.working, f.ready) = (add(\.needsYou), add(\.working), add(\.ready))
        f.at = all.map(\.at).min()!
        f.until = all.map(\.until).min()!
        f.since = all.compactMap(\.since).min()
        // The Mac a tap opens first.
        let asks = all.filter { $0.needsYou > 0 }.sorted { $0.needsYou > $1.needsYou }.first ?? f
        (f.chat, f.request, f.done, f.total, f.mac) = (asks.chat, asks.request, nil, nil, nil)
        // The parts only when each Mac that waits gave its own; otherwise they would not add up.
        func sum(_ v: (WorkFacts.More) -> Int?) -> Int { add { $0.more.flatMap(v) } }
        f.more = .init(projects: sum(\.projects), questions: sum(\.questions), permissions: sum(\.permissions), signIns: nil,
                       asked: all.compactMap(\.more?.asked).min())
        f.finishedAt = all.compactMap(\.finishedAt).max()
        f.rest = .init(waits: add { $0.rest?.waits },
                       finished: all.allSatisfy { $0.rest?.finished != nil } ? all.compactMap { $0.rest?.finished }.max() : nil)
        let by = all.filter { !$0.idle }.map(\.by)
        // Chats outside any project have the same id on every Mac: they are one place, with both numbers.
        let places = Dictionary(by.flatMap { $0?.list ?? [] }.map { ($0.id, $0) }) { a, b in
            // Steps add up; shares of two different Macs do not.
            let steps = [a, b].compactMap(\.steps)
            return .init(id: a.id, n: a.n + b.n, q: a.q + b.q, d: steps.isEmpty ? nil : steps.reduce(0) { $0 + $1.done }, t: steps.isEmpty ? nil : steps.reduce(0) { $0 + $1.total })
        }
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
        case .old where unread: return ("No news of this project", time.map { "Last read \($0)" } ?? "Open for the latest")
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
            let name = CardProject.name(p.id) ?? "A project"
            if live { all.append([name, p.n > 0 ? agents(p.n) : nil, p.q > 0 ? "\(p.q) waiting for you" : nil].compactMap(\.self).joined(separator: " ")) }
            else { all.append("\(name) had " + [p.n > 0 ? "\(agents(p.n)) working" : nil, p.q > 0 ? "\(p.q) waiting for you" : nil].compactMap(\.self).joined(separator: " and ")) }
        }
        if glance.others > 0 { all.append("\(glance.others) more project\(glance.others == 1 ? "" : "s")") }
        return (all + computer).joined(separator: ", ")
    }
    private var computer: [String] {
        var all: [String] = live ? [macWords ?? "Mac online"] : []
        if macs.count == 1 {
            if let b = macs[0].battery { all.append("Mac battery \(live ? "" : "was ")\(b.percent) percent" + (b.pluggedIn && live ? ", charging" : b.low ? ", low" : "")) }
            if let cpu = macs[0].cpu { all.append("Mac CPU \(live ? "" : "was ")\(cpu) percent") }
        }
        if let time { all.append(live ? "as of \(time)" : "this was at \(time)") }
        return all
    }

    // MARK: Where a tap goes. Never an answer, only a place in the app.

    /// What needs the person: all of it when more than one waits. Of one project, the project. Of several Macs, the one
    /// where most waits; the app then names the others.
    var needsURL: URL? {
        guard let f = facts, f.needsYou > 0, let url = glance?.url else { return nil }
        if let project, let machineId, f.needsYou > 1 || f.request == nil { return CompanionSummary.route(machineId: machineId, projectId: project) }
        return SummaryRoute.adding(elsewhere, to: url)
    }
    func url(needs: Bool) -> URL {
        if needs, let needsURL { return needsURL }
        guard let id = busiest ?? machineId else { return URL(string: "superagent://summary")! }
        return CompanionSummary.route(machineId: id, projectId: project)
    }
    func url(project id: String, in p: SummaryPresentation) -> URL {
        let owner = p.machines.first { m in m.projects.contains { $0.id == id } }?.id ?? machineId ?? ""
        return CompanionSummary.route(machineId: owner, projectId: id.isEmpty ? nil : id)
    }
}
