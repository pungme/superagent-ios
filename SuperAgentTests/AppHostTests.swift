import Foundation
import Testing
import UIKit
@testable import SuperAgent

/// The phone's side against the Mac's real one: desktop `e2e/_apps-host.ts` (the Mac's handlers, store and open page, on this
/// computer, no relay and no pairing). TEST_RUNNER_APPS_HOST=<port>; started by desktop e2e/user-app-on-phone.spec.ts, "stays up for iOS".
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["APPS_HOST"] != nil))
struct AppHostTests {
    private final class Host: AppsLink {
        let port = ProcessInfo.processInfo.environment["APPS_HOST"] ?? "0"
        var appsReachable = true
        func post(_ path: String, _ body: JSONValue) async throws -> Data {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            r.httpMethod = "POST"
            r.httpBody = try JSONEncoder().encode(body)
            return try await URLSession.shared.data(for: r).0
        }
        func apps(_ method: String, _ params: [String: JSONValue]) async throws -> Data {
            guard appsReachable else { throw RpcError.notConnected }
            let d = try await post("/rpc", .object(["method": .string(method), "params": .object(params)]))
            let o = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
            guard o["ok"] as? Bool == true else {
                let e = o["error"] as? [String: String] ?? [:]
                throw RpcError(code: e["code"] ?? "", message: e["message"] ?? "")
            }
            return try JSONSerialization.data(withJSONObject: o["result"] ?? [:])
        }
        func onMac(_ id: String, _ code: String) async throws -> String {
            let d = try await post("/in", .object(["id": .string(id), "code": .string(code)]))
            return (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["value"].map { "\($0)" } ?? ""
        }
    }
    private let host = Host()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("h-" + UUID().uuidString)

    private func until(_ what: String, _ ok: () async throws -> Bool) async throws {
        for _ in 0..<100 { if try await ok() { return }; try await Task.sleep(for: .milliseconds(100)) }
        Issue.record("never: \(what)")
    }

    /// The person's real shape: one entry a real app keeps everything in, a long one that travels in pieces, and other letters.
    @Test func bothSidesOfOneApp() async throws {
        let id = try #require(try await host.apps("apps.list", as: WireAppList.self).apps.first { $0.name == "Notes" }).id
        _ = try await host.post("/show", .object(["id": .string(id), "on": .bool(true)]))
        let s = AppSession(id: id, folder: folder, link: host)
        s.pause = .milliseconds(100)
        await s.check()
        #expect(s.cannotOpen == nil && s.canShow)
        let w = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        w.rootViewController = UIViewController()
        w.isHidden = false
        let page = try await LockedPage.make(s)
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        w.rootViewController?.view.addSubview(page.view)
        page.show()
        // As the screen does it (AppScreen, .task(id: session.showing)).
        var showing = s.showing
        func look() async { await s.check(); if s.showing != showing { showing = s.showing; page.show() } }
        func here(_ code: String) async -> String { (try? await page.view.evaluateJavaScript(code)).map { "\($0)" } ?? "" }
        try await until("open here") { await here("typeof window.set") == "function" }

        // Entered here: on the Mac's open page.
        _ = await here("set('fromPhone', 'soup 🍲 é'); 0")
        await page.handOver()
        await s.settled()
        #expect(!s.isUnsaved && s.trouble == nil)
        try await until("on the Mac") { try await host.onMac(id, "a.textContent").contains("fromPhone=soup 🍲 é") }

        // Entered on the Mac: here.
        _ = try await host.onMac(id, "set('fromMac', 'bread')")
        try await until("in the phone's page") { await look(); return await here("a.textContent").contains("fromMac=bread") }

        // Too long for one answer or one save.
        _ = await here("set('long', 'ab😀é'.repeat(90000)); 0")
        await page.handOver()
        await s.settled()
        #expect(!s.isUnsaved)
        let fresh = AppSession(id: id, folder: folder.appendingPathExtension("2"), link: host)
        await fresh.check()
        #expect(fresh.entries == s.entries && (fresh.entries["d:long"]?.text.count ?? 0) > 300_000)

        // Half an emoji, and "é" written both ways, as a value and as names: all of it there, none of it one with another.
        _ = await here("set('half', '😀'.slice(0, 1) + 'x'); localStorage.half = '😀'.slice(0, 1) + 'x'; set('caf\\u00e9', 'one'); set('cafe\\u0301', 'two'); 0")
        await page.handOver()
        await s.settled()
        #expect(!s.isUnsaved && s.trouble == nil && !s.somethingLost)
        let third = AppSession(id: id, folder: folder.appendingPathExtension("3"), link: host)
        await third.check()
        #expect(third.entries == s.entries && third.entries["l:half"] == "\u{fffd}x")
        // JSON writes half a letter as signs of its own, so nothing is changed in what `set` was given.
        #expect(third.entries["d:half"] == "\"\\ud83dx\"")
        #expect(third.entries[Raw("d:caf\u{e9}")] == "\"one\"" && third.entries[Raw("d:cafe\u{301}")] == "\"two\"")

        _ = await here("set('half', undefined); localStorage.removeItem('half'); 0")
        await page.handOver()
        await s.settled()

        // The same entry on both, while this one is away.
        host.appsReachable = false
        _ = await here("set('fromMac', 'phone says rye'); 0")
        await page.handOver()
        _ = try await host.onMac(id, "set('fromMac', 'mac says oat')")
        try await Task.sleep(for: .milliseconds(500))
        #expect(s.isUnsaved)
        host.appsReachable = true
        await s.check()
        await s.settled()
        #expect(s.trouble == .both(["d:fromMac"]))
        await s.settle(.phones)
        await s.settled()
        try await until("the phone's on the Mac") { try await host.onMac(id, "a.textContent").contains("fromMac=phone says rye") }
        #expect(!s.isUnsaved && s.trouble == nil)
        await page.close()
        w.isHidden = true
    }

    @Test func somebodyElsesIsRefused() async throws {
        let l = try await host.apps("apps.list", as: WireAppList.self)
        #expect(l.others == 1 && !l.apps.contains { $0.name == "Theirs" })
        let s = AppSession(id: "theirstheirs", folder: folder, link: host)
        await s.check()
        #expect(!s.canShow && s.cannotOpen == "Somebody else made this app. It opens only on your Mac.")
    }
}

/// The list of apps, with a stand-in Mac.
@MainActor
struct YourAppsListTests {
    /// Closed and deleted on the Mac at the same time: the list has its answer before the page hands over its last entry.
    @Test(arguments: [true, false]) func deletedOnTheMacWhileItCloses(_ entered: Bool) async {
        let mac = DemoApps()
        mac.kept[0].page = "<p>one"
        let gone = mac.kept[0].app, name = "list-test-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(at: OfflineCache.folder(name)) }
        let apps = YourApps(machineId: name, link: mac)
        await apps.load()
        let s = apps.session(gone.id)
        apps.opened(gone.id)
        await s.check()
        mac.kept.removeFirst()
        await apps.load()
        #expect(apps.lost.isEmpty)
        if entered { s.enter([.init(key: "d:last", value: "1", was: nil)]) }
        await s.settled()
        apps.left(gone.id)
        #expect(apps.lost.map(\.id) == (entered ? [gone.id] : []))
        await apps.load()
        await apps.load()
        #expect(apps.lost.map(\.id) == (entered ? [gone.id] : []) && apps.session(gone.id).isUnsaved == entered)
        apps.discard(gone.id)
        #expect(apps.lost.isEmpty)
    }
}
