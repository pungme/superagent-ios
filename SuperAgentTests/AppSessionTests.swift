import Foundation
import Testing
@testable import SuperAgent

/// One truth on the Mac: what is entered on the phone gets there or is said not to have, and never takes the place of
/// something newer. `DemoApps` answers by the Mac's rules (its own tests: desktop apps-core.test.ts, apps-rpc.test.ts).
@MainActor
struct AppSessionTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("s-" + UUID().uuidString)
    private let mac: DemoApps = {
        let m = DemoApps()
        m.kept[0].page = "<p>one"
        m.kept[0].data = ["a": "1", "b": "1"]
        return m
    }()
    private func open() async -> AppSession {
        let s = AppSession(id: mac.kept[0].app.id, folder: folder, link: mac)
        s.pause = .milliseconds(10)
        await s.check()
        return s
    }
    private var there: [String: String] { mac.kept[0].data }

    @Test func savedAndShownThere() async {
        let s = await open()
        #expect(s.entries == ["a": "1", "b": "1"] && s.showing == 1 && s.checked)
        s.enter([("a", "2"), ("c", "3"), ("b", nil)])
        #expect(s.isUnsaved)
        await s.settled()
        #expect(there == ["a": "2", "c": "3"] && !s.isUnsaved && s.trouble == nil)
        // Its own save is not news to it.
        await s.check()
        #expect(s.showing == 1)
    }

    @Test func aChangeOnTheMacShowsHere() async {
        let s = await open()
        mac.kept[0].data["b"] = "9"
        await s.check()
        #expect(s.entries["b"] == "9" && s.showing == 2)
        mac.kept[0].page = "<p>two"
        await s.check()
        #expect(s.showing == 3 && s.body(of: "index.html").map { String(decoding: $0.data, as: UTF8.self) } == "<p>two")
    }

    @Test func differentEntriesOnBothSidesBothStay() async {
        let s = await open()
        mac.kept[0].data["b"] = "mac"
        s.enter([("a", "phone")])
        await s.settled()
        #expect(there == ["a": "phone", "b": "mac"])
        await s.check()
        #expect(s.entries == ["a": "phone", "b": "mac"])
    }

    @Test(arguments: [AppSession.Keep.phones, .macs]) func theSameEntryOnBothSidesIsAsked(_ keep: AppSession.Keep) async {
        let s = await open()
        mac.kept[0].data["a"] = "mac"
        s.enter([("a", "phone"), ("c", "new")])
        await s.settled()
        #expect(s.trouble == .both(["a"]))
        // Nothing of it was written, and nothing here is gone.
        #expect(there == ["a": "mac", "b": "1"] && s.entries["a"] == "phone")
        await s.settle(keep)
        await s.settled()
        #expect(there == ["a": keep == .phones ? "phone" : "mac", "b": "1", "c": "new"])
        #expect(s.entries == there && s.trouble == nil && !s.isUnsaved)
    }

    @Test func changedAgainWhileTheQuestionIsOpen() async {
        let s = await open()
        mac.kept[0].data["a"] = "mac"
        s.enter([("a", "phone")])
        await s.settled()
        mac.kept[0].data["a"] = "mac 2"
        mac.kept[0].data["b"] = "mac 2"
        s.enter([("b", "phone")])
        await s.settle(.phones)
        await s.settled()
        // "a" was answered; "b" was not asked about yet, so it is asked now.
        #expect(s.trouble == .both(["b"]) && there["a"] == "mac 2")
        await s.settle(.phones)
        await s.settled()
        #expect(there == ["a": "phone", "b": "phone"])
    }

    @Test func aLostAnswerIsNoClash() async {
        let s = await open()
        var lost = 0
        mac.after = { _, m in if m == "apps.save", lost < 2 { lost += 1; throw RpcError(code: "timeout", message: "x") } }
        s.enter([("a", "2")])
        await s.settled()
        #expect(lost == 2 && there["a"] == "2" && s.trouble == nil && !s.isUnsaved)
    }

    /// Entered while the first is on its way and its answer is lost.
    @Test func moreWhileSending() async {
        let s = await open()
        var n = 0
        mac.after = { _, m in
            guard m == "apps.save" else { return }
            n += 1
            if n == 1 { s.enter([("a", "3")]); throw RpcError(code: "dropped", message: "x") }
        }
        s.enter([("a", "2")])
        await s.settled()
        #expect(there["a"] == "3" && s.entries["a"] == "3" && s.trouble == nil && !s.isUnsaved)
    }

    @Test func offlineThenStartedAnew() async {
        let s = await open()
        mac.appsReachable = false
        s.enter([("a", "offline")])
        await s.settled()
        #expect(s.isUnsaved && there["a"] == "1")
        // The app was closed: a new start reads it from this phone, shows it, and sends it once the Mac is back.
        let again = await open()
        #expect(again.canShow && again.entries["a"] == "offline" && again.isUnsaved)
        mac.appsReachable = true
        await again.check()
        await again.settled()
        #expect(there["a"] == "offline" && !again.isUnsaved)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(AppSession.unsavedName).path))
    }

    @Test func theMacStopsInTheMiddleOfASave() async {
        let s = await open()
        mac.before = { m, method in if method == "apps.save" { m.appsReachable = false } }
        s.enter([("a", "2")])
        await s.settled()
        #expect(s.isUnsaved && there["a"] == "1")
        mac.before = nil
        mac.appsReachable = true
        s.push()
        await s.settled()
        #expect(there["a"] == "2" && !s.isUnsaved)
    }

    @Test func theMacsDiskIsFull() async throws {
        let s = await open()
        mac.saveAnswer = WireAppSaved(unsaved: true)
        s.enter([("a", "2")])
        while s.trouble == nil { try await Task.sleep(for: .milliseconds(5)) }
        guard case .notSaved = s.trouble else { Issue.record("\(String(describing: s.trouble))"); return }
        #expect(s.isUnsaved && s.entries["a"] == "2")
        mac.saveAnswer = nil
        await s.settled()
        #expect(there["a"] == "2" && s.trouble == nil)
    }

    @Test func deletedOnTheMac() async {
        let s = await open(), was = mac.kept
        mac.kept = []
        s.enter([("a", "2")])
        await s.settled()
        guard case .gone = s.trouble else { Issue.record("not said"); return }
        #expect(s.isUnsaved && s.unsavedText.contains("2"))
        // It is back after all (its agent was in the middle of writing it).
        mac.kept = was
        await s.check()
        await s.settled()
        #expect(there["a"] == "2" && s.trouble == nil && !s.isUnsaved)
    }

    @Test func tooMuch() async {
        let s = await open()
        s.enter([("a", String(repeating: "x", count: 6 * 1024 * 1024))])
        #expect(s.trouble == .full && s.entries["a"] == "1" && !s.isUnsaved)
        s.enter([("a", "2")])
        await s.settled()
        #expect(s.trouble == nil && there["a"] == "2")
    }

    @Test func aLongSaveGoesInParts() async {
        let s = await open()
        let long = String(repeating: "ab😀é", count: 120_000)
        s.enter([("a", long)])
        await s.settled()
        #expect(there["a"] == long && mac.asked.filter { $0 == "apps.save" }.count > 2)
        #expect(long.parts(200_001).allSatisfy { $0.utf16.count <= 200_001 })
    }

    @Test func nobodysTypingIsTakenAway() async {
        let s = await open()
        let page = Typist()
        s.surface = page
        mac.kept[0].data["b"] = "9"
        await s.check()
        #expect(s.hasNewer && s.entries["b"] == "1" && s.showing == 1)
        await s.showNewer()
        #expect(!s.hasNewer && s.entries["b"] == "9" && s.showing == 2)
    }
    private final class Typist: AppSurface {
        func handOver() async {}
        func isTyping() async -> Bool { true }
    }
}
