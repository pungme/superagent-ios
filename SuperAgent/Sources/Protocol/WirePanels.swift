import Foundation

// Package D, project panels: the answers of `panels.*` (desktop shared/companion-protocol.ts).

/// A file to edit, whole, and which version of it this is; or why it cannot be edited here.
struct WireEditableFile: Codable, Hashable, Sendable {
    var ok: Bool
    var text: String?
    var rev: String?
    var why: String?
}

struct WireFileSaved: Codable, Hashable, Sendable {
    var saved: Bool
    var rev: String?
    /// Nothing was written: "changed" or "gone".
    var reason: String?
}

enum ContactStatus: String, Codable, CaseIterable, Sendable {
    case notSent = "not_sent", sent, replied, yes, no
    /// The Mac's own words (shared/contacts.ts).
    var label: String {
        switch self { case .notSent: "Not sent"; case .sent: "Waiting"; case .replied: "Replied"; case .yes: "Yes"; case .no: "No" }
    }
}

struct WireContact: Codable, Hashable, Sendable, Identifiable {
    struct Event: Codable, Hashable, Sendable {
        var at: Double
        var text: String
        /// "you" | "agent" | "mail"
        var by: String
    }
    var id: String
    var workspaceId: String
    var name: String
    var org: String
    var email: String
    var channel: String
    var ask: String
    var status: ContactStatus
    var lastContactAt: Double?
    /// YYYY-MM-DD, or empty.
    var followUp: String
    var notes: String
    /// The project's own fields, by key.
    var fields: [String: String]
    var history: [Event]
    var createdAt: Double
    var updatedAt: Double

    /// Still open, and its follow-up day has come (the Mac's `isDue`).
    func isDue(_ today: String) -> Bool { (status == .sent || status == .notSent) && !followUp.isEmpty && followUp <= today }
}

struct WireContactField: Codable, Hashable, Sendable {
    var key: String
    var label: String
    /// "text" | "number" | "date" | "url"
    var type: String
}

struct WireContacts: Codable, Hashable, Sendable {
    var contacts: [WireContact]
    var fields: [WireContactField]
}

struct WireContactSaved: Codable, Hashable, Sendable {
    /// False: it changed on the Mac meanwhile, and nothing was written. `contact` is how it is now.
    var saved: Bool
    var contact: WireContact
}

struct WireSimDevices: Codable, Hashable, Sendable {
    struct Device: Codable, Hashable, Sendable, Identifiable {
        var udid: String
        var name: String
        var runtime: String
        var on: Bool
        var mine: Bool
        /// Another conversation has it.
        var busy: Bool
        var id: String { udid }
        /// The Mac says "iOS 27 0".
        var system: String {
            let p = runtime.split(separator: " ")
            return p.count >= 3 ? p[0] + " " + p[1...].joined(separator: ".") : runtime
        }
    }
    var devices: [Device]
    var starting: String?
    var failed: String?
}

/// A file inside a project, for navigation.
struct FileRef: Hashable {
    let workspaceId: String
    let path: String
    /// The conversation it came from, when it came from one. A chat on its own
    /// worktree keeps its files there, so reading them needs the chat, not just
    /// the project.
    var chatId: String?
}

/// A follow-up day as the Mac keeps it: YYYY-MM-DD, in this place's time.
enum ContactDay {
    private static let f: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func string(_ d: Date) -> String { f.string(from: d) }
    static func date(_ s: String) -> Date? { f.date(from: s) }
    static var today: String { string(Date()) }

    /// "Follow up today", "Follow-up was due 3 Jan", "Follow up 3 Jan".
    static func words(_ day: String, today: String = today) -> String {
        guard let d = date(day) else { return "" }
        if day == today { return "Follow up today" }
        let shown = d.formatted(.dateTime.day().month(.abbreviated))
        return day < today ? "Follow-up was due \(shown)" : "Follow up \(shown)"
    }
}

/// What a save sends: only the things that are different, and what each was when the phone read it.
struct ContactChange: Equatable {
    var set: JSONValue
    var was: JSONValue
    var isEmpty: Bool { self.set == .object([:]) }
}
