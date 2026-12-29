import Foundation

/// Package A's answers from the Mac (`agents.*` in its companion-protocol.ts), and what `conductor.get` says beside the agents.

/// The project's own main is behind its remote ("main is 5 commits behind origin").
struct WireMainBehind: Codable, Hashable, Sendable {
    var branch: String
    var remote: String
    var behind: Int
    var words: String {
        "\(branch) is \(behind) \(behind == 1 ? "commit" : "commits") behind \(remote.split(separator: "/").first.map(String.init) ?? remote)."
    }
}

/// A chat of the project a Conductor could take over.
struct WireLooseChat: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var title: String
    var id: String { chatId }
}

/// What an agent did: its last report whole, its last steps, and the commits that are not on main.
struct WireAgentDetails: Codable, Hashable, Sendable {
    struct Line: Codable, Hashable, Sendable { var text: String; var at: Double; var notice: Bool? = nil }
    struct Step: Codable, Hashable, Sendable { var at: Double; var tool: String? = nil; var text: String }
    struct Commit: Codable, Hashable, Sendable { var sha: String; var subject: String; var at: Double }
    var report: Line?
    /// The report is longer than what the Mac could send.
    var reportCut: Bool?
    var steps: [Step]
    var instruction: Line?
    var background: Int
    /// The newest of them; `unmerged` counts all.
    var commits: [Commit]
    var unmerged: Int
    var isEmpty: Bool { report == nil && steps.isEmpty && commits.isEmpty && instruction == nil }
}

struct WireAccountMove: Codable, Hashable, Sendable {
    struct Moved: Codable, Hashable, Sendable { var chatId: String; var account: String }
    var moved: [Moved]
    var why: String?
    /// "3 agents moved to campaigns@.", or why none did.
    var words: String {
        if moved.isEmpty { return why ?? "Nothing was moved." }
        let names = moved.map(\.account).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return "\(moved.count) \(moved.count == 1 ? "agent" : "agents") moved to \(names.joined(separator: " and "))." + (why.map { " \($0)" } ?? "")
    }
}

/// One Conductor's Auto-allow: its agents' permission requests are allowed at once.
struct WireAutoAllowRule: Codable, Hashable, Sendable, Identifiable {
    var workspaceId: String
    var project: String
    var on: Bool
    var keep: Bool
    var id: String { workspaceId }
    var lasts: String { keep ? "Stays on after a restart" : "Until Superagent restarts" }
}

/// `agents.autoAllowRule`: how the rules stand now, and what has to be signed before more is allowed.
struct WireAutoAllowChange: Codable, Sendable {
    var rules: [WireAutoAllowRule]
    var ask: SecureAsk?
}
