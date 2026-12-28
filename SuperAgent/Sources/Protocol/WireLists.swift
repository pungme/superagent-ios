import Foundation

// Package C, lists and branches: the answers of `lists.*` (desktop shared/companion-protocol.ts).

/// When each archived chat and project was archived, newest first.
struct WireArchive: Codable, Hashable, Sendable {
    struct Chat: Codable, Hashable, Sendable { var id: String; var archivedAt: Double }
    struct Project: Codable, Hashable, Sendable { var id: String; var archivedAt: Double; var chats: Int }
    var chats: [Chat] = []
    var projects: [Project] = []
}

/// A chat's own copy of the project against the project.
struct WireChatChanges: Codable, Hashable, Sendable {
    struct File: Codable, Hashable, Sendable, Identifiable {
        var path: String
        /// "added" | "changed" | "deleted"
        var how: String
        var id: String { path }
    }
    /// "none" | "changes" | "unknown" (then `why` says so in words)
    var state: String
    var base: String?
    var commits: Int
    var files: [File]
    /// Of all changed files; `files` are the first of them.
    var total: Int
    var repos: [String]?
    /// What was looked at: throwing away takes this and nothing newer.
    var rev: String
    var working: Bool?
    var why: String?
}

struct WireKeepResult: Codable, Hashable, Sendable {
    var kept: Bool
    var nothing: Bool?
    var repos: [String]?
    var why: String?
    /// The reason is a clash: the agent can be asked to sort it out.
    var clash: Bool?
    var repo: String?
}

struct WireThrowResult: Codable, Hashable, Sendable {
    var thrown: Bool
    var why: String?
    /// Something was written since it was looked at.
    var moved: Bool?
}

/// What deleting a branch would lose.
struct WireBranchLoss: Codable, Hashable, Sendable {
    var branch: String
    var base: String?
    var commits: Int
    var subjects: [String]
    var unsaved: Int
    var folder: String?
    var rev: String
    /// It cannot be deleted, in words.
    var refused: String?
    /// The Mac could not read it, so the counts mean nothing; `refused` says why.
    var unknown: Bool?
    var canMerge: Bool?
}

struct WireAheadBehind: Codable, Hashable, Sendable {
    var ahead: Int
    var behind: Int
    /// "↑2 ↓1", or nil when level.
    var mark: String? {
        let bits = [ahead > 0 ? "↑\(ahead)" : nil, behind > 0 ? "↓\(behind)" : nil].compactMap { $0 }
        return bits.isEmpty ? nil : bits.joined(separator: " ")
    }
    var spoken: String {
        [ahead > 0 ? "\(ahead) to push" : nil, behind > 0 ? "\(behind) to pull" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The sentences of Keep, Throw away and Delete branch: what goes, counted, never vague.
enum ListsWords {
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }

    /// "3 files · 2 commits"
    static func size(_ c: WireChatChanges) -> String {
        [count(c.total, "file"), c.commits > 0 ? count(c.commits, "commit") : nil].compactMap { $0 }.joined(separator: " · ")
    }

    static func throwAway(_ c: WireChatChanges) -> String {
        let names = c.files.prefix(3).map { ($0.path as NSString).lastPathComponent }
        let more = c.total - names.count
        let list = names.joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
        let commits = c.commits > 0 ? " and \(count(c.commits, "commit"))" : ""
        return "This chat's changes to \(count(c.total, "file"))\(commits) are lost: \(list). They can't be brought back. The chat stays."
    }

    static func deleteBranch(_ b: WireBranchLoss) -> String {
        var lost: [String] = []
        if b.commits > 0 { lost.append("\(count(b.commits, "commit")) that \(b.commits == 1 ? "is" : "are") not in \(b.base ?? "another branch")") }
        if b.unsaved > 0 { lost.append("\(count(b.unsaved, "file")) never committed") }
        if lost.isEmpty { return b.base.map { "Nothing is lost: everything on it is in \($0)." } ?? "Nothing is lost." }
        return "This loses \(lost.joined(separator: " and ")). It can't be brought back."
    }

    /// What the Mac's window sends the agent when Keep clashes (renderer state.ts `keepChatChanges`).
    static func sortOut(repo: String?) -> String {
        "Keeping this chat's changes failed\(repo.map { " in \($0)" } ?? ""): they conflict with what is already on the branch this chat was created from. "
            + "Please merge that base branch into this one\(repo == nil ? "" : " in that repository"), resolve every conflict, "
            + "check the project still builds, and commit the result. Tell me when it is ready to keep again."
    }
}
