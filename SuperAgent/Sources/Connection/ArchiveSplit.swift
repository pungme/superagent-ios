import Foundation

/// What the lists show and what the Archive holds. A chat of an archived project goes with its project, so the
/// Archive names only the chats that were archived by themselves.
struct ArchiveSplit {
    var tree: [WireGroup]
    var chats: [WireChat]
    var archivedProjects: [WireWorkspace] = []
    var archivedChats: [WireChat] = []

    init(tree: [WireGroup], chats: [WireChat]) {
        self.tree = tree
        self.chats = chats
        archivedProjects = tree.flatMap(\.workspaces).filter(\.isArchived)
        // Nearly always nothing: this runs on every push of the list.
        guard !archivedProjects.isEmpty || chats.contains(where: \.isArchived) else { return }
        let gone = Set(archivedProjects.map(\.id))
        if !gone.isEmpty {
            self.tree = tree.map { g in var g = g; g.workspaces.removeAll(where: \.isArchived); return g }
        }
        self.chats = chats.filter { !$0.isArchived && !gone.contains($0.workspaceId) }
        archivedChats = chats.filter { $0.isArchived && !gone.contains($0.workspaceId) }
    }
}

extension Connection {
    /// Every workspace's chats and projects, without the archived ones: for ⌘K and the share sheet.
    var listed: ArchiveSplit { ArchiveSplit(tree: tree, chats: chats) }
}
