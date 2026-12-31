import SwiftUI

/// A key's or a login's request to put before the person, wherever they are.
struct RequestToAnswer: Identifiable, Hashable {
    var machineId: String? = nil
    let chatId: String
    let requestId: String
    var toolName: String?
    /// What the card that led here said, until the request itself is there.
    var words: String = ""
    var id: String { machineId.map { $0 + ":" + requestId } ?? requestId }

    init(chatId: String, approval a: WireConductorSession.Approval) {
        (self.chatId, requestId, toolName, words) = (chatId, a.requestId, a.toolName, a.words)
    }
    init(chatId: String, ask: SecureAsk) {
        (self.chatId, requestId, toolName, words) = (chatId, ask.id, nil, ask.title)
    }

    /// The key box: a key is pasted on the Mac only.
    var isKeyBox: Bool { (toolName ?? "").hasSuffix("__ask_for_key") || requestId.hasPrefix("key-") }
}

/// Where a request is among a conversation's events.
enum OpenRequest {
    static func card(_ id: String, in events: [WireEvent]) -> SecureAsk? {
        for e in events.reversed() { if case let .secureAsk(ask, _) = e.data, ask.id == id { return ask } }
        return nil
    }

    /// The newest request still waiting, and whether the agent went on under it: the card outlives the call that
    /// asked (15 minutes), so it is often not the last thing in its chat (2026-12-30).
    static func waiting(in events: [WireEvent], now: Date = .now) -> (ask: SecureAsk, buried: Bool)? {
        var ended = Set<String>(), after = false
        for e in events.reversed() {
            switch e.data {
            case let .approvalEnd(id, _, _, _): ended.insert(id)
            case let .secureAsk(ask, _):
                if !ended.contains(ask.id), ask.expires > now { return (ask, after) }
                after = true
            case .assistant, .user, .notice, .file, .approval: after = true
            default: break
            }
        }
        return nil
    }

    enum Show: Equatable {
        /// Not in what this phone holds of the chat (yet).
        case wait
        /// The end of the chat, as it opens, is the place.
        case here
        case sheet(SecureAsk)
    }

    /// What a chat shows that was opened for a request. `id`: the one that was named (a notification, an agent's card):
    /// that one and no other, also when it is over (its card says so). Without a name (an older Mac): the newest waiting.
    static func show(_ id: String?, in events: [WireEvent], now: Date = .now) -> Show {
        let newest = waiting(in: events, now: now)
        guard let id else { return newest.map { $0.buried ? .sheet($0.ask) : .here } ?? .wait }
        if let ask = card(id, in: events) { return newest?.ask.id == id && newest?.buried == false ? .here : .sheet(ask) }
        let ordinary = events.contains { if case let .approval(a, _, _, _, _, _, _) = $0.data { a == id } else { false } }
        return ordinary ? .here : .wait
    }

    /// The card that "Show again" put up in place of `old`: the same question under a new id.
    static func again(_ old: SecureAsk, in events: [WireEvent]) -> SecureAsk? {
        guard let w = waiting(in: events)?.ask, w.id != old.id, w.what == old.what, w.command == old.command else { return nil }
        return w
    }
}

extension View {
    /// "Open to answer": the request itself over whatever is on screen. `done` when it goes.
    func answersRequest(_ request: Binding<RequestToAnswer?>, on connection: Connection, done: @escaping () -> Void = {}) -> some View {
        sheet(item: request, onDismiss: done) { RequestSheet(connection: connection, request: $0).presentationDetents([.large]) }
    }
}

/// The whole request with its answers, or one line that says why it cannot be answered here. It used to be left to
/// the agent's chat, which opens at its end: nothing there once the agent had gone on (2026-12-30).
struct RequestSheet: View {
    let connection: Connection
    let request: RequestToAnswer
    @Environment(\.dismiss) private var dismiss
    @State private var ask: SecureAsk?
    /// The card's own time ran out by this device's clock; for the id it was about.
    @State private var clockOver = false
    /// The Mac said that it no longer waits for this one.
    @State private var refused: String?
    /// "Show again" on an ordinary permission: the id it waits under now.
    @State private var newId: String?
    @State private var problem: String?
    /// The Mac holds no such request (`problem` says so).
    @State private var gone = false
    /// "Show again" was tapped: the new card takes this one's place when it comes.
    @State private var shownAgain = false
    /// A tap that was on its way when the card came, or when another took its place, answers nothing.
    @State private var answerRest = AnswerRest()

    /// Ordinary permissions also open by their exact ID; their existing card keeps its guard.
    private var normalRequest: WireEvent? { OpenRequest.plain(newId ?? request.requestId, in: events) }

    /// Always from the events as they are now. Kept apart it was only brought up to date when the newest event changed,
    /// so a request that landed anywhere else stood there without its buttons.
    private var states: ApprovalStates { ApprovalStates(events) }

    /// nil while the request itself is not here yet.
    private var standing: RequestStanding? {
        if case let .approval(id, _, _, _, _, _, _) = normalRequest?.data {
            return .of(states.ended[id], clockOver: clockOver, refused: refused == id)
        }
        return ask.map { .of(states.ended[$0.id], clockOver: clockOver) }
    }
    private var until: Date {
        if case let .approval(_, _, _, _, expiresAt, _, _) = normalRequest?.data, expiresAt > 0 {
            return Date(timeIntervalSince1970: expiresAt / 1000)
        }
        return normalRequest == nil ? ask?.expires ?? .distantFuture : .distantFuture
    }
    private var over: Bool { standing.map { $0 != .waiting } ?? gone }

    private var linked: Bool { connection.state == .connected }
    private var events: [WireEvent] { connection.transcripts[request.chatId]?.events ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let normalRequest {
                        normalCard(normalRequest)
                    } else if let ask {
                        SecureAskCard(ask: ask, states: states,
                                      answer: { try await connection.answerSecure(ask, approve: $0); dismiss() },
                                      again: {
                                          // Before the call: the Mac sends the new card ahead of its reply.
                                          shownAgain = true
                                          do { try await connection.askAgain(id: ask.id) } catch { shownAgain = false; throw error }
                                      })
                            .id(ask.id)
                        if let line = standing?.line() { said(line) }
                    } else {
                        if !request.words.isEmpty {
                            Text(request.words).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let problem {
                            said(problem)
                        } else {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(linked ? "Getting the request from your Mac…" : "Not connected to your Mac. The request shows here once it is back.")
                                    .superFont(14).foregroundStyle(Theme.textSecondary)
                            }
                            .accessibilityIdentifier("request-loading")
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // On the content itself: what a sheet shows gets nothing from the chat's or the list's own guard.
            .environment(\.answerRest, answerRest)
            .onScrollPhaseChange { _, phase in answerRest.scrolling = phase == .interacting || phase == .decelerating }
            .onChange(of: ask?.id) { answerRest.changed() }
            .background(Theme.content)
            .navigationTitle((standing ?? (gone ? .gone : .waiting)).title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close").accessibilityIdentifier("request-close")
                }
            }
        }
        .accessibilityIdentifier("request-sheet")
        // Its end, answered on the Mac or out of time, comes with the chat's events.
        .onAppear { connection.subscribe(chatId: request.chatId) }
        .onDisappear { connection.unsubscribe(chatId: request.chatId) }
        .onChange(of: states, initial: true) { look() }
        .modifier(RequestClock(until: until, over: $clockOver))
        // What led here still says that it waits (a widget, the Live Activity): it hears otherwise now.
        .onChange(of: over, initial: true) { if over { CompanionSummaryPublisher.shared.readAgain() } }
        .task(id: linked) { await fetch() }
    }

    @ViewBuilder
    private func normalCard(_ event: WireEvent) -> some View {
        if case let .approval(id, toolName, preview, kind, expiresAt, line, risk) = event.data {
            ApprovalCard(id: id, toolName: toolName, preview: preview, kind: kind, line: line, risk: risk,
                         expiresAt: expiresAt, pending: standing == .waiting, end: states.ended[id],
                         answer: { id, approve, turn in
                             Task {
                                 do {
                                     try await connection.answerApproval(id: id, approve: approve, trustRest: turn)
                                     CompanionSummaryPublisher.shared.readAgain()
                                     dismiss()
                                 } catch let e as RpcError where e.code == "gone" { refused = id }
                                 catch { problem = error.localizedDescription }
                             }
                         }, again: {
                             // Before the call: the Mac sends the new card ahead of its reply.
                             shownAgain = true
                             do { try await connection.askAgain(id: id) } catch { shownAgain = false; throw error }
                         }, verify: {
                             let result = await FaceID.confirm(connection: connection, reason: "Let an agent use your Mac")
                             guard case .ok = result else { return false }
                             connection.noteFaceIdChecked(id)
                             return true
                         })
                .id(id)
            if let line = standing?.line(handoff: kind == "handoff") { said(line) }
            else if let problem, standing == .waiting { said(problem) }
        }
    }

    private func said(_ line: String) -> some View {
        Text(line).superFont(14).foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("request-line")
    }

    /// What became of it while it was on screen. Out of time is said on the card.
    static func settled(_ end: ApprovalStates.End?) -> String? { RequestStanding.of(end).line() }

    private func look() {
        // The fetch by id knows keys and logins only: its "no longer waiting" is not about a permission that is here.
        if normalRequest != nil { problem = nil; gone = false }
        if normalRequest != nil, shownAgain {
            if let new = OpenRequest.plainAgain(newId ?? request.requestId, in: events) { newId = new; shownAgain = false }
        } else if let old = ask {
            if shownAgain, let new = OpenRequest.again(old, in: events) { ask = new; shownAgain = false }
        } else if let found = OpenRequest.card(request.requestId, in: events) {
            ask = found
            problem = nil
        }
    }

    /// Not in what this phone holds of the chat: the Mac's own copy by its id, or, from an older Mac, what still
    /// arrives with the chat.
    private func fetch() async {
        if request.isKeyBox {
            problem = "A key can only be pasted on your Mac: the box is open there, in this agent's chat."
            return
        }
        guard ask == nil, normalRequest == nil, linked else { return }
        if (connection.info?.approvals ?? 0) >= 2 {
            do { let got = try await connection.secureCard(id: request.requestId); if ask == nil { ask = got } }
            catch let e as RpcError where e.code == "gone" || (e.code == "unavailable" && e != .notConnected) {
                if ask == nil, normalRequest == nil { problem = e.message; gone = e.code == "gone" }
            }
            catch { if linked, ask == nil, normalRequest == nil { problem = "The request did not come through. Close this and try again, or answer it on your Mac." } }
            return
        }
        try? await Task.sleep(for: .seconds(8))
        if !Task.isCancelled, linked, ask == nil, normalRequest == nil { problem = "This request is no longer in the chat on this device. Answer it on your Mac." }
    }
}
