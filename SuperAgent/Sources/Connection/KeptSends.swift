import Foundation

/// Words typed on this phone stay until the Mac has them (code audit B1, 2026-12-25: "send when it's
/// done", save for later and "Ask for a report" cleared the words and dropped the error).
///
/// What may go again on its own follows from what the Mac does with a repeat. `chat.send` takes a
/// repeated `localId` once and `saved.add` keeps one copy of a text, so those are safe to repeat.
/// `chat.queueSend` knows no id: when it went unanswered the Mac may hold the message already, so the
/// words stay on screen and only the person decides.

/// "Ask for a report" that did not reach the Mac. The same id goes again.
struct ReportAsk: Equatable, Sendable {
    let id: String
    let chatId: String
    let title: String
    let text: String
    let why: String
}

/// A prompt set aside that the Mac has not confirmed. `why`: the last attempt failed.
struct UnsavedPrompt: Equatable, Sendable {
    var prompt: WireSavedPrompt
    var why: String?
}

extension RpcError {
    /// It left the phone and was never answered: the Mac may have done it.
    var unanswered: Bool { [Self.dropped, "timeout", "closed"].contains(code) }
}

extension Connection {
    /// Why a send failed, in words that read on after "Not queued: ".
    static func why(_ error: Error) -> String {
        guard let e = error as? RpcError else { return error.localizedDescription }
        return e.code == "unavailable" && e.message == "not connected" ? "your Mac is not connected" : e.message
    }

    // MARK: Send when it's done

    /// Hold a message on the Mac to send once this chat's current turn ends.
    /// The Mac is what actually sends it — this phone can close, background,
    /// or lose the network entirely and the message still goes out. Until the Mac
    /// says it holds it, the row here is the only copy, and it stays.
    @discardableResult
    func queueSend(chatId: String, text: String) async throws -> HeldSend? {
        let row = HeldSend(id: "local-" + UUID().uuidString, text: text, phase: .sending)
        transcripts[chatId, default: Transcript()].heldSends.append(row)
        return try await hold(chatId: chatId, row)
    }

    /// "Try again" on a row the Mac certainly does not have.
    func retryQueued(chatId: String, id: String) {
        guard let row = transcripts[chatId]?.heldSends.first(where: { $0.id == id }),
              case .failed(_, unsure: false) = row.phase else { return }
        setHeld(chatId, id) { $0.phase = .sending }
        Task { _ = try? await hold(chatId: chatId, row) }
    }

    func cancelQueuedSend(chatId: String, id: String) async throws {
        let row = transcripts[chatId]?.heldSends.first { $0.id == id }
        transcripts[chatId]?.heldSends.removeAll { $0.id == id }
        // Never confirmed: the Mac knows no such id.
        if let row, row.phase != .held { return }
        _ = try await rpc("chat.cancelQueuedSend", .object(["chatId": .string(chatId), "id": .string(id)]))
    }

    private func hold(chatId: String, _ row: HeldSend) async throws -> HeldSend? {
        do {
            if machine.id == "harness" {
                try await Self.harnessAskMac()
                setHeld(chatId, row.id) { $0.phase = .held }
                return row
            }
            let result = try await rpc("chat.queueSend", .object(["chatId": .string(chatId), "text": .string(row.text)]))
            guard case .object(let o) = result, case .string(let id)? = o["id"] else {
                // Nothing was running: the Mac sent it at once.
                transcripts[chatId]?.heldSends.removeAll { $0.id == row.id }
                return nil
            }
            let held = HeldSend(id: id, text: row.text)
            setHeld(chatId, row.id) { $0 = held }
            return held
        } catch {
            let unsure = (error as? RpcError)?.unanswered ?? false
            setHeld(chatId, row.id) { $0.phase = .failed(Self.why(error), unsure: unsure) }
            throw error
        }
    }

    private func setHeld(_ chatId: String, _ id: String, _ change: (inout HeldSend) -> Void) {
        guard let i = transcripts[chatId]?.heldSends.firstIndex(where: { $0.id == id }) else { return }
        change(&transcripts[chatId]!.heldSends[i])
    }

    // MARK: Save for later

    func addSaved(chatId: String, text: String) async throws {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        // Shown at once, and kept beside whatever list the Mac sends until that list has it.
        let now = Date().timeIntervalSince1970 * 1000
        let p = WireSavedPrompt(id: "local-\(UUID().uuidString)", text: t, at: now)
        unsavedPrompts[chatId] = [UnsavedPrompt(prompt: p)] + (unsavedPrompts[chatId] ?? []).filter { $0.prompt.text != t }
        savedPrompts[chatId] = [p] + (savedPrompts[chatId] ?? []).filter { $0.text != t }
        try await pushSaved(chatId, p)
    }

    /// The Mac's list of a chat's saved prompts, with what it does not have yet kept in front.
    func takeSaved(_ chatId: String, _ list: [WireSavedPrompt]) {
        let missing = (unsavedPrompts[chatId] ?? []).filter { u in !list.contains { $0.text == u.prompt.text } }
        unsavedPrompts[chatId] = missing.isEmpty ? nil : missing
        savedPrompts[chatId] = missing.map(\.prompt) + list
    }

    func removeSaved(chatId: String, id: String) async throws {
        savedPrompts[chatId]?.removeAll { $0.id == id }
        if unsavedPrompts[chatId]?.contains(where: { $0.prompt.id == id }) == true {
            unsavedPrompts[chatId]?.removeAll { $0.prompt.id == id }
            return
        }
        if machine.id == "harness" { return }
        let list = try await rpc("saved.remove", .object(["chatId": .string(chatId), "id": .string(id)]), as: [WireSavedPrompt].self)
        takeSaved(chatId, list)
    }

    /// Why a prompt set aside in this chat is not on the Mac yet, or nil.
    func savedTrouble(_ chatId: String) -> String? { unsavedPrompts[chatId]?.lazy.compactMap(\.why).first }

    /// Prompts the Mac did not take go again: the link is back, or "Try again".
    func flushSaved(chatId only: String? = nil) {
        for (chatId, list) in unsavedPrompts where only == nil || only == chatId {
            // Oldest first, so the newest ends up on top of the Mac's list too.
            let again = list.filter { $0.why != nil }.reversed().map(\.prompt)
            guard !again.isEmpty else { continue }
            for p in again { setUnsaved(chatId, p.id, why: nil) }
            Task { for p in again { try? await pushSaved(chatId, p) } }
        }
    }

    private func pushSaved(_ chatId: String, _ p: WireSavedPrompt) async throws {
        do {
            if machine.id == "harness" {
                try await Self.harnessAskMac()
                unsavedPrompts[chatId] = nil
                return
            }
            let list = try await rpc("saved.add", .object(["chatId": .string(chatId), "text": .string(p.text)]), as: [WireSavedPrompt].self)
            takeSaved(chatId, list)
        } catch {
            setUnsaved(chatId, p.id, why: Self.why(error))
            throw error
        }
    }

    private func setUnsaved(_ chatId: String, _ id: String, why: String?) {
        guard let i = unsavedPrompts[chatId]?.firstIndex(where: { $0.prompt.id == id }) else { return }
        unsavedPrompts[chatId]![i].why = why
    }

    // MARK: Ask for a report

    var failedReport: ReportAsk? { failedReports.values.min { $0.id < $1.id } }

    /// The Conductor's short note to a stopped agent. True only once the Mac has it; otherwise it is in
    /// `failedReports` with the reason. Never kept to go later on its own: by then the agent may be at
    /// work again. `id`: the failed one going again (the Mac takes a repeated id once).
    @discardableResult
    func askForReport(chatId: String, title: String, text: String, id: String? = nil) async -> Bool {
        guard askingReports.insert(chatId).inserted else { return false }
        defer { askingReports.remove(chatId) }
        let id = id ?? failedReports[chatId]?.id ?? MessageOrigin.newId()
        failedReports[chatId] = nil
        do {
            if machine.id == "harness" { try await conductorSend(chatId: chatId, text: text) }
            else { try await sendMessageNow(chatId: chatId, text: text, localId: id) }
            return true
        } catch {
            failedReports[chatId] = ReportAsk(id: id, chatId: chatId, title: title, text: text, why: Self.why(error))
            return false
        }
    }
}
