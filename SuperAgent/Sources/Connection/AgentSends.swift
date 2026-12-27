import Foundation

/// What `conductor.send` did on the Mac before the words went to the agent, for a message from an
/// agent's sheet that travels as `chat.send` (the one method that takes a repeated id once):
///
/// - the agent waits on a question: the words are its answer, claimed first, so every copy of the
///   question closes and nobody answers it twice;
/// - it waits on an expired sign-in and the words are "Sign in": the Mac opens that window instead.
///
/// Both go through `asks.answer` (Conductor level 6). An older Mac gets the words as a plain message.
struct AgentRoute: Codable, Hashable, Sendable {
    let workspaceId: String
    /// The question these words answer, once one was found.
    var question: AskChoices?
    /// `asks.answer` left the phone and its answer has not come: ask what became of it first.
    var asked = false
    /// Nothing left to answer: it is an ordinary message now.
    var settled = false
    /// The person pressed Retry.
    var again = false

    init(workspaceId: String) { self.workspaceId = workspaceId }

    var pending: Bool { !settled }
    var signInUnsure: Bool { asked && !settled && question?.isSignIn == true }

    /// The Mac's rule for a reply that means "sign it in" (shared/auth-expired.ts, `isSignInAnswer`).
    static func meansSignIn(_ text: String) -> Bool {
        text.range(of: #"^\s*sign ?in(?: again)?(?: on (?:the|my) mac)?\s*\.?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

extension AskChoices {
    /// The Mac's own question on an agent whose sign-in expired: one button, "Sign in".
    var isSignIn: Bool { options.count == 1 && options[0].label == "Sign in" }
}

extension Connection {
    /// Answer the agent's open question with these words, if it has one. True: they still go into the
    /// chat as a message. False: the Mac did everything. Throws `gone` when somebody answered before.
    func answersFirst(chatId: String, id: String) async throws -> Bool {
        guard conductorLevel >= 6, let m = outgoing(chatId: chatId, id: id), let r = m.route, r.pending,
              m.triedAt == nil, m.images.isEmpty else { return true }
        func note(_ change: (inout AgentRoute) -> Void) {
            changeOutgoing(chatId: chatId, id: id) { if $0.route != nil { change(&$0.route!) } }
        }
        let question: AskChoices
        if r.asked, let q = r.question, !q.isSignIn {
            let ask = AskLink.Ask(messageId: "", index: 0, at: nil, choices: q, open: true)
            guard let view = await askViews(chatId: chatId, asks: [ask])?.first else {
                throw state == .connected ? RpcError(code: "timeout", message: "the Mac did not answer") : RpcError(code: RpcError.dropped, message: "the link dropped")
            }
            if view.settled {
                note { $0.settled = true }
                guard view.via == "phone", Self.isAnswer(view.choice ?? [], m.text) else { throw Self.answeredAlready }
                answeredHere.insert(chatId + AskHolds.sig(q))
                return true
            }
            question = q
        } else {
            let open = try await openQuestion(chatId: chatId, workspaceId: r.workspaceId)
            // "Sign in" that went unanswered did arrive: the agent waits on no sign-in any more.
            if r.signInUnsure, open?.isSignIn != true { return false }
            guard let open, !open.isSignIn || AgentRoute.meansSignIn(m.text) else {
                note { $0.settled = true }
                return true
            }
            question = open
        }
        // Discarded while it was looked up: nothing is claimed for it.
        guard outgoing(chatId: chatId, id: id)?.status == .sending else { return true }
        note { $0.question = question; $0.asked = true; $0.again = false }
        let key = chatId + AskHolds.sig(question)
        do {
            let route = try await askAnswer(chatId: chatId, at: nil, choices: question, text: m.text, open: true)
            if route == "agent" { return false }
            note { $0.settled = true }
            answeredHere.insert(key)
            return true
        } catch let e as RpcError where e.code == "gone" {
            note { $0.settled = true }
            // By the message just before this one: this is the next thing said, not a second answer.
            if answeredHere.contains(key) { return true }
            throw Self.answeredAlready
        } catch let e as RpcError where !e.unanswered {
            note { $0.asked = false }
            throw e
        }
    }

    /// Retry then sends the words as an ordinary message.
    private static let answeredAlready = RpcError(code: "gone", message: "that question was answered already")

    /// What the Mac recorded for a claim is the options named in the words, or the words themselves.
    private static func isAnswer(_ choice: [String], _ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !choice.isEmpty && (choice == [t] || choice.allSatisfy { t.localizedCaseInsensitiveContains($0) })
    }

    /// The question this agent waits on right now, read fresh: the sheet's copy may be minutes old.
    private func openQuestion(chatId: String, workspaceId: String) async throws -> AskChoices? {
        do {
            return try await conductorState(workspaceId: workspaceId).sessions.first { $0.chatId == chatId }?.ask?.choices
        } catch let e as RpcError where e.unanswered || e == .notConnected {
            throw e
        } catch {
            return nil // no Conductor there any more: an ordinary message
        }
    }
}
