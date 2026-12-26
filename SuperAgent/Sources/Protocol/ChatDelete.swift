import Foundation

/// Deleting a conversation that has its own copy of the project: the copy goes with it, and so would work in it that
/// was not kept. The Mac's window asks Keep / Throw away / Cancel; so does the phone (2026-12-26, the Mac's
/// `conductor: 16`, desktop `main/companion/chat-delete.ts`). The Mac refuses to delete such a chat without the answer.
enum ChangesAnswer: String, Sendable {
    /// Nothing answered yet: delete it if there is nothing to lose, else say what there is.
    case ask, keep
    case throwAway = "throw"
}

/// What the Mac answers to `chat.delete`.
struct WireChatDelete: Codable, Hashable, Sendable {
    struct Unkept: Codable, Hashable, Sendable {
        /// false: the Mac could not read the copy, so it cannot tell, and cannot keep it either.
        var readable: Bool
        /// The changed ones, in a project that is a folder of repos.
        var repos: [String]
    }
    var deleted: Bool
    var unkept: Unkept?
    var notKept: String?
}

enum ChatDeleteOutcome: Equatable, Sendable {
    case deleted
    /// Not deleted: the person has to say what happens to the changes.
    case question(ChangesQuestion)
    /// Keep did not go through; why, in the Mac's words. The chat is still there.
    case notKept(String)

    init(_ w: WireChatDelete) {
        if w.deleted { self = .deleted }
        else if let u = w.unkept { self = .question(u.readable ? .changes(repos: u.repos) : .unreadable) }
        else { self = .notKept(w.notKept ?? "The Mac couldn't keep the changes.") }
    }
}

enum ChangesQuestion: Equatable, Sendable {
    case changes(repos: [String])
    case unreadable
    /// The Mac is from before the question and would delete without a word. Nothing was sent to it.
    case macTooOld

    /// The first Mac that asks.
    static let level = 16

    /// Whether a chat's delete must stop at the phone, because this Mac would not ask.
    static func mustWarn(chat: WireChat?, level: Int) -> Bool {
        guard level < Self.level else { return false }
        // nil: a Mac too old to say where the chat works. Not known is not safe.
        guard let cwd = chat?.cwd else { return true }
        return cwd.replacingOccurrences(of: "\\", with: "/").contains("/.worktrees/")
    }

    var canKeep: Bool { if case .changes = self { true } else { false } }

    var title: String {
        canKeep ? "This chat has changes you haven't kept" : "This chat may have changes you haven't kept"
    }

    var message: String {
        switch self {
        case .changes(let repos) where repos.count > 1:
            "Keep adds them to \(repos.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))), as one change in each. Throw away deletes them."
        case .changes(let repos):
            "Keep adds them to \(repos.first ?? "the project") as one change. Throw away deletes them."
        case .unreadable:
            "The Mac can't read this chat's copy of the project, so it can't add them. Throw away deletes the chat and whatever is in its copy."
        case .macTooOld:
            "Superagent on your Mac is too old to check from here. Update it, or delete the chat on the Mac, to be able to keep them. Throw away deletes the chat and any changes in it."
        }
    }
}
