import Foundation

/// Filtering and freshness shared by all sizes; historical counts are never labelled current.
struct SummaryPresentation {
    var snapshot: CompanionSummary
    var date: Date
    var projectKey: String?
    var machines: [CompanionSummary.Machine] {
        guard let projectKey else { return snapshot.machines }
        return snapshot.machines.filter { m in
            m.projects.contains { Self.key(m.id, $0.id) == projectKey }
                // Its projects were dropped with age: the choice still stands, the Mac just has to sync again.
                || (m.projects.isEmpty && !m.isFresh(at: date) && projectKey.hasPrefix(Self.key(m.id, "")))
        }
    }
    static func key(_ machine: String, _ project: String) -> String {
        Data(machine.utf8).base64EncodedString() + ":" + Data(project.utf8).base64EncodedString()
    }
    var items: [(machine: CompanionSummary.Machine, item: CompanionSummary.Item)] {
        machines.flatMap { m in
            m.items.filter { projectKey == nil || Self.key(m.id, $0.projectId) == projectKey }.map { (m, $0) }
        }.sorted { $0.item.updatedAt > $1.item.updatedAt }
    }
    var fresh: Bool { !machines.isEmpty && machines.allSatisfy { $0.isFresh(at: date) } }
    var observedAt: Date { machines.map(\.observedAt).min() ?? snapshot.generatedAt }
    var status: String {
        if snapshot.machines.isEmpty { return "Pair your Mac" }
        if machines.isEmpty { return "Project unavailable" }
        if machines.contains(where: { $0.connection == .offline }) { return "Mac offline" }
        if !fresh { return "Open to refresh" }
        return "Last synced"
    }
    func count(_ state: CompanionSummary.WorkState) -> Int { items.filter { $0.item.state == state }.count }
    func rows(needs: Bool) -> [(machine: CompanionSummary.Machine, item: CompanionSummary.Item)] {
        if !fresh { return [] }
        let preferred = items.filter { needs ? $0.item.state == .needsYou : $0.item.state == .working || $0.item.state == .ready }
        if !preferred.isEmpty { return preferred }
        return Array(items.filter { $0.item.state == .working || $0.item.state == .done }.prefix(1))
    }
    /// What a widget says while titles are off: how many, per state, and the newest one to open.
    struct Group {
        var count: Int
        var machine: CompanionSummary.Machine
        var item: CompanionSummary.Item
        var text: String {
            guard count > 1 else { return CompanionSummary.generic(item.state) }
            switch item.state {
            case .needsYou: return "\(count) agents need you"
            case .working: return "\(count) agents are working"
            case .ready: return "\(count) ready to check"
            case .done: return "\(count) agents finished"
            case .waiting: return "\(count) agents are waiting"
            }
        }
        var detail: String? {
            guard count == 1, let done = item.completedSteps, let total = item.totalSteps else { return nil }
            return "\(done) of \(total) steps"
        }
    }
    var titlesShown: Bool { snapshot.titlesShown == true }
    /// The first group is always the one the whole widget opens (`route`).
    func groups(needs: Bool) -> [Group] {
        guard fresh else { return [] }
        let order = stateOrder(needs: needs)
        let all = items
        let found = order.compactMap { state -> Group? in
            let of = all.filter { $0.item.state == state }
            return of.first.map { Group(count: of.count, machine: $0.machine, item: $0.item) }
        }
        guard found.isEmpty, let last = all.first(where: { $0.item.state == .done }) else { return found }
        return [Group(count: 1, machine: last.machine, item: last.item)]
    }
    func stateOrder(needs: Bool) -> [CompanionSummary.WorkState] {
        needs ? [.needsYou, .working, .ready] : [.working, .ready, .needsYou]
    }
    typealias Row = (machine: CompanionSummary.Machine, item: CompanionSummary.Item)
    /// One row per agent for the large widget. Every state gets a row before any gets a second,
    /// so twelve working agents never push out the one that needs the person. Finished ones only fill up.
    func agentRows(needs: Bool, limit: Int) -> [Row] {
        guard fresh, limit > 0 else { return [] }
        let all = items
        let lists = (stateOrder(needs: needs) + [.done]).map { state in all.filter { $0.item.state == state } }
        var take = lists.map { _ in 0 }
        var left = limit
        for i in lists.indices.dropLast() where left > 0 && !lists[i].isEmpty { take[i] = 1; left -= 1 }
        for i in lists.indices {
            let extra = min(left, lists[i].count - take[i])
            take[i] += extra; left -= extra
        }
        return zip(lists, take).flatMap { $0.prefix($1) }
    }
    /// Agents that got no row, by state: "10 more working · 3 more ready".
    func more(than rows: [Row]) -> String? {
        let words: [(CompanionSummary.WorkState, String)] = [(.needsYou, "need you"), (.working, "working"), (.ready, "ready")]
        let parts = words.compactMap { state, word -> String? in
            let hidden = count(state) - rows.filter { $0.item.state == state }.count
            return hidden > 0 ? "\(hidden) more \(word)" : nil
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// State only: steps and when it was last active. The day is named when it is not today.
    func detail(_ item: CompanionSummary.Item) -> String {
        let today = Calendar.current.isDate(item.updatedAt, inSameDayAs: date)
        let time = item.updatedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
        if item.state == .done { return "Finished \(time)" }
        guard let done = item.completedSteps, let total = item.totalSteps else { return "Active \(time)" }
        return "\(done) of \(total) steps · active \(time)"
    }
    func route(needs: Bool) -> URL {
        if !titlesShown, let first = groups(needs: needs).first {
            return CompanionSummary.route(machineId: first.machine.id, item: first.item)
        }
        if let first = rows(needs: needs).first { return CompanionSummary.route(machineId: first.machine.id, item: first.item) }
        if let m = machines.first { return CompanionSummary.route(machineId: m.id) }
        return URL(string: "superagent://summary")!
    }
}
