import Foundation

/// What the Today tab says about the agents, in the Conductor's model: what needs the person, what is
/// moving, what landed today. The Mac's `shared/today-agents.ts`, same rules and the same words. The
/// states are the agents list's own (`WireConductorSession.group`); nothing is judged again here.
struct TodayAgent: Identifiable, Hashable, Sendable {
    var workspaceId: String
    var project: String
    var mainChatId: String
    var session: WireConductorSession
    var group: AgentGroup
    var id: String { session.chatId }
    var at: Double { session.activityAt }
}

struct TodayAgents: Sendable, Equatable {
    var needsYou: [TodayAgent] = []
    var ready: [TodayAgent] = []
    /// Working first, then Later and Waiting.
    var moving: [TodayAgent] = []
    /// Done today (a reviewer's verdict is not work that landed).
    var landed: [TodayAgent] = []
    var working = 0
    var waiting = 0
    /// Stopped with nothing to wait on: quiet, never listed.
    var stopped = 0

    struct Project: Sendable {
        var workspaceId: String
        var name: String
        var mainChatId: String
        var sessions: [WireConductorSession]
    }

    static func build(_ projects: [Project], now: Date) -> TodayAgents {
        var out = TodayAgents()
        let midnight = Calendar.current.startOfDay(for: now).timeIntervalSince1970 * 1000
        for p in projects {
            for s in p.sessions {
                let a = TodayAgent(workspaceId: p.workspaceId, project: p.name, mainChatId: p.mainChatId, session: s, group: s.group)
                switch a.group {
                case .needsYou: out.needsYou.append(a)
                case .ready: out.ready.append(a)
                case .working: out.moving.append(a); out.working += 1
                case .later: out.moving.append(a)
                case .idle: out.moving.append(a); out.waiting += 1   // `idle` is the raw value of Waiting
                case .stopped: out.stopped += 1
                case .done:
                    let isReview = s.title.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("review")
                    if a.at >= midnight && !isReview { out.landed.append(a) }
                case .closed: break
                }
            }
        }
        func newest(_ x: TodayAgent, _ y: TodayAgent) -> Bool {
            x.at != y.at ? x.at > y.at : (x.session.ref ?? "") < (y.session.ref ?? "")
        }
        out.needsYou.sort(by: newest)
        out.ready.sort(by: newest)
        out.landed.sort(by: newest)
        func rank(_ g: AgentGroup) -> Int { g == .working ? 0 : g == .later ? 1 : 2 }
        out.moving.sort { rank($0.group) != rank($1.group) ? rank($0.group) < rank($1.group) : newest($0, $1) }
        return out
    }

    /// "2 need you · 3 to check · 5 working · 4 landed today": only the parts that are not zero.
    var headline: String { headlineParts.joined(separator: " · ") }

    var headlineParts: [String] {
        var parts: [String] = []
        if !needsYou.isEmpty { parts.append("\(needsYou.count) \(needsYou.count == 1 ? "needs" : "need") you") }
        if !ready.isEmpty { parts.append("\(ready.count) to check") }
        if working > 0 { parts.append("\(working) working") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        if !landed.isEmpty { parts.append("\(landed.count) landed today") }
        return parts
    }

    /// How many of `list` each project has, for the Conductors strip.
    static func perProject(_ list: [TodayAgent]) -> [String: Int] {
        Dictionary(list.map { ($0.workspaceId, 1) }, uniquingKeysWith: +)
    }
}

extension WireConductorSession {
    /// The line under a Needs-you agent's title: its question, its permission, or what it reported.
    var attentionLine: String {
        if let q = ask?.question, !q.isEmpty { return q }
        if let a = approval { return HumanApproval.of(a.preview).line }
        return PlainText.of(summary.isEmpty ? (preview ?? "") : summary)
    }

    /// The line under any other agent: where it stands, never a message it received.
    var standingLine: String {
        PlainText.of(summary.isEmpty ? (preview ?? "") : summary)
    }
}
