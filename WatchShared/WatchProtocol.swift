import Foundation

/// The only Watch operations. Deliberately no approval, answer, command, file or key operation.
struct WatchRequest: Codable, Equatable, Sendable {
    enum Operation: String, Codable, Sendable { case refresh, message, openOnPhone }
    var operation: Operation
    var id: UUID
    var machineId: String?
    var projectId: String?
    var chatId: String?
    var text: String?
    var createdAt: Date

    var validMessage: Bool {
        operation == .message && machineId != nil && projectId != nil && chatId != nil
            && !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && (text?.utf8.count ?? 0) <= 4000
    }
    func isTimely(at now: Date) -> Bool {
        (0..<300).contains(now.timeIntervalSince(createdAt))
    }
    var localId: String { "W-" + id.uuidString }
}
struct WatchReply: Codable, Sendable {
    enum Outcome: String, Codable, Sendable { case snapshot, sent, notSent, uncertain, openOnPhone }
    var outcome: Outcome
    var summary: CompanionSummary?
    var note: String?
}

extension CompanionSummary {
    /// Background applicationContext and disk never contain project/agent private text.
    var watchCountsOnly: Self {
        var copy = self
        for m in copy.machines.indices {
            for p in copy.machines[m].projects.indices { copy.machines[m].projects[p].name = "Project" }
            for i in copy.machines[m].items.indices {
                copy.machines[m].items[i].title = "Agent"
                copy.machines[m].items[i].question = nil
                copy.machines[m].items[i].requestId = nil
            }
        }
        return copy
    }
    var watchObservedAt: Date { machines.map(\.observedAt).min() ?? .distantPast }
    var needsYouCount: Int { machines.flatMap(\.items).filter { $0.state == .needsYou }.count }
    var watchFresh: Bool { !machines.isEmpty && machines.allSatisfy { $0.isFresh(at: Date()) } }
}

/// Count cache only. Protected until unlocked; unknown/new schemas and failed reads are empty.
enum WatchCountCache {
    static let group = "group.dev.pungme.superagent.watch"
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("watch-counts.json")
    }
    static func read() -> CompanionSummary {
        guard let url, let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(CompanionSummary.self, from: data),
              let value = value.validated() else { return .empty }
        return value
    }
    static func write(_ value: CompanionSummary) {
        guard let url, let data = try? JSONEncoder().encode(value.watchCountsOnly) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
