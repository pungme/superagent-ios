import Foundation

/// Minimal, versioned phone → widget/Watch contract. No secrets or transcript payloads.
struct CompanionSummary: Codable, Equatable, Sendable {
    static let version = 1
    /// Phone integrations (including Watch transport) observe the reduced value, never pairing data.
    static let didChange = Notification.Name("CompanionSummaryDidChange")
    var schemaVersion = version
    var generatedAt: Date
    var machines: [Machine]
    /// True only when the person chose titles in Settings. Absent means no: titles are then generic words.
    var titlesShown: Bool?

    enum ConnectionState: String, Codable, Sendable { case connected, offline, unknown }
    enum WorkState: String, Codable, Sendable { case needsYou, working, ready, done, waiting }
    struct Project: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var symbol: String?
    }
    struct Item: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var projectId: String
        var requestId: String?
        var state: WorkState
        var updatedAt: Date
        var startedAt: Date?
        var title: String
        var question: String?
        var completedSteps: Int?
        var totalSteps: Int?
        /// Percent of the whole Mac its processes used when the Mac was heard. Newer Macs.
        var cpu: Double?
    }
    struct Machine: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var observedAt: Date
        var connection: ConnectionState
        var projects: [Project]
        var items: [Item]
        func isFresh(at now: Date) -> Bool {
            connection == .connected && now.timeIntervalSince(observedAt) >= 0 && now.timeIntervalSince(observedAt) < 120
        }
    }
    /// How long titles, names and ids may stay in the saved summary after the last sync.
    static let keepDetails: TimeInterval = 4 * 3600

    /// An agent's title can be the start of the person's own message, so it leaves the app only by choice.
    func titled(_ show: Bool) -> Self {
        var copy = self
        copy.titlesShown = show
        guard !show else { return copy }
        for m in copy.machines.indices {
            for i in copy.machines[m].items.indices {
                copy.machines[m].items[i].title = Self.generic(copy.machines[m].items[i].state)
                copy.machines[m].items[i].question = nil
            }
        }
        return copy
    }
    static func generic(_ state: WorkState) -> String {
        switch state {
        case .needsYou: "An agent needs you"
        case .working: "An agent is working"
        case .ready, .done: "An agent finished"
        case .waiting: "An agent is waiting"
        }
    }
    /// After some hours only the Mac's id, its connection and the time of the last sync remain.
    /// A sync time in the future (the clock was changed) counts as old, or it would never expire.
    func dropExpired(at now: Date) -> Self {
        var copy = self
        for m in copy.machines.indices {
            let age = now.timeIntervalSince(copy.machines[m].observedAt)
            if age >= Self.keepDetails || age < -120 {
                copy.machines[m].projects = []
                copy.machines[m].items = []
            }
        }
        return copy
    }
    static var empty: Self { .init(generatedAt: .distantPast, machines: []) }
    func validated() -> Self? { schemaVersion == Self.version ? self : nil }

    /// Navigation only. The app re-fetches the request and applies its existing guard.
    static func route(machineId: String, item: Item? = nil, projectId: String? = nil) -> URL {
        var url = URLComponents()
        url.scheme = "superagent"
        url.host = "summary"
        url.queryItems = [URLQueryItem(name: "machine", value: machineId)]
        if let item {
            url.queryItems?.append(.init(name: "chat", value: item.id))
            if let request = item.requestId { url.queryItems?.append(.init(name: "request", value: request)) }
        }
        if let projectId { url.queryItems?.append(.init(name: "project", value: projectId)) }
        return url.url!
    }
}
