import Foundation
import Testing
@testable import SuperAgent

/// Deleting a chat with changes that were not kept (Protocol/ChatDelete.swift), against what the Mac answers
/// (desktop main/companion/chat-delete.ts).
struct ChatDeleteTests {
    private func outcome(_ json: String) throws -> ChatDeleteOutcome {
        ChatDeleteOutcome(try JSONDecoder().decode(WireChatDelete.self, from: Data(json.utf8)))
    }

    private func chat(cwd: String?) -> WireChat {
        WireChat(id: "c", workspaceId: "w", title: nil, updatedAt: 0, live: false, preview: nil, cwd: cwd)
    }

    @Test func whatTheMacAnswers() throws {
        #expect(try outcome(#"{"deleted":true}"#) == .deleted)
        #expect(try outcome(#"{"deleted":false,"unkept":{"readable":true,"repos":["web"]}}"#) == .question(.changes(repos: ["web"])))
        #expect(try outcome(#"{"deleted":false,"unkept":{"readable":false,"repos":[]}}"#) == .question(.unreadable(why: nil)))
        #expect(try outcome(#"{"deleted":false,"unkept":{"readable":false,"repos":[],"why":"Its branch is gone."}}"#) == .question(.unreadable(why: "Its branch is gone.")))
        #expect(try outcome(#"{"deleted":false,"notKept":"It clashes."}"#) == .notKept("It clashes."))
        // Whatever a newer Mac adds, "not deleted" is never read as deleted.
        #expect(try outcome(#"{"deleted":false,"later":1}"#) != .deleted)
    }

    @Test func theAnswersAsTheMacReadsThem() {
        #expect([ChangesAnswer.ask, .keep, .throwAway].map(\.rawValue) == ["ask", "keep", "throw"])
    }

    @Test func keepIsOfferedOnlyWhenTheMacCanKeep() {
        #expect(ChangesQuestion.changes(repos: []).canKeep)
        #expect(!ChangesQuestion.unreadable(why: nil).canKeep && !ChangesQuestion.macTooOld.canKeep)
        #expect(ChangesQuestion.unreadable(why: "Its branch is gone.").message == "Its branch is gone. Throw away deletes the chat and whatever is in its copy.")
        #expect(ChangesQuestion.changes(repos: []).message == "Keep adds them to the project as one change. Throw away deletes them.")
        #expect(ChangesQuestion.changes(repos: ["api", "web"]).message == "Keep adds them to api and web, as one change in each. Throw away deletes them.")
    }

    @Test func anOlderMacIsNotSentADeleteItWouldNotAskAbout() {
        let own = "/Users/you/p/.worktrees/footer"
        #expect(ChangesQuestion.mustWarn(chat: chat(cwd: own), inBrowserProject: false, level: 15))
        #expect(ChangesQuestion.mustWarn(chat: chat(cwd: #"C:\p\.worktrees\footer"#), inBrowserProject: true, level: 0))
        #expect(ChangesQuestion.mustWarn(chat: chat(cwd: nil), inBrowserProject: false, level: 15))
        #expect(ChangesQuestion.mustWarn(chat: nil, inBrowserProject: false, level: 15))
        // The list says it is in the project folder; it may be behind (the copy was just cut).
        #expect(ChangesQuestion.mustWarn(chat: chat(cwd: ""), inBrowserProject: false, level: 15))
        // A browser project's chats have no copy to lose.
        #expect(!ChangesQuestion.mustWarn(chat: chat(cwd: ""), inBrowserProject: true, level: 15))
        #expect(!ChangesQuestion.mustWarn(chat: chat(cwd: own), inBrowserProject: false, level: 16))
    }

    /// On an older Mac nothing leaves the phone, and the chat stays in the list, until Throw away.
    @MainActor @Test func theConnectionStopsBeforeAnOlderMac() async throws {
        let c = Connection.sidebarHarness()
        // The stand-in Mac reports level 3 and does not say where its chats work.
        #expect(c.conductorLevel < ChangesQuestion.level && c.chats.contains { $0.id == "c6" })
        #expect(try await c.deleteChat(chatId: "c6", changes: .ask) == .question(.macTooOld))
        #expect(try await c.deleteChat(chatId: "c6", changes: .keep) == .question(.macTooOld))
        #expect(c.chats.contains { $0.id == "c6" })
        #expect(try await c.deleteChat(chatId: "c6", changes: .throwAway) == .deleted)
        #expect(!c.chats.contains { $0.id == "c6" })
    }
}
