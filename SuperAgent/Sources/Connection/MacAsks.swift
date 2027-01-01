#if !SHARE_EXTENSION
import Foundation

/// Asking the Mac to close or delete an agent, and answering its questions (Protocol/MacAsk.swift).
extension Connection {
    var macAsksSupported: Bool { machine.id == "harness" || conductorLevel >= WireMacAsk.level }

    /// `kind`: "close" or "delete". Returns the Mac's question when it has one; what it said goes in the line at the bottom.
    func openMacAsk(_ kind: String, workspaceId: String, chatId: String) async -> WireMacAsk? {
        do {
            let r: MacAskReply
            if machine.id == "harness" {
                #if DEBUG
                r = harnessMacAskOpen(kind, workspaceId: workspaceId, chatId: chatId)
                #else
                return nil
                #endif
            } else if macAsksSupported {
                r = try await rpc("macAsk.open", .object(["kind": .string(kind), "workspaceId": .string(workspaceId), "chatId": .string(chatId)]),
                                  as: MacAskReply.self)
            } else {
                // An older Mac: it closes what holds nothing, and says so when it will not.
                guard kind == "close" else { return nil }
                try await conductorSession(workspaceId: workspaceId, chatId: chatId, action: "close")
                return nil
            }
            macAskSaid(r.text)
            return r.ask
        } catch {
            macAskSaid(error.localizedDescription)
            return nil
        }
    }

    /// Throws what to say; nothing was changed then.
    func answerMacAsk(_ ask: WireMacAsk, button: String, ids: [String]) async throws -> WireMacAsk? {
        #if DEBUG
        if machine.id == "harness" {
            let r = harnessMacAskAnswer(ask, button: button, ids: ids)
            macAskSaid(r.text)
            return r.ask
        }
        #endif
        let r = try await rpc("macAsk.answer", .object(["id": .string(ask.id), "button": .string(button), "ids": .array(ids.map { .string($0) })]),
                              as: MacAskReply.self)
        // With a new question the words belong on it, not under it.
        if r.ask == nil { macAskSaid(r.text) }
        if var next = r.ask {
            if let t = r.text { next.text = "\(t)\n\n\(next.text)" }
            return next
        }
        return nil
    }

    func macAskSaid(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        bulkDelete.note = .init(id: "mac-ask-\(UUID().uuidString)", text: text, undo: nil, until: Date.now.addingTimeInterval(6))
    }
}
#endif
