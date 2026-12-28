import Foundation
import Testing
@testable import SuperAgent

/// The Builds page: a page as the Mac writes it, and its words.
@MainActor
struct BuildsTests {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }
    private let now = Date(timeIntervalSince1970: 1_798_459_200) // 28 Dec 2026, 12:00 UTC

    @Test func aPageFromTheMac() throws {
        let json = #"""
        {"page":{"at":1798459200000,"checked":true,"checkedAt":1798459200000,"repos":[{"repo":"desk","label":"Mac app",
        "out":[{"id":"tag:v2.0.0","channel":"stable","title":"2.0.0","state":"out","at":1798448640000,"sha":"abc","url":"https://github.com/x"}],
        "running":{"title":"2.0.1","startedAt":1798458600000,"usualMs":1260000,"steps":[{"name":"Get ready","state":"done"}],"changes":1},
        "waiting":[{"sha":"d","title":"Work","at":1}],"waitingTotal":1,
        "past":[{"id":"tag:v2.0.0","channel":"stable","title":"2.0.0","state":"out","at":1,"sha":"abc"},{"id":"run:1","channel":"release","title":"1.9","state":"failed","at":0,"sha":"e"}]}]}}
        """#
        let page = try #require(try JSONDecoder().decode(WireBuildsAnswer.self, from: Data(json.utf8)).page)
        let r = try #require(page.repos.first)
        #expect(r.waitingWord(checked: true) == "1 change not in a build yet")
        #expect(r.earlier.map(\.id) == ["run:1"], "the one that is out is not listed twice")
        #expect(BuildWords.left(try #require(r.running), now: now) == "about 11 min left")
        #expect(BuildWords.day(r.out[0].at, now: now, calendar: utc) == "today 09:04")
        #expect(BuildWords.day(1_797_336_000_000, now: now, calendar: utc) == "15 Dec")
    }

    @Test func noTimeLeftIsMadeUp() {
        var run = WireRepoBuilds.Running(title: "2", startedAt: now.timeIntervalSince1970 * 1000 - 180_000, steps: [], changes: 0)
        #expect(BuildWords.left(run, now: now) == "running for 3 min")
        run.usualMs = 60_000
        #expect(BuildWords.left(run, now: now) == "taking longer than usual")
    }

    @Test func onlyASafeAddressOpens() {
        #expect(BuildWords.link("https://github.com/x") != nil)
        #expect(BuildWords.link("superagent://x") == nil)
        #expect(BuildWords.link(nil) == nil)
        #expect(BuildWords.link("https://appstoreconnect.apple.com/teams/1") != nil)
        for bad in ["http://github.com/x", "https://evil.example/x", "https://github.com.evil.example/x", "https://github.com@evil.example/x",
                    "https://me@github.com/x", "https://github.com:8443/x"] {
            #expect(BuildWords.link(bad) == nil, "\(bad)")
        }
    }

    private func repo(waiting: Int) -> WireRepoBuilds {
        let b = WireBuild(id: "1", channel: "beta", title: "1", state: "out", at: 1, sha: "a")
        return WireRepoBuilds(repo: "desk", label: "desk", out: [b], waiting: [], waitingTotal: waiting, past: [b])
    }

    @Test func noAllClearWhenGithubDidNotAnswer() {
        #expect(repo(waiting: 0).waitingWord(checked: true) == "Everything is in the last build")
        #expect(repo(waiting: 0).waitingWord(checked: false) == "Not known whether changes are waiting")
        #expect(repo(waiting: 2).waitingWord(checked: false) == "2 changes not in a build, as far as is known")
    }

    @Test func aRunThatWaitsIsNotBeingBuilt() {
        let run = WireRepoBuilds.Running(title: "2", startedAt: 0, usualMs: 60_000, steps: [], changes: 0, queued: true)
        #expect(BuildWords.left(run, now: now) == "waiting to start")
    }

    @Test func aPageThatCameCorrectsTheList() {
        let s = BuildsState()
        s.heard(WireBuildsPage(repos: [repo(waiting: 0)], at: 1, checked: true), of: "a")
        #expect(s.projects == ["a"], "it began to ship")
        s.heard(nil, of: "a")
        #expect(s.projects == ["a"], "not looked at yet says nothing")
        s.heard(WireBuildsPage(repos: [], at: 1, checked: true), of: "a")
        #expect(s.projects.isEmpty, "it stopped")
    }
}
