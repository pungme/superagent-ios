import Foundation

#if DEBUG
/// `-macPanels 1` with `-sidebarHarness`: a stand-in Mac for package D, with contacts, a file and simulators.
/// `-fileChanged`: the file is another by the time it is saved. `-contactChanged`: so is the contact.
struct PanelsHarness {
    var contacts: [WireContact] = PanelsHarness.people
    var fields = [WireContactField(key: "budget", label: "Budget", type: "number")]
    var text = "# Landing page\n\nThe page people see first.\n"
    var rev = 1
    var moved = false
    var starting: String?

    static var people: [WireContact] {
        let now = Date().timeIntervalSince1970 * 1000, day = 86_400_000.0
        func c(_ id: String, _ name: String, _ org: String, _ ask: String, _ s: ContactStatus, follow: Int?) -> WireContact {
            WireContact(id: id, workspaceId: "w-site", name: name, org: org, email: id + "@example.com", channel: "", ask: ask, status: s,
                        lastContactAt: s == .notSent ? nil : now - 6 * day, followUp: follow.map { ContactDay.string(Date().addingTimeInterval(Double($0) * 86_400)) } ?? "",
                        notes: "", fields: id == "ada" ? ["budget": "4000"] : [:],
                        history: s == .notSent ? [] : [.init(at: now - 6 * day, text: "Status: sent", by: "agent")], createdAt: now - 9 * day, updatedAt: now - 6 * day)
        }
        return [c("ada", "Ada Berg", "Nordic Film Fund", "Development grant", .sent, follow: -1),
                c("jon", "Jon Pratt", "Harbour Hall", "The room on 14 March", .replied, follow: nil),
                c("mei", "Mei Lin", "Studio Tern", "Poster design", .notSent, follow: 3),
                c("sam", "Sam Okoro", "City Library", "A reading in the spring", .yes, follow: nil)]
    }
}

extension Connection {
    func harnessPanels(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        try await Task.sleep(for: .milliseconds(120))
        let args = ProcessInfo.processInfo.arguments
        func s(_ k: String) -> String { if case let .string(v)? = p[k] { return v }; return "" }
        func say<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }
        let h = panelsState.harness
        switch method {
        case "panels.fileOpen":
            return try say(WireEditableFile(ok: true, text: h.text, rev: "r\(h.rev)"))
        case "panels.fileWrite":
            if args.contains("-fileChanged"), !h.moved {
                panelsState.harness.moved = true
                panelsState.harness.rev += 1
                panelsState.harness.text = "# Landing page\n\nThe agent wrote this a moment ago.\n"
            }
            guard s("rev") == "r\(panelsState.harness.rev)" else { return try say(WireFileSaved(saved: false, reason: "changed")) }
            panelsState.harness.text = s("text")
            panelsState.harness.rev += 1
            return try say(WireFileSaved(saved: true, rev: "r\(panelsState.harness.rev)"))
        case "panels.contacts":
            return try say(WireContacts(contacts: h.contacts, fields: h.fields))
        case "panels.contactSave":
            var c = h.contacts.first { $0.id == s("id") } ?? WireContact(id: UUID().uuidString, workspaceId: s("workspaceId"), name: "", org: "", email: "", channel: "", ask: "", status: .notSent,
                                                                          followUp: "", notes: "", fields: [:], history: [], createdAt: 0, updatedAt: 0)
            if args.contains("-contactChanged"), !h.moved, !s("id").isEmpty {
                panelsState.harness.moved = true
                c.notes = "Called back on the Mac."
                panelsState.harness.contacts = h.contacts.map { $0.id == c.id ? c : $0 }
                return try say(WireContactSaved(saved: false, contact: c))
            }
            if case let .object(set)? = p["set"] {
                func v(_ k: String) -> String? { if case let .string(x)? = set[k] { return x }; return nil }
                c.name = v("name") ?? c.name; c.org = v("org") ?? c.org; c.email = v("email") ?? c.email
                c.channel = v("channel") ?? c.channel; c.ask = v("ask") ?? c.ask; c.notes = v("notes") ?? c.notes
                c.followUp = v("followUp") ?? c.followUp
                c.status = v("status").flatMap(ContactStatus.init) ?? c.status
            }
            if !s("note").isEmpty { c.history.append(.init(at: Date().timeIntervalSince1970 * 1000, text: s("note"), by: "you")) }
            if let i = h.contacts.firstIndex(where: { $0.id == c.id }) { panelsState.harness.contacts[i] = c } else { panelsState.harness.contacts.append(c) }
            return try say(WireContactSaved(saved: true, contact: c))
        case "panels.contactRemove":
            panelsState.harness.contacts.removeAll { $0.id == s("id") }
            return try say(["ok": true])
        case "panels.simDevices":
            return try say(WireSimDevices(devices: [
                .init(udid: "P", name: "iPhone 17 Pro", runtime: "iOS 27 0", on: true, mine: false, busy: false),
                .init(udid: "Q", name: "iPhone 17", runtime: "iOS 27 0", on: true, mine: false, busy: true),
                .init(udid: "R", name: "iPad Pro 11-inch (M5)", runtime: "iOS 27 0", on: false, mine: false, busy: false)
            ], starting: h.starting))
        case "panels.simStart":
            panelsState.harness.starting = s("udid")
            return try say(["ok": true])
        default:
            throw RpcError(code: "bad-params", message: "unknown method")
        }
    }
}
#endif
