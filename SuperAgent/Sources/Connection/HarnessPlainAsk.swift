#if DEBUG
import Foundation

/// `-plainAsk <how>` (debug builds): an ordinary permission in the made-up Mac's conversation `c1`, opened the way a
/// widget or the Live Activity opens it (`openSummaryURL`). `how`: waiting, long, allowed, denied, withdrawn, expired,
/// again, refused (the Mac no longer takes the answer), late (it lands in a hole, under events that were there already),
/// never (it is not in the chat on this device), reused (an older, answered request had the same id).
@MainActor
enum HarnessPlainAsk {
    static let id = "plain-1"
    static var how: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-plainAsk"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    private static let command = """
    cd ~/work/storefront/apps/ios; cat Config/App.example.xcconfig; grep -n "\\$(" project.yml; \
    grep -rnE "INVITES_HOST|InvitesHost|videoUploadsOn|CrewLookup" --include=*.swift --include=*.yml . | grep -v Tests | head -30; \
    cat scripts/require-key.sh; ls ci_scripts; (set +x; . ./Config/example.sh; echo "ready")
    """

    // The share sheet compiles this folder too, without the app.
    #if !SHARE_EXTENSION
    static func start(_ app: AppState, _ c: Connection) {
        guard let how, var t = c.transcripts["c1"] else { return }
        let now = Date().timeIntervalSince1970 * 1000
        let over = how == "expired" || how == "again"
        let until = now + (over ? -60_000 : 300_000)
        let script = how == "long" ? (1...40).map { "echo step \($0) of the made-up check" }.joined(separator: "\n") : command
        func event(_ d: WireEventData, at: Double = now) -> WireEvent {
            t.lastSeq += 1
            return WireEvent(chatId: "c1", seq: t.lastSeq, ts: at, data: d)
        }
        if how == "reused" {
            t.events.append(event(.approval(id: id, toolName: "Bash", preview: "echo the older one", approvalKind: "permission", expiresAt: now - 3_000_000,
                                            line: "Wants to run: echo the older one", risk: nil), at: now - 3_600_000))
            t.events.append(event(.approvalEnd(id: id, outcome: .approved, by: .desktop), at: now - 3_590_000))
        }
        let ask = event(.approval(id: id, toolName: "Bash", preview: script, approvalKind: "permission", expiresAt: until,
                                  line: how == "long" ? "Wants to run: echo step 1 of the made-up check and 39 more" : "Wants to run: cat Config/App.example.xcconfig and 7 more",
                                  risk: nil))
        if how == "late" {
            t.events.append(event(.assistant(id: "plain-after", text: "The next step waits for your answer.")))
            Task {
                try? await Task.sleep(for: .seconds(5))
                _ = c.transcripts["c1"]?.fillHole(ask)
            }
        } else if how != "never" {
            t.events.append(ask)
        }
        switch how {
        case "allowed": t.events.append(event(.approvalEnd(id: id, outcome: .approved, by: .desktop)))
        case "denied": t.events.append(event(.approvalEnd(id: id, outcome: .denied, by: .desktop)))
        case "withdrawn": t.events.append(event(.approvalEnd(id: id, outcome: .expired, by: .desktop)))
        case "expired", "again": t.events.append(event(.approvalEnd(id: id, outcome: .expired, by: .desktop, again: how == "again"), at: until))
        default: break
        }
        c.transcripts["c1"] = t
        Task {
            try? await Task.sleep(for: .seconds(2))
            let item = CompanionSummary.Item(id: "c1", projectId: "w-site", requestId: id, state: .needsYou, updatedAt: .now,
                                             title: "", question: nil, completedSteps: nil, totalSteps: nil)
            _ = app.openSummaryURL(CompanionSummary.route(machineId: "harness", item: item))
        }
    }
    #endif

    static func answer(_ id: String, _ approve: Bool, _ c: Connection) throws {
        if how == "refused" { throw RpcError(code: "gone", message: "that approval is no longer waiting") }
        c.harnessEnd(id, approve ? .approved : .denied)
    }

    /// "Show again": the same command under a new id, ahead of the reply.
    static func again(_ c: Connection) {
        guard var t = c.transcripts["c1"] else { return }
        let now = Date().timeIntervalSince1970 * 1000
        t.lastSeq += 1
        t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: now,
                                  data: .approval(id: "plain-2", toolName: "Bash", preview: command, approvalKind: "permission",
                                                  expiresAt: now + 300_000, line: "Wants to run: cat Config/App.example.xcconfig and 7 more", risk: nil)))
        c.transcripts["c1"] = t
    }
}
#endif
