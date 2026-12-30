import SwiftUI

/// Answering an agent's permission from a Conductor card: the same rules as in the agent's own chat.
@MainActor
enum AgentApproval {
    /// Keys, logins and the key box are answered on the whole card (RequestSheet), not on a Conductor's short one.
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
