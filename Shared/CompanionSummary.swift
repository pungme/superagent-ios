import Foundation

/// Minimal, versioned phone → widget/Watch contract. No secrets or transcript payloads.
struct CompanionSummary: Codable, Equatable, Sendable {
    static let version = 1
    /// Phone integrations (including Watch transport) observe the reduced value, never pairing data.
    static let didChange = Notification.Name("CompanionSummaryDidChange")
    var schemaVersion = version
    var generatedAt: Date
    var machines: [Machine]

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
