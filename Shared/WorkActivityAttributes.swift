import ActivityKit
import CryptoKit
import Foundation

/// No title, question, command, key name or project name can enter a Lock Screen activity.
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

/// The card in words: is Superagent still working? One place for the Lock Screen and every Island size.
struct WorkGlance: Equatable {
    enum Phase: Equatable { case working, needsYou, finished, away, lastSeen }
    /// A number with its word, on the card's right: "4 to check". What the headline does not already say.
    struct Figure: Equatable {
        var value: String
        var label: String
        var text: String { "\(value) \(label)" }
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

    /// The figures as words, where there is no room for them on the right.
    var detail: String { figures.map(\.text).joined(separator: " · ") }
    /// The numbers are old: they are drawn quietly and in the past tense.
    var old: Bool { phase == .away || phase == .lastSeen }
    /// For VoiceOver. The running clock as its start: it stays true, and is not read out every second.
    var spoken: String {
        let since = timer.map { "since \($0.lowerBound.formatted(date: .omitted, time: .shortened))" }
        return (["Superagent", headline, since, note] + figures.map(\.text) + [asOf.map { "as of \($0)" }]).compactMap { $0 }.joined(separator: ", ")
    }

    init(_ state: WorkActivityAttributes.ContentState, _ card: WorkActivityAttributes, stale: Bool, now: Date = Date()) {
        self.init(state.opened(with: card.key), machineId: card.machineId, stale: stale, now: now)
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
        if f.away == true {
            (phase, headline, note, word) = (.away, "Mac away", "Last seen \(clock(f.at))", "Away")
            figures = then
        } else if stale || now >= date(f.until) {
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
        } else {
            (phase, headline, word) = (.finished, "Finished \(clock(f.finishedAt ?? f.at))", "Done")
            note = f.ready > 0 ? "Open to check" : "Nothing is running"
            figures = ready
            asOf = clock(f.at)
        }
    }
}
