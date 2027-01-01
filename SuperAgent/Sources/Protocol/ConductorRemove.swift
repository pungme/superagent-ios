import Foundation

/// Removing a project's Conductor from the phone (the Mac's `conductor: 10`, 2026-12-01). The words mirror the
/// Mac's sheet (desktop `shared/conductor-remove.ts` `removeWords`), so both ask the same question.
///
/// What it does is the Mac's: Main stops; the project, Main's chat and every agent's chat stay; agents that are
/// working keep working as ordinary chats; no folder, worktree or branch is touched. Undo is offered for a few
/// seconds (`conductor.restore`).
struct WireRemoveAgent: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var title: String
    /// "WD-299" or "#142", as the cards name it.
    var ref: String
    var id: String { chatId }
}

/// `conductor.removePreview`: what the confirm sheet needs.
struct WireRemovePreview: Codable, Hashable, Sendable, Identifiable {
    var workspaceId: String
    var name: String
    /// Open agents connected to it.
    var agents: Int
    /// Agents running now: they keep running.
    var running: [WireRemoveAgent]
    var id: String { workspaceId }
}

enum ConductorRemove {
    /// The first Conductor level that answers `conductor.remove`.
    static let level = 10
    /// How long Undo stays offered.
    static let undoSeconds: Double = 8

    struct Words: Equatable {
        var title: String
        var stops: [String]
        var stays: [String]
        var runningHead: String?
        var confirm: String
        var done: String
    }

    static func words(name rawName: String, agents: Int, running: Int, today: Date = Date()) -> Words {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "this project" : trimmed
        func plural(_ n: Int, _ one: String) -> String { "\(n) \(n == 1 ? one : one + "s")" }
        return Words(
            title: "Remove the Conductor from \(name)?",
            stops: [
                "The Conductor chat stops, and stops starting, routing to and checking on agents.",
                "\(name) leaves the Conductor list here and on your Mac."
            ],
            stays: [
                "\(name) and all its chats stay.",
                agents > 0
                    ? "Its \(plural(agents, "agent")) become\(agents == 1 ? "s" : "") ordinary chats of the project, with their worktrees and branches."
                    : "Worktrees and branches stay. Nothing is deleted from disk.",
                "The Conductor's conversation stays in the project's chats, as \"\(endedTitle(today))\"."
            ],
            runningHead: running > 0 ? "\(plural(running, "agent")) \(running == 1 ? "is" : "are") working and will keep going:" : nil,
            confirm: "Remove Conductor",
            done: "Removed the Conductor from \(name)"
        )
    }

    /// The old Main chat's new title on the Mac (`endedTitle`).
    static func endedTitle(_ at: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return "Earlier Conductor (\(f.string(from: at)))"
    }
}
