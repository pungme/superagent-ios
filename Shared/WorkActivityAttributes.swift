import ActivityKit
import CryptoKit
import Foundation

/// No question, command, key name or project name can enter a Lock Screen activity, and an agent's title only
/// when the person turned titles on for the card (off at first).
///
/// The state comes from the app or, while the app is closed, from the Mac, and always sealed with
/// `key`, made here (`CardKeys`) and given to the Mac over the encrypted link. ActivityKit
/// pushes cannot be opened by an extension first, so Apple and the relay carry them: they see a time
/// and a blob, and what is not sealed says nothing on the card. Mirrors superagent-desktop companion/work-activity.ts.
struct WorkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The only field: a push without it still decodes, and the card then says "Open to check".
        var sealed: String?
        init(_ facts: WorkFacts, key: Data) { sealed = facts.seal(key) }
        func opened(with key: Data) -> WorkFacts? { sealed.flatMap { WorkFacts.open($0, key: key) } }
    }
    /// The one Mac this card is about, and the key its state opens with: what THIS PHONE keeps under `ready`, never
    /// what the card says. Empty when the phone does not know it: a card like that is nobody's, and it goes.
    var machineId: String { entry?.machineId ?? "" }
    var key: Data { entry?.key ?? Data() }
    var entry: CardKeys.Entry? { sample ?? ready.flatMap(CardKeys.find) }
    var startedAt: Date
    /// The name of the key in `CardKeys`, also for a card the app started. Whoever holds the start token (the relay
    /// and Apple see it) can start a card with any attributes, so nothing else may be taken from them.
    private(set) var ready: String?
    /// For previews and tests, in memory only: it is not written and not read.
    private var sample: CardKeys.Entry?

    private enum CodingKeys: String, CodingKey { case startedAt, ready }
    /// What cards up to 1.0.20 carried, and what a forged push would.
    private enum Foreign: String, CodingKey { case machineId, key }

    init(ready: String, startedAt: Date) { (self.ready, self.startedAt) = (ready, startedAt) }
    /// A sample. ActivityKit gets a card without a key from it.
    init(machineId: String, key: Data, startedAt: Date) {
        (sample, self.startedAt) = (.init(id: "sample", machineId: machineId, key: key), startedAt)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        // One that brings a key or a Mac along is not ours, whatever else it names.
        let foreign = try !decoder.container(keyedBy: Foreign.self).allKeys.isEmpty
        ready = foreign ? nil : try? c.decode(String.self, forKey: .ready)
    }

    static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
}

/// The keys of the cards, one for each Mac, made here: for those the app starts and those the Mac starts while it is closed. In the app group and not in
/// the Keychain, because the card is drawn by the widget extension, and iOS is reported to keep the Keychain from it then.
enum CardKeys {
    struct Entry: Codable, Equatable, Sendable {
        var id: String
        var machineId: String
        var key: Data
    }
    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.pungme.superagent.ios")?
            .appendingPathComponent("card-keys-v1.json")
    }
    /// Nil: it cannot be read now (the phone was not unlocked since it started), which is not the same as empty.
    private static func load() -> [Entry]? {
        guard let url else { return nil }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
    static func save(_ all: [Entry]) -> Bool {
        guard var url else { return false }
        guard !all.isEmpty else { return (try? FileManager.default.removeItem(at: url)) != nil }
        guard let data = try? JSONEncoder().encode(all),
              (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return false }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return true
    }
    static var readable: Bool { load() != nil }
    static func find(_ id: String) -> Entry? { load()?.first { $0.id == id } }
    /// The same one until it is forgotten: a start that is on its way must still find it. Only the app calls this.
    static func entry(for machineId: String) -> Entry? {
        guard let all = load() else { return nil }
        if let known = all.first(where: { $0.machineId == machineId }) { return known }
        let new = Entry(id: UUID().uuidString, machineId: machineId, key: WorkActivityAttributes.newKey())
        return save(all + [new]) ? new : nil
    }
    static func forget(machineId: String) {
        guard let all = load(), all.contains(where: { $0.machineId == machineId }) else { return }
        _ = save(all.filter { $0.machineId != machineId })
    }
    static func forgetAll() { if load()?.isEmpty == false { _ = save([]) } }
}

/// What the Mac counted, and how long its word is good. Times in ms since 1970, as the Mac writes them.
struct WorkFacts: Codable, Hashable, Sendable {
    var needsYou: Int
    var working: Int
    var ready: Int
    var at: Double
    /// After this nothing may be called "working" without news.
    var until: Double
    var since: Double?
    var finishedAt: Double?
    var away: Bool?
    var done: Int?
    var total: Int?
    var chat: String?
    var request: String?
    /// The summary for the taller card. An older Mac does not send it: the card is then the small one.
    var more: More?
    /// Only when nothing runs and nobody asks. An older Mac does not send it: the card says "Finished" as before.
    var rest: Rest?
    /// The computer itself, as of `at`. It is there only while the Mac will speak again. An older Mac does not send it.
    var mac: Mac?
    /// Both numbers by project, by id only: the phone has the pictures and names itself. An older Mac does not send it.
    var by: ByProject?

    struct ByProject: Codable, Hashable, Sendable {
        struct Project: Codable, Hashable, Sendable {
            /// Empty: chats outside any project.
            var id: String
            /// At work, and waiting for the person.
            var n: Int
            var q: Int
            /// Steps done of all, of its agents that keep a task list. Missing: none does, or an older Mac.
            var d: Int?
            var t: Int?
            /// Percent of the whole Mac its processes use, as of `at`. Missing: not known, or an older Mac.
            var c: Double?
            var steps: (done: Int, total: Int)? { d.flatMap { d in t.map { (d, $0) } } }
        }
        var list: [Project]
        /// How many more there are.
        var more: Int
        /// This Mac has the list of every session that a tap opens. Newer Macs.
        var tap: Bool?

        static let most = 9_999
        /// What can be true: no count below zero, each project once (its first), nothing so large that adding it up fails.
        var checked: ByProject {
            var seen = Set<String>()
            let real = list.filter { $0.n >= 0 && $0.q >= 0 && seen.insert($0.id).inserted }
                .map { p in
                    var one = Project(id: p.id, n: min(p.n, Self.most), q: min(p.q, Self.most), c: WorkFacts.percent(p.c))
                    if let s = p.steps, s.total > 0, s.done >= 0, s.done <= s.total { (one.d, one.t) = (min(s.done, Self.most), min(s.total, Self.most)) }
                    return one
                }
            return .init(list: real, more: min(max(0, more), Self.most), tap: tap)
        }
    }

    struct Mac: Codable, Hashable, Sendable {
        /// Missing: this Mac has none, or did not read it lately.
        var battery: Battery?
        /// How busy it is, all cores together, in percent: the half minute before `at`. Only while something runs; an
        /// older Mac does not send it.
        var cpu: Int?
    }
    struct Battery: Codable, Hashable, Sendable {
        var percent: Int
        var pluggedIn: Bool
        /// The work may soon stop. The Mac pushes at the same number (LOW_BATTERY in work-activity.ts).
        var low: Bool { percent <= 20 && !pluggedIn }
    }
    struct Rest: Codable, Hashable, Sendable {
        /// Agents that wait for something other than the person.
        var waits: Int
        /// Every one of them waits for CI or a review.
        var checks: Bool?
        /// Since when it is finished. Missing: stopped, failed, left open, or nobody saw it end.
        var finished: Double?
    }
    struct More: Codable, Hashable, Sendable {
        var projects: Int
        var questions: Int?
        var permissions: Int?
        /// Accounts to sign in to again. Then the two above are missing. Newer Macs.
        var signIns: Int?
        var asked: Double?
        var longest: Double?
        var last: Double?
        /// Who finished since `from`, each once. Newer Macs.
        var finished: Finished?
        var rows: [Row]?
    }
    struct Finished: Codable, Hashable, Sendable {
        var n: Int
        var from: Double
    }
    struct Row: Codable, Hashable, Sendable {
        /// Not an enum: a word a later Mac adds must not make the whole card unreadable.
        var title: String
        var state: String
        var at: Double?
        var done: Int?
        var total: Int?
        /// As a project's.
        var c: Double?
    }
    /// The same without anybody's title.
    var untitled: WorkFacts { var f = self; f.more?.rows = nil; return f }
    /// For a card nobody renews: nothing about the computer as it is now.
    var withoutComputer: WorkFacts {
        var f = self
        f.mac = nil
        if let by { f.by?.list = by.list.map { var p = $0; p.c = nil; return p } }
        if let rows = more?.rows { f.more?.rows = rows.map { var r = $0; r.c = nil; return r } }
        return f
    }
    static func percent(_ c: Double?) -> Double? { c.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil } }
    /// "12%", and "<1%" for what is little but not nothing.
    static func percentWords(_ c: Double) -> String { c > 0 && c < 0.95 ? "<1%" : "\(Int(c.rounded()))%" }
    /// The same for VoiceOver.
    static func percentSpoken(_ c: Double) -> String { c > 0 && c < 0.95 ? "less than 1 percent" : "\(Int(c.rounded())) percent" }

    var idle: Bool { needsYou == 0 && working == 0 }

    private static let aad = Data("sa-activity".utf8)

    func seal(_ key: Data) -> String? {
        guard key.count == 32, let plain = try? JSONEncoder().encode(self) else { return nil }
        return try? AES.GCM.seal(plain, using: SymmetricKey(data: key), authenticating: Self.aad).combined?.base64EncodedString()
    }
    static func open(_ blob: String, key: Data) -> WorkFacts? {
        guard key.count == 32, let data = Data(base64Encoded: blob),
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
        else { return nil }
        return try? JSONDecoder().decode(WorkFacts.self, from: plain)
    }
}

/// "Show agent titles in the Live Activity", where the card itself reads it: a push from the Mac is drawn without
/// the app, so off holds here too, whatever the push carries. Only the app writes it; missing means off.
enum CardTitles {
    static let key = "widgets.cardShowsTitles"
    static var defaults: UserDefaults? { UserDefaults(suiteName: CompanionSummaryStore.group) }
    static var shown: Bool {
        get { defaults?.bool(forKey: key) ?? false }
        set { defaults?.set(newValue, forKey: key) }
    }
}

/// "Show projects in the Live Activity": the same for the icons and names of projects. Missing means on.
enum CardProjects {
    static let key = "widgets.cardHidesProjects"
    static var shown: Bool {
        get { !(CardTitles.defaults?.bool(forKey: key) ?? false) }
        set { CardTitles.defaults?.set(!newValue, forKey: key) }
    }
}

/// The card in words, in the order a glance asks: does anything need me, if not is it still getting on, and is the Mac
/// there at all. One headline, one line under it, one quiet line. One place for the Lock Screen and every Island size.
struct WorkGlance: Equatable {
    enum Phase: Equatable { case working, needsYou, finished, quiet, offline, lastSeen }
    var phase: Phase
    var headline: String
    /// The headline where the whole one has no room: the same number, without its parts.
    var short: String?
    var note: String
    /// What stays whole beside a note that is cut off: an agent's title gives way, the time never does.
    var tail: String?
    /// Small, at the foot.
    var quiet: String?
    /// The same with less room; nil: it goes rather than lose what it means.
    var quietShort: String?
    /// How busy the Mac was at `asOf`, in percent; the card says when. Never older than `cpuGood` when the card is drawn.
    var cpu: Int?
    /// The Mac's battery in percent, only when it runs low without the charger.
    var low: Int?
    /// The Mac's battery as of `asOf`.
    var battery: WorkFacts.Battery?
    /// The Mac spoke at `asOf` and will again. Otherwise nothing is said of it here.
    var online = false
    /// "10 agents working", also where somebody waits for the person.
    var running: String?
    var runningShort: String?
    /// The projects with a picture each, at most four places: `others` more are in the last one.
    var projects: [WorkFacts.ByProject.Project] = []
    var others = 0
    /// The same as rows, each Conductor with what it has under way: all the Mac named. The card shows as many as fit.
    var conductors: [WorkFacts.ByProject.Project] = []
    var places = 0
    /// The sessions at work, by title, only with titles on.
    var sessions: [WorkFacts.Row] = []
    /// The list of every session, for a Mac that has it.
    var list: URL?
    /// The one agent's "3 of 7 steps".
    var steps: String?
    /// An agent's title is on the card.
    var titled = false
    /// Compact Island: one number (who needs the person, otherwise who works), or the state in a word.
    var word: String
    /// "10:14", when the Mac said so, for states that are true now. For VoiceOver.
    var asOf: String?
    var url: URL

    /// iOS draws a card anew only for news and once when its word ends (that is for "Offline"), so nothing can take the
    /// number off a card that hears nothing more: between the two its time stands beside it.
    static let cpuGood: TimeInterval = 300

    /// The numbers are old: nothing is claimed about now.
    var old: Bool { phase == .offline || phase == .lastSeen }
    var spoken: String {
        ["Superagent", headline, [note, tail].compactMap(\.self).joined(separator: " "), quiet, online ? "Mac online" : nil,
         low.map { "Mac battery low, \($0) percent" } ?? battery.map { "Mac battery \($0.percent) percent\($0.pluggedIn ? ", charging" : "")" },
         cpu.map { "Mac CPU \($0) percent" }, asOf.map { "as of \($0)" }].compactMap(\.self).joined(separator: ", ")
    }

    init(_ state: WorkActivityAttributes.ContentState, _ card: WorkActivityAttributes, stale: Bool, now: Date = Date(),
         titles: Bool = CardTitles.shown, projects: Bool = CardProjects.shown) {
        let facts = state.opened(with: card.key)
        self.init(titles ? facts : facts?.untitled, machineId: card.machineId, stale: stale, now: now, projects: projects)
    }

    init(_ facts: WorkFacts?, machineId: String, stale: Bool, now: Date, projects shown: Bool = true) {
        func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }
        /// With the day when it was not today.
        func time(_ ms: Double) -> String {
            let d = date(ms), day = Calendar.current.isDate(d, inSameDayAs: now) ? "" : d.formatted(.dateTime.weekday(.abbreviated)) + " "
            return day + d.formatted(date: .omitted, time: .shortened)
        }
        var link = URLComponents()
        link.scheme = "superagent"
        link.host = "summary"
        link.queryItems = [.init(name: "machine", value: machineId)]
        if let chat = facts?.chat {
            link.queryItems?.append(.init(name: "chat", value: chat))
            if let request = facts?.request { link.queryItems?.append(.init(name: "request", value: request)) }
        }
        // More than one waits: a tap opens all of them, as many as the card says.
        if let n = facts?.needsYou, n > 1 { link.queryItems?.append(.init(name: "open", value: "needs")) }
        url = link.url!

        guard let f = facts else {
            (phase, headline, note, word) = (.lastSeen, "Open to check", "No news from your Mac", "Check")
            return
        }
        let needs = Needs(f)
        let ended = stale || now >= date(f.until)
        // It said that it goes, or it was going to speak again and did not. An older Mac makes no such promise and a card
        // that is over hears nothing more: of those only the time of the last news is known.
        if f.away == true || ended {
            if f.away == true || f.mac != nil {
                (phase, headline, note, word) = (.offline, "Mac offline", "Last seen \(time(f.at))", "Offline")
            } else {
                (phase, headline, note, word) = (.lastSeen, "Last seen \(time(f.at))", "Open for the latest", date(f.at).formatted(date: .omitted, time: .shortened))
            }
            // In the past tense. How many worked then says nothing any more.
            if f.needsYou > 0 { (quiet, quietShort) = ("\(needs.were) waiting for you", "\(f.needsYou) \(f.needsYou == 1 ? "was" : "were") waiting for you") }
            return
        }
        asOf = time(f.at)
        cpu = now.timeIntervalSince(date(f.at)) > Self.cpuGood ? nil : f.mac?.cpu.map { min(100, max(0, $0)) }
        battery = f.mac?.battery
        online = f.mac != nil
        low = f.mac?.battery.flatMap { $0.low ? $0.percent : nil }
        if f.working > 0 { (running, runningShort) = ("\(Self.agents(f.working)) working", "\(f.working) working") }
        let fresh = cpu != nil
        if shown, let by = f.by?.checked {
            let places = by.list.count + by.more
            projects = places > 4 ? Array(by.list.prefix(3)) : by.list
            others = places - projects.count
            self.places = places
            conductors = by.list.map { var p = $0; if !fresh { p.c = nil }; return p }
            if by.tap == true { list = Self.list(machineId) }
        } else if f.by?.tap == true { list = Self.list(machineId) }
        if f.working > 1 {
            sessions = (f.more?.rows ?? []).filter { $0.state == "work" }.map { r in
                var r = r
                r.c = !fresh ? nil : WorkFacts.percent(r.c)
                if let d = r.done, let t = r.total, t > 0, d >= 0, d <= t {} else { (r.done, r.total) = (nil, nil) }
                return r
            }
        }
        // Nobody waits and several work: a tap shows all of them. What waits keeps its own way.
        if f.needsYou == 0, f.working > 1, let list { url = list }
        let asks = f.more?.rows?.first { $0.state == "ask" }, works = f.more?.rows?.first { $0.state == "work" }
        let done = f.more?.finished.flatMap { $0.n > 0 ? $0 : nil }
        if f.needsYou > 0 {
            (phase, headline, word) = (.needsYou, needs.headline, "\(f.needsYou)")
            short = needs.short == headline ? nil : needs.short
            if let asks {
                (note, tail, titled) = (asks.title, asks.at.map { "since \(time($0))" }, true)
            } else if needs.known, let asked = f.more?.asked {
                note = "\(f.needsYou == 1 ? "Waiting" : "Oldest waiting") since \(time(asked))"
            } else { note = "Open to answer" }
            if f.working > 0 { (quiet, quietShort) = ("\(Self.agents(f.working)) working", "\(f.working) working") }
        } else if f.working > 0 {
            (phase, headline, note, word) = (.working, "\(Self.agents(f.working)) working", "Nothing needs you", "\(f.working)")
            if f.working == 1, let works {
                (quiet, titled) = (works.title, true)
            } else if f.working == 1, let done = f.done, let total = f.total, total > 0 {
                (quiet, quietShort) = ("\(done) of \(total) steps done", "\(done) of \(total) steps")
                if projects.count + others == 1 { steps = quietShort }
            } else if let done {
                // Nobody may have watched for a whole hour yet: then the time it began is said.
                quiet = "\(done.n) finished " + (f.at - done.from >= 3_540_000 ? "in the last hour" : "since \(time(done.from))")
            }
        } else if let rest = f.rest, rest.waits > 0 || rest.finished == nil {
            // Not called done: somebody still waits, or the last work was not seen to finish.
            (phase, headline, note, word) = (.quiet, "Nothing running", "Nothing needs you", "Idle")
            if rest.waits > 0 {
                (quiet, quietShort) = (rest.checks == true ? "\(rest.waits) waiting for CI or a review" : "\(rest.waits) waiting, not for you", "\(rest.waits) waiting")
            }
        } else {
            let end = time(f.rest?.finished ?? f.finishedAt ?? f.at)
            (phase, headline, note, word) = (.finished, "All done", "Finished at \(end)", "Done")
            if let done, done.n == 1 { note = "1 finished at \(end)" }
            else if let done { (note, quiet) = ("\(done.n) finished since \(time(done.from))", "The last one at \(end)") }
        }
    }

    /// Every session, and where in it: at one project.
    static func list(_ machineId: String, project: String? = nil) -> URL {
        CompanionSummary.route(machineId: machineId, projectId: project).appending(queryItems: [.init(name: "open", value: "sessions")])
    }
    private static func agents(_ n: Int) -> String { n == 1 ? "1 agent" : "\(n) agents" }

    /// What needs the person, in words. The parts only when they add up to the number a tap opens.
    private struct Needs {
        var headline = "", were = "", short = ""
        var known = false
        init(_ f: WorkFacts) {
            // As the project counts (`ByProject.checked`): nothing so large that adding it up fails.
            func real(_ n: Int?) -> Int { min(max(0, n ?? 0), WorkFacts.ByProject.most) }
            let n = f.needsYou, q = real(f.more?.questions), a = real(f.more?.permissions), s = real(f.more?.signIns)
            func some(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
            let whole = "\(n) waiting for you"
            let parts = [(q, "question"), (a, "approval"), (s, "sign-in")].filter { $0.0 > 0 }.map { some($0.0, $0.1) }
            // With a sign-in among others the Mac leaves the parts out, but it still knows since when.
            known = q + a + s == n || s > 0
            let words = q + a + s == n ? parts : []
            headline = switch words.count { case 0: whole; case 1: words[0] + " for you"; default: words.joined(separator: ", ") }
            short = words.count == 1 ? words[0] : whole
            were = "\(words.isEmpty ? "\(n)" : words.joined(separator: ", ")) \(n == 1 ? "was" : "were")"
        }
    }
}
