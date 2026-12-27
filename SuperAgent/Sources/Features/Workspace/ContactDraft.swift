import Foundation

/// A contact being written or changed.
struct ContactDraft: Equatable {
    var name = "", org = "", email = "", channel = "", ask = "", followUp = "", notes = ""
    var status = ContactStatus.notSent
    /// The project's own fields, by label: a label the project does not have yet becomes one.
    var fields: [String: String] = [:]

    init() {}
    init(_ c: WireContact, fields defs: [WireContactField]) {
        name = c.name; org = c.org; email = c.email; channel = c.channel; ask = c.ask
        followUp = c.followUp; notes = c.notes; status = c.status
        for d in defs { fields[d.label] = c.fields[d.key] ?? "" }
    }

    private static nonisolated(unsafe) let plain: [(key: String, label: String, path: WritableKeyPath<ContactDraft, String>)] = [
        ("name", "Name", \.name), ("org", "Organisation", \.org), ("email", "Email", \.email), ("channel", "Other way to reach them", \.channel),
        ("ask", "What you ask for", \.ask), ("followUp", "Follow-up", \.followUp), ("notes", "Notes", \.notes)
    ]

    func change(from base: ContactDraft) -> ContactChange {
        var set: [String: JSONValue] = [:], was: [String: JSONValue] = [:]
        for f in Self.plain where self[keyPath: f.path] != base[keyPath: f.path] {
            set[f.key] = .string(self[keyPath: f.path])
            was[f.key] = .string(base[keyPath: f.path])
        }
        if status != base.status { set["status"] = .string(status.rawValue); was["status"] = .string(base.status.rawValue) }
        let other = fields.filter { $0.value != (base.fields[$0.key] ?? "") }
        if !other.isEmpty {
            set["fields"] = .object(other.mapValues { .string($0) })
            was["fields"] = .object(other.reduce(into: [:]) { $0[$1.key] = .string(base.fields[$1.key] ?? "") })
        }
        return ContactChange(set: .object(set), was: .object(was))
    }

    /// It changed on the Mac meanwhile: what the person did not touch takes the Mac's value, what they typed stays.
    /// Answers the names of the things both changed, for the person to look at.
    mutating func rebase(from base: ContactDraft, onto now: ContactDraft) -> [String] {
        var both: [String] = []
        for f in Self.plain {
            let mine = self[keyPath: f.path], was = base[keyPath: f.path], theirs = now[keyPath: f.path]
            if mine == was { self[keyPath: f.path] = theirs } else if theirs != was, theirs != mine { both.append(f.label) }
        }
        if status == base.status { status = now.status } else if now.status != base.status, now.status != status { both.append("Status") }
        for (label, theirs) in now.fields {
            let was = base.fields[label] ?? "", mine = fields[label] ?? ""
            if mine == was { fields[label] = theirs } else if theirs != was, theirs != mine { both.append(label) }
        }
        return both
    }
}

enum ContactFilter: Hashable {
    case all, due, status(ContactStatus)
    static let every: [ContactFilter] = [.all, .due] + ContactStatus.allCases.map { .status($0) }

    var label: String {
        switch self { case .all: "All"; case .due: "Follow up"; case let .status(s): s.label }
    }
    func takes(_ c: WireContact, today: String) -> Bool {
        switch self { case .all: true; case .due: c.isDue(today); case let .status(s): c.status == s }
    }

    /// Due first, longest overdue at the top; then the newest change.
    static func list(_ all: [WireContact], filter: ContactFilter, query: String, today: String) -> [WireContact] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return all.filter { c in
            filter.takes(c, today: today) && (q.isEmpty || ([c.name, c.org, c.email, c.channel, c.ask, c.notes] + c.fields.values)
                .contains { $0.localizedCaseInsensitiveContains(q) })
        }
        .sorted { a, b in
            let x = a.isDue(today), y = b.isDue(today)
            if x != y { return x }
            if x, a.followUp != b.followUp { return a.followUp < b.followUp }
            return a.updatedAt > b.updatedAt
        }
    }
}
