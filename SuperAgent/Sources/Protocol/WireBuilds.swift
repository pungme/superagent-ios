import Foundation

// The Builds page: the answers of `builds.*` (desktop shared/builds.ts decides what is in it, and which project has one).

struct WireBuildsProjects: Codable, Hashable, Sendable {
    var ids: [String]
    /// The Mac is looking at projects it never looked at: ask again in a while.
    var looking: Bool
}

struct WireBuildsAnswer: Codable, Hashable, Sendable {
    var page: WireBuildsPage?
}

struct WireBuildsPage: Codable, Hashable, Sendable {
    var repos: [WireRepoBuilds]
    var at: Double
    /// GitHub answered the last look; `checkedAt` is the last time it did.
    var checked: Bool
    var checkedAt: Double?
}

struct WireBuild: Codable, Hashable, Sendable, Identifiable {
    var id: String
    /// "stable" | "beta" | "testflight" | "release"
    var channel: String
    var title: String
    var note: String?
    /// "out" | "built" | "said" | "failed"
    var state: String
    var at: Double
    var sha: String
    var url: String?
    /// Of a failed one: the step it stopped at.
    var step: String?

    var channelWord: String {
        switch channel { case "stable": "Stable"; case "beta": "Beta"; case "testflight": "TestFlight"; default: "Latest" }
    }
    /// "Built" only means it was built: whether testers have it, nobody told us.
    var stateWord: String {
        switch state { case "failed": "Failed"; case "built": "Built"; case "said": "Release commit"; default: "Released" }
    }
    var link: URL? { BuildWords.link(url) }
}

struct WireRepoBuilds: Codable, Hashable, Sendable, Identifiable {
    struct Change: Codable, Hashable, Sendable, Identifiable {
        var sha: String
        var title: String
        var at: Double
        var id: String { sha }
    }
    struct Step: Codable, Hashable, Sendable {
        var name: String
        /// "done" | "now" | "next" | "failed"
        var state: String
    }
    struct Running: Codable, Hashable, Sendable {
        var title: String
        var startedAt: Double
        var url: String?
        var usualMs: Double?
        var steps: [Step]
        var changes: Int
        /// Published already, while the rest of it goes on.
        var out: Bool?
        /// Asked for, not started.
        var queued: Bool?
    }
    var repo: String
    var label: String
    var out: [WireBuild]
    var running: Running?
    var failed: WireBuild?
    var waiting: [Change]
    var waitingTotal: Int
    var past: [WireBuild]
    var id: String { repo }

    /// Nothing is said to be complete on a page GitHub did not answer whole (`WireBuildsPage.checked`).
    func waitingWord(checked: Bool) -> String {
        if !checked {
            return waitingTotal > 0 ? "\(waitingTotal) \(waitingTotal == 1 ? "change" : "changes") not in a build, as far as is known"
                : "Not known whether changes are waiting"
        }
        if waitingTotal > 0 { return "\(waitingTotal) \(waitingTotal == 1 ? "change" : "changes") not in a build yet" }
        if running != nil { return "Nothing else is waiting" }
        return out.isEmpty ? "Nothing is waiting" : "Everything is in the last build"
    }
    /// What came before the ones shown on top.
    var earlier: [WireBuild] {
        var shown = Set(out.map(\.id))
        if let failed { shown.insert(failed.id) }
        return past.filter { !shown.contains($0.id) }
    }
}

/// The Mac's own words for times (shared/builds.ts `dayWord`, `leftWord`), and which links open (`buildLink`).
enum BuildWords {
    static func link(_ s: String?) -> URL? {
        guard let s, let u = URL(string: s), u.scheme == "https", u.user == nil, u.password == nil, u.port == nil,
              ["github.com", "appstoreconnect.apple.com"].contains(u.host()) else { return nil }
        return u
    }

    static func day(_ ms: Double, now: Date = Date(), calendar: Calendar = .current) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let c = calendar.dateComponents([.year, .hour, .minute], from: d)
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today \(time)" }
        if days == 1 { return "yesterday \(time)" }
        let day = d.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB")))
        return c.year == calendar.component(.year, from: now) ? day : "\(day) \(c.year ?? 0)"
    }

    static func left(_ r: WireRepoBuilds.Running, now: Date = Date()) -> String {
        if r.queued == true { return "waiting to start" }
        let ran = max(0, now.timeIntervalSince1970 * 1000 - r.startedAt)
        guard let usual = r.usualMs, usual > 0 else {
            let m = Int(ran / 60_000)
            return m < 1 ? "just started" : "running for \(m) min"
        }
        let left = Int(((usual - ran) / 60_000).rounded())
        if left >= 1 { return "about \(left) min left" }
        return ran < usual * 1.15 ? "almost done" : "taking longer than usual"
    }
}
