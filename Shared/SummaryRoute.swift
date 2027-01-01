import Foundation

struct SummaryRoute: Equatable {
    var machineId: String
    var chatId: String?
    var requestId: String?
    var projectId: String?
    /// Everything that waits for the person, one after another. `chatId` is then the first of it.
    var everything = false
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
    }
}
