import Foundation

/// Entirely invented preview data; never connects or creates a pairing.
enum SummaryFixtures {
    static let projects = [("sample-storefront", "Storefront", 4, 2), ("sample-atlas", "Atlas", 3, 1), ("sample-ledger", "Ledger", 2, 2), ("sample-notes", "Field Notes", 1, 0)]
    enum Work { case busy, quiet, done }
    private static func list(_ work: Work) -> [WorkFacts.ByProject.Project] {
        switch work {
        case .busy: projects.enumerated().map { i, p in .init(id: p.0, n: p.2, q: p.3, d: i == 2 ? nil : [12, 5, 0, 2][i], t: i == 2 ? nil : [31, 9, 0, 6][i], c: [18.4, 9.1, 0.4, 3.2][i]) }
        case .quiet: [.init(id: projects[0].0, n: 4, q: 0, d: 12, t: 31, c: 18.4), .init(id: projects[1].0, n: 2, q: 0, d: 5, t: 9, c: 9.1)]
        case .done: []
        }
    }
    /// `age`: how long ago the Mac was heard.
    static func make(_ work: Work = .busy, now: Date = Date(), age: TimeInterval = 20, offline: Bool = false, titles: Bool = false) -> CompanionSummary {
        let heard = now.addingTimeInterval(-age)
        // Their names for the gallery; the pictures stay a letter on a colour.
        for p in projects where CardProject.samples[p.0] == nil { CardProject.samples[p.0] = (p.1, nil) }
        let words = ["Checkout in one page", "Offline maps", "Monthly totals", "Search in notes", "Faster product pages", "Route planner", "Delivery times", "Gift cards"]
        var items: [CompanionSummary.Item] = []
        func add(_ project: String, _ state: CompanionSummary.WorkState, _ minutes: Double) {
            let i = items.count
            items.append(.init(id: "sample-chat-\(i)", projectId: project, requestId: state == .needsYou ? "sample-request-\(i)" : nil, state: state,
                               updatedAt: heard.addingTimeInterval(-60 * minutes), title: words[i % words.count],
                               completedSteps: state == .working && i % 3 != 2 ? 2 + i % 5 : nil, totalSteps: state == .working && i % 3 != 2 ? 8 : nil, cpu: state == .working ? [4.2, 0.4, 7.1][i % 3] : nil))
        }
        for p in list(work) { if p.q > 0 { add(p.id, .needsYou, Double(items.count)) } }
        for p in list(work) { for k in 0..<p.n { add(p.id, .working, Double(k) + 2) } }
        for (k, p) in projects.enumerated() { add(p.0, .done, 12 + 9 * Double(k)) }
        return .init(generatedAt: heard, machines: [.init(id: "sample-mac", observedAt: heard, connection: offline ? .offline : .connected,
            projects: projects.map { .init(id: $0.0, name: $0.1, symbol: nil) }, items: items)]).titled(titles)
    }
    static func facts(_ work: Work = .busy, now: Date = Date(), age: TimeInterval = 20) -> [String: WorkFacts] {
        let at = now.timeIntervalSince1970 * 1000 - age * 1000, min = 60_000.0, by = list(work)
        var f = WorkFacts(needsYou: by.reduce(0) { $0 + $1.q }, working: by.reduce(0) { $0 + $1.n }, ready: 0, at: at, until: at + 2 * min, chat: "sample-chat-0", request: "sample-request-0")
        f.more = .init(projects: by.count, questions: f.needsYou, permissions: 0, asked: f.needsYou > 0 ? at - 22 * min : nil, finished: .init(n: 7, from: at - 60 * min))
        f.mac = .init(battery: .init(percent: 64, pluggedIn: false), cpu: f.working > 0 ? 46 : nil)
        f.by = by.isEmpty ? nil : .init(list: by, more: 0)
        if f.idle { f.rest = .init(waits: 0, finished: at - 12 * min); f.finishedAt = at - 12 * min }
        return ["sample-mac": f]
    }
    /// The Live Activity's states: working, needs you, finished, last seen, Mac away.
    static func work(now: Date = Date()) -> [WorkFacts] {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        return [
            .init(needsYou: 0, working: 3, ready: 4, at: ms - 0.3 * min, until: ms + 9 * min, since: ms - 42 * min, chat: "sample-chat-1"),
            .init(needsYou: 1, working: 2, ready: 4, at: ms - 0.3 * min, until: ms + 9 * min, since: ms - 42 * min, chat: "sample-chat-0", request: "sample-request"),
            .init(needsYou: 0, working: 0, ready: 4, at: ms - 0.3 * min, until: ms + 9 * min, finishedAt: ms - 2 * min),
            .init(needsYou: 0, working: 3, ready: 4, at: ms - 25 * min, until: ms - 15 * min, since: ms - 67 * min, chat: "sample-chat-1"),
            .init(needsYou: 0, working: 3, ready: 4, at: ms - 6 * min, until: ms + 4 * min, since: ms - 48 * min, away: true, chat: "sample-chat-1"),
        ]
    }
}
