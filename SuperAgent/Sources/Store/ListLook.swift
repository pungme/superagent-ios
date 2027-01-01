import Foundation

/// How the person left the app's list: the workspace on screen, what is folded, what is read, the accent.
/// Those live in the app's own settings, which the share sheet cannot see, so the app lends them through the app
/// group and the sheet takes them into its own settings before it draws. One way only: a fold or a workspace
/// changed in the sheet is the sheet's, and gone the next time.
enum ListLook {
    private static let shared = ["accent", "sidebar.conductorOpen", "sidebar.reposOpen", "sidebar.foldedProjects",
                                 "sidebar.collapsedGroups", "sidebar.chatsCollapsed", "sidebar.favoritesAll"]
    private static func keys(_ machineId: String) -> [String] { shared + ["space.active.\(machineId)", "seen:\(machineId)"] }
    private static var group: UserDefaults? { UserDefaults(suiteName: ShareInbox.groupId) }

    static func lend(_ machineId: String, from own: UserDefaults = .standard) {
        guard let group else { return }
        for k in keys(machineId) { put(own.object(forKey: k), "list." + k, group) }
    }
    static func borrow(_ machineId: String, to own: UserDefaults = .standard) {
        guard let group else { return }
        for k in keys(machineId) { put(group.object(forKey: "list." + k), k, own) }
    }
    static func forget(_ machineId: String) {
        for k in ["space.active.\(machineId)", "seen:\(machineId)"] { group?.removeObject(forKey: "list." + k) }
    }

    private static func put(_ value: Any?, _ key: String, _ to: UserDefaults) {
        if let value { to.set(value, forKey: key) } else { to.removeObject(forKey: key) }
    }
}
