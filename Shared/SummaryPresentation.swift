import Foundation

/// Which Macs, projects and agents a widget is about. Its numbers and words are `SummaryOverview`'s.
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
    var titlesShown: Bool { snapshot.titlesShown == true }
    typealias Row = (machine: CompanionSummary.Machine, item: CompanionSummary.Item)
    /// One row per agent for the large widget: who needs the person, who works, who finished. Every state gets a row
    /// before any gets a second. Also of a Mac that is no longer heard: the widget then says so, in the past tense.
    func agentRows(limit: Int) -> [Row] {
        guard limit > 0 else { return [] }
        let all = items
        let lists = [[CompanionSummary.WorkState.needsYou], [.working], [.ready, .done]].map { states in all.filter { states.contains($0.item.state) } }
        var take = lists.map { _ in 0 }
        var left = limit
        for i in lists.indices.dropLast() where left > 0 && !lists[i].isEmpty { take[i] = 1; left -= 1 }
        for i in lists.indices {
            let extra = min(left, lists[i].count - take[i])
            take[i] += extra; left -= extra
        }
        return zip(lists, take).flatMap { $0.prefix($1) }
    }
    /// The state in the card's words, and steps. The day is named when it is not today.
    func detail(_ item: CompanionSummary.Item, live: Bool) -> String {
        let steps = item.completedSteps.flatMap { done in item.totalSteps.map { "\(done) of \($0) steps" } }
        switch item.state {
        case .needsYou: return live ? "Needs you" : "Needed you"
        case .working: return [live ? "Working" : "Was working", steps].compactMap(\.self).joined(separator: " · ")
        case .waiting: return live ? "Waiting" : "Was waiting"
        case .ready, .done:
            let today = Calendar.current.isDate(item.updatedAt, inSameDayAs: date)
            return "Finished \(item.updatedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened))"
        }
    }
}
