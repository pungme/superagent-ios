import SwiftUI

/// Answering an agent's permission from a Conductor card: the same rules as in the agent's own chat.
@MainActor
enum AgentApproval {
    /// Keys, logins and the key box are answered in the agent's chat, where the whole card is.
    nonisolated static func opensChat(_ a: WireConductorSession.Approval) -> Bool {
        a.openOnly == true || ["run_with_key", "sign_in", "ask_for_key"].contains { (a.toolName ?? "").hasSuffix("__\($0)") }
    }

    /// "Allow for this turn": only where the Mac's own card has it.
    nonisolated static func offersTurn(_ a: WireConductorSession.Approval) -> Bool {
        a.turnTrust == true && ApprovalCard.offersTurn(kind: "guardrail", toolName: a.toolName ?? "")
    }

    /// Send the answer, after Face ID where it takes one. What went wrong, or nil.
    static func answer(_ a: WireConductorSession.Approval, approve: Bool, turn: Bool = false, on connection: Connection) async -> String? {
        if approve, ApprovalCard.isMacOnly(a.toolName ?? "") {
            switch await FaceID.confirm(connection: connection, reason: "Let an agent use your Mac") {
            case .ok: connection.noteFaceIdChecked(a.requestId)
            case .cancelled: return nil
            case let .unavailable(why), let .failed(why): return why
            }
        }
        do { try await connection.answerApproval(id: a.requestId, approve: approve, trustRest: turn); return nil }
        catch { return error.localizedDescription }
    }
}

extension View {
    /// An answer that did not count is said, never swallowed.
    func approvalProblem(_ problem: Binding<String?>) -> some View {
        alert("Not answered", isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("OK", role: .cancel) { problem.wrappedValue = nil }
        } message: { Text(problem.wrappedValue ?? "") }
    }
}

/// A tap answers the card drawn under the finger, or none (2026-12-30: while cards glided, Allow on one could
/// answer another: a list gives its rows their final place at once and only draws them gliding there).
/// `StandsWhileAsking` takes the glide away; this takes care of the jump that is left: a request that came,
/// or moved, less than `rest` ago takes no answer, because the finger was already on its way to something else.
@MainActor
final class AnswerRest {
    static let rest: TimeInterval = 0.4
    /// A finger is moving the list: that is no jump, and the tap after it answers at once.
    var scrolling = false
    private struct Seen { var request: String; var top: CGFloat; var bottom: CGFloat; var since: Date }
    private var seen: [String: Seen] = [:]

    func saw(_ chatId: String, request: String?, top: CGFloat, bottom: CGFloat, now: Date = Date()) {
        guard let request else { seen[chatId] = nil; return }
        let old = seen[chatId]
        let same = old.map { $0.request == request && abs($0.top - top) < 2 && abs($0.bottom - bottom) < 2 } ?? false
        // Steps too small to count add up: they are measured from where it last came to rest.
        if same { return }
        let scrolled = scrolling && (old == nil || old?.request == request)
        seen[chatId] = Seen(request: request, top: top, bottom: bottom, since: scrolled ? old?.since ?? .distantPast : now)
    }

    /// A chat: steps opened or closed above a request make it glide. The next answer waits until it stands.
    static var chatOpened = Date.distantPast
    static var chatStands: Bool { Date().timeIntervalSince(chatOpened) >= rest }

    func forget(_ chatId: String) { seen[chatId] = nil }

    func takesAnswer(_ chatId: String, now: Date = Date()) -> Bool {
        guard let s = seen[chatId] else { return true }
        return now.timeIntervalSince(s.since) >= Self.rest
    }
}

/// Tells `AnswerRest` where a card with a request is. A card without one is not followed.
struct AnswerPlace: ViewModifier {
    let rest: AnswerRest
    let session: WireConductorSession
    private struct Place: Equatable { var request: String?; var top: CGFloat = 0; var bottom: CGFloat = 0 }
    func body(content: Content) -> some View {
        let request = session.requestKey
        content
            .onGeometryChange(for: Place.self) { proxy in
                guard request != nil else { return Place() }
                let f = proxy.frame(in: .global)
                return Place(request: request, top: f.minY, bottom: f.maxY)
            } action: { rest.saw(session.chatId, request: $0.request, top: $0.top, bottom: $0.bottom) }
            .onDisappear { rest.forget(session.chatId) }
    }
}

/// No motion at all in a list while a card in it waits for an answer, nor in the change that ends that:
/// what is drawn is then always where it can be tapped.
struct StandsWhileAsking: ViewModifier {
    private final class Memory { var asking = false }
    let asking: Bool
    @State private var memory = Memory()
    func body(content: Content) -> some View {
        let stands = asking || memory.asking
        content
            .transaction { if stands { $0.animation = nil; $0.disablesAnimations = true } }
            .onChange(of: asking, initial: true) { _, now in memory.asking = now }
    }
}

extension WireConductorSession {
    /// Which request the card shows, nil when it shows none.
    var requestKey: String? {
        if let a = approval { return a.requestId }
        return ask?.choices.map { "\($0.question):\($0.options.count)" }
    }
}

/// "careful · force push": why a request deserves a careful look, as on the Mac's cards.
struct CarefulTag: View {
    let risk: String
    var body: some View {
        Text("careful · \(risk)").superFont(12, weight: .semibold).foregroundStyle(Theme.danger)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Theme.danger.opacity(0.12), in: Capsule())
            .accessibilityLabel("Careful: \(risk)")
            .accessibilityIdentifier("approval-risk")
    }
}
