import UIKit

/// A made-up Conductor for the `-withConductor` harness: agents in every group, so the Agents
/// list can be seen and screenshotted without pairing a Mac.
extension Connection {
    static var harnessAgents: [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        func s(_ id: String, _ title: String, _ n: Int, _ status: String, ago: Double, summary: String = "",
               preview: String? = nil, icon: String? = nil, approval: String? = nil, branch: String? = nil,
               unmerged: Int? = nil, files: [String]? = nil, images: [String]? = nil) -> WireConductorSession {
            WireConductorSession(chatId: id, title: title, ticket: n, summary: summary, status: status,
                                 updatedAt: now - ago * 60_000,
                                 approval: approval.map { .init(requestId: "r-\(id)", preview: $0) },
                                 branch: branch, unmerged: unmerged, files: files, preview: preview, icon: icon,
                                 images: images, messages: 14)
        }
        return [
            s("c6", "Darken the footer", 102, "needs-you", ago: 1, icon: "design",
              approval: "source ~/.nvm/nvm.sh; python3 - <<'E'\nimport shutil\nshutil.rmtree('dist')\nE", branch: "darken-the-footer"),
            s("c7", "WD-301 Fix the invoice rounding", 107, "needs-you", ago: 3, approval: "Edit src/billing/invoice.ts"),
            s("c1", "WD-284 Tighten the hero copy", 101, "working", ago: 0, summary: "Two lines instead of three; the middle one did nothing.",
              branch: "tighten-the-hero-copy", unmerged: 2, files: ["hero.tsx", "copy.ts", "hero.css"],
              images: ["/harness/shot-1.png", "/harness/shot-2.png"]),
            s("c8", "Investigate the slow search", 108, "working", ago: 0, preview: "Reading the query planner output for **search_index**", icon: "research"),
            s("c2", "Fix the flaky auth test", 103, "idle", ago: 22, summary: "Froze the clock; green ten times running.",
              branch: "fix-auth-test", unmerged: 1, files: ["auth.test.ts"]),
            s("c9", "Release notes for 2.1.4", 109, "idle", ago: 55, summary: "Drafted in **notes-2.1.4.md**; waiting for the version bump.", icon: "docs"),
            s("c10", "Ask: pricing page questions", 110, "idle", ago: 140),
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
}
