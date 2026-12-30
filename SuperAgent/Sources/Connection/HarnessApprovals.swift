import Foundation

/// The made-up Mac's questions about keys and logins (`-keyAsk`, `-loginAsk`, `-keyExpired`,
/// `-longApproval`): made-up names, nothing that opens anything.
@MainActor
enum HarnessApprovals {
    static let script = """
    set -e
    cd ~/work/storefront
    npm run build
    npm test -- --run src/checkout
    git add -A
    git commit -m "Checkout: round totals the way the invoice does"
    git fetch origin
    git rebase origin/main
    git push --force-with-lease origin main
    curl -sS https://hooks.example.com/deploy -d '{"app":"storefront","ref":"main"}'
    """

    static func key(at: Double, minutes: Double) -> SecureAsk {
        SecureAsk(id: "gate-key", what: "key",
                  title: "Wants to use the key “storefront-prod”: kubectl --kubeconfig={key} auth can-i --list",
                  command: """
                  Use the key “storefront-prod” in:
                  /opt/homebrew/bin/kubectl --kubeconfig={key} --namespace=storefront auth can-i --list
                  /opt/homebrew/bin/kubectl --kubeconfig={key} --namespace=storefront get secrets -o name

                  Runs in an empty folder, without your settings files

                  storefront-prod: through a pipe only this command can read
                  """,
                  note: "The key goes to this command, not to the agent. Superagent tries to hide it in what the agent reads back, but a command can print it in pieces or another spelling. The command itself can use the key fully, so check what it does and where it sends.",
                  says: "Check, read-only, what this key may change before I plan the rollout.",
                  agent: "Claude", project: "storefront", chat: "Check the prod rollout",
                  expiresAt: Int64(at + minutes * 60_000))
    }

    private static var long: String {
        let sites = (1...40).map { "  /opt/homebrew/bin/kubectl --kubeconfig={key} --namespace=storefront-\($0) rollout status deploy/web" }
        return "Use the key “storefront-prod” in:\n\(sites.joined(separator: "\n"))\n\nRuns in an empty folder, without your settings files"
    }

    static func login(at: Double) -> SecureAsk {
        SecureAsk(id: "gate-login", what: "login",
                  title: "Wants to sign in to billing.example.com (on /login) with “Billing”",
                  command: "Sign in to billing.example.com (on /login) with “Billing”",
                  note: "Superagent fills the password itself; the agent never sees it, only whether the sign-in worked.",
                  says: "", agent: "Claude", project: "storefront", chat: "Download the November invoices",
                  expiresAt: Int64(at + 14 * 60_000))
    }

    static func add(to c: Connection) {
        let args = ProcessInfo.processInfo.arguments
        guard var t = c.transcripts["c1"] else { return }
        let at = Date().timeIntervalSince1970 * 1000
        func put(_ d: WireEventData) {
            t.lastSeq += 1
            t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: at, data: d))
        }
        if args.contains("-keyAsk") { put(.secureAsk(key(at: at, minutes: 14), text: "Use of a key: answer on your Mac")) }
        if args.contains("-keyLong"), !args.contains("-buriedKey") {
            var k = key(at: at, minutes: 14)
            k.command = long
            put(.secureAsk(k, text: "Use of a key: answer on your Mac"))
        }
        if args.contains("-loginAsk") { put(.secureAsk(login(at: at), text: "Sign-in approval: answer on your Mac")) }
        if args.contains("-keyExpired") {
            put(.secureAsk(key(at: at, minutes: -1), text: "Use of a key: answer on your Mac"))
            put(.approvalEnd(id: "gate-key", outcome: .expired, by: .desktop, again: true))
        }
        if args.contains("-buriedKey") {
            var k = key(at: at, minutes: 11)
            if args.contains("-keyLong") { k.command = long }
            put(.secureAsk(k, text: "Use of a key: answer on your Mac"))
            goOn(put)
        }
        if args.contains("-keyBox") { put(.notice(text: "A key is needed: paste it on your Mac. Paste a key: storefront-prod.")) }
        c.transcripts["c1"] = t
    }

    /// `-buriedKey`: what an agent does while its key card waits (the shape of a real one, 2026-12-30): the call
    /// returned, a long report, a new instruction, more steps.
    private static func goOn(_ put: (WireEventData) -> Void) {
        let report = (1...9).map { "\($0). Checked storefront part \($0): the rollout plan names the right cluster, and the smoke test passes with the made-up order. Nothing was changed yet, because the last step reads the permissions first." }
        put(.assistant(id: "bk1", text: "Not finished: the one run with the key waits for your yes on the open card.\n\n" + report.joined(separator: "\n\n")))
        put(.turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil))
        put(.user(id: "bk2", text: "Good. Keep the card open and watch the deploy meanwhile. Report once both are through.", images: [], from: .desktop, replyTo: nil))
        put(.assistant(id: "bk3", text: "Understood: the card stays open, and I check the deploy."))
        put(.tool(id: "bk4", name: "Bash", detail: "gh run watch", task: nil))
        put(.toolResult(toolId: "bk4", ok: true, summary: "queued", images: []))
        put(.assistant(id: "bk5", text: "The run starts once the deploy has finished and the key is allowed."))
        put(.turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil))
    }

    /// `-buriedKey` and its kin: the agent whose conversation is `c1` asks for a key in the Conductor's list.
    static func asks(_ s: WireConductorSession) -> WireConductorSession {
        let args = ProcessInfo.processInfo.arguments
        guard s.chatId == "c1", !settled, args.contains("-buriedKey") || args.contains("-lostKey") || args.contains("-goneKey") || args.contains("-boxKey") else { return s }
        var s = s
        let box = args.contains("-boxKey")
        s.approval = .init(requestId: box ? "key-box" : "gate-key", preview: "Use the key “storefront-prod” in:\nkubectl auth can-i --list",
                           line: box ? "Needs a key: storefront-prod" : "Wants to use the key “storefront-prod”: kubectl auth can-i --list", risk: box ? nil : "uses a key",
                           toolName: "mcp__cove-browser__" + (box ? "ask_for_key" : "run_with_key"), openOnly: true)
        s.status = "needs-you"
        return s
    }
    static var settled = false

    /// The Mac's own copy: there for `-lostKey` (the phone's copy of the chat does not hold it), over for `-goneKey`.
    static func card(_ id: String) throws -> SecureAsk {
        guard ProcessInfo.processInfo.arguments.contains("-lostKey") else {
            throw RpcError(code: "gone", message: "This request is no longer waiting: it was answered, or its time ran out.")
        }
        return key(at: Date().timeIntervalSince1970 * 1000, minutes: 11)
    }
}

extension Connection {
    /// The made-up Mac settles a question.
    func harnessEnd(_ id: String, _ outcome: ApprovalOutcome) {
        guard var t = transcripts["c1"] else { return }
        t.lastSeq += 1
        t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: Date().timeIntervalSince1970 * 1000,
                                  data: .approvalEnd(id: id, outcome: outcome, by: .ios)))
        transcripts["c1"] = t
        HarnessApprovals.settled = true
    }
}
