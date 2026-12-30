import Foundation

/// Where an answer tapped on this phone stands, as the question shows it.
///
/// A question used to remember its own tap (`@State` in its row), so a row built again offered its
/// buttons again while the answer was still on its way, and a card whose send failed said "Sent"
/// (2026-12-22). The connection keeps it now, per question: every place the question shows reads
/// the same state, and a second tap anywhere finds the first one.
struct AskHold: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// The Mac is away: it goes when the link is back.
        case waiting
        case sending
        /// The Mac has it.
        case sent
        /// Somebody answered it first; nothing was sent from here.
        case elsewhere
        /// Not sent. `canChange`: it is certain nothing arrived, so another option may be picked;
        /// otherwise only the very same answer may go again.
        case failed(String, canChange: Bool)
        /// The person discarded the unsent answer: open again.
        case open
    }
    var picked: Set<String>
    var state: State
    /// When it was settled (ms): the same question asked again after that is a new question.
    var settledAt: Double?

    func covers(_ askedAt: Double?) -> Bool {
        guard let settledAt, let askedAt else { return true }
        return askedAt <= settledAt
    }
}

/// The holds one chat's questions (or one card) look themselves up in.
struct AskHolds: Equatable, Sendable {
    struct Linked: Equatable, Sendable { var question: String; var labels: [String]; var hold: AskHold }
    /// By `AskHolds.sig`.
    var own: [String: AskHold] = [:]
    /// Answers on their way for the other copy of a relayed question (Main's chat and the agent's).
    var linked: [Linked] = []

    func hold(_ c: AskChoices, askedAt: Double? = nil) -> AskHold? {
        if let h = own[Self.sig(c)] { return h.covers(askedAt) ? h : nil }
        let q = Self.plain(c.question), labels = c.options.map(\.label)
        // Main relays the question with the agent's name before it, so one holds the other.
        return linked.first { l in
            l.labels == labels && min(l.question.count, q.count) >= 12
                && (l.question.contains(q) || q.contains(l.question))
        }?.hold
    }

    static func plain(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    static func sig(_ c: AskChoices) -> String {
        ([plain(c.question)] + c.options.map(\.label)).joined(separator: "\u{1}")
    }
}

/// What a question draws: the conversation's word first, then this phone's own answer on its way,
/// then what the Mac says.
struct AskShown: Equatable, Sendable {
    struct Failure: Equatable, Sendable { var answer: String; var why: String }
    /// The options picked (empty: answered, not known how); nil while it can be answered.
    var done: Set<String>?
    var note: String?
    var failure: Failure?
    var onItsWay = false

    init(said: Set<String>? = nil, mac: Set<String>? = nil, note: String? = nil, hold: AskHold? = nil) {
        self.note = note
        done = said ?? mac
        guard said == nil, let hold else { return }
        switch hold.state {
        case .waiting: done = hold.picked; self.note = "Sends when your Mac is back"; onItsWay = true
        case .sending: done = hold.picked; self.note = "Sending…"; onItsWay = true
        case .sent: done = (mac?.isEmpty ?? true) ? hold.picked : mac
        case .elsewhere: done = mac ?? []; self.note = note ?? "Already answered"
        case .open: done = nil; self.note = nil
        case let .failed(why, canChange):
            done = canChange ? nil : hold.picked
            self.note = nil
            failure = Failure(answer: hold.picked.sorted().joined(separator: ", "), why: why)
        }
    }
}

/// One answer: what was picked, for which question, and how it travels.
struct AskSend {
    /// An agent's card sends through the Conductor; a chat's own question is claimed and then sent
    /// into the chat.
    enum Route { case chat(messageId: String, quote: String, model: String?, mode: String?), card }
    enum Phase: Equatable {
        case waiting, sending, sent, elsewhere, open
        case failed(String, canChange: Bool)
        /// Claimed (or a Mac that claims nothing): it is a message in the chat's outbox now, and
        /// where that stands is where this stands.
        case message(String)
    }
    let chatId: String
    let choices: AskChoices
    let picked: [String]
    let askedAt: Double?
    let route: Route
    var phase: Phase = .waiting
    /// The Mac took the claim; only the message is left to send.
    var claimed = false
    /// An attempt left the phone and was never answered: ask what became of it before sending again.
    var unsure = false
    var settledAt: Double?
    /// The agent's card moved past this question: the same one on it later is a new one.
    var cardPassed = false
    var settled: (Bool) -> Void = { _ in }

    var text: String { picked.joined(separator: ", ") }
}

extension Connection {
    private static func askKey(_ chatId: String, _ c: AskChoices) -> String { chatId + "\u{2}" + AskHolds.sig(c) }

    // MARK: What shows

    private func hold(of e: AskSend) -> AskHold {
        let state: AskHold.State
        switch e.phase {
        case .waiting: state = .waiting
        case .sending: state = .sending
        case .sent: state = .sent
        case .elsewhere: state = .elsewhere
        case .open: state = .open
        case let .failed(why, can): state = .failed(why, canChange: can)
        case let .message(id):
            switch transcripts[e.chatId]?.outbox.first(where: { $0.id == id })?.status {
            case .queued?: state = .waiting
            case .sending?: state = .sending
            // The bubble says it went unanswered; the same message can go again, once, under its id.
            case let .failed(why)?: state = .failed(why, canChange: false)
            // Gone from the outbox: the conversation has its own copy.
            case .sent?, nil: state = .sent
            }
        }
        return AskHold(picked: Set(e.picked), state: state, settledAt: e.settledAt)
    }

    /// The answers from this phone that this chat's questions show.
    func askHolds(chatId: String) -> AskHolds {
        guard !askSends.isEmpty else { return AskHolds() }
        var out = AskHolds()
        let me = chats.first { $0.id == chatId }
        for e in askSends.values {
            let h = hold(of: e)
            if e.chatId == chatId { out.own[AskHolds.sig(e.choices)] = h; continue }
            guard h.state == .waiting || h.state == .sending, let me,
                  let other = chats.first(where: { $0.id == e.chatId }), other.workspaceId == me.workspaceId,
                  me.isConductorMain != other.isConductorMain else { continue }
            out.linked.append(.init(question: AskHolds.plain(e.choices.question), labels: e.choices.options.map(\.label), hold: h))
        }
        out.linked.sort { $0.question < $1.question }
        return out
    }

    /// The same for an agent's card, which shows its open question; a Mac that says when it was asked keeps the same question asked again apart.
    func askCardHold(chatId: String, _ c: AskChoices, askedAt: Double? = nil) -> AskHold? {
        if askSends[Self.askKey(chatId, c)]?.cardPassed == true { return nil }
        return askHolds(chatId: chatId).hold(c, askedAt: askedAt)
    }

    // MARK: Answering

    /// Answer a question. Taken once: while an answer to it is on its way or has arrived, another
    /// tap (on this copy or any other) does nothing. Returns whether it was taken.
    @discardableResult
    func answerAsk(chatId: String, choices: AskChoices, picked: [String], askedAt: Double? = nil,
                   route: AskSend.Route, settled: @escaping (Bool) -> Void = { _ in }) -> Bool {
        guard !picked.isEmpty else { return false }
        var e = AskSend(chatId: chatId, choices: choices, picked: picked, askedAt: askedAt, route: route, settled: settled)
        let shown: AskHold?
        if case .card = route { shown = askCardHold(chatId: chatId, choices, askedAt: askedAt) }
        else { shown = askHolds(chatId: chatId).hold(choices, askedAt: askedAt) }
        switch shown?.state {
        case nil, .failed(_, canChange: true)?: break
        case .open?: e.claimed = askSends[Self.askKey(chatId, choices)]?.claimed ?? false
        default: return false
        }
        let key = Self.askKey(chatId, choices)
        askSends[key] = e
        Task { await runAsk(key) }
        return true
    }

    /// "Try again" on a question whose answer was not sent: the same answer.
    func retryAsk(chatId: String, choices: AskChoices) {
        let key = Self.askKey(chatId, choices)
        guard let e = askSends[key] else { return }
        if case let .message(id) = e.phase {
            guard case .failed? = transcripts[chatId]?.outbox.first(where: { $0.id == id })?.status else { return }
            retry(chatId: chatId, id: id)
        } else if case .failed = e.phase {
            askSends[key]?.phase = .waiting
            Task { await runAsk(key) }
        }
    }

    /// The link is back: answers that waited go now.
    func flushAsks() {
        for (key, e) in askSends where e.phase == .waiting { Task { await runAsk(key) } }
    }

    /// A message's sending ended, or it was discarded: the question it answered follows.
    func noteAskMessage(chatId: String, id: String, discarded: Bool = false) {
        guard let key = askSends.first(where: { $0.value.chatId == chatId && $0.value.phase == .message(id) })?.key else { return }
        if discarded { askSends[key]?.phase = .open; return }
        let status = transcripts[chatId]?.outbox.first { $0.id == id }?.status
        guard status == nil || status == .sent else { return }
        finishAsk(key, .sent)
    }

    /// A Conductor's cards as just read from the Mac: a question answered here and no longer on its
    /// card is over, and so is one still there well after (the agent asked it again).
    func noteAskCards(_ sessions: [WireConductorSession], now: Double = Date().timeIntervalSince1970 * 1000) {
        guard !askSends.isEmpty else { return }
        for (key, e) in askSends where !e.cardPassed {
            guard let at = e.settledAt, let s = sessions.first(where: { $0.chatId == e.chatId }) else { continue }
            let asks = s.ask?.choices.map { AskHolds.sig($0) } == AskHolds.sig(e.choices)
            if !asks || now - at > 20_000 { askSends[key]?.cardPassed = true }
        }
    }

    private func finishAsk(_ key: String, _ phase: AskSend.Phase) {
        guard var e = askSends[key], e.settledAt == nil else { return }
        e.phase = phase
        e.settledAt = Date().timeIntervalSince1970 * 1000
        askSends[key] = e
        e.settled(phase == .sent)
    }

    /// One attempt after another until the Mac has it, somebody else had answered, the link is gone
    /// (it waits) or the Mac said no.
    private func runAsk(_ key: String) async {
        while let e = askSends[key], e.phase == .waiting, state == .connected {
            askSends[key]?.phase = .sending
            if e.claimed { enqueueAsk(key); return }
            if e.unsure {
                // What became of the attempt that was never answered.
                guard conductorLevel >= 6 else {
                    askSends[key]?.phase = .failed("the link dropped before the Mac confirmed. Look at the agent first", canChange: false)
                    askSends[key]?.unsure = false
                    return
                }
                let view = await askViews(chatId: e.chatId, asks: [.init(messageId: "", index: 0, at: e.askedAt, choices: e.choices)])?.first
                guard let view else {
                    askSends[key]?.phase = state == .connected ? .failed("the Mac did not answer", canChange: false) : .waiting
                    if state == .connected { return } else { continue }
                }
                if view.settled {
                    let mine = view.via == "phone" && Set(view.choice ?? []) == Set(e.picked)
                    guard mine else { finishAsk(key, .elsewhere); return }
                    // A card's answer, and a relayed copy's, the Mac sent on itself. A chat's own
                    // question was only claimed: its message is still to go.
                    if case .chat = e.route, view.agent == nil { askSends[key]?.claimed = true; enqueueAsk(key) }
                    else { finishAsk(key, .sent) }
                    return
                }
                askSends[key]?.unsure = false
            }
            #if DEBUG
            let claimsFirst = conductorLevel >= 6 || machine.id == "harness"
            #else
            let claimsFirst = conductorLevel >= 6
            #endif
            do {
                switch e.route {
                case .card where e.askedAt != nil && claimsFirst:
                    // Claimed first: answered on the Mac meanwhile, nothing is sent.
                    _ = try await askAnswer(chatId: e.chatId, at: e.askedAt, choices: e.choices, text: e.text, deliver: true)
                    finishAsk(key, .sent)
                case .card:
                    try await conductorSend(chatId: e.chatId, text: e.text)
                    finishAsk(key, .sent)
                case .chat:
                    if try await askAnswer(chatId: e.chatId, at: e.askedAt, choices: e.choices, text: e.text) == "agent" {
                        finishAsk(key, .sent)
                    } else {
                        askSends[key]?.claimed = true
                        enqueueAsk(key)
                    }
                }
                return
            } catch let err as RpcError where err.code == "gone" {
                finishAsk(key, .elsewhere)
                return
            } catch let err as RpcError where err.code == RpcError.dropped || err.code == "closed" {
                askSends[key]?.unsure = true
                askSends[key]?.phase = .waiting
            } catch let err as RpcError where err.code == "timeout" {
                // It may have arrived: only the same answer can go again, after asking the Mac.
                askSends[key]?.unsure = true
                askSends[key]?.phase = .failed(err.message, canChange: false)
                return
            } catch {
                askSends[key]?.phase = .failed(error.localizedDescription, canChange: true)
                return
            }
        }
    }

    /// The answer as a message in the chat, with its question quoted unless that is the last thing
    /// said and the agent is waiting on it.
    private func enqueueAsk(_ key: String) {
        guard let e = askSends[key], case let .chat(messageId, quote, model, mode) = e.route else { return }
        let t = transcripts[e.chatId]
        var last: String?
        for event in (t?.events ?? []).reversed() {
            if case let .user(id, _, _, _, _) = event.data { last = id; break }
            if case let .assistant(id, _) = event.data { last = id; break }
        }
        let working = stream(e.chatId).active || chats.first { $0.id == e.chatId }?.live == true
        let late = !(t?.outbox.isEmpty ?? true) || answerNeedsQuestion(lastMessageId: last, questionId: messageId, working: working)
        let id = sendMessage(chatId: e.chatId, text: e.text, model: model, mode: mode,
                             replyTo: late ? ReplyQuote(role: .assistant, text: String(quote.prefix(600))) : nil)
        askSends[key]?.phase = .message(id)
    }
}
