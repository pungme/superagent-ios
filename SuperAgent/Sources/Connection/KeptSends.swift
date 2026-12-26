import Foundation

/// Words typed on this phone stay until the Mac has them (code audit B1, 2026-12-25: "send when it's
/// done", save for later and "Ask for a report" cleared the words and dropped the error).
///
/// What may go again on its own follows from what the Mac does with a repeat. `chat.send` takes a
/// repeated `localId` once and `saved.add` keeps one copy of a text, so those are safe to repeat.
/// `chat.queueSend` knows no id: when it went unanswered the Mac may hold the message already, so the
/// words stay on screen and only the person decides. All of it is on disk too (Unsent.swift), so an
/// app closed by iOS loses none of it.

/// "Ask for a report" that did not reach the Mac. The same id goes again.
struct ReportAsk: Equatable, Sendable {
    let id: String
    let chatId: String
    let title: String
    let text: String
    var why: String
}

/// A prompt set aside that the Mac has not confirmed. `why`: the last attempt failed.
struct UnsavedPrompt: Equatable, Sendable {
    var prompt: WireSavedPrompt
    var why: String?
    /// An attempt went unanswered: the Mac may hold it.
    var unsure = false
    /// Attempts since the person last asked. At `autoTries` it waits for "Try again".
    var tries = 0
    static let autoTries = 5
}

/// A saved prompt taken away here while the Mac may still have it, so its list must not bring it
/// back. `macId`: the Mac's own id, for one it had confirmed.
struct RemovedPrompt: Equatable, Sendable {
    let id: String
    let text: String
    var macId: String?

    func covers(_ p: WireSavedPrompt) -> Bool { macId.map { $0 == p.id } ?? (p.text == text) }
}

extension RpcError {
    /// It left the phone and was never answered: the Mac may have done it.
    var unanswered: Bool { [Self.dropped, "timeout", "closed"].contains(code) }
}

extension Connection {
    /// Why a send failed, in words that read on after "Not queued: ".
    static func why(_ error: Error) -> String {
        guard let e = error as? RpcError else { return error.localizedDescription }
        return e == .notConnected ? "your Mac is not connected" : e.message
    }

    // MARK: Send when it's done

    /// Hold a message on the Mac to send once this chat's current turn ends.
    /// The Mac is what actually sends it — this phone can close, background,
    /// or lose the network entirely and the message still goes out. Until the Mac
    /// says it holds it, the row here is the only copy, and it stays.
    @discardableResult
    func queueSend(chatId: String, text: String) async throws -> HeldSend? {
        let row = HeldSend(id: "local-" + UUID().uuidString, text: text, phase: .sending)
        if transcripts[chatId] == nil { transcripts[chatId] = cachedTranscript(chatId) }
        transcripts[chatId, default: Transcript()].heldSends.append(row)
        syncUnsent(chatId)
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
        dropHeld(chatId, id)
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
                dropHeld(chatId, row.id)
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
        syncUnsent(chatId)
    }

    private func dropHeld(_ chatId: String, _ id: String) {
        transcripts[chatId]?.heldSends.removeAll { $0.id == id }
        syncUnsent(chatId)
    }

    // MARK: Save for later

    func addSaved(chatId: String, text: String) async throws {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        // Shown at once, and kept beside whatever list the Mac sends until that list has it.
        let now = Date().timeIntervalSince1970 * 1000
        let p = WireSavedPrompt(id: "local-\(UUID().uuidString)", text: t, at: now)
        // Wanted again: taking it away before no longer counts.
        removedPrompts[chatId]?.removeAll { $0.text == t }
        unsavedPrompts[chatId] = [UnsavedPrompt(prompt: p)] + (unsavedPrompts[chatId] ?? []).filter { $0.prompt.text != t }
        savedPrompts[chatId] = [p] + (savedPrompts[chatId] ?? []).filter { $0.text != t }
        try await pushSaved(chatId, p)
    }

    /// The Mac's list of a chat's saved prompts, with what it does not have yet kept in front and what
    /// was taken away here left out (and taken away there).
    func takeSaved(_ chatId: String, _ list: [WireSavedPrompt]) {
        let gone = removedPrompts[chatId] ?? [], given = list
        let list = given.filter { p in
            guard let r = gone.first(where: { $0.covers(p) }) else { return true }
            removeOnMac(chatId, p.id, r)
            return false
        }
        // The Mac does not have it and nothing is on its way there: no need to watch for it.
        removedPrompts[chatId]?.removeAll { r in !savingNow.contains(r.id) && !given.contains { r.covers($0) } }
        let missing = (unsavedPrompts[chatId] ?? []).filter { u in !list.contains { $0.text == u.prompt.text } }
        unsavedPrompts[chatId] = missing.isEmpty ? nil : missing
        savedPrompts[chatId] = missing.map(\.prompt) + list
        syncUnsent(chatId)
    }

    func removeSaved(chatId: String, id: String) async throws {
        let shown = savedPrompts[chatId]?.first { $0.id == id }
        savedPrompts[chatId]?.removeAll { $0.id == id }
        if let u = unsavedPrompts[chatId]?.first(where: { $0.prompt.id == id }) {
            unsavedPrompts[chatId]?.removeAll { $0.prompt.id == id }
            // On its way, or once unanswered: the Mac may hold it, and says so in a list sooner or later.
            if u.unsure || savingNow.contains(id) {
                removedPrompts[chatId, default: []].append(RemovedPrompt(id: id, text: u.prompt.text))
            }
            syncUnsent(chatId)
            return
        }
        if machine.id == "harness" { return }
        do {
            let list = try await rpc("saved.remove", .object(["chatId": .string(chatId), "id": .string(id)]), as: [WireSavedPrompt].self)
            takeSaved(chatId, list)
        } catch let e as RpcError where e.unanswered || e == .notConnected {
            // Not heard: done when the Mac next lists it.
            if let shown {
                removedPrompts[chatId, default: []].append(RemovedPrompt(id: UUID().uuidString, text: shown.text, macId: id))
                syncUnsent(chatId)
            }
            throw e
        }
    }

    /// The Mac listed a prompt that was taken away here. `r` is done with once the Mac answered.
    private func removeOnMac(_ chatId: String, _ macId: String, _ r: RemovedPrompt) {
        guard savingNow.insert("remove-" + macId).inserted else { return }
        Task {
            defer { savingNow.remove("remove-" + macId) }
            guard (try? await rpc("saved.remove", .object(["chatId": .string(chatId), "id": .string(macId)]))) != nil,
                  !savingNow.contains(r.id) else { return }
            removedPrompts[chatId]?.removeAll { $0.id == r.id }
            syncUnsent(chatId)
        }
    }

    /// Why a prompt set aside in this chat is not on the Mac yet, or nil.
    func savedTrouble(_ chatId: String) -> String? { unsavedPrompts[chatId]?.lazy.compactMap(\.why).first }

    /// Prompts the Mac did not take go again: the link is back, or "Try again" (`chatId`). By itself
    /// only a few times, and never one the Mac refused.
    func flushSaved(chatId only: String? = nil) {
        for (chatId, list) in unsavedPrompts where only == nil || only == chatId {
            // Oldest first, so the newest ends up on top of the Mac's list too.
            let again = list.filter { $0.why != nil && (only != nil || $0.tries < UnsavedPrompt.autoTries) }.reversed().map(\.prompt)
            guard !again.isEmpty else { continue }
            for p in again { changeUnsaved(chatId, p.id) { $0.why = nil; if only != nil { $0.tries = 0 } } }
            Task {
                // One may have been taken away while another was on its way.
                for p in again where unsavedPrompts[chatId]?.contains(where: { $0.prompt.id == p.id }) == true {
                    try? await pushSaved(chatId, p)
                }
            }
        }
    }

    private func pushSaved(_ chatId: String, _ p: WireSavedPrompt) async throws {
        savingNow.insert(p.id)
        syncUnsent(chatId)
        do {
            if machine.id == "harness" {
                try await Self.harnessAskMac()
                savingNow.remove(p.id)
                unsavedPrompts[chatId] = nil
                syncUnsent(chatId)
                return
            }
            let list = try await rpc("saved.add", .object(["chatId": .string(chatId), "text": .string(p.text)]), as: [WireSavedPrompt].self)
            savingNow.remove(p.id)
            takeSaved(chatId, list)
            // Taken away meanwhile, and not in the list either: nothing left to keep out.
            if !list.contains(where: { $0.text == p.text }) { removedPrompts[chatId]?.removeAll { $0.id == p.id } }
            syncUnsent(chatId)
        } catch {
            savingNow.remove(p.id)
            let e = error as? RpcError
            let unsure = e?.unanswered ?? false
            // The Mac certainly does not have it: a removed one needs no watching for.
            if !unsure { removedPrompts[chatId]?.removeAll { $0.id == p.id } }
            changeUnsaved(chatId, p.id) {
                $0.why = Self.why(error)
                if unsure { $0.unsure = true }
                // Refused: only "Try again" sends it again. No link: that was no attempt.
                if e != .notConnected { $0.tries = unsure ? $0.tries + 1 : UnsavedPrompt.autoTries }
            }
            syncUnsent(chatId)
            throw error
        }
    }

    private func changeUnsaved(_ chatId: String, _ id: String, _ change: (inout UnsavedPrompt) -> Void) {
        guard let i = unsavedPrompts[chatId]?.firstIndex(where: { $0.prompt.id == id }) else { return }
        change(&unsavedPrompts[chatId]![i])
        syncUnsent(chatId)
    }

    // MARK: Ask for a report

    /// The oldest one that failed. In the order they failed, so a newer one never takes its place while
    /// it is being shown.
    var failedReport: ReportAsk? { failedReports.first }

    func dismissReport(_ r: ReportAsk) {
        failedReports.removeAll { $0.id == r.id }
        syncUnsent(r.chatId)
    }

    /// The Conductor's short note to a stopped agent. True only once the Mac has it; otherwise it is in
    /// `failedReports` with the reason. Never kept to go later on its own: by then the agent may be at
    /// work again. `id`: the failed one going again (the Mac takes a repeated id once).
    @discardableResult
    func askForReport(chatId: String, title: String, text: String, id: String? = nil) async -> Bool {
        guard askingReports[chatId] == nil else { return false }
        let id = id ?? failedReports.first { $0.chatId == chatId }?.id ?? MessageOrigin.newId()
        var ask = ReportAsk(id: id, chatId: chatId, title: title, text: text, why: "the app was closed before the Mac answered")
        askingReports[chatId] = ask
        failedReports.removeAll { $0.chatId == chatId }
        syncUnsent(chatId)
        defer {
            askingReports[chatId] = nil
            syncUnsent(chatId)
        }
        do {
            if machine.id == "harness" { try await conductorSend(chatId: chatId, text: text) }
            else { try await sendMessageNow(chatId: chatId, text: text, localId: id) }
            return true
        } catch {
            ask.why = Self.why(error)
            failedReports.append(ask)
            return false
        }
    }
}
