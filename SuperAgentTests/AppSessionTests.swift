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
    /// As the page does it: with what it had there before.
    private func put(_ s: AppSession, _ rows: [(Raw, Raw?)]) {
        let was = s.entries
        s.enter(rows.map { .init(key: $0.0, value: $0.1, was: was[$0.0]) })
    }
    private var there: Entries { mac.kept[0].data }

    @Test func savedAndShownThere() async {
        let s = await open()
        #expect(s.entries == ["a": "1", "b": "1"] && s.showing == 1 && s.checked)
        put(s, [("a", "2"), ("c", "3"), ("b", nil)])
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
        put(s, [("a", "phone")])
        await s.settled()
        #expect(there == ["a": "phone", "b": "mac"])
        await s.check()
        #expect(s.entries == ["a": "phone", "b": "mac"])
    }

    @Test(arguments: [AppSession.Keep.phones, .macs]) func theSameEntryOnBothSidesIsAsked(_ keep: AppSession.Keep) async {
        let s = await open()
        mac.kept[0].data["a"] = "mac"
        put(s, [("a", "phone"), ("c", "new")])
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
        put(s, [("a", "phone")])
        await s.settled()
        mac.kept[0].data["a"] = "mac 2"
        mac.kept[0].data["b"] = "mac 2"
        put(s, [("b", "phone")])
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
        put(s, [("a", "2")])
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
            if n == 1 { put(s, [("a", "3")]); throw RpcError(code: "dropped", message: "x") }
        }
        put(s, [("a", "2")])
        await s.settled()
        #expect(there["a"] == "3" && s.entries["a"] == "3" && s.trouble == nil && !s.isUnsaved)
    }

    @Test func offlineThenStartedAnew() async {
        let s = await open()
        mac.appsReachable = false
        put(s, [("a", "offline")])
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
        put(s, [("a", "2")])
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
        put(s, [("a", "2")])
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
        put(s, [("a", "2")])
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
        put(s, [("a", Raw(String(repeating: "x", count: 6 * 1024 * 1024)))])
        #expect(s.trouble == .full && s.somethingLost && s.entries["a"] == "1" && !s.isUnsaved)
        put(s, [("a", "2")])
        await s.settled()
        #expect(s.trouble == nil && there["a"] == "2")
    }

    @Test func aLongSaveGoesInParts() async {
        let s = await open()
        let long = String(repeating: "ab😀é", count: 120_000)
        put(s, [("a", Raw(long))])
        await s.settled()
        #expect(there["a"]?.text == long && mac.asked.filter { $0 == "apps.save" }.count > 2)
        #expect(long.parts(200_001).allSatisfy { $0.utf16.count <= 200_001 })
    }

    /// A page that started before something newer came in wins nothing in silence.
    @Test func anOlderPageIsAskedAbout() async {
        let s = await open()
        mac.kept[0].data["a"] = "mac"
        await s.check()
        #expect(s.entries["a"] == "mac")
        s.enter([.init(key: "a", value: "older", was: "1")])
        await s.settled()
        #expect(s.trouble == .both(["a"]) && there["a"] == "mac" && !s.somethingLost)
    }
    @Test func anOlderPageOverSomethingNotSentYet() async {
        let s = await open()
        mac.appsReachable = false
        put(s, [("a", "first")])
        s.enter([.init(key: "a", value: "older", was: "1"), .init(key: "b", value: "2", was: "1")])
        #expect(s.somethingLost && s.entries == ["a": "first", "b": "2"])
        mac.appsReachable = true
        s.push()
        await s.settled()
        #expect(there == ["a": "first", "b": "2"] && s.trouble == nil && s.somethingLost)
        s.showSaved()
        #expect(!s.somethingLost && s.showing == 2)
    }

    /// "é" as one letter or as two is the same to Swift and not to the page or the Mac.
    @Test func textIsComparedByItsBytes() async {
        let one = Raw("caf\u{e9}"), two = Raw("cafe\u{301}")
        #expect(one != two && one.text == two.text)
        mac.kept[0].data = [one: "1", two: "2", "v": one]
        let s = await open()
        #expect(s.entries.count == 3 && s.entries[one] == "1" && s.entries[two] == "2")
        put(s, [("v", two), (two, "3")])
        #expect(s.isUnsaved)
        await s.settled()
        #expect(there == [one: "1", two: "3", "v": two] && s.trouble == nil)
        mac.appsReachable = false
        put(s, [(one, "4"), (two, "5")])
        let again = await open()
        #expect(again.entries == [one: "4", two: "5", "v": two])
    }
    @Test func whatTheMacKeepsCannotBeRead() async {
        mac.after = { _, m in if m == "apps.open" { throw RpcError(code: "unreadable", message: "cannot be read") } }
        let s = await open()
        #expect(!s.canShow && s.cannotOpen == "cannot be read")
    }

    @Test func readableAgain() async {
        let s = await open()
        mac.kept[0].data["b"] = "9"
        mac.after = { _, m in if m == "apps.open" { throw RpcError(code: "unreadable", message: "cannot be read") } }
        await s.check()
        #expect(s.trouble == .unreadable("cannot be read") && s.entries["b"] == "1")
        mac.after = nil
        await s.check()
        #expect(s.trouble == nil && s.entries["b"] == "9")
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
