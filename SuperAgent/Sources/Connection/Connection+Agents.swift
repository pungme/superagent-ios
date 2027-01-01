import Foundation
import Observation

/// Phone work package A. Agents: run a whole Conductor from the phone (rows 3, 4, 5, 11, 12, 17, 18).
/// The Mac's side is desktop `main/companion/agents-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.agentsState` holds the one copy.
@MainActor
@Observable
final class AgentsState {
    /// The project a Conductor is being started on. A menu cannot hold a sheet, so AgentsLayer shows it.
    var starting: WireWorkspace?
    #if DEBUG
    @ObservationIgnored var harness = AgentsHarness()
    #endif
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.agents`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var agentsLevel: Int { info?.packages?.agents ?? 0 }

    /// `agents.*`, through one door, so the harness's stand-in Mac answers them too.
    private func agents<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type = JSONValue.self) async throws -> T {
        #if DEBUG
        if machine.id == "harness" {
            return try JSONDecoder().decode(T.self, from: try await harnessAgentsCall(method, params))
        }
        #endif
        return try await rpc(method, .object(params), as: T.self)
    }

    func agentDetails(chatId: String) async throws -> WireAgentDetails {
        try await agents("agents.details", ["chatId": .string(chatId)], as: WireAgentDetails.self)
    }

    /// Without `chatId`: every agent of the project that is stuck on a used-up account. `to`: an account's id, or "best".
    func moveAgents(workspaceId: String, chatId: String? = nil, to: String) async throws -> WireAccountMove {
        var p: [String: JSONValue] = ["workspaceId": .string(workspaceId), "to": .string(to)]
        if let chatId { p["chatId"] = .string(chatId) }
        return try await agents("agents.moveAccount", p, as: WireAccountMove.self)
    }

    /// Moves the project's own main forward. Refused in words when it cannot simply do that.
    func pullMain(workspaceId: String) async throws {
        _ = try await agents("agents.pullMain", ["workspaceId": .string(workspaceId)])
    }

    /// The project's chats a Conductor could take over, newest first.
    func connectableChats(workspaceId: String) async throws -> [WireLooseChat] {
        struct R: Decodable { var chats: [WireLooseChat] }
        return try await agents("agents.chats", ["workspaceId": .string(workspaceId)], as: R.self).chats
    }

    // MARK: Auto-allow

    func autoAllowRules() async throws -> [WireAutoAllowRule] {
        try await agents("agents.autoAllowRules", as: WireAutoAllowChange.self).rules
    }

    /// Less is done at once. More comes back as a card (`ask`): nothing has changed until `signAutoAllow`.
    func changeAutoAllow(workspaceId: String, on: Bool, keep: Bool) async throws -> WireAutoAllowChange {
        // A phone that got its passcode after it connected has not given its key yet; without one the Mac says so in words.
        if on, machine.id != "harness" { try? await enrollApprovalKey() }
        let r = try await agents("agents.autoAllowRule", ["workspaceId": .string(workspaceId), "on": .bool(on), "keep": .bool(keep)], as: WireAutoAllowChange.self)
        if let ask = r.ask, ask.what != "auto-allow" { throw RpcError(code: "bad-params", message: "Your Mac asked for something else. Nothing was changed.") }
        return r
    }

    /// Face ID, Touch ID or the passcode, then this phone's signature over everything the card showed. Good once.
    func signAutoAllow(_ ask: SecureAsk) async throws -> [WireAutoAllowRule] {
        let digest = SecureAnswer.digest(ask)
        var p: [String: JSONValue] = ["id": .string(ask.id), "digest": .string(digest)]
        if machine.id == "harness" {
            p["sig"] = .string("harness")
        } else {
            guard let sign = Connection.approvalSign else { throw RpcError(code: "unavailable", message: "Open Superagent to change this.") }
            let bytes = SecureAnswer.bytes(machineId: machine.id, deviceId: machine.deviceId, id: ask.id, digest: digest, approve: true)
            p["sig"] = .string(try await sign(bytes, machine.id, "Turn on Auto-allow for \(ask.project)"))
        }
        return try await agents("agents.autoAllowRule", p, as: WireAutoAllowChange.self).rules
    }
}
