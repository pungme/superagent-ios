import Foundation

#if DEBUG
/// `-macBuilds 1` with `-sidebarHarness`: a stand-in Mac whose "mobile-app" ships, with a running and a failed release.
/// `-buildsFile <path>`: a page a real Mac wrote (desktop e2e/builds-real.spec.ts). `-buildsOffline`: GitHub did not answer it.
/// `-buildsUnchecked`: GitHub never answered whole, and nothing is known to wait.
extension Connection {
    func harnessBuilds(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        try await Task.sleep(for: .milliseconds(120))
        let args = ProcessInfo.processInfo.arguments
        if method == "builds.projects" { return try JSONEncoder().encode(WireBuildsProjects(ids: ["w-ios"], looking: false)) }
        guard method == "builds.get" else { throw RpcError(code: "bad-params", message: "unknown method") }
        var page = Self.harnessBuildsPage
        if let i = args.firstIndex(of: "-buildsFile"), i + 1 < args.count {
            page = try JSONDecoder().decode(WireBuildsPage.self, from: Data(contentsOf: URL(fileURLWithPath: args[i + 1])))
        }
        if args.contains("-buildsOffline") { page.checked = false; page.checkedAt = page.at - 3_600_000 }
        if args.contains("-buildsUnchecked") {
            page.checked = false
            page.checkedAt = nil
            for i in page.repos.indices {
                page.repos[i].running = nil
                page.repos[i].failed = nil
                if i > 0 { page.repos[i].waiting = []; page.repos[i].waitingTotal = 0 }
            }
        }
        return try JSONEncoder().encode(WireBuildsAnswer(page: page))
    }

    static var harnessBuildsPage: WireBuildsPage {
        let now = Date().timeIntervalSince1970 * 1000, hour = 3_600_000.0
        func b(_ id: String, _ channel: String, _ title: String, _ state: String, _ hours: Double, note: String? = nil) -> WireBuild {
            WireBuild(id: id, channel: channel, title: title, note: note, state: state, at: now - hours * hour, sha: "a1b2c3d4e5f6", url: "https://github.com/studio/app")
        }
        func c(_ n: Int, _ title: String) -> WireRepoBuilds.Change { .init(sha: "c\(n)f00d\(n)abc", title: title, at: now - Double(n) * hour) }
        let stable = b("s", "stable", "3.1.0", "out", 300), beta = b("b4", "beta", "3.2.0-beta.4", "out", 26)
        let work = ["Keep the whole conversation in place when a very long answer arrives while somebody is reading further up, also in split view",
                    "Search finds words with accents", "Drag a picture into the message box", "The sidebar remembers its width",
                    "Fewer wake-ups on battery", "Export as PDF", "Undo after deleting a card"]
        let built = b("t1", "testflight", "Build of 27 Dec", "built", 20, note: "Faster sync")
        let failed = b("t2", "testflight", "Build of 28 Dec", "failed", 1, note: "Dark icons on the home screen")
        let steps: [WireRepoBuilds.Step] = [.init(name: "Get ready", state: "done"), .init(name: "Run the tests", state: "done"),
                                            .init(name: "Build, sign, notarize, publish", state: "now"), .init(name: "Windows", state: "next")]
        let mac = WireRepoBuilds(repo: "studio-mac", label: "Mac app", out: [stable, beta],
                                 running: .init(title: "3.2.0-beta.5", startedAt: now - 9 * 60_000, url: "https://github.com/studio/app", usualMs: 24 * 60_000, steps: steps, changes: 3),
                                 waiting: work.enumerated().map { c($0.offset, $0.element) }, waitingTotal: work.count,
                                 past: [beta, b("b3", "beta", "3.2.0-beta.3", "out", 50), b("b3x", "release", "3.2.0-beta.3", "failed", 52), stable])
        let phone = WireRepoBuilds(repo: "studio-ios", label: "iPhone app", out: [built], failed: failed,
                                   waiting: [c(1, "Dark icons on the home screen")], waitingTotal: 1,
                                   past: [failed, built, b("t0", "testflight", "Build of 26 Dec", "built", 44, note: "Bigger buttons on small phones")])
        return WireBuildsPage(repos: [mac, phone], at: now, checked: true, checkedAt: now)
    }
}
#endif
