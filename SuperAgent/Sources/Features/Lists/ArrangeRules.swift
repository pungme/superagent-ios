import Foundation

/// Your own order of projects and groups, as one flat list: a group's name, then its projects. What a drag in that list
/// means is worked out here, apart from the screen, so it can be tested.
enum ArrangeRow: Hashable, Identifiable {
    case group(id: String, name: String)
    case project(WireWorkspace)

    var id: String {
        switch self {
        case let .group(id, _): "group:" + id
        case let .project(ws): "project:" + ws.id
        }
    }
}

enum ArrangeMove: Equatable {
    /// Into `group`, before that project, or last for nil.
    case project(String, group: String, before: String?)
    /// Before that group, or last for nil.
    case group(String, before: String?)
}

enum ArrangeRules {
    /// Projects in no group come first, as in the list; browser tabs have their own place and are not here.
    static func rows(_ tree: [WireGroup]) -> [ArrangeRow] {
        let groups = tree.filter { $0.id != "computer" && $0.name != ListRules.tabsGroup }
        let ordered = groups.filter { $0.name == ListRules.flatGroup } + groups.filter { $0.name != ListRules.flatGroup }
        return ordered.flatMap { g in
            [ArrangeRow.group(id: g.id, name: g.name == ListRules.flatGroup ? "" : g.name)] + g.workspaces.map { .project($0) }
        }
    }

    /// The row at `from`, let go before what is now at `to` (as List's onMove says it). nil: nothing changes.
    static func move(_ rows: [ArrangeRow], from: Int, to: Int) -> ArrangeMove? {
        guard rows.indices.contains(from), (0...rows.count).contains(to) else { return nil }
        switch rows[from] {
        case let .project(ws):
            // Above the first name there is no group: the first one takes it.
            let at = max(to, 1)
            guard at != from, at != from + 1 else { return nil }
            var group: String?
            for r in rows[..<min(at, rows.count)] { if case let .group(id, _) = r { group = id } }
            guard let group else { return nil }
            var before: String?
            if at < rows.count, case let .project(next) = rows[at] { before = next.id }
            return .project(ws.id, group: group, before: before)
        case let .group(id, name):
            guard !name.isEmpty else { return nil }
            // A group moves whole, so let go among another's projects it goes after them.
            let names: [(at: Int, id: String)] = rows.enumerated().compactMap { i, r in
                if case let .group(g, n) = r, !n.isEmpty { return (i, g) }
                return nil
            }
            let next = names.first { $0.at >= to && $0.id != id }?.id
            let now = names.firstIndex { $0.id == id }.flatMap { $0 + 1 < names.count ? names[$0 + 1].id : nil }
            return next == now ? nil : .group(id, before: next)
        }
    }

    /// The tree after it, shown at once; the Mac's own follows.
    static func apply(_ m: ArrangeMove, to tree: [WireGroup]) -> [WireGroup] {
        var tree = tree
        switch m {
        case let .project(id, group, before):
            guard let ws = tree.flatMap(\.workspaces).first(where: { $0.id == id }), tree.contains(where: { $0.id == group }) else { return tree }
            for i in tree.indices { tree[i].workspaces.removeAll { $0.id == id } }
            let g = tree.firstIndex { $0.id == group }!
            let at = before.flatMap { b in tree[g].workspaces.firstIndex { $0.id == b } } ?? tree[g].workspaces.count
            tree[g].workspaces.insert(ws, at: at)
        case let .group(id, before):
            guard let from = tree.firstIndex(where: { $0.id == id }) else { return tree }
            let g = tree.remove(at: from)
            tree.insert(g, at: before.flatMap { b in tree.firstIndex { $0.id == b } } ?? tree.count)
        }
        return tree
    }
}
