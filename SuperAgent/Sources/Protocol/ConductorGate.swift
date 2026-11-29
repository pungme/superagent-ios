import Foundation

/// A Superagent desktop version, "2.1.3-beta.78" or "2.2.0". A beta sorts below the release of the same number.
struct MacVersion: Equatable, Comparable, Sendable {
    var major: Int, minor: Int, patch: Int
    /// nil for a release.
    var beta: Int?

    init?(_ text: String) {
        let parts = text.split(separator: "-", maxSplits: 1).map(String.init)
        let nums = parts[0].split(separator: ".").compactMap { Int($0) }
        guard nums.count == 3 else { return nil }
        major = nums[0]; minor = nums[1]; patch = nums[2]
        beta = nil
        if parts.count == 2 {
            guard parts[1].hasPrefix("beta."), let n = Int(parts[1].dropFirst(5)) else { return nil }
            beta = n
        }
    }

    static func < (a: MacVersion, b: MacVersion) -> Bool {
        if (a.major, a.minor, a.patch) != (b.major, b.minor, b.patch) { return (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
        switch (a.beta, b.beta) {
        case (nil, _): return false          // a release is never below anything of its own number
        case (_?, nil): return true
        case let (x?, y?): return x < y
        }
    }
}

/// Everything that decides what the phone's sidebar says about the Conductor, in one place so each gate can be tested.
///
/// What a Mac can do, by the desktop build (from the desktop's git history):
/// - 2.1.3-beta.56: marks Main and its agents on the chat list (`conductor`, `ticket`, `closed`)
/// - beta.58: `conductor.get` / `conductor.routing`
/// - beta.74: `conductor.enable`, `.messages`, `.send`, `.session` — the phone can start and run one
/// - beta.76: `.memory`, `.merge`
/// - beta.79: says its level in `machine.conductor` (2 adds `.overview`, `.image` and a receipt's target; 3 the review chip)
/// A Mac before beta.79 says nothing, so its level is read from its version.
enum ConductorGate {
    /// The first 2.1.3 beta that can start a Conductor from the phone.
    static let startBeta = 74
    /// The first 2.1.3 beta that reports its own level.
    static let reportsBeta = 79
    static let topLevel = 3

    enum Source: Equatable, Sendable { case reported, inferred }
    struct Support: Equatable, Sendable {
        /// 0: cannot start or run one from the phone. 1: can (beta.74 to 78). 2 and 3: as the Mac says.
        var level: Int
        var source: Source
    }

    /// nil when the phone has never heard from this Mac (no welcome, nothing cached).
    static func support(_ machine: WireMachine?) -> Support? {
        guard let machine else { return nil }
        if let level = machine.conductor { return Support(level: level, source: .reported) }
        guard let v = MacVersion(machine.appVersion) else { return Support(level: 0, source: .inferred) }
        let floor = MacVersion("2.1.3-beta.\(startBeta)")!
        return Support(level: v >= floor ? 1 : 0, source: .inferred)
    }

    enum Entry: Equatable, Sendable {
        /// At least one project has a Conductor: its rows.
        case projects([WireConductorOverview])
        /// The Mac can, and none is started: offer to start one.
        case start
        /// The Mac is too old: say what to do. The string is the version it runs.
        case update(String)
        /// Not heard from the Mac yet.
        case waiting
    }

    /// Never nothing: a Mac with a Conductor lists it, one without gets an invitation, an old one gets the way out.
    static func entry(machine: WireMachine?, rows: [WireConductorOverview]) -> Entry {
        if !rows.isEmpty { return .projects(rows) }
        guard let s = support(machine) else { return .waiting }
        return s.level >= 1 ? .start : .update(machine?.appVersion ?? "")
    }

    /// The rows read from the chat list alone, for a Mac that cannot give an overview (or is not reachable now):
    /// one per Main, counting its open agents.
    static func rows(fromChats chats: [WireChat], names: [String: String]) -> [WireConductorOverview] {
        chats.filter(\.isConductorMain).map { main in
            let agents = chats.filter { $0.conductor == "session" && $0.workspaceId == main.workspaceId && !$0.isClosedSession }
            return WireConductorOverview(workspaceId: main.workspaceId, name: names[main.workspaceId] ?? "Project",
                                         mainChatId: main.id, total: agents.count, needsYou: 0,
                                         working: agents.filter(\.live).count)
        }
    }

    /// The one line the sidebar shows under the Conductor header when there is no project row, and what it says.
    static func line(for entry: Entry) -> (title: String, detail: String)? {
        switch entry {
        case .projects: nil
        case .start: ("Start Conductor on a project", "None is started on this Mac yet")
        case let .update(v): ("Update Superagent on your Mac to use Conductor", v.isEmpty ? "The Mac installs updates when it restarts" : "This Mac runs \(v)")
        case .waiting: ("Conductor", "Waiting for your Mac")
        }
    }

    /// Settings → Conductor on this Mac: what the phone sees, so a missing section can be explained next time.
    static func facts(machine: WireMachine?, rows: [WireConductorOverview], reachable: Bool) -> [(String, String)] {
        guard let machine else { return [("Mac", reachable ? "Connected, no version yet" : "Not heard from yet")] }
        var out: [(String, String)] = [("Mac runs", "Superagent \(machine.appVersion)")]
        let s = support(machine)!
        switch s.source {
        case .reported: out.append(("Conductor level", "\(s.level) of \(topLevel), reported by the Mac"))
        case .inferred: out.append(("Conductor level", "\(s.level) of \(topLevel), read from the version (this Mac does not report one)"))
        }
        out.append(("Projects with a Conductor", rows.isEmpty ? "none" : rows.map(\.name).joined(separator: ", ")))
        let shown: String
        switch entry(machine: machine, rows: rows) {
        case .projects: shown = "Its projects"
        case .start: shown = "Start Conductor on a project"
        case .update: shown = "Update Superagent on your Mac"
        case .waiting: shown = "Waiting for your Mac"
        }
        out.append(("The sidebar shows", shown))
        if s.level < 2 { out.append(("Needs", "Superagent 2.1.3 beta \(reportsBeta) or later on the Mac for agent pictures, reviews and the overview")) }
        return out
    }
}
