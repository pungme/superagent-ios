import Foundation

/// The share sheet's picture of the world: every paired Mac's projects and
/// chats, written by the app whenever the Mac speaks, read by the extension
/// to draw its picker instantly — even offline, even before any connection.
///
/// A snapshot, deliberately: the extension must never need a round-trip to
/// show the picker. Slightly stale beats a spinner in someone else's app.
/// Compiled into BOTH targets; Foundation only.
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

/// Where a share can go: a project's Conductor, on one Mac.
///
/// Pure rules over the snapshot, so the picker's order and its default are
/// tested without a share sheet. Foundation only.
struct ConductorTarget: Identifiable, Hashable {
    var machineId: String
    var machineName: String
    var workspace: ShareSnapshot.Workspace
    var chatId: String
    var updatedAt: Double
    var space: ShareSnapshot.Space?

    var id: String { machineId + "|" + chatId }
    var name: String { workspace.name }
}

enum ConductorTargets {
    /// Every project that has a Conductor, on every paired Mac. Grouped as the
    /// app's workspace switcher orders them, most recently busy first inside a
    /// workspace, so the one you were just talking to is near the top.
    static func all(_ machines: [ShareSnapshot.Machine]) -> [ConductorTarget] {
        machines.flatMap { m -> [ConductorTarget] in
            let spaces = Dictionary((m.spaces ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let projects = Dictionary(m.workspaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            // A project's newest activity, any chat of it: a Conductor whose agents work is a busy one.
            var latest: [String: Double] = [:]
            for c in m.chats { latest[c.workspaceId] = max(latest[c.workspaceId] ?? 0, c.updatedAt) }
            var seen: Set<String> = []
            return m.chats.compactMap { c -> ConductorTarget? in
                guard c.conductor == "main", let ws = projects[c.workspaceId],
                      ws.kind != "desktop", seen.insert(ws.id).inserted else { return nil }
                return ConductorTarget(machineId: m.id, machineName: m.name, workspace: ws, chatId: c.id,
                                       updatedAt: latest[ws.id] ?? c.updatedAt,
                                       space: ws.spaceId.flatMap { spaces[$0] })
            }
            .sorted {
                let a = $0.space?.position ?? Int.max, b = $1.space?.position ?? Int.max
                if a != b { return a < b }
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    /// The picker's sections: one per workspace (as named on the Mac), or a
    /// single unnamed one when the Mac has no workspaces; one per Mac on top
    /// of that when several are paired.
    struct Section: Identifiable, Hashable {
        var id: String
        var title: String?
        var space: ShareSnapshot.Space?
        var targets: [ConductorTarget]
    }

    static func sections(_ targets: [ConductorTarget], query: String = "") -> [Section] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? targets : targets.filter {
            $0.name.localizedCaseInsensitiveContains(q) || ($0.space?.name.localizedCaseInsensitiveContains(q) ?? false)
        }
        let manyMacs = Set(targets.map(\.machineId)).count > 1
        var out: [Section] = []
        for t in shown {
            let key = t.machineId + "|" + (t.space?.id ?? "")
            if let i = out.firstIndex(where: { $0.id == key }) {
                out[i].targets.append(t)
                continue
            }
            var title = t.space?.name
            if manyMacs { title = [t.machineName, title].compactMap { $0 }.joined(separator: " · ") }
            out.append(Section(id: key, title: title, space: t.space, targets: [t]))
        }
        return out
    }

    /// The one preselected: the Conductor last shared to, while it still
    /// exists; else the most recently busy one.
    static func preferred(_ targets: [ConductorTarget], lastUsed: String?) -> ConductorTarget? {
        if let lastUsed, let hit = targets.first(where: { $0.id == lastUsed }) { return hit }
        return targets.max { $0.updatedAt < $1.updatedAt }
    }

    // MARK: Last used

    private static let lastKey = "share.lastConductor"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: ShareInbox.groupId) }

    static var lastUsed: String? {
        get { defaults?.string(forKey: lastKey) }
        set { defaults?.set(newValue, forKey: lastKey) }
    }
}
