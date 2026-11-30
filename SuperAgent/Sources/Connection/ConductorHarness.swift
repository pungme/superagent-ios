import UIKit

/// A made-up Conductor for the `-withConductor` harness: agents in every group, so the Agents
/// list can be seen and screenshotted without pairing a Mac.
extension Connection {
    static var harnessAgents: [WireConductorSession] {
        if ProcessInfo.processInfo.arguments.contains("-conductorNone") { return [] }
        if ProcessInfo.processInfo.arguments.contains("-conductorMany") { return harnessManyAgents }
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
        return [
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

    /// A gradient standing in for a screenshot an agent sent.
    static func harnessPicture(_ path: String) -> Data? {
        let size = CGSize(width: 240, height: 160)
        let hue: CGFloat = path.hasSuffix("1.png") ? 0.58 : 0.08
        return UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { ctx in
            let colors = [UIColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.1, saturation: 0.7, brightness: 0.6, alpha: 1).cgColor]
            let g = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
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
