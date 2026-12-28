import Foundation

/// The iPad's windows and the Mac's split of the same name: what a change on the Mac does here.
enum SplitLink {
    enum Follow: Equatable {
        case keep
        /// Show these conversations.
        case take([String])
        /// Taken apart on the Mac.
        case gone
    }

    /// A Mac split can be the iPad's only when all of it fits: writing back a part would close the rest over there.
    static func fits(_ split: WireSplit, shown: Int) -> Bool {
        split.tiles.count == shown && shown <= IPadSplit.max
    }

    /// `unsaved`: the iPad's own change is still on its way, and wins.
    static func follow(windows: [String], id: String?, splits: [WireSplit], unsaved: Bool) -> Follow {
        guard let id, windows.count >= 2, !unsaved else { return .keep }
        guard let split = splits.first(where: { $0.id == id }) else { return .gone }
        let now = split.tiles.map(\.chatId)
        return now == windows ? .keep : .take(now)
    }
}
