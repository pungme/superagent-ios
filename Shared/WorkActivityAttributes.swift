import ActivityKit
import CryptoKit
import Foundation

/// No title, question, command, key name or project name can enter a Lock Screen activity.
///
/// The state comes from the app or, while the app is closed, from the Mac, and always sealed with
/// `key`, made here for this one activity and given to the Mac over the encrypted link. ActivityKit
/// pushes cannot be opened by an extension first, so Apple and the relay carry them: they see a time
/// and a blob, and what is not sealed says nothing on the card. Mirrors superagent-desktop companion/work-activity.ts.
struct WorkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The only field: a push without it still decodes, and the card then says "Open to check".
        var sealed: String?
        init(_ facts: WorkFacts, key: Data) { sealed = facts.seal(key) }
        func opened(with key: Data) -> WorkFacts? { sealed.flatMap { WorkFacts.open($0, key: key) } }
    }
    /// The one Mac this card is about.
    var machineId: String
    var key: Data
    var startedAt: Date

    static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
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
    var phase: Phase
    var headline: String
    var detail: String
    /// Compact Island: how many, and the state in a word.
    var count: String?
    var word: String
    var symbol: String
    /// Runs by itself, so it ends where the Mac's word ends: nothing keeps moving on old facts.
    var timer: ClosedRange<Date>?
    /// "As of 10:14", for states that are true now.
    var asOf: String?
    var url: URL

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
            (phase, headline, detail, word, symbol) = (.lastSeen, "Open to check", "No news from your Mac", "Check", "clock.arrow.circlepath")
            return
        }
        let ready = f.ready > 0 ? "\(f.ready) ready to check" : nil
        // What it did when last heard of, in the past tense.
        let then = f.needsYou > 0 ? "\(f.needsYou) needed you" : f.working > 0 ? "\(f.working) \(f.working == 1 ? "was" : "were") working" : "All finished"
        if f.away == true {
            (phase, headline, detail, word, symbol) = (.away, "Mac away", "Last seen \(clock(f.at)) · \(then)", "Away", "moon.zzz.fill")
        } else if stale || now >= date(f.until) {
            (phase, headline, detail, word, symbol) = (.lastSeen, "Last seen \(clock(f.at))", "\(then) · Open to check", clock(f.at), "clock.arrow.circlepath")
        } else if f.needsYou > 0 {
            (phase, headline, word, symbol) = (.needsYou, "\(agents(f.needsYou)) \(f.needsYou == 1 ? "needs" : "need") you", "Needs you", "hand.raised.fill")
            detail = f.working > 0 ? "\(f.working) still working" : ready ?? "Nothing else is running"
            count = "\(f.needsYou)"
            asOf = "As of \(clock(f.at))"
        } else if f.working > 0 {
            (phase, headline, word, symbol) = (.working, "Still working", "Working", "gearshape.2.fill")
            let steps = f.done.flatMap { d in f.total.map { "\(d) of \($0) steps" } }
            detail = [agents(f.working), steps ?? ready].compactMap { $0 }.joined(separator: " · ")
            count = "\(f.working)"
            asOf = "As of \(clock(f.at))"
            if let since = f.since, since < f.until { timer = date(since)...date(f.until) }
        } else {
            (phase, headline, word, symbol) = (.finished, "Finished \(clock(f.finishedAt ?? f.at))", "Done", "checkmark.circle.fill")
            detail = ready ?? "Nothing is running"
            asOf = "As of \(clock(f.at))"
        }
    }
}
