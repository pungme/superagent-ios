import Foundation

#if DEBUG
/// `-macAgents 1` with `-sidebarHarness`: a stand-in Mac for package A. `-pullRefused`: its main has commits of its own.
/// `AGENT_DETAILS=<file>`: real agents' details by chat id, made from a copy of the Mac's store.
struct AgentsHarness {
    var rules: [WireAutoAllowRule] = []
    var waiting: (ask: SecureAsk, keep: Bool)?
    var behind = true
    var connected: Set<String> = []
    var movedTo: [String: String] = [:]
    var conductorRules: [WireConductorRule] = [
        .init(id: "r1abcd", scope: "global", text: "Always ask before merging", enabled: true, source: "person"),
        .init(id: "r2abcd", scope: "global", text: "Never use more than 3 agents at once", enabled: false, source: "person"),
        .init(id: "r3abcd", scope: "project", text: "Show me screenshots before landing UI changes", enabled: true, source: "conductor")]

    static let loose: [WireLooseChat] = [.init(chatId: "x1", title: "Try a darker header"), .init(chatId: "x2", title: "Why is the build slow on CI since the move to the new runners?"),
                                         .init(chatId: "x3", title: "Pricing copy")]
    static let details = WireAgentDetails(
        report: .init(text: "The hero copy is two lines now, and nothing below it moves.\n\n## What changed\n\n- **hero.tsx**: the middle line is gone\n- **copy.ts**: the new words, in English and German\n- `hero.css`: the gap is 24 px on a phone\n\n| Width | Before | After |\n|---|---|---|\n| 390 | 3 lines | 2 lines |\n| 1440 | 2 lines | 2 lines |\n\nI looked at it in light and dark at both widths.\n\nREADY TO CHECK: the wording of the second line", at: Date().timeIntervalSince1970 * 1000 - 240_000),
        steps: [.init(at: 0, tool: "Read", text: "src/hero/hero.tsx"), .init(at: 0, tool: "Edit", text: "src/hero/copy.ts"),
                .init(at: 0, text: "Two lines fit at 390 px."), .init(at: 0, tool: "Bash", text: "npm test -- --run src/hero"), .init(at: 0, tool: "Bash", text: "git commit -m \"Hero copy: two lines\"")],
        instruction: .init(text: "Tighten the hero copy to two lines and show me both widths.", at: Date().timeIntervalSince1970 * 1000 - 3_600_000),
        background: 0,
        commits: [.init(sha: "75f2779", subject: "Hero copy: two lines", at: Date().timeIntervalSince1970 * 1000 - 300_000),
                  .init(sha: "1c0aa41", subject: "Hero: the gap under the title on a phone", at: Date().timeIntervalSince1970 * 1000 - 900_000)],
        unmerged: 2)
}

extension Connection {
    func seedHarnessAgents(level: Int) {
        var p = info?.packages ?? WireMachine.Packages()
        p.agents = level
        info?.packages = p
        agentsState.harness.rules = [.init(workspaceId: "w-api", project: "api", on: true, keep: true),
                                     .init(workspaceId: "w-site", project: "landing-page", on: false, keep: false),
                                     .init(workspaceId: "w-ios", project: "mobile-app", on: true, keep: false)]
        for r in agentsState.harness.rules { harnessAutoAllow[r.workspaceId] = WireAutoAllow(on: r.on, keep: r.keep) }
    }

    /// What `conductor.get` says beside the agents, from this stand-in.
    func harnessBeside(_ s: WireConductorState) -> WireConductorState {
        guard agentsLevel >= 1 else { return s }
        var s = s
        let h = agentsState.harness
        if h.behind { s.mainBehind = .init(branch: "main", remote: "origin/main", behind: 5) }
        s.unlinked = AgentsHarness.loose.filter { !h.connected.contains($0.chatId) }
        let args = ProcessInfo.processInfo.arguments
        for i in s.sessions.indices {
            if s.sessions[i].accountId == nil { s.sessions[i].accountId = "a0" }
            // `-agentsHeld`: two of them wait for the Mac to have room.
            if args.contains("-agentsHeld"), ["m5", "m6"].contains(s.sessions[i].chatId) {
                s.sessions[i].queued = true
                s.sessions[i].queuedShort = "Mac busy"
                s.sessions[i].queuedWhy = "The Mac is busy: load 31 of 18 cores, and 4 builds are running"
            }
            // `-agentsLimited`: three are on an account that is used up.
            if args.contains("-agentsLimited"), ["m8", "m12", "m13"].contains(s.sessions[i].chatId) {
                s.sessions[i].accountLimitedUntil = (Date().timeIntervalSince1970 + 5400) * 1000
            }
            if let to = h.movedTo[s.sessions[i].chatId] { s.sessions[i].accountId = to; s.sessions[i].accountLimitedUntil = nil; s.sessions[i].stalledOnLimit = nil }
        }
        return s
    }

    func harnessConductorRule(_ action: String, id: String?, scope: String?, text: String?, enabled: Bool?) {
        switch action {
        case "add": agentsState.harness.conductorRules.append(.init(id: UUID().uuidString, scope: scope ?? "project", text: text ?? "", enabled: true, source: "person"))
        case "remove": agentsState.harness.conductorRules.removeAll { $0.id == id }
        default:
            guard let i = agentsState.harness.conductorRules.firstIndex(where: { $0.id == id }) else { return }
            if let text { agentsState.harness.conductorRules[i].text = text }
            if let enabled { agentsState.harness.conductorRules[i].enabled = enabled }
        }
    }

    private static let harnessDetails: [String: WireAgentDetails]? = ProcessInfo.processInfo.environment["AGENT_DETAILS"]
        .flatMap { FileManager.default.contents(atPath: $0) }.flatMap { try? JSONDecoder().decode([String: WireAgentDetails].self, from: $0) }

    func harnessAgentsCall(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        try await Task.sleep(for: .milliseconds(150))
        let args = ProcessInfo.processInfo.arguments
        func s(_ k: String) -> String { if case let .string(v)? = p[k] { return v }; return "" }
        func b(_ k: String) -> Bool { if case let .bool(v)? = p[k] { return v }; return false }
        func say<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }
        let gone = RpcError(code: "gone", message: "That was answered or replaced already. Try again.")
        func set(_ ws: String, _ on: Bool, _ keep: Bool) {
            guard let i = agentsState.harness.rules.firstIndex(where: { $0.workspaceId == ws }) else { return }
            agentsState.harness.rules[i].on = on
            agentsState.harness.rules[i].keep = on && keep
            harnessAutoAllow[ws] = WireAutoAllow(on: on, keep: on && keep)
        }
        switch method {
        case "agents.details":
            if let real = Self.harnessDetails { return try say(real[s("chatId")] ?? WireAgentDetails(steps: [], background: 0, commits: [], unmerged: 0)) }
            return try say(AgentsHarness.details)
        case "agents.moveAccount":
            let to = s("to") == "best" ? "a2" : s("to")
            let name = accounts[""]?.claude.first { $0.id == to }?.shortName ?? to
            let ids = s("chatId").isEmpty ? ["m8", "m12", "m13"].filter { agentsState.harness.movedTo[$0] == nil } : [s("chatId")]
            for id in ids { agentsState.harness.movedTo[id] = to }
            return try say(WireAccountMove(moved: ids.map { .init(chatId: $0, account: name) }, why: ids.isEmpty ? "No agent here is on a used-up account." : nil))
        case "agents.pullMain":
            if args.contains("-pullRefused") {
                throw RpcError(code: "unavailable", message: "main on this Mac has commits of its own, so it cannot simply move forward. Nothing was changed. Ask an agent to merge the two.")
            }
            agentsState.harness.behind = false
            return try say([String: String]())
        case "agents.chats":
            return try say(["chats": AgentsHarness.loose])
        case "agents.autoAllowRules":
            return try say(WireAutoAllowChange(rules: agentsState.harness.rules))
        case "agents.autoAllowRule":
            if !s("id").isEmpty {
                guard let w = agentsState.harness.waiting, w.ask.id == s("id"), s("digest") == SecureAnswer.digest(w.ask) else { throw gone }
                agentsState.harness.waiting = nil
                if let r = agentsState.harness.rules.first(where: { $0.project == w.ask.project }) { set(r.workspaceId, true, w.keep) }
                return try say(WireAutoAllowChange(rules: agentsState.harness.rules))
            }
            guard let r = agentsState.harness.rules.first(where: { $0.workspaceId == s("workspaceId") }) else { throw RpcError(code: "not-found", message: "no Conductor in this project") }
            let on = b("on"), keep = on && b("keep")
            if (on && !r.on) || (keep && !r.keep) {
                let ask = SecureAsk(id: UUID().uuidString, what: "auto-allow", title: "Auto-allow for \(r.project)",
                                    command: "Folder: /Users/you/\(r.project)\n\n" + (keep ? "Every permission request of the agents in “\(r.project)” is allowed at once, also after Superagent restarts, until you turn it off."
                                        : "Every permission request of the agents in “\(r.project)” is allowed at once, until you turn it off or Superagent restarts."),
                                    note: "Agents then run commands and edit files on your Mac without asking. Computer use, saved logins, keys, sending mail and the phone remote still ask.",
                                    says: "", agent: "", project: r.project, chat: "", expiresAt: Int64(Date().timeIntervalSince1970 * 1000) + 120_000)
                agentsState.harness.waiting = (ask, keep)
                return try say(WireAutoAllowChange(rules: agentsState.harness.rules, ask: ask))
            }
            set(r.workspaceId, on, keep)
            return try say(WireAutoAllowChange(rules: agentsState.harness.rules))
        default:
            throw RpcError(code: "bad-params", message: "unknown method")
        }
    }
}
#endif
