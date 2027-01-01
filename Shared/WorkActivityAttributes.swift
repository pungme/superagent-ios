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
        var asked: Double?
        var longest: Double?
        var last: Double?
        var rows: [Row]?
    }
    struct Row: Codable, Hashable, Sendable {
        /// Not an enum: a word a later Mac adds must not make the whole card unreadable.
        var title: String
        var state: String
        var at: Double?
        var done: Int?
        var total: Int?
    }
    /// The same without anybody's title.
    var untitled: WorkFacts { var f = self; f.more?.rows = nil; return f }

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

/// The card in words: is Superagent still working? One place for the Lock Screen and every Island size.
struct WorkGlance: Equatable {
    enum Phase: Equatable { case working, needsYou, finished, quiet, offline, lastSeen }
    /// A number with its word, on the card's right: "4 to check". What the headline does not already say.
    struct Figure: Equatable {
        var value: String
        var label: String
        var text: String { "\(value) \(label)" }
    }
    /// A line of the summary: a state's dot, words, and a time or steps at the end.
    struct Line: Equatable {
        var state: Phase
        var text: String
        var value: String
        /// The value where the whole one leaves no room for the text.
        var short: String?
        var title = false
    }
    /// The agents as small tiles, like the Conductor's row in the app: who asks, who works, what is to check.
    struct Strip: Equatable {
        var asks = 0, working = 0, ready = 0
        var total: Int { asks + working + ready }
    }
    /// The computer: is it on, how old is that news, and its battery.
    struct Computer: Equatable {
        /// When it last spoke. Nil: it is not heard from any more, and the battery is the one of then.
        var heard: Date?
        var battery: WorkFacts.Battery?
        /// Never with old news: what it was says nothing about now.
        var cpu: Int?
        var low: Bool { heard != nil && battery?.low == true }
        var spoken: String {
            let level = battery.map { "battery \($0.percent) percent\($0.pluggedIn ? ", on the charger" : $0.low ? ", low, not charging" : "")" }
            guard let heard else { return level.map { "when last seen \($0)" } ?? "" }
            return ["Mac online at \(heard.formatted(date: .omitted, time: .shortened))", cpu.map { "Mac CPU \($0) percent" }, level].compactMap(\.self).joined(separator: ", ")
        }
    }
    var phase: Phase
    var headline: String
    /// The quiet line under it; nil while the running clock says enough.
    var note: String?
    var figures: [Figure] = []
    /// Compact Island: the state in a word or number.
    var word: String
    /// Runs by itself, so it ends where the Mac's word ends: nothing keeps moving on old facts.
    var timer: ClosedRange<Date>?
    /// "10:14", for states that are true now.
    var asOf: String?
    var url: URL
    /// The taller part. Empty with an older Mac, when nothing runs, and for old news.
    var lines: [Line] = []
    var strip: Strip?
    /// The steps of the only agent at work, 0...1.
    var progress: Double?
    /// Nil with an older Mac, for a card that is over, and for a Mac with no battery that is not heard from.
    var computer: Computer?

    /// The figures as words, where there is no room for them on the right.
    var detail: String { figures.map(\.text).joined(separator: " · ") }
    /// Agents at work or waiting that `shown` lines do not name, with titles on: "10 not listed".
    func unnamed(_ shown: Int) -> Int {
        guard let strip, lines.contains(where: \.title) else { return 0 }
        return max(0, strip.asks + strip.working - lines.prefix(shown).filter { $0.state != .finished }.count)
    }
    /// The numbers are old: they are drawn quietly and in the past tense.
    var old: Bool { phase == .offline || phase == .lastSeen }
    /// For VoiceOver. The running clock as its start: it stays true, and is not read out every second.
    var spoken: String {
        let since = timer.map { "since \($0.lowerBound.formatted(date: .omitted, time: .shortened))" }
        return (["Superagent", headline, since, note] + figures.map(\.text) + lines.map { $0.value.isEmpty ? $0.text : "\($0.text) \($0.value)" } + [asOf.map { "as of \($0)" }, computer?.spoken])
            .compactMap { $0 }.joined(separator: ", ")
    }

    init(_ state: WorkActivityAttributes.ContentState, _ card: WorkActivityAttributes, stale: Bool, now: Date = Date(),
         titles: Bool = CardTitles.shown) {
        let facts = state.opened(with: card.key)
        self.init(titles ? facts : facts?.untitled, machineId: card.machineId, stale: stale, now: now)
    }

    init(_ facts: WorkFacts?, machineId: String, stale: Bool, now: Date) {
        func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }
        func clock(_ ms: Double) -> String { date(ms).formatted(date: .omitted, time: .shortened) }
        func agents(_ n: Int) -> String { n == 1 ? "1 agent" : "\(n) agents" }
        var link = URLComponents()
        link.scheme = "superagent"
        link.host = "summary"
        link.queryItems = [.init(name: "machine", value: machineId)]
        if let chat = facts?.chat {
            link.queryItems?.append(.init(name: "chat", value: chat))
            if let request = facts?.request { link.queryItems?.append(.init(name: "request", value: request)) }
        }
        url = link.url!

        guard let f = facts else {
            (phase, headline, note, word) = (.lastSeen, "Open to check", "No news from your Mac", "Check")
            return
        }
        // The app's own word for it, in the sidebar and the Conductor's counts.
        let ready: [Figure] = f.ready > 0 ? [.init(value: "\(f.ready)", label: "to check")] : []
        // What it did when last heard of, in the past tense.
        let then: [Figure] = f.needsYou > 0 ? [.init(value: "\(f.needsYou)", label: "needed you")]
            : f.working > 0 ? [.init(value: "\(f.working)", label: f.working == 1 ? "was working" : "were working")] : []
        let ended = stale || now >= date(f.until)
        // It said that it goes, or it was going to speak again and did not. An older Mac makes no such promise and a card
        // that is over hears nothing more: of those only the time of the last news is known.
        if f.away == true || (ended && f.mac != nil) {
            (phase, headline, note, word) = (.offline, "Mac offline", "Last seen \(clock(f.at))", "Offline")
            figures = then
        } else if ended {
            (phase, headline, note, word) = (.lastSeen, "Last seen \(clock(f.at))", "Open for the latest", clock(f.at))
            figures = then
        } else if f.needsYou > 0 {
            (phase, headline, note, word) = (.needsYou, "\(agents(f.needsYou)) \(f.needsYou == 1 ? "needs" : "need") you", "Open to answer", "Needs you")
            figures = (f.working > 0 ? [.init(value: "\(f.working)", label: "working")] : []) + ready
            asOf = clock(f.at)
        } else if f.working > 0 {
            (phase, headline, word) = (.working, "\(agents(f.working)) working", "\(f.working)")
            if let done = f.done, let total = f.total { figures = [.init(value: "\(done)/\(total)", label: "steps")] }
            figures += ready
            asOf = clock(f.at)
            if let since = f.since, since < f.until { timer = date(since)...date(f.until) }
        } else if let rest = f.rest, rest.waits > 0 || rest.finished == nil {
            // Not called finished: somebody still waits, or the last work was not seen to finish.
            (phase, headline, word) = (.quiet, "Nothing running", rest.waits > 0 ? "\(rest.waits) waiting" : "Idle")
            if rest.waits > 0 {
                figures = [.init(value: "\(rest.waits)", label: "waiting")]
                if rest.checks == true { lines = [.init(state: .quiet, text: "Waiting for CI or a review", value: "")] }
            }
            figures += ready
            note = rest.waits == 0 && f.ready > 0 ? "Open to check" : nil
            asOf = clock(f.at)
        } else {
            (phase, headline, word) = (.finished, "Finished \(clock(f.rest?.finished ?? f.finishedAt ?? f.at))", "Done")
            note = f.ready > 0 ? "Open to check" : "Nothing is running"
            figures = ready
            asOf = clock(f.at)
        }
        if let mac = f.mac {
            if !old {
                // It says how old the news is, and counts on by itself: the same time twice would be one too many.
                computer = .init(heard: min(date(f.at), now), battery: mac.battery, cpu: mac.cpu.map { min(100, max(0, $0)) })
                asOf = nil
            } else if mac.battery != nil { computer = .init(battery: mac.battery) }
        }
        if !old, let more = f.more { tell(f, more, now: now) }
    }

    /// The summary. Only what the top does not say already, and only what is true now.
    private mutating func tell(_ f: WorkFacts, _ more: WorkFacts.More, now: Date) {
        func time(_ ms: Double) -> String {
            let d = Date(timeIntervalSince1970: ms / 1000)
            let day = Calendar.current.isDate(d, inSameDayAs: now) ? "" : d.formatted(.dateTime.weekday(.abbreviated)) + " "
            return day + d.formatted(date: .omitted, time: .shortened)
        }
        if phase != .finished, phase != .quiet {
            if f.working == 1, f.needsYou == 0, let done = f.done, let total = f.total, total > 0 {
                progress = min(1, max(0, Double(done) / Double(total)))
            } else if f.needsYou + f.working + f.ready > 1 {
                strip = .init(asks: f.needsYou, working: f.working, ready: f.ready)
            }
        }
        if let rows = more.rows {
            lines += rows.prefix(3 - lines.count).compactMap { r in
                let steps = r.done.flatMap { d in r.total.map { "\(d)/\($0) steps" } }
                switch r.state {
                case "ask": return Line(state: .needsYou, text: r.title, value: r.at.map { "since \(time($0))" } ?? "waits", title: true)
                case "work": return Line(state: .working, text: r.title, value: steps ?? r.at.map { "since \(time($0))" } ?? "working", title: true)
                case "done": return Line(state: .finished, text: r.title, value: r.at.map { "finished \(time($0))" } ?? "finished", title: true)
                default: return nil
                }
            }
            return
        }
        // A time the Mac does not know is left out, not guessed.
        if f.needsYou > 0 {
            let kinds = [(more.questions ?? 0, "question"), (more.permissions ?? 0, "permission")]
                .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            if !kinds.isEmpty || more.asked != nil {
                lines.append(.init(state: .needsYou, text: kinds.isEmpty ? "Waiting for you" : kinds.joined(separator: ", "),
                                   value: more.asked.map { "since \(time($0))" } ?? ""))
            }
        }
        // The clock at the top says it already when there is only that one.
        if f.working > 1 || (f.working == 1 && f.needsYou > 0), more.projects > 0 || more.longest != nil {
            let place = more.projects == 0 ? "At work" : more.projects == 1 ? "At work in 1 project" : "At work in \(more.projects) projects"
            let since = more.longest.map { "since \(time($0))" }
            lines.append(.init(state: .working, text: place, value: since.map { f.working == 1 ? $0 : "longest \($0)" } ?? "", short: since))
        }
        // "Finished 10:05" is the headline then.
        if phase != .finished, let last = more.last { lines.append(.init(state: .finished, text: "Last finished", value: time(last))) }
    }
}
