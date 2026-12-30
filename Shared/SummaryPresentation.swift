import Foundation

/// Filtering and freshness shared by all sizes; historical counts are never labelled current.
struct SummaryPresentation {
    var snapshot: CompanionSummary
    var date: Date
    var projectKey: String?
    var machines: [CompanionSummary.Machine] {
        guard let projectKey else { return snapshot.machines }
        return snapshot.machines.filter { m in m.projects.contains { Self.key(m.id, $0.id) == projectKey } }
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
    func route(needs: Bool) -> URL {
        if let first = rows(needs: needs).first { return CompanionSummary.route(machineId: first.machine.id, item: first.item) }
        if let m = machines.first { return CompanionSummary.route(machineId: m.id) }
        return URL(string: "superagent://summary")!
    }
}
