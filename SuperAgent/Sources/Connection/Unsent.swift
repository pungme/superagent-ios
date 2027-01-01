import Foundation

/// Unsent words on this phone's disk (UnsentStore) and back. One rule: `syncUnsent` after any change
/// makes a chat's files say what its unsent rows say, so nothing has to remember to delete one.
extension Connection {
    /// Start keeping unsent words, with what an earlier run left.
    func keepUnsentOnDisk() {
        unsentStore = UnsentStore(machineId: machine.id)
        loadUnsent()
    }

    /// The chat is gone from the Mac, by this phone's own hand.
    func forgetUnsent(_ chatId: String) {
        unsavedPrompts[chatId] = nil
        savedPrompts[chatId] = nil
        removedPrompts[chatId] = nil
        failedReports.removeAll { $0.chatId == chatId }
        syncUnsent(chatId)
    }

    /// The Mac's own copy of a message arrived: nothing here waits on it any more.
    func macHas(chatId: String, id: String) {
        if transcripts[chatId]?.outbox.contains(where: { $0.id == id }) == true || unsentOnDisk[chatId]?["message-" + id] != nil {
            dropOutgoing(chatId: chatId, id: id)
        }
        if failedReports.contains(where: { $0.id == id }) {
            failedReports.removeAll { $0.id == id }
            syncUnsent(chatId)
        }
    }

    func syncUnsent(_ chatId: String) {
        guard let store = unsentStore else { return }
        var want: [String: (kept: Kept, images: [Data])] = [:]
        let before = unsentOnDisk[chatId] ?? [:]
        func add(_ k: Kept, _ images: [Data] = []) {
            var k = k
            // Rows without a time of their own keep the one they were first written with.
            if k.at == 0 { k.at = before[k.name]?.at ?? Date().timeIntervalSince1970 * 1000 }
            want[k.name] = (k, images)
        }
        for m in transcripts[chatId]?.outbox ?? [] where m.status != .sent {
            var k = Kept(kind: .message, id: m.id, chatId: chatId, text: m.text, at: m.ts)
            if case let .failed(why) = m.status { k.why = why }
            k.going = m.status == .sending
            k.unsure = m.unconfirmed
            k.tries = m.drops
            k.model = m.model; k.mode = m.mode; k.replyTo = m.replyTo
            k.images = m.images.map(\.mediaType)
            k.triedAt = m.triedAt; k.route = m.route; k.edits = m.edits
            add(k, m.images.map(\.data))
        }
        for h in transcripts[chatId]?.heldSends ?? [] where h.phase != .held {
            var k = Kept(kind: .held, id: h.id, chatId: chatId, text: h.text, at: 0)
            if case let .failed(why, unsure) = h.phase { k.why = why; k.unsure = unsure }
            k.going = h.phase == .sending
            add(k)
        }
        for u in unsavedPrompts[chatId] ?? [] {
            add(Kept(kind: .saved, id: u.prompt.id, chatId: chatId, text: u.prompt.text, at: u.prompt.at, why: u.why,
                     going: savingNow.contains(u.prompt.id), unsure: u.unsure, tries: u.tries))
        }
        for r in failedReports + [askingReports[chatId]].compactMap({ $0 }) where r.chatId == chatId {
            add(Kept(kind: .report, id: r.id, chatId: chatId, text: r.text, at: 0, why: r.why, title: r.title))
        }
        for r in removedPrompts[chatId] ?? [] {
            add(Kept(kind: .removed, id: r.id, chatId: chatId, text: r.text, at: 0, macId: r.macId))
        }

        var now = before
        for (name, k) in before where want[name] == nil { store.remove(k); now[name] = nil }
        for (name, w) in want where before[name] != w.kept {
            // Not written (a full disk): tried again at the next change.
            if store.write(w.kept, images: before[name] == nil ? w.images : nil) { now[name] = w.kept }
        }
        unsentOnDisk[chatId] = now.isEmpty ? nil : now
    }

    /// What an earlier run left, as rows again. Called once at start, and again when the phone could
    /// not read its files then.
    func loadUnsent() {
        guard let store = unsentStore else { return }
        let (items, unread) = store.load(skip: Set(unsentOnDisk.values.flatMap(\.keys)))
        unsentUnread = unread
        let closed = "the app was closed before the Mac answered"
        var chatIds: [String] = []
        for (k, images) in items {
            unsentOnDisk[k.chatId, default: [:]][k.name] = k
            if !chatIds.contains(k.chatId) { chatIds.append(k.chatId) }
            switch k.kind {
            case .message:
                var t = transcripts[k.chatId] ?? cachedTranscript(k.chatId) ?? Transcript()
                // It arrived after all: this phone's own copy of the chat has it.
                let arrived = t.events.contains { if case let .user(id, _, _, _, _) = $0.data { id == k.id } else { false } }
                if !arrived, !t.outbox.contains(where: { $0.id == k.id }) {
                    var m = Outgoing(id: k.id, chatId: k.chatId, text: k.text,
                                     images: zip(k.images ?? [], images).map { Outgoing.Image(mediaType: $0, data: $1) },
                                     ts: k.at, model: k.model, mode: k.mode, replyTo: k.replyTo)
                    // Cut off on its way: it goes again, under the same id.
                    if let why = k.why { m.status = .failed(why) }
                    m.unconfirmed = k.unsure
                    m.drops = k.tries
                    m.triedAt = k.triedAt
                    m.route = k.route
                    m.edits = k.edits
                    // The chat may not be on screen when it goes: the Mac's yes retires it then.
                    agentSends.insert(k.id)
                    t.outbox.append(m)
                }
                transcripts[k.chatId] = t
            case .held:
                var t = transcripts[k.chatId] ?? cachedTranscript(k.chatId) ?? Transcript()
                // Never again by itself: the Mac knows no id for it.
                t.heldSends.append(HeldSend(id: k.id, text: k.text,
                                            phase: .failed(k.why ?? closed, unsure: k.unsure || k.going)))
                transcripts[k.chatId] = t
            case .saved:
                let p = WireSavedPrompt(id: k.id, text: k.text, at: k.at)
                unsavedPrompts[k.chatId, default: []].insert(
                    UnsavedPrompt(prompt: p, why: k.why ?? (k.going ? closed : "your Mac is not connected"),
                                  unsure: k.unsure || k.going, tries: k.tries), at: 0)
                savedPrompts[k.chatId, default: []].insert(p, at: 0)
            case .report:
                failedReports.append(ReportAsk(id: k.id, chatId: k.chatId, title: k.title ?? "", text: k.text, why: k.why ?? closed))
            case .removed:
                removedPrompts[k.chatId, default: []].append(RemovedPrompt(id: k.id, text: k.text, macId: k.macId))
            }
        }
        for c in chatIds { syncUnsent(c) }
    }
}
