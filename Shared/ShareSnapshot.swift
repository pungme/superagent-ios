import Foundation

/// The older, shorter list the app leaves in the app group: every paired Mac's
/// projects and chats, written whenever the Mac speaks. The notification
/// extension reads a project's name here, and the share sheet starts from it
/// after an update until the app has run once (Connection.loadKeptList); from
/// then on the sheet's list is the app's own (OfflineCache).
/// Compiled into every target; Foundation only.
enum ShareSnapshot {
    struct Chat: Codable, Identifiable, Hashable {
        var id: String
        var workspaceId: String
        var title: String?
        var updatedAt: Double
        var pinned: Bool? = nil
        /// "main" for a project's Conductor chat, "session" for one of its agents; nil otherwise.
        var conductor: String? = nil
    }

    struct Workspace: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var groupId: String? = nil
        /// The Mac's workspace ("Space") this project is filed in; nil from an older Mac.
        var spaceId: String? = nil
        /// "browser", "desktop" or a folder kind; the picker draws a globe or a Mac for the first two.
        var kind: String? = nil
    }

    struct Group: Codable, Identifiable, Hashable {
        var id: String
        var name: String
    }

    /// One of the Mac's workspaces (work, hobby…), with the picture the app's switcher shows.
    struct Space: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var position: Int = 0
        /// "neutral" | "letters" | "image"
        var iconKind: String = "neutral"
        var iconText: String? = nil
        var iconColor: String? = nil
        var iconDataUri: String? = nil
    }

    struct Machine: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var workspaces: [Workspace]
        var chats: [Chat]
        var groups: [Group]? = nil
        var spaces: [Space]? = nil
    }

    private static var url: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: ShareInbox.groupId)?
            .appendingPathComponent("share-snapshot.json")
    }

    static func load() -> [Machine] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Machine].self, from: data)) ?? []
    }

    /** Replace one machine's slice, keeping the others. */
    static func update(machine: Machine) {
        guard let url else { return }
        var all = load().filter { $0.id != machine.id }
        all.append(machine)
        if let data = try? JSONEncoder().encode(all) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func remove(machineId: String) {
        guard let url else { return }
        let rest = load().filter { $0.id != machineId }
        if let data = try? JSONEncoder().encode(rest) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
