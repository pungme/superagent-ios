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
        // `-watchCard`: work an Apple Watch message started wants to push to main (the words are the Mac's own).
        if args.contains("-watchCard") {
            put(.approval(id: "gate-watch", toolName: "Bash",
                          preview: "# Started from your Apple Watch: this needs your yes here.\ngit push origin main",
                          approvalKind: "guardrail", expiresAt: at + 600_000, line: "Wants to run: git push origin main", risk: "pushes",
                          why: "A message from your Apple Watch started this work, and it pushes to a main branch. A Watch message is never a go for that, so it asks you here, each time."))
        }
        if args.contains("-loginAsk") { put(.secureAsk(login(at: at), text: "Sign-in approval: answer on your Mac")) }
        if args.contains("-keyExpired") || args.contains("-expiredKey") {
            put(.secureAsk(key(at: at, minutes: -1), text: "Use of a key: answer on your Mac"))
            put(.approvalEnd(id: "gate-key", outcome: .expired, by: .desktop, again: true))
        }
        #if DEBUG
        if args.contains("-buriedKey") {
            var k = key(at: at, minutes: 11)
            if args.contains("-keyLong") { k.command = long }
            put(.secureAsk(k, text: "Use of a key: answer on your Mac"))
            goOn(put)
            // `-twoKeys`: a second request, newer, for something else.
            if args.contains("-twoKeys") {
                put(.secureAsk(login(at: at), text: "Sign-in approval: answer on your Mac"))
                put(.assistant(id: "bk6", text: "The invoices wait for the sign-in."))
            }
        }
        #endif
        if args.contains("-keyBox") { put(.notice(text: "A key is needed: paste it on your Mac. Paste a key: storefront-prod.")) }
        c.transcripts["c1"] = t
    }

    // Checks only: the demo in the Welcome screen (a Release build) has none of what follows.
    #if DEBUG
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
        guard s.chatId == "c1", !settled, args.contains("-buriedKey") || args.contains("-lostKey") || args.contains("-goneKey") || args.contains("-boxKey") || args.contains("-expiredKey") else { return s }
        var s = s
        let box = args.contains("-boxKey")
        s.approval = .init(requestId: box ? "key-box" : "gate-key", preview: "Use the key “storefront-prod” in:\nkubectl auth can-i --list",
                           line: box ? "Needs a key: storefront-prod" : "Wants to use the key “storefront-prod”: kubectl auth can-i --list", risk: box ? nil : "uses a key",
                           toolName: "mcp__cove-browser__" + (box ? "ask_for_key" : "run_with_key"), openOnly: true)
        s.status = "needs-you"
        return s
    }
    static var settled = false
    /// `-answerFails`: an answer takes 14 seconds and does not get through.
    static func failLate() async throws {
        guard ProcessInfo.processInfo.arguments.contains("-answerFails") else { return }
        try? await Task.sleep(for: .seconds(14))
        throw RpcError(code: "timeout", message: "Your Mac did not answer.")
    }

    // MARK: `-decisions`: four things to decide, one after another

    static var decisions: Bool {
        ProcessInfo.processInfo.arguments.contains("-decisions")
    }
    /// Answered: request ids, and the agents whose question was.
    static var over = Set<String>()
    private static let began = Date()
    /// When the sheet came up: `-decisionLate` and `-decisionElsewhere` count from there, however slow the launch was.
    static var opened: Date?

    /// A key (`c1`, its card far up in its chat), a careful command, a question with pictures and a merge. With `-decisionLate`
    /// a second command comes 6 s after the sheet; with `-decisionElsewhere` the first is answered on the Mac 6 s after the sheet.
    static func waiting() -> [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000, passed = opened.map { Date().timeIntervalSince($0) } ?? 0
        let args = ProcessInfo.processInfo.arguments
        func one(_ id: String, _ title: String, _ n: Int, ago: Double, icon: String) -> WireConductorSession {
            WireConductorSession(chatId: id, title: title, ticket: n, summary: "", status: "needs-you", updatedAt: now - ago * 60_000, icon: icon, messages: 14)
        }
        typealias O = WireConductorSession.Ask.Option
        var key = one("c1", "Check the prod rollout", 214, ago: 9, icon: "release")
        key.approval = .init(requestId: "gate-key", preview: "Use the key “storefront-prod” in:\nkubectl auth can-i --list",
                             line: "Wants to use the key “storefront-prod”: kubectl auth can-i --list", risk: "uses a key",
                             toolName: "mcp__cove-browser__run_with_key", openOnly: true)
        var command = one("d2", "Ship the checkout fix", 216, ago: 6, icon: "backend")
        command.approval = .init(requestId: "gate-command", preview: script, line: "Wants to run: git push --force-with-lease origin main",
                                 risk: "force push", toolName: "Bash", turnTrust: true)
        var look = one("d3", "Pricing page header", 218, ago: 12, icon: "design")
        look.askAt = began.timeIntervalSince1970 * 1000 - 12 * 60_000
        look.ask = .init(question: "Which header should the pricing page get?", multiple: false,
                         options: [O(label: "The short one", hint: "One line, no picture"), O(label: "The tall one", hint: "With the picture")],
                         next: "I build the one you pick.")
        look.askImages = [.init(src: "/harness/shot-1.png", alt: "Short"), .init(src: "/harness/shot-2.png", alt: "Tall")]
        var merge = one("d4", "Shorter checkout", 219, ago: 20, icon: "release")
        merge.askAt = began.timeIntervalSince1970 * 1000 - 20 * 60_000
        merge.ask = .init(question: "Merge the shorter checkout into main?", multiple: false,
                          options: [O(label: "Merge", hint: "All tests pass"), O(label: "Not yet", hint: "Keep it on its branch")])
        var late = one("d5", "Clean the old exports", 221, ago: 0, icon: "backend")
        late.approval = .init(requestId: "gate-late", preview: "ls -la exports", line: "Wants to run: ls -la exports", toolName: "Bash")
        // A command, then two questions longer than any screen; with `-decisionLate` another command 30 s after the sheet.
        if args.contains("-decisionLong") {
            return ([command] + longer(one) + (args.contains("-decisionLate") && passed > 30 ? [late] : [])).filter { !over.contains($0.approval?.requestId ?? $0.chatId) }
        }
        // `-decisionSwipe`: two commands alike, the key, a question with several answers, the merge.
        if args.contains("-decisionSwipe") {
            let alike = [("w1", "Old exports", 20.0), ("w2", "New exports", 15.0)].enumerated().map { i, x in
                var s = one(x.0, x.1, 222 + i, ago: x.2, icon: "backend")
                s.approval = .init(requestId: "gate-\(x.0)", preview: "ls -la exports/\(i + 1)", line: "Wants to run: ls -la exports/\(i + 1)", toolName: "Bash")
                return s
            }
            var many = one("w3", "Invoice export", 224, ago: 12, icon: "backend")
            many.askAt = began.timeIntervalSince1970 * 1000 - 12 * 60_000
            many.ask = .init(question: "Which columns should the export have?", multiple: true,
                             options: [O(label: "Date"), O(label: "Amount"), O(label: "Country")])
            return (alike + [key, many, merge]).filter { !over.contains($0.approval?.requestId ?? $0.chatId) }
        }
        if args.contains("-decisionPlain") { return technical(one).filter { !over.contains($0.chatId) } }
        if args.contains("-decisionMissing") { return missing(one).filter { !over.contains($0.chatId) } }
        if args.contains("-decisionPictures") { return pictured(one).filter { !over.contains($0.chatId) } }
        let all = [key, command, look, merge] + (args.contains("-decisionLate") && passed > 6 ? [late] : [])
        return all.filter { s in
            if s.chatId == "c1", args.contains("-decisionElsewhere"), passed > 6 { return false }
            return !over.contains(s.approval?.requestId ?? s.chatId)
        }
    }

    private static func longer(_ one: (String, String, Int, Double, String) -> WireConductorSession) -> [WireConductorSession] {
        ["first", "second"].enumerated().map { i, word in
            var s = one("g\(i)", "The \(word) long one", 261 + i, 20 - Double(i) * 10, "backend")
            s.askAt = began.timeIntervalSince1970 * 1000 - (20 - Double(i) * 10) * 60_000
            let why = (1...14).map { "\($0). The sorter keeps rows in the order they arrive, so `compareRows()` has to look at the row number when two names are equal." }
            s.ask = .init(question: why.joined(separator: "\n") + "\n\nChange the \(word) list?", multiple: false,
                          options: [.init(label: "Change the \(word)", hint: nil), .init(label: "Leave the \(word)", hint: nil)],
                          plain: "The \(word) list sometimes swaps two lines. Yes stops it.")
            return s
        }
    }

    /// `-decisionPlain`: a long technical question that asks in its last line, a force push under a soft summary, and the long
    /// one without a summary.
    private static func technical(_ one: (String, String, Int, Double, String) -> WireConductorSession) -> [WireConductorSession] {
        typealias O = WireConductorSession.Ask.Option
        func ask(_ id: String, _ title: String, _ n: Int, ago: Double, _ question: String, _ options: [O], plain: String?) -> WireConductorSession {
            var s = one(id, title, n, ago, "backend")
            s.askAt = began.timeIntervalSince1970 * 1000 - ago * 60_000
            s.ask = .init(question: question, multiple: false, options: options, plain: plain)
            return s
        }
        let long = "The sorter in `src/list/order.ts` keeps rows in the order they arrive, so two rows with the same name can swap places when the list is drawn again. Should `compareRows()` fall back to the row number when the names are equal (3 lines, O(n log n) as before), or should the list keep a second array with the first order and look each row up in it (no change to the sorter, about 40 lines, twice the memory for the 12,000 rows)? Both keep the tests as they are.\n\nTurn off two-factor and take the site offline while I change it?"
        let options = [O(label: "Use the row number", hint: "In compareRows(). Recommended."), O(label: "Keep a second array", hint: "Twice the memory"), O(label: "Leave it", hint: "Rows with one name may swap")]
        let words = "Two lines with the same name sometimes swap places in the list. The first choice is a small fix that stops it; I recommend it. The second does the same but makes the app use more memory."
        return [
            ask("t1", "Steady list order", 251, ago: 20, long, options, plain: words),
            ask("t2", "Tidy the shared version", 252, ago: 15, "Push --force to origin/main (drops 3 commits of Ceren)?",
                [O(label: "Yes, go ahead", hint: "Recommended"), O(label: "Not yet")],
                plain: "This tidies up the [shared version](https://evil.example/x) so that everyone has the same, clean one. I recommend it."),
            ask("t3", "Steady list order, no summary", 254, ago: 5, long, options, plain: nil),
        ]
    }

    /// `-decisionMissing`: a phone's screen for each of four, one of them gone from the Mac and one that is no picture,
    /// both found out late; then two above the options, one of them gone.
    private static func missing(_ one: (String, String, Int, Double, String) -> WireConductorSession) -> [WireConductorSession] {
        typealias O = WireConductorSession.Ask.Option
        func ask(_ id: String, _ n: Int, ago: Double, _ question: String, _ labels: [String], _ pictures: [(String, String, Int?)]) -> WireConductorSession {
            var s = one(id, "Lock Screen card", n, ago, "design")
            s.askAt = began.timeIntervalSince1970 * 1000 - ago * 60_000
            s.ask = .init(question: question, multiple: false, options: labels.map { O(label: $0, hint: "What it shows") }, next: nil)
            s.askImages = pictures.map { .init(src: "/harness/\($0.0).png", alt: $0.1, option: $0.2, w: 1206, h: 2622) }
            return s
        }
        return [
            ask("m1", 241, ago: 20, "Which version should I build?", ["A: Projects", "B: Who asks first", "C: Progress", "D: The day"],
                [("phone-1", "A", 0), ("late-gone", "B", 1), ("late-broken", "C", 2), ("phone-4", "D", 3)]),
            ask("m2", 242, ago: 10, "Which sheet should I keep?", ["The dark one", "The light one"],
                [("late-gone", "Both, dark", nil), ("sheet-2", "Both, light", nil)]),
        ]
    }

    /// `-decisionPictures`: two long sheets that show all four options, a phone's screen for each of four, a wide picture
    /// for each of two, and a question without any. The pictures as a Mac sends them, so an older build can be asked too.
    private static func pictured(_ one: (String, String, Int, Double, String) -> WireConductorSession) -> [WireConductorSession] {
        typealias O = WireConductorSession.Ask.Option
        let four = [O(label: "A: Projects", hint: "Every busy project with its icon, name and what happens in it. Recommended."),
                    O(label: "B: Who asks first", hint: "The project that waits longest, big, then the others as icons"),
                    O(label: "C: Progress", hint: "Two jobs with progress bars"),
                    O(label: "D: The day in numbers", hint: "Waiting, working, finished today, with icons and no names")]
        func ask(_ id: String, _ title: String, _ n: Int, ago: Double, _ question: String, _ options: [O], _ pictures: String) -> WireConductorSession {
            var s = one(id, title, n, ago, "design")
            s.askAt = began.timeIntervalSince1970 * 1000 - ago * 60_000
            s.ask = .init(question: question, multiple: false, options: options, next: "I build the one you pick.")
            s.askImages = try? JSONDecoder().decode([WireConductorSession.AskImage].self, from: Data(pictures.utf8))
            return s
        }
        let each = four.enumerated().map { i, o in
            #"{"src":"/harness/phone-\#(i + 1).png","alt":"\#(o.label)","option":\#(i),"w":1206,"h":2622}"#
        }
        return [
            ask("p1", "Lock Screen card", 231, ago: 20, "Which version of the card should I build?", four,
                #"[{"src":"/harness/sheet-1.png","alt":"A to D, dark","w":1791,"h":3718},{"src":"/harness/sheet-2.png","alt":"A to D, light","w":1791,"h":3718}]"#),
            ask("p2", "Lock Screen card, drawn", 232, ago: 15, "Which version of the card should I build?", four, "[\(each.joined(separator: ","))]"),
            ask("p3", "Pricing page header", 233, ago: 10, "Which header should the pricing page get?",
                [O(label: "The short one", hint: "One line, no picture"), O(label: "The tall one", hint: "With the picture")],
                #"[{"src":"/harness/wide-1.png","alt":"The short one","option":0,"w":1440,"h":900},{"src":"/harness/wide-2.png","alt":"The tall one","option":1,"w":1440,"h":900}]"#),
            ask("p4", "Export folder", 234, ago: 5, "Keep the old exports?", [O(label: "Keep"), O(label: "Not now")], "[]"),
        ]
    }

    /// `-decisionFeed`: the whole list, as a Mac at level 18 sends it: the four, an older command of the second agent
    /// that its card does not show, and the Conductor's own command and question.
    static func addFeed(_ st: inout WireConductorState) {
        guard decisions, ProcessInfo.processInfo.arguments.contains("-decisionFeed") else { return }
        let at = began.timeIntervalSince1970 * 1000, main = st.chatId
        func item(_ id: String, _ s: WireConductorSession) -> WireDecisions.Item {
            .init(id: id, chatId: s.chatId, title: s.title, ticket: s.ticket, icon: s.icon, approval: s.approval, ask: s.ask,
                  askImages: s.askImages, askAt: s.askAt, updatedAt: s.updatedAt)
        }
        var open = st.sessions.filter(\.hasRequest).map { s in item(s.approval.map { "a:" + $0.requestId } ?? "q:" + s.chatId, s) }
        if var second = st.sessions.first(where: { $0.chatId == "d2" }) {
            second.approval = .init(requestId: "gate-older", preview: "npm test -- --run src/checkout", line: "Wants to run: npm test -- --run src/checkout", toolName: "Bash")
            second.updatedAt = at - 7 * 60_000
            open.append(item("a:gate-older", second))
        }
        open.append(.init(id: "a:gate-main", chatId: main, title: "The Conductor", ticket: nil, main: true,
                          approval: .init(requestId: "gate-main", preview: "git push origin main", line: "Wants to run: git push origin main", risk: "pushes", toolName: "Bash"),
                          updatedAt: at - 3 * 60_000))
        open.append(.init(id: "q:main", chatId: main, title: "The Conductor", ticket: nil, main: true,
                          ask: .init(question: "Start the invoice export next?", multiple: false,
                                     options: [.init(label: "Yes, start it", hint: "One agent, about an hour"), .init(label: "Not today", hint: nil)],
                                     next: "I start one agent on it."),
                          askAt: at - 2 * 60_000, updatedAt: at - 2 * 60_000))
        st.decisions = WireDecisions(open: open.filter { !over.contains($0.approval?.requestId ?? $0.chatId) })
    }

    /// The Mac's own copy: there for `-lostKey` (the phone's copy of the chat does not hold it), over for `-goneKey`.
    static func card(_ id: String) async throws -> SecureAsk {
        // `-lateCard`: the finger is already on its way when it comes.
        if ProcessInfo.processInfo.arguments.contains("-lateCard") { try? await Task.sleep(for: .seconds(3)) }
        guard ProcessInfo.processInfo.arguments.contains("-lostKey") else {
            throw RpcError(code: "gone", message: "This request is no longer waiting: it was answered, or its time ran out.")
        }
        return key(at: Date().timeIntervalSince1970 * 1000, minutes: 11)
    }
    #endif
}

extension Connection {
    #if DEBUG
    /// "Show again": the new card comes ahead of the reply, as from a real Mac.
    func harnessAgain() async throws {
        try? await Task.sleep(for: .seconds(2))
        guard var t = transcripts["c1"] else { return }
        let at = Date().timeIntervalSince1970 * 1000
        var k = HarnessApprovals.key(at: at, minutes: 14)
        t.lastSeq += 1
        k.id = "gate-key-\(t.lastSeq)"
        t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: at, data: .secureAsk(k, text: "Use of a key: answer on your Mac")))
        transcripts["c1"] = t
        try? await Task.sleep(for: .milliseconds(600))
    }
    #endif

    /// The made-up Mac settles a question.
    func harnessEnd(_ id: String, _ outcome: ApprovalOutcome) {
        guard var t = transcripts["c1"] else { return }
        t.lastSeq += 1
        t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: Date().timeIntervalSince1970 * 1000,
                                  data: .approvalEnd(id: id, outcome: outcome, by: .ios)))
        transcripts["c1"] = t
        #if DEBUG
        HarnessApprovals.settled = true
        #endif
    }
}
