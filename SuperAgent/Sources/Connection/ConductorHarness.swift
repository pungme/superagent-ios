import UIKit

/// A made-up Conductor for the `-withConductor` harness: agents in every group, so the Agents
/// list can be seen and screenshotted without pairing a Mac.
extension Connection {
    /// A finished author of `-conductorReviewed`, waiting on its landing.
    private static func s0(_ id: String, _ title: String, _ n: Int, _ now: Double) -> WireConductorSession {
        var s = WireConductorSession(chatId: id, title: title, ticket: n, summary: "The review findings are fixed in 75f2779f.", status: "idle", updatedAt: now, icon: "bug", messages: 20)
        s.state = "waiting"; s.stateWhy = "not on main yet"
        return s
    }

    static var harnessAgents: [WireConductorSession] {
        #if DEBUG
        if stormOn { return stormAgents }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-conductorNone") { return [] }
        if ProcessInfo.processInfo.arguments.contains("-conductorMany") { return harnessManyAgents }
        if ProcessInfo.processInfo.arguments.contains("-conductorThirteen") { return harnessThirteenAgents }
        if ProcessInfo.processInfo.arguments.contains("-conductorDuo") { return harnessDuoAgents }
        // `-conductorLater`: the user's 2026-12-22 unfolded Duo, upright: eight agents, Working, Later, Waiting and Done.
        if ProcessInfo.processInfo.arguments.contains("-conductorLater") {
            let now = Date().timeIntervalSince1970 * 1000
            let rows: [(String, Int, String, String?, String)] = [
                ("Stack overlapping assistant notes", 244, "working", nil, "design"),
                ("Paused iPad selection speedup", 107, "idle", "later", "other"),
                ("macOS TestFlight build 327", 264, "idle", "waiting", "release"),
                ("Paused edit-speed work", 105, "idle", "waiting", "other"),
                ("Assistant chat docked full right", 234, "idle", "waiting", "design"),
                ("Review: Stack overlapping assistant notes", 265, "idle", "done", "docs"),
                ("Review: Show which copy footage plays", 263, "idle", "done", "design"),
                ("Review: Show which copy footage plays again", 262, "idle", "done", "design"),
            ]
            // `-conductorOnly 264`: just that one, in view in the folded strip without scrolling.
            let only = UserDefaults.standard.integer(forKey: "conductorOnly")
            return rows.filter { only == 0 || $0.1 == only }.enumerated().map { i, r in
                var s = WireConductorSession(chatId: "l\(i)", title: r.0, ticket: r.1, summary: "", status: r.2,
                                             updatedAt: now - Double(i) * 7 * 60_000, icon: r.4, messages: 12)
                s.state = r.3
                return s
            }
        }
        // `-conductorReviewed`: the user's 2026-12-26 supercut list, failed reviews after somebody checked their findings;
        // with `-conductorUnchecked` as it was before anybody did.
        if ProcessInfo.processInfo.arguments.contains("-conductorReviewed") {
            let now = Date().timeIntervalSince1970 * 1000
            let old = ProcessInfo.processInfo.arguments.contains("-conductorUnchecked")
            let rows: [(String, Int, String, String?, String?, String, [String], Int)] = [
                ("Review: Last small review leftovers", 284, "review found problems", "#283", "1 of 3 still open · 1 fixed in 75f2779f, not on main yet · 1 minor still open · checked by #285",
                 "I reviewed this by reading only: I ran no builds, tests or app, and git status --short --ignored showed nothing new in my worktree.", Array(repeating: "a.swift", count: 12), 1),
                ("Review: Playhead freeze and backstep", 281, "review problems resolved", "#275", "2 of 2 fixed in 75f2779f · checked by #285",
                 "I read the code and logs only; I didn't build or run anything, so the finding below comes from reading and has not been reproduced or timed.", Array(repeating: "a.swift", count: 7), 5),
                ("Review: Playhead freeze and backstep", 279, "replaced by a newer review (#281)", nil, nil,
                 "Done. This was a read-only review and the verdict is fail: one regression that playback-time edits hit, plus two smaller points.", Array(repeating: "a.swift", count: 6), 3),
                ("Review: Media list uses the proxy", 278, "review passed", nil, nil, "The proxy is used everywhere the list shows a clip.", [], 0),
            ]
            var author = s0("c283", "Last small review leftovers", 283, now)
            author.review = WireReview(state: "needs-fixes", verdict: "fail", reviewerTicket: 284)
            var playhead = s0("c275", "Playhead freeze and backstep", 275, now)
            playhead.review = WireReview(state: "needs-fixes", verdict: "fail", reviewerTicket: 281, resolved: old ? nil : true)
            return [author, playhead] + rows.enumerated().map { i, r in
                var s = WireConductorSession(chatId: "rv\(i)", title: r.0, ticket: r.1, summary: r.5, status: "idle", updatedAt: now - Double(i + 1) * 60_000,
                                             branch: "review-my\(r.1)", unmerged: r.7, files: r.6, icon: i < 1 ? "review" : "research", messages: 4 - i)
                s.state = "done"
                s.stateWhy = old && i < 3 ? "review found problems" : r.2
                s.sentBackTo = r.3 ?? (i == 2 && old ? "#275" : nil)
                s.reviewCheck = old ? nil : r.4
                return s
            }
        }
        #if DEBUG
        if HarnessApprovals.decisions {
            let now = Date().timeIntervalSince1970 * 1000
            return HarnessApprovals.waiting() + [
                WireConductorSession(chatId: "w1", title: "Release notes", ticket: 222, summary: "", status: "working", updatedAt: now, icon: "docs", messages: 9),
                WireConductorSession(chatId: "w2", title: "Search index", ticket: 223, summary: "Done, all green.", status: "idle", updatedAt: now - 9e6, icon: "research", messages: 9)]
        }
        #endif
        // `-conductorNineDone`: the user's 2026-11-30 iPad Conductor, nine agents, all done, nothing to answer.
        if ProcessInfo.processInfo.arguments.contains("-conductorNineDone") {
            let now = Date().timeIntervalSince1970 * 1000
            return (0..<9).map { i in
                WireConductorSession(chatId: "d\(i)", title: ["Fix the flaky auth test", "Tighten the hero copy", "Release notes", "Invoice rounding", "Landing shots", "Footer colours", "Search index", "Pricing page", "Crash in flow"][i],
                                     ticket: 120 + i, summary: "Done, all green.", status: "idle", updatedAt: now - Double(i) * 9 * 60_000,
                                     icon: ["bug", "design", "docs", "backend", "design", "design", "research", "docs", "bug"][i])
            }
        }
        let now = Date().timeIntervalSince1970 * 1000
        func s(_ id: String, _ title: String, _ n: Int, _ status: String, ago: Double, summary: String = "",
               preview: String? = nil, icon: String? = nil, approval: String? = nil, branch: String? = nil,
               unmerged: Int? = nil, files: [String]? = nil, images: [String]? = nil,
               review: WireReview? = nil, account: String? = nil, progress: WireProgress? = nil,
               ask: WireConductorSession.Ask? = nil) -> WireConductorSession {
            WireConductorSession(chatId: id, title: title, ticket: n, summary: summary, status: status,
                                 updatedAt: now - ago * 60_000,
                                 approval: approval.map { .init(requestId: "r-\(id)", preview: $0) },
                                 branch: branch, unmerged: unmerged, files: files, preview: preview, icon: icon,
                                 images: images, messages: 14, account: account, review: review, progress: progress, ask: ask)
        }
        typealias O = WireConductorSession.Ask.Option
        // `-conductorLongAsk`: the user's #116 question (2026-11-30): a long title, a long question,
        // four multi-select options with two-line descriptions. First, so it is the card under the title.
        let longAsk: [WireConductorSession] = !ProcessInfo.processInfo.arguments.contains("-conductorLongAsk") ? [] : [
            s("c14", "Sunday panel: Teresa Klamert replaces the jury host in every printed piece", 116, "needs-you", ago: 0,
              preview: "Should the same line also go from the Saturday card, the booklet, the website panel pages and the caption?", icon: "design",
              ask: .init(question: "Should the same line also go from the Saturday card, the booklet, the website panel pages and the caption?", multiple: true,
                         options: [O(label: "Saturday Instagram card", hint: "Same line on card 1.jpg"),
                                   O(label: "Caption ending", hint: "'Both days at KiM Kino im Einstein, with the filmmakers of the day and our jury...'"),
                                   O(label: "Website panel pages", hint: "'With the day's filmmakers and the jury...' EN and DE"),
                                   O(label: "Booklet p20", hint: "'After film 0X, one hour' on both days; rebuild PDFs again")]))]
        // `-conductorKeyAsk`: agents that ask for a key and, after a page was read, for a careful command.
        let keyAsk: [WireConductorSession] = !ProcessInfo.processInfo.arguments.contains("-conductorKeyAsk") ? [] : [
            ("c15", "Check the prod rollout", 118, WireConductorSession.Approval(
                requestId: "r-c15", preview: "Use the key “storefront-prod” in:\nkubectl auth can-i --list",
                line: "Wants to use the key “storefront-prod”: kubectl auth can-i --list", risk: "uses a key",
                toolName: "mcp__cove-browser__run_with_key", openOnly: true)),
            ("c16", "Ship the checkout fix", 119, WireConductorSession.Approval(
                requestId: "r-c16", preview: HarnessApprovals.script,
                line: "Wants to run: git push --force-with-lease origin main", risk: "force push", toolName: "Bash", turnTrust: true)),
        ].map { id, title, n, a in
            var x = s(id, title, n, "needs-you", ago: 0)
            x.approval = a
            return x
        }
        return keyAsk + longAsk + [
            s("c6", "Darken the footer", 102, "needs-you", ago: 1, icon: "design",
              approval: "source ~/.nvm/nvm.sh; python3 - <<'E'\nimport shutil\nshutil.rmtree('dist')\nE", branch: "darken-the-footer"),
            s("c7", "WD-301 Fix the invoice rounding", 107, "needs-you", ago: 3, approval: "Edit src/billing/invoice.ts", progress: WireProgress(pct: 38, source: "tasks", detail: "3 of 8 tasks", needsYou: true)),
            s("c1", "WD-284 Tighten the hero copy", 101, "working", ago: 0, summary: "Two lines instead of three; the middle one did nothing.",
              branch: "tighten-the-hero-copy", unmerged: 2, files: ["hero.tsx", "copy.ts", "hero.css"],
              images: ["/harness/shot-1.png", "/harness/shot-2.png"], review: WireReview(state: "reviewing"), account: "Work", progress: WireProgress(pct: 56, source: "tasks", detail: "5 of 9 tasks")),
            s("c8", "Investigate the slow search", 108, "working", ago: 0, preview: "Reading the query planner output for **search_index**", icon: "research", progress: WireProgress(pct: 30, approx: true, source: "phase", detail: "reading (a guess)")),
            s("c2", "Fix the flaky auth test", 103, "idle", ago: 22, summary: "Froze the clock; green ten times running.",
              branch: "fix-auth-test", unmerged: 1, files: ["auth.test.ts"], review: WireReview(state: "verified", verdict: "pass")),
            s("c9", "Release notes for 2.1.4", 109, "idle", ago: 55, summary: "Drafted in **notes-2.1.4.md**; waiting for the version bump.", icon: "docs"),
            // The user's own #167 question (cove.db, 30 Nov 2026), and a plain-text one the Mac made options for.
            s("c12", "Design review for beta.83", 167, "idle", ago: 2,
              preview: "Built the app and passed the checks; stopped to ask before taking screenshots.", icon: "design",
              ask: .init(question: "#167 Design review for beta.83: Run the capture pass for the beta.83 review?", multiple: false,
                         options: [O(label: "Yes, run it", hint: "quiet e2e on a clone of the store copy, ~5–10 min"),
                                   O(label: "Run it without deleting files", hint: "keep the old PNGs"),
                                   O(label: "Stop the review here")])),
            s("c10", "Ask: pricing page questions", 110, "needs-you", ago: 140,
              preview: "Should the annual plan show the monthly price?",
              ask: .init(question: "Should the annual plan show the monthly price?", multiple: false,
                         options: [O(label: "Yes"), O(label: "No")], fromText: true)),
            // Said it needs you, with nothing to answer: must not read as Needs you.
            s("c13", "TestFlight builds 227/228", 146, "needs-you", ago: 9, preview: "Waiting on the scroll-up fix."),
            s("c11", "Old landing experiment", 100, "closed", ago: 3000, summary: "Merged and closed."),
        ]
    }

    static var harnessRealAgents: [String: [WireConductorSession]]? {
        guard let path = ProcessInfo.processInfo.environment["CONDUCTOR_STATES"],
              let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode([String: [WireConductorSession]].self, from: data)
    }

    /// Projects `CONDUCTOR_STATES` names beyond the harness's own two ("w-film-projects"): each gets a Conductor of its own,
    /// so lists over many projects (Today's strip) can be checked.
    static var harnessMoreProjects: [String] {
        (harnessRealAgents ?? [:]).keys.filter { $0 != "w-site" && $0 != "w-api" }.sorted()
    }
    static func harnessProjectName(_ id: String) -> String { id.hasPrefix("w-") ? String(id.dropFirst(2)) : id }
    static func harnessMainChat(_ id: String) -> String { id == "w-site" ? "cm" : id == "w-api" ? "cm-api" : "m-" + id }

    /// The `api` project's Conductor: two agents of its own, named so a test can tell them from the first project's.
    static var harnessApiAgents: [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        return [
            WireConductorSession(chatId: "a1", title: "API rate limiter", ticket: 201, summary: "", status: "working",
                                 updatedAt: now, preview: "Adding a token bucket per key", messages: 9,
                                 progress: WireProgress(pct: 40, source: "tasks", detail: "2 of 5 tasks")),
            WireConductorSession(chatId: "a2", title: "API schema migration", ticket: 202,
                                 summary: "Migrated and verified on staging.", status: "idle", updatedAt: now - 30 * 60_000, messages: 21),
        ]
    }

    /// A gradient standing in for a screenshot an agent sent.
    static func harnessPicture(_ path: String) -> Data? {
        if path.hasSuffix("-gone.png") { return nil }
        if path.hasSuffix("-broken.png") { return Data("not a picture".utf8) }
        if path.contains("/phone-") || path.contains("/sheet-") || path.contains("/wide-") { return drawnPicture(path) }
        let size = CGSize(width: 240, height: 160)
        let hue: CGFloat = path.hasSuffix("1.png") ? 0.58 : 0.08
        return UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { ctx in
            let colors = [UIColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.1, saturation: 0.7, brightness: 0.6, alpha: 1).cgColor]
            let g = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
    }

    /// A made-up screen (`-decisionPictures`): a bar with its name and rows, so it can be seen which part of it is shown.
    private static func drawnPicture(_ path: String) -> Data? {
        let n = CGFloat(Int(path.dropLast(4).suffix(1)) ?? 1), wide = path.contains("/wide-")
        let size = wide ? CGSize(width: 720, height: 450) : CGSize(width: 600, height: path.contains("/sheet-") ? 1245 : 1304)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { ctx in
            func fill(_ r: CGRect, _ s: CGFloat, _ b: CGFloat) { UIColor(hue: n * 0.21, saturation: s, brightness: b, alpha: 1).setFill(); ctx.fill(r) }
            fill(CGRect(origin: .zero, size: size), 0.03, 0.98)
            fill(CGRect(x: 0, y: 0, width: size.width, height: 110), 0.6, 0.6)
            ((path as NSString).lastPathComponent as NSString).draw(at: CGPoint(x: 30, y: 32), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40), .foregroundColor: UIColor.white])
            for (i, y) in stride(from: CGFloat(150), to: size.height - 80, by: 100).enumerated() {
                fill(CGRect(x: 30, y: y, width: size.width - 60, height: 80), i % 2 == 0 ? 0.25 : 0.12, 0.92)
                ("Row \(i + 1)" as NSString).draw(at: CGPoint(x: 60, y: y + 22), withAttributes: [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.darkGray])
            }
        }
    }

    /// `-conductorThirteen`: the user's 2026-11-30 iPad list, 13 agents (2 working, 9 done, 2 closed), every one on
    /// "admin@" as a Mac with two accounts sends it. The card must not show the account; only "Message box stops
    /// growing" is out of usage on every account, and says so in plain words.
    static var harnessThirteenAgents: [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        let rows: [(String, Int, String, String, String, Double, Int)] = [
            ("iOS image viewer cannot close", 205, "working", "bug", "Folded, the file preview's Done works.", 0, 9),
            ("iOS Conductor scroll-down stuck", 206, "working", "bug", "", 0, 0),
            ("Simulator shutdown without asking", 204, "idle", "bug", "The fix is on origin/main (commit 3396c968).", 120, 7),
            ("TestFlight 232 release", 203, "idle", "release", "Build 232 of Superagent iOS (1.0.4) is on TestFlight.", 125, 8),
            ("iOS: dismiss agent question card", 200, "idle", "chat", "The folded Duo is verified in light and dark.", 130, 48),
            ("Message box stops growing", 199, "idle", "bug", "I pushed a fix for the ring button on iPad and a refit fix for the desktop text box.", 135, 31),
            ("Sidebar pinned chats keep their icon", 198, "idle", "design", "Pinned chats show the project's icon.", 160, 22),
            ("Relay reconnect after sleep", 197, "idle", "backend", "Reconnects within two seconds after wake.", 190, 17),
            ("Board card images on iPad", 196, "idle", "design", "Card images load on the iPad board.", 220, 12),
            ("Release notes for 1.9.3-beta.27", 195, "idle", "docs", "Notes are in notes-1.9.3-beta.27.md.", 260, 5),
            ("Usage popover bars", 194, "idle", "design", "Bars match the Mac's colours.", 300, 14),
            ("Old landing experiment", 190, "closed", "design", "Merged and closed.", 2000, 30),
            ("Flaky auth test", 189, "closed", "test", "Froze the clock; green ten times running.", 2400, 11),
        ]
        return rows.enumerated().map { i, r in
            var s = WireConductorSession(chatId: "t\(i)", title: r.0, ticket: r.1, summary: r.4, status: r.2,
                                         updatedAt: now - r.5 * 60_000, icon: r.3,
                                         images: i == 2 ? ["/harness/shot-1.png"] : nil, messages: r.6, account: "admin@",
                                         progress: i == 0 ? WireProgress(pct: 58, approx: true, source: "phase", detail: "a guess")
                                             : i == 1 ? WireProgress(pct: 12, approx: true, source: "phase", detail: "a guess") : nil)
            if i == 5 { s.stalledOnLimit = true; s.limitResumeAt = now + 85 * 60_000 }
            return s
        }
    }

    /// `-conductorDuo`: the user's 2026-12-02 photo of the folded iPhone Duo. 13 agents: 2 need you (both asking),
    /// 1 waiting, 3 to check, 4 working, 3 done; the first question is #263's, with its long title.
    static var harnessDuoAgents: [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        typealias O = WireConductorSession.Ask.Option
        let rows: [(String, Int, String, String?, String)] = [
            ("Agent card overlay too wide on the folded Duo", 263, "needs-you", nil, "bug"),
            ("Pricing page annual toggle", 262, "needs-you", nil, "design"),
            ("Relay reconnect after sleep", 261, "idle", "waiting", "backend"),
            ("Board card images on iPad", 260, "idle", "ready", "design"),
            ("Usage popover bars", 259, "idle", "ready", "design"),
            ("Release notes for 1.9.4", 258, "idle", "ready", "docs"),
            ("iOS image viewer cannot close", 257, "working", nil, "bug"),
            ("Conductor scroll-down stuck", 256, "working", nil, "bug"),
            ("Search index rebuild", 255, "working", nil, "research"),
            ("Footer colours", 254, "working", nil, "design"),
            ("Flaky auth test", 253, "idle", "done", "test"),
            ("Invoice rounding", 252, "idle", "done", "backend"),
            ("Sidebar pinned icons", 251, "idle", "done", "design"),
        ]
        return rows.enumerated().map { i, r in
            var s = WireConductorSession(chatId: "u\(i)", title: r.0, ticket: r.1, summary: "", status: r.2,
                                         updatedAt: now - Double(i) * 7 * 60_000, icon: r.4, messages: 12)
            s.state = r.3
            if i == 0 {
                s.ask = .init(question: "Which did you do right before the white panel showed?", multiple: false,
                              options: [O(label: "Opened an agent from the card"), O(label: "Folded the phone"), O(label: "Rotated it")])
            } else if i == 1 {
                s.ask = .init(question: "Should the annual plan show the monthly price?", multiple: false,
                              options: [O(label: "Yes"), O(label: "No")])
            }
            return s
        }
    }

    /// 17 agents, as the Mac's many-agents fixture: every group, long titles, keys, pictures, reviews.
    static var harnessManyAgents: [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        var out: [WireConductorSession] = []
        let titles = ["Fix crash in flow", "Agent number", "Tighten the pricing page copy", "Invoice rounding", "Slow search investigation", "Release notes", "Landing shots"]
        for i in 0..<18 {
            let status: String
            switch i {
            case 0, 1: status = "needs-you"
            case 2, 3, 4: status = "working"
            case 5...8: status = "idle"
            case 9...14: status = "idle"
            case 15: status = "working"
            default: status = "closed"
            }
            let done = (9...14).contains(i)
            let title = (i % 3 == 0 ? "WD-\(200 + i) " : "") + titles[i % titles.count] + " \(i)"
                + (i == 12 ? " — a very long agent title that goes on and on about the whole redesign of the flow" : "")
            out.append(WireConductorSession(
                chatId: "m\(i)", title: title, ticket: 101 + i, summary: done ? "Done — all green, \(i) files touched." : "", status: status,
                updatedAt: now - Double(i) * 7 * 60_000,
                approval: i == 0 ? .init(requestId: "r0", preview: "Edit src/flows/checkout.ts") : i == 1 ? .init(requestId: "r1", preview: "npm run build && rm -rf dist") : nil,
                branch: i % 2 == 0 && status != "closed" ? "agent-\(i)-branch" : nil, unmerged: i % 4 == 0 ? 2 : nil, files: i % 2 == 0 ? ["a.ts", "b.ts"] : nil,
                preview: status == "working" ? "Reading the query planner output for the slow search" : nil,
                images: i == 10 ? ["/harness/shot-1.png", "/harness/shot-2.png", "/harness/shot-1.png", "/harness/shot-2.png", "/harness/shot-1.png"] : i == 9 ? ["/harness/shot-2.png"] : nil,
                messages: 6 + i, account: i == 3 ? "Work" : nil,
                review: i == 9 ? WireReview(state: "verified", verdict: "pass") : i == 11 ? WireReview(state: "needs-fixes", verdict: "fail") : i == 2 ? WireReview(state: "reviewing") : nil,
                progress: status == "working" ? WireProgress(pct: 20 + i * 15 % 70, approx: i == 4, source: i == 4 ? "phase" : "tasks", detail: "\(i) of 9 tasks")
                    : i == 1 ? WireProgress(pct: 64, source: "plan", detail: "its own estimate", needsYou: true) : nil))
        }
        return out
    }
}

/// `-conductorMac`: the Conductor's chat served by a stand-in Mac, frame by frame, the way the real
/// one serves it: the last events on a first open, everything after `lastSeq` on coming back, live
/// events as they are written. Its log has what broke the phone on 2026-11-30: assistant lines with
/// no id, and one number its catch-up never sends (the Mac's memory skipped it). Sending answers
/// like a Conductor that is still finishing its previous reply.
///
/// `CONDUCTOR_EVENTS=<file>` in the environment: the log is that file instead (the Conductor's
/// `chat_events` exported from a read-only copy of the Mac's store), for real-data screenshots.
@MainActor
final class ConductorHarnessMac {
    private weak var connection: Connection?
    private(set) var log: [[String: Any]] = []
    /// The number the catch-up never sends.
    private var hole: Int?
    private var watching = false

    init(connection: Connection) {
        self.connection = connection
        if let path = ProcessInfo.processInfo.environment["CONDUCTOR_EVENTS"],
           let data = FileManager.default.contents(atPath: path),
           let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            log = rows.map { var r = $0; r["chatId"] = "cm"; return r }
        } else {
            log = Self.synthetic()
        }
        hole = log.last(where: { ($0["data"] as? [String: Any])?["kind"] as? String == "assistant"
            && ($0["data"] as? [String: Any])?["id"] == nil })?["seq"] as? Int
        connection.frameHook = { [weak self] frame in self?.receive(frame) }
    }

    private var lastSeq: Int { log.last?["seq"] as? Int ?? 0 }

    private func receive(_ frame: ClientFrame) {
        switch frame {
        case let .subscribe(chatId, afterSeq, _, tail):
            guard chatId == "cm" else { return }
            watching = true
            var after = afterSeq
            // A phone holding more than this log has (what the Mac's own logDiverged answers with):
            // tell it to drop its copy, then send from the tail.
            if after > lastSeq {
                connection?._applyForTests(.reset(chatId: "cm"))
                after = 0
            }
            let start = after == 0 && tail != nil ? max(0, lastSeq - tail!) : after
            let rows = log.filter { ($0["seq"] as? Int ?? 0) > start && ($0["seq"] as? Int) != hole }
            Task { @MainActor in
                for r in rows { feed(r) }
                if ProcessInfo.processInfo.arguments.contains("-conductorStreaming") { startStreaming() }
            }
        case .unsubscribe(let chatId):
            if chatId == "cm" { watching = false }
        case let .req(id, "chat.send", params):
            guard case let .object(o)? = params, case let .string(chatId)? = o["chatId"], chatId == "cm",
                  case let .string(text)? = o["text"], case let .string(localId)? = o["localId"] else { return }
            connection?._applyForTests(.res(id: id, result: .success(Data("{}".utf8))))
            Task { @MainActor in await answer(localId: localId, text: text) }
        default:
            break
        }
    }

    /// The Conductor is mid-turn (a notice woke it): your message is logged the moment it is sent,
    /// the rest of that reply after it, then the turn ends and yours is answered. The real shape
    /// (log seq 2410-2412 of 2026-11-30).
    private func answer(localId: String, text: String) async {
        write(["kind": "user", "id": "n-\(lastSeq)", "text": "[Superagent] \"Fix header wrap\" just finished a turn.", "source": "superagent", "from": "desktop"])
        write(["kind": "session", "claudeSessionId": "s", "commands": []])
        write(["kind": "tool", "id": "tw\(lastSeq)", "name": "mcp__cove-browser__conductor_send_to_session", "detail": "x", "route": ["ticket": 101, "title": "Fix header wrap"]])
        connection?._applyForTests(.delta(chatId: "cm", text: "Still finishing the last one: "))
        try? await Task.sleep(for: .milliseconds(1200))
        write(["kind": "user", "id": localId, "text": text, "from": "ios"])
        try? await Task.sleep(for: .milliseconds(900))
        write(["kind": "assistant", "id": "fin-\(lastSeq)", "text": "Still finishing the last one: #170 runs only its own test now."])
        write(["kind": "turn_end", "ok": true, "subtype": "success"])
        write(["kind": "session", "claudeSessionId": "s", "commands": []])
        try? await Task.sleep(for: .milliseconds(600))
        write(["kind": "assistant", "id": "ans-\(lastSeq)", "text": "Got it: \(text)"])
        write(["kind": "turn_end", "ok": true, "subtype": "success"])
    }

    private var streaming = false

    /// `-conductorStreaming`: the Conductor never stops writing — a word every tenth of a second, the
    /// way it reads out routing receipts on a busy afternoon. The 2026-11-30 bug: a drag through the
    /// history while this ran was pulled back to the bottom by every word.
    private func startStreaming() {
        guard !streaming else { return }
        streaming = true
        Task { @MainActor in
            var n = 0
            while streaming {
                n += 1
                connection?.stream("cm").append(n == 1 ? "Checking on the agents: " : "#\(100 + n % 17) fine, ")
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func write(_ data: [String: Any]) {
        let row: [String: Any] = ["chatId": "cm", "seq": lastSeq + 1, "ts": Date().timeIntervalSince1970 * 1000, "data": data]
        log.append(row)
        if watching { feed(row) }
    }

    /// Through the same decoder a frame off the socket goes through.
    private func feed(_ row: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: ["t": "event", "event": row]),
              let frame = try? JSONDecoder().decode(ServerFrame.self, from: body) else { return }
        connection?._applyForTests(frame)
    }

    /// A Conductor afternoon: requests, routing receipts, notices, long replies, an ask block,
    /// and the cleanup lines the Mac wrote without an id.
    private static func synthetic() -> [[String: Any]] {
        var rows: [[String: Any]] = []
        let start = Date().timeIntervalSince1970 * 1000 - 3_600_000
        func put(_ d: [String: Any]) { rows.append(["chatId": "cm", "seq": rows.count + 1, "ts": start + Double(rows.count) * 4_000, "data": d]) }
        let long = (1...6).map { "Paragraph \($0): the agent checked the header at 320, 375 and 430 points, light and dark, and the copy holds at two lines everywhere." }.joined(separator: "\n\n")
        for i in 0..<40 {
            put(i % 3 == 0
                ? ["kind": "user", "id": "u\(i)", "text": "[Superagent] \"Fix header wrap\" (#10\(i % 7)) just finished a turn.", "source": "superagent", "from": "desktop"]
                : ["kind": "user", "id": "u\(i)", "text": "Request \(i): how are the agents doing?", "from": "ios"])
            put(["kind": "session", "claudeSessionId": "s", "commands": []])
            put(["kind": "tool", "id": "t\(i)", "name": "mcp__cove-browser__conductor_send_to_session", "detail": "From the user: request \(i)", "route": ["ticket": 101 + i % 7, "chatId": "m\(i % 7)", "title": "Fix header wrap"]])
            put(["kind": "tool_result", "toolId": "t\(i)", "ok": true, "summary": "Sent to #\(101 + i % 7)."])
            if i == 25 || i == 37 {
                put(["kind": "assistant", "text": "Cleaned up the folders of \(i / 5) finished agents. They keep their chats; a new message gives them a fresh folder from main."])
            }
            put(["kind": "assistant", "id": "a\(i)", "text": i == 39 ? "Reply \(i): all quiet, nothing needs you."
                 : i % 5 == 4 ? "Reply \(i), the long one.\n\n" + long
                 : "Reply \(i): #\(101 + i % 7) is working; nothing needs you."])
            put(["kind": "turn_end", "ok": true, "subtype": "success", "costUsd": 0.4])
        }
        // `-conductorOpenAsk`: the chat ends on a question still waiting for its answer.
        if ProcessInfo.processInfo.arguments.contains("-conductorOpenAsk") {
            put(["kind": "assistant", "id": "ask-open", "text": "Build 327 is ready, with two fixes waiting.\n\n```ask\n{\"question\": \"Add both fixes before the upload?\", \"multiple\": false, \"options\": [{\"label\": \"Yes, fix then upload\", \"hint\": \"Both fixes go into main first\"}, {\"label\": \"Upload without the fixes\"}, {\"label\": \"Hold the build\"}]}\n```"])
            put(["kind": "turn_end", "ok": true, "subtype": "success"])
        }
        return rows
    }
}

#if DEBUG
import UIKit
import SwiftUI

/// `-agentsTrade`: three agents that each ask for a yes and trade places every 1.2 seconds, and a watch that notes for
/// every touch which card was DRAWN under the finger (the layers on screen, a glide halfway included) and which one was
/// answered. UI tests read it (`tap-watch`): a tap may answer the card drawn there, or none.
@MainActor
final class TapWatch: NSObject, UIGestureRecognizerDelegate {
    static let shared = TapWatch()
    nonisolated static let on = ProcessInfo.processInfo.arguments.contains("-agentsTrade")
    /// `-requestsArrive approval|ask|key|mac`: a chat where requests of that kind keep coming, one every 1.5 seconds after the
    /// first; nothing is settled by an answer, so each stays where it is until the next pushes it up.
    nonisolated static let arrive: String? = {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: "-requestsArrive").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }()
    static func startArriving(_ c: Connection) {
        // `sheet`: the request sheet's own card is watched, nothing arrives in the chat.
        guard let kind = arrive, kind != "sheet" else { return }
        // One of the Mac's own questions takes the other's place in the open sheet, over and over.
        if kind == "mac" {
            func ask(_ n: Int) {
                c.macAsks = [WireMacAsk(id: "mac\(n)", kind: "clean-up", title: "Question \(n)", text: "Made up.",
                                        buttons: [.init(id: "go", label: "Clean up", look: "danger"), .init(id: "none", label: "Keep all", look: "plain")])]
            }
            ask(0)
            if stay { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(9))
                for n in 1...16 { ask(n); try? await Task.sleep(for: .seconds(1.5)) }
            }
            return
        }
        func put(_ n: Int) {
            guard var t = c.transcripts["c1"] else { return }
            let at = Date().timeIntervalSince1970 * 1000
            let data: WireEventData
            switch kind {
            case "ask":
                data = .assistant(id: "late\(n)", text: "```ask\n{\"question\":\"Ship-part-\(n)?\",\"options\":[{\"label\":\"Ship it\"},{\"label\":\"Wait\"}]}\n```")
            case "key":
                var k = HarnessApprovals.login(at: at)
                k.id = "late\(n)"; k.chat = "Invoices \(n)"
                data = .secureAsk(k, text: "Sign-in approval: answer on your Mac")
            default:
                data = .approval(id: "late\(n)", toolName: "Bash", preview: "npm run part-\(n)", approvalKind: "permission", expiresAt: at + 600_000, line: nil, risk: nil)
            }
            t.lastSeq += 1
            t.events.append(WireEvent(chatId: "c1", seq: t.lastSeq, ts: at, data: data))
            c.transcripts["c1"] = t
        }
        put(0)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(9))
            for n in 1...16 { put(n); try? await Task.sleep(for: .seconds(1.5)) }
        }
    }
    /// `-agentsStay`: the same cards, standing still.
    nonisolated static let stay = ProcessInfo.processInfo.arguments.contains("-agentsStay")
    private struct Weak { weak var view: UIView? }
    private var cards: [String: Weak] = [:]
    private weak var window: UIWindow?
    private(set) var touches = 0
    /// Touches that met a card gliding: drawn away from its place by an animation.
    private(set) var moving = 0
    /// Touches in the frame between the list putting a card elsewhere and the screen showing it: nothing glides.
    private var unsent = 0
    private(set) var answers: [String] = []
    /// Touches on a card that had stood there for less than half a second.
    private var early = 0
    private var reused = 0
    /// Taps refused because the card was not where SwiftUI had it.
    var away = 0
    private var drawn = "none"
    /// Where each card stands and since when; how long the touched one had stood there when the finger came down.
    private var stands: [String: (y: CGFloat, since: Date)] = [:]
    private var stood = 0
    let report = UILabel()

    static var sessions: [WireConductorSession] {
        let turn = stay ? 0 : Int(Date().timeIntervalSinceReferenceDate / 1.2) % 3
        let base = Date().timeIntervalSince1970 * 1000 - 120_000
        return (0..<3).map { i in
            WireConductorSession(chatId: "t\(i)", title: "Agent \(["One", "Two", "Three"][i])", ticket: 301 + i, summary: "", status: "needs-you",
                                 updatedAt: base + Double((i + turn) % 3) * 1000,
                                 approval: .init(requestId: "t\(i)", preview: "git status", line: "Wants to run: git status"))
        }
    }

    func add(_ id: String, _ view: UIView) {
        for (other, c) in cards where other != id && c.view === view { cards[other] = nil; stands[other] = nil; reused += 1 }
        cards[id] = Weak(view: view)
        guard window == nil, let w = view.window else { return }
        window = w
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0; g.cancelsTouchesInView = false; g.delaysTouchesEnded = false; g.delegate = self
        w.addGestureRecognizer(g)
        report.accessibilityIdentifier = "tap-watch"
        report.isAccessibilityElement = true
        report.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
        report.alpha = 0.02
        w.addSubview(report)
        CADisplayLink(target: self, selector: #selector(look)).add(to: .main, forMode: .common)
        say()
    }

    @objc private func look() {
        for (id, c) in cards {
            // Gone from the screen: when it comes back it has only just come.
            guard let v = c.view, let w = v.window else { stands[id] = nil; continue }
            let y = v.convert(v.bounds, to: w).minY
            if let s = stands[id], abs(s.y - y) < 2 { continue }
            stands[id] = (y, Date())
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    /// Asked for every new touch, before any button hears of it.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let window, let root = window.layer.presentation() else { return false }
        let point = touch.location(in: window)
        touches += 1
        drawn = "none"
        look()
        var under: [String] = []
        for (id, c) in cards {
            guard let v = c.view, v.window != nil, let l = v.layer.presentation(), Self.visible(v) else { continue }
            let shown = l.convert(l.bounds, to: root), place = v.convert(v.bounds, to: window)
            guard shown.contains(point) else { continue }
            under.append(id)
            stood = Int(min(9999, Date().timeIntervalSince(stands[id]?.since ?? .distantPast) * 1000))
            if abs(shown.minY - place.minY) > 2 { if Self.glides(v) { moving += 1 } else { unsent += 1 } }
            if stood < 500 { early += 1 }
        }
        // Two at once would be named together: nothing is picked quietly.
        if !under.isEmpty { drawn = under.sorted().joined(separator: "+") }
        met = met.suffix(40) + [(Date(timeIntervalSinceNow: touch.timestamp - ProcessInfo.processInfo.systemUptime), drawn, stood)]
        say()
        return false
    }

    private static func glides(_ view: UIView) -> Bool {
        var l: CALayer? = view.layer
        while let at = l { if at.animationKeys()?.isEmpty == false { return true }; l = at.superlayer }
        return false
    }

    private static func visible(_ view: UIView) -> Bool {
        var v: UIView? = view
        while let at = v { if at.isHidden || at.alpha < 0.01 { return false }; v = at.superview }
        return true
    }

    /// What each touch met, by when its finger came down.
    private var met: [(down: Date, drawn: String, stood: Int)] = []
    private var passed: [String: [(drawn: String, stood: Int)]] = [:]
    /// The guard let a tap through: which touch it was is noted now. The answer is sent by a task, and on a busy Mac the
    /// next touch has met another card by then (2026-12-30: "t2>t0@84"). A finger nobody saw come down is "unmatched",
    /// never the latest touch: a test must not pass, or fail, on a guess.
    func letThrough(_ key: String, down: Date?) {
        let near = down.flatMap { d in met.min { abs($0.down.timeIntervalSince(d)) < abs($1.down.timeIntervalSince(d)) } }
        let sure = near.flatMap { m in down.map { abs(m.down.timeIntervalSince($0)) < 0.01 } } == true
        passed[key, default: []].append(sure ? (near!.drawn, near!.stood) : ("unmatched", 0))
    }
    /// `key`: what the guard was asked with, where that is not the request's id.
    func answered(_ id: String, key: String? = nil) {
        let key = key ?? id
        var by = (drawn: "unmatched", stood: 0)
        if var q = passed[key], !q.isEmpty { by = q.removeFirst(); passed[key] = q }
        answers.append("\(by.drawn)>\(id)@\(by.stood)")
        // What the latest touch would have said, where that differs.
        if drawn != by.drawn { latest.append("\(drawn)>\(id)@\(stood)") }
        say()
    }
    private var latest: [String] = []
    private func say() { report.accessibilityLabel = "touches=\(touches) moving=\(moving) reused=\(reused) away=\(away) early=\(early) unsent=\(unsent) latest=\(latest.joined(separator: ",")) answers=\(answers.joined(separator: ","))" }

    struct Mark: UIViewRepresentable {
        let id: String
        func makeUIView(context: Context) -> Spot { Spot() }
        func updateUIView(_ v: Spot, context: Context) { v.id = id; v.note() }
        final class Spot: UIView {
            var id = ""
            override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false }
            required init?(coder: NSCoder) { nil }
            override func didMoveToWindow() { super.didMoveToWindow(); note() }
            func note() { if window != nil, !id.isEmpty { TapWatch.shared.add(id, self) } }
        }
    }
}
#endif
