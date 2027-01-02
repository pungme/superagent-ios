import Foundation

struct SummaryRoute: Equatable {
    var machineId: String
    var chatId: String?
    var requestId: String?
    var projectId: String?
    /// Everything that waits for the person, one after another. `chatId` is then the first of it.
    var everything = false
    /// Every session with its steps and its share of the Mac; `projectId`: shown first. Nil: of all.
    var sessions = false
    /// More waits on these Macs: the app shows one at a time, and names them. As of the widget that was tapped.
    struct Elsewhere: Codable, Hashable, Sendable {
        var machine: String
        var n: Int
        /// Where an older Mac leads.
        var chat: String?
    }
    var elsewhere: [Elsewhere] = []
    private static let most = 8
    static func adding(_ more: [Elsewhere], to url: URL) -> URL {
        guard !more.isEmpty, let data = try? JSONEncoder().encode(Array(more.prefix(most))) else { return url }
        return url.appending(queryItems: [.init(name: "also", value: data.base64EncodedString())])
    }
    init?(_ url: URL) {
        guard url.scheme == "superagent", url.host == "summary",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = components.queryItems ?? []
        // Reject ambiguous duplicate routing keys.
        guard Set(items.map(\.name)).count == items.count,
              let machine = items.first(where: { $0.name == "machine" })?.value, !machine.isEmpty else { return nil }
        machineId = machine
        chatId = items.first(where: { $0.name == "chat" })?.value
        requestId = items.first(where: { $0.name == "request" })?.value
        projectId = items.first(where: { $0.name == "project" })?.value
        everything = items.first(where: { $0.name == "open" })?.value == "needs"
        sessions = items.first(where: { $0.name == "open" })?.value == "sessions"
        if everything, let also = items.first(where: { $0.name == "also" })?.value.flatMap({ Data(base64Encoded: $0) }) {
            // Any app can open such a link: each Mac once, and only numbers that can be true.
            var seen: Set = [machine]
            for var e in (try? JSONDecoder().decode([Elsewhere].self, from: also)) ?? [] where e.n > 0 && elsewhere.count < Self.most {
                guard seen.insert(e.machine).inserted else { continue }
                e.n = min(e.n, WorkFacts.ByProject.most)
                elsewhere.append(e)
            }
        }
    }
}
