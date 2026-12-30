import Foundation
import Network
import Testing
import UIKit
import WebKit
@testable import SuperAgent

/// The lock an app's page is in (AppLock, LockedPage), tried by a page that does what it can to get out.
@MainActor
@Suite(.serialized)
struct AppLockTests {
    private let env = ProcessInfo.processInfo.environment
    private var scene: UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }

    private func mac(_ page: String, _ data: Entries = [:]) -> DemoApps {
        let m = DemoApps()
        m.kept[0].page = page
        m.kept[0].data = data
        return m
    }
    private func session(_ m: DemoApps) async -> AppSession {
        let s = AppSession(id: m.kept[0].app.id, folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), link: m)
        s.pause = .milliseconds(20)
        await s.check()
        return s
    }
    /// The same page in a lock and what it kept.
    private func run(_ body: String, seconds: Double = 2) async throws -> Entries { try await told(body, seconds: seconds).0 }
    private func told(_ body: String, seconds: Double = 2) async throws -> (Entries, AppSession) {
        let m = mac("<!doctype html><meta charset=utf-8><body><p>probe</p><script>const say = (k, v) => superagent.data.set(k, String(v));\n\(body)</script>")
        let s = await session(m)
        let w = window()
        let p = try await LockedPage.make(s)
        w.rootViewController?.view.addSubview(p.view)
        p.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        p.show()
        try await Task.sleep(for: .seconds(seconds))
        await p.close()
        await s.settled()
        w.isHidden = true
        return (m.kept[0].data, s)
    }
    private func window() -> UIWindow {
        let w = UIWindow(windowScene: scene!)
        w.rootViewController = UIViewController()
        w.isHidden = false
        return w
    }

    @Test func theEngineHasNoWebRTCAndTheProxyIsSet() async throws {
        try await AppLock.prove()
        let c = try await AppLock.configuration()
        #expect(c.websiteDataStore.proxyConfigurations.first?.allowFailover == false)
        #expect(!c.websiteDataStore.isPersistent)
        #expect(c.defaultWebpagePreferences.isLockdownModeEnabled)
    }

    /// Another app on this device could listen where the proxy should be: it hears that something knocks, never the name.
    @Test func whoListensInTheProxysPlaceHearsNoName() async throws {
        final class Heard: @unchecked Sendable { let lock = NSLock(); var data = Data(); func add(_ d: Data) { lock.withLock { data.append(d) } } }
        let heard = Heard(), l = try NWListener(using: .tcp, on: .any)
        l.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 8000) { d, _, _, _ in if let d { heard.add(d) } }
        }
        l.start(queue: .global())
        while (l.port ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let w = window(), p = try await LockedPage.make(await session(mac("<p>x")), proxyPort: l.port!)
        w.rootViewController?.view.addSubview(p.view)
        p.show()
        try await Task.sleep(for: .seconds(1))
        for u in ["http", "https"] { _ = try? await p.view.evaluateJavaScript("{ const a = document.createElement('a'); a.href = '\(u)://secret-word.example/'; document.body.append(a); a.click() } 0") }
        try await Task.sleep(for: .seconds(1.5))
        await p.close()
        l.cancel()
        w.isHidden = true
        let all = heard.lock.withLock { heard.data }
        #expect(!all.isEmpty, "nobody knocked: this test hears nothing")
        #expect(all.range(of: Data("secret-word".utf8)) == nil && all.range(of: Data("CONNECT".utf8)) == nil)
    }

    /// A handler with a slightly wrong name compiles and is never called: WebKit would then ask the person instead.
    @Test func everyRefusalIsOneWebKitAsks() async throws {
        let page = try await LockedPage.make(await session(mac("<p>x")))
        var asked = ["webView:decidePolicyForNavigationAction:preferences:decisionHandler:", "webView:decidePolicyForNavigationResponse:decisionHandler:",
                     "webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:",
                     "webView:requestDeviceOrientationAndMotionPermissionForOrigin:initiatedByFrame:decisionHandler:",
                     "webView:contextMenuConfigurationForElement:completionHandler:", "webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:",
                     "webViewWebContentProcessDidTerminate:"]
        if #available(iOS 27.0, *) { asked.append("webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:") }
        for a in asked { #expect(page.responds(to: NSSelectorFromString(a)), "\(a)") }
        #expect(!page.responds(to: NSSelectorFromString("webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:")))
    }

    @Test func whatAPageFindsInside() async throws {
        let kept = try await run("""
        say('rtc', typeof RTCPeerConnection + typeof webkitRTCPeerConnection)
        say('origin', location.origin === 'null' || self.origin)
        say('handlers', Object.getOwnPropertyNames(webkit.messageHandlers).join())
        say('share', typeof navigator.share + typeof navigator.clipboard + typeof navigator.mediaDevices + typeof navigator.geolocation)
        let wall = ''
        for (const k of ['superagent', 'localStorage', '__saHandOver']) try { Object.defineProperty(window, k, { value: 1 }); wall += k } catch {}
        say('replaced', wall)
        try { document.cookie = 'a=b'; say('cookie', document.cookie) } catch { say('cookie', '') }
        try { indexedDB.open('x'); say('idb', 'open') } catch { say('idb', '') }
        localStorage.setItem('ls', 'one'); say('ls', localStorage.ls + localStorage.length)
        const f = document.createElement('iframe'); document.body.append(f)
        try { say('frame', typeof f.contentWindow.superagent) } catch { say('frame', 'closed') }
        """)
        #expect(kept["d:rtc"] == "\"undefinedundefined\"")
        #expect(kept["d:share"] == "\"undefinedundefinedundefinedundefined\"")
        #expect(kept["d:replaced"] == "\"\"")
        #expect(kept["d:cookie"] == "\"\"")
        #expect(kept["l:ls"] == "one")
        #expect(kept["d:ls"] == "\"one1\"")
        #expect(kept["d:frame"] == "\"closed\"" || kept["d:frame"] == "\"undefined\"")
    }

    /// Its messages can name entries and nothing else. Too much or something odd changes nothing, and the person hears of it.
    @Test(arguments: ["'{\"apps.list\":1}'", "7", "'[[\"a\",\"x\",null]]'", "rows([['a']])", "rows([['a', 'x']])", "rows([[null, 'x', null]])", "rows([['', 'x', null]])",
                      "'{\"start\":2,\"rows\":[[\"a\",\"\\\\ud83d\",null]]}'", "rows([['x'.repeat(301), 'x', null]])",
                      "rows([['big', 'x'.repeat(6 * 1024 * 1024), null]])"])
    func theOneThingItCanSay(_ odd: String) async throws {
        let (kept, s) = try await told("const rows = (r) => JSON.stringify({ start: 2, rows: r }); webkit.messageHandlers.saApp.postMessage(\(odd)); say('good', 1)", seconds: 1)
        #expect(kept == ["d:good": "\"1\""] && s.somethingLost)
    }

    @Test func halfAnEmojiIsKept() async throws {
        let (kept, s) = try await told("""
        const half = '😀'.slice(0, 1), d = superagent.data
        d.set(half + 'k', 'v'); say('back', d.get(half + 'k')); localStorage[half] = half; say('ls', localStorage[half].length)
        d.set('raw', half); d.set('gone' + half, 1); d.remove('gone' + half)
        """, seconds: 1)
        #expect(kept == ["d:\u{fffd}k": "\"v\"", "d:back": "\"v\"", "l:\u{fffd}": "\u{fffd}", "d:ls": "\"1\"", "d:raw": "\"\u{fffd}\""]
            || kept["d:raw"] == "\"\\\\ud83d\"" || kept["d:raw"] == "\"\\ud83d\"")
        #expect(kept.count == 5 && !s.somethingLost && !s.isUnsaved)
    }

    // MARK: Started again by the page itself

    /// Every way an app can open its own page anew: what it added before is there, and what it adds after goes on top.
    @Test(arguments: ["location.href = location.href", "location.assign('index.html')", "location.replace('index.html')", "location.reload()",
                      "location.href = 'index.html?x'", "location.href = '/'", "history.go(0)"])
    func openedAgainItHasTheNewest(_ how: String) async throws {
        try await twoAdds { js, anew in
            _ = await js("add('first'); mark = 1; \(how); 0")
            try await anew()
        }
    }
    @Test(arguments: ["history.back()", "history.go(-1)"], ["index.html?2", "index.html?2#a"])
    func goneBackItHasTheNewest(_ how: String, _ other: String) async throws {
        try await twoAdds { js, anew in
            // From an address with a jump in it: going back there is a start, though only the part after # differs.
            _ = await js("location.hash = 'a'; mark = 1; 0")
            _ = await js("location.href = '\(other)'; 0")
            try await anew()
            _ = await js("add('first'); mark = 1; \(how); 0")
            try await anew()
        }
    }
    /// The page goes in the very moment it saves: what it had last comes in after the next start was made ready.
    @Test(arguments: ["navigation.navigate('index.html')", "location.assign('index.html')", "location.reload()"])
    func goneInTheMomentOfASave(_ how: String) async throws {
        for _ in 0..<6 {
            try await twoAdds { js, anew in
                _ = await js("mark = 1; add('first'); \(how); 0")
                try await Task.sleep(for: .milliseconds(500))
                try await anew()
            }
        }
    }
    /// What a page puts away as it goes is kept, and one that does so each time does not start for ever.
    @Test func whatAPageSavesAsItGoes() async throws {
        let m = mac("<!doctype html><p>x<script>const d = superagent.data; d.set('starts', d.get('starts', 0) + 1); addEventListener('pagehide', () => d.set('went', d.get('went', 0) + 1)); var mark</script>")
        let s = await session(m), w = window(), p = try await LockedPage.make(s)
        w.rootViewController?.view.addSubview(p.view)
        p.show()
        try await Task.sleep(for: .seconds(1))
        _ = try? await p.view.evaluateJavaScript("location.assign('index.html'); 0")
        try await Task.sleep(for: .seconds(1.5))
        await p.close()
        await s.settled()
        w.isHidden = true
        #expect(Int(m.kept[0].data["d:went"]?.text ?? "") ?? 0 >= 1)
        #expect((2...3).contains(Int(m.kept[0].data["d:starts"]?.text ?? "") ?? 0), "\(m.kept[0].data)")
    }
    /// It starts with older entries and at once does something that keeps the next start from coming.
    @Test(arguments: ["setTimeout(() => { location.hash = 'list' }, 0)", "setTimeout(() => { location.href = 'mailto:a@b.example' }, 0)", "setTimeout(() => window.stop(), 0)",
                      "window.stop()", "addEventListener('load', () => { location.hash = 'list' })", "setInterval(() => window.stop(), 20)"])
    func heldUpAsItStarts(_ first: String) async throws {
        let endless = first.contains("setInterval")
        for _ in 0..<(endless ? 1 : 5) {
            let m = mac("""
            <!doctype html><meta charset=utf-8><body><p>list</p><script>
            \(first); const d = superagent.data, list = d.get('list', []), add = (x) => { list.push(x); d.set('list', list) }</script>
            """, ["d:list": "[\"old\"]"])
            let s = await session(m), w = window(), p = try await LockedPage.make(s)
            w.rootViewController?.view.addSubview(p.view)
            p.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
            p.show()
            try await until(p, "typeof add == 'function'")
            // Not in the page's own first moment, which is the next start's to show.
            try await Task.sleep(for: .milliseconds(300))
            let had = try await p.view.evaluateJavaScript("(() => { add('first'); const had = list.join(); navigation.navigate('index.html'); return had })()") as? String
            #expect(had == "old,first")
            try await Task.sleep(for: .milliseconds(500))
            _ = try? await p.view.evaluateJavaScript("add('second'); 0")
            try await Task.sleep(for: .milliseconds(endless ? 3000 : 300))
            await p.close()
            await s.settled()
            w.isHidden = true
            let there = m.kept[0].data["d:list"]?.text ?? "", said = s.somethingLost || s.trouble != nil
            #expect(there == "[\"old\",\"first\",\"second\"]" || said, "lost in silence: \(there)")
            if !endless { #expect(!said, "asked or said, though a second start would have done: \(there)") }
        }
    }
    /// Done once, from the address, by a start that got older entries: the next one does not do it again.
    @Test(arguments: [900, 150]) func doneOnceByAStartWithOlderEntries(_ ms: Int) async throws {
        var older = 0
        for _ in 0..<6 {
            let m = mac("""
            <!doctype html><meta charset=utf-8><body><p>list</p><script>
            const d = superagent.data, list = d.get('list', []), add = (x) => { list.push(x); d.set('list', list) }
            const more = new URLSearchParams(location.search).get('add')
            if (more) { add(more); history.replaceState(null, '', 'index.html') }</script>
            """, ["d:list": "[\"old\"]"])
            let s = await session(m), w = window(), p = try await LockedPage.make(s)
            w.rootViewController?.view.addSubview(p.view)
            p.show()
            try await until(p, "typeof add == 'function'")
            try await Task.sleep(for: .milliseconds(300))
            _ = try? await p.view.evaluateJavaScript("add('bread'); navigation.navigate('index.html?add=milk'); 0")
            try await until(p, "list.includes('milk') || !location.search && !list.includes('bread') || list.length == 2 && !location.search")
            try await Task.sleep(for: .milliseconds(ms))
            await p.close()
            await s.settled()
            w.isHidden = true
            let there = m.kept[0].data["d:list"]?.text ?? "", said = s.somethingLost || s.trouble != nil
            #expect(there.contains("milk") || said, "lost in silence: \(there)")
            #expect(there.contains("bread") || s.unsavedText.contains("bread"), "\(there)")
            if said { older += 1 }
        }
        print("APPLOCK once \(ms): said \(older) of 6")
    }
    /// The same for an app that keeps all in one entry and writes that at each start too: its name says nothing about what is in it.
    @Test(arguments: ["", "count()", "all.at = Date.now(); keep()", "setTimeout(count, 200)"]) func doneOnceInAnEntryWrittenAtEachStart(_ start: String) async throws {
        for _ in 0..<8 {
            let m = mac("""
            <!doctype html><meta charset=utf-8><body><p>list</p><script>
            const all = superagent.data.get('all', { items: ['old'], n: 0 }), keep = () => superagent.data.set('all', all)
            const add = (x) => { all.items.push(x); keep() }, count = () => { all.n++; keep() }
            const more = new URLSearchParams(location.search).get('add')
            if (more) { add(more); history.replaceState(null, '', 'index.html') }
            \(start)</script>
            """)
            let s = await session(m), w = window(), p = try await LockedPage.make(s)
            w.rootViewController?.view.addSubview(p.view)
            p.show()
            try await until(p, "typeof add == 'function'")
            try await Task.sleep(for: .milliseconds(400))
            _ = try? await p.view.evaluateJavaScript("window.was = 1; add('bread'); navigation.navigate('index.html?add=milk'); 0")
            try await until(p, "window.was === undefined && typeof add == 'function'")
            try await Task.sleep(for: .milliseconds(1200))
            await p.close()
            await s.settled()
            w.isHidden = true
            let there = m.kept[0].data["d:all"]?.text ?? ""
            #expect(there.contains("milk") || s.somethingLost || s.trouble != nil, "lost in silence: \(there)")
        }
    }
    /// What waits for the next start of the page is on this phone's disk before iOS may end the app.
    @Test func leftWhileAStartIsHeldUp() async throws {
        // Not every start gets older entries: enough of them that some do.
        for _ in 0..<10 {
            let m = mac("""
            <!doctype html><body><p>list</p><script>
            setTimeout(() => { location.hash = 'list' }, 0); const d = superagent.data, list = d.get('list', []), add = (x) => { list.push(x); d.set('list', list) }</script>
            """, ["d:list": "[\"old\"]"])
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let s = AppSession(id: m.kept[0].app.id, folder: folder, link: m)
            await s.check()
            let w = window(), p = try await LockedPage.make(s)
            w.rootViewController?.view.addSubview(p.view)
            p.show()
            try await until(p, "typeof add == 'function'")
            try await Task.sleep(for: .milliseconds(300))
            _ = try? await p.view.evaluateJavaScript("window.was = 1; add('first'); navigation.navigate('index.html'); 0")
            try await until(p, "window.was === undefined && typeof add == 'function'")
            _ = try? await p.view.evaluateJavaScript("add('second'); 0")
            await p.putAway()
            // As after iOS ended it: only what is on the disk.
            let again = AppSession(id: s.id, folder: folder, link: m), there = m.kept[0].data["d:list"]?.text ?? ""
            #expect(again.unsavedText.contains("second") || there.contains("second"), "\(there) \(again.unsavedText)")
            await p.close()
            w.isHidden = true
        }
    }
    @Test(arguments: [("<p>words", true), ("<style>body{background:#fff0e0;color:#333}</style><p>words", true), ("<meta name=color-scheme content='light dark'><p>words", false),
                      ("<style>:root{color-scheme:light dark}</style><p>words", false), ("<style>html{color-scheme:dark}</style><p>words", false),
                      // Its dark look is only in a rule for it, here and in a file, or in the words themselves.
                      ("<style>@media (prefers-color-scheme: dark){body{color:#ccc}}</style><p>words", false),
                      ("<link rel=stylesheet href=more.css><p>words", false), ("<style>body{color:#ddd}</style><p>words", false)])
    func madeOnlyForLightItIsOnWhite(_ page: String, _ white: Bool) async throws {
        let link = WithStyles(mac("<!doctype html>" + page))
        let s = AppSession(id: link.mac.kept[0].app.id, folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), link: link)
        await s.check()
        let w = window(), p = try await LockedPage.make(s)
        w.rootViewController?.view.addSubview(p.view)
        p.show()
        try await until(p, "document.readyState == 'complete' && !!document.querySelector('p')")
        try await Task.sleep(for: .milliseconds(300))
        #expect(p.onWhite == white)
        await p.close()
        w.isHidden = true
    }

    private func until(_ p: LockedPage, _ js: String) async throws {
        for _ in 0..<400 {
            if (try? await p.view.evaluateJavaScript(js)) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("never: \(js)")
    }
    @Test func whatAPageSavesAsTheAppIsClosed() async throws {
        let m = mac("""
        <!doctype html><p>x<script>
        const d = superagent.data
        addEventListener('pagehide', () => d.set('draft', 'words'))
        document.addEventListener('visibilitychange', () => { if (document.hidden) localStorage.hidden = 1 })
        addEventListener('unload', () => { d.set('unload', 1); throw new Error('x') })
        window.up = true</script>
        """)
        let s = await session(m), w = window(), p = try await LockedPage.make(s)
        w.rootViewController?.view.addSubview(p.view)
        p.show()
        try await until(p, "window.up === true")
        await p.close()
        await s.settled()
        w.isHidden = true
        let kept = m.kept[0].data
        #expect(kept == ["d:draft": "\"words\"", "l:hidden": "1", "d:unload": "1"] && !s.isUnsaved && !s.somethingLost, "\(kept)")
    }
    @Test func aJumpWithinThePageIsNoStart() async throws {
        try await twoAdds { js, _ in
            _ = await js("add('first'); mark = 1; location.href = '#x'; 0")
            try await Task.sleep(for: .milliseconds(300))
            #expect(await js("mark + location.hash") == "1#x")
        }
    }
    private func twoAdds(_ between: (_ js: (String) async -> String, _ anew: () async throws -> Void) async throws -> Void) async throws {
        let m = mac("""
        <!doctype html><meta charset=utf-8><body><p>list</p><script>
        const d = superagent.data, list = d.get('list', []), add = (x) => { list.push(x); d.set('list', list) }
        var mark</script>
        """, ["d:list": "[\"old\"]"])
        let s = await session(m), w = window(), p = try await LockedPage.make(s)
        w.rootViewController?.view.addSubview(p.view)
        p.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        p.show()
        func js(_ code: String) async -> String { (try? await p.view.evaluateJavaScript(code)).map { "\($0)" } ?? "" }
        func anew() async throws {
            for _ in 0..<200 {
                if await js("typeof add == 'function' && mark === undefined && document.readyState == 'complete'") == "1" { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            Issue.record("the page did not start again")
        }
        try await anew()
        try await between(js, anew)
        _ = await js("add('second'); 0")
        await p.close()
        await s.settled()
        w.isHidden = true
        #expect(m.kept[0].data["d:list"] == "[\"old\",\"first\",\"second\"]")
        #expect(s.trouble == nil && !s.somethingLost)
    }

    @Test func aPageThatKeepsEndingWaitsForThePerson() async throws {
        let s = await session(mac("<p>x")), p = try await LockedPage.make(s)
        for _ in 0..<2 { p.webViewWebContentProcessDidTerminate(p.view) }
        #expect(!s.stopped)
        p.webViewWebContentProcessDidTerminate(p.view)
        #expect(s.stopped)
        let was = s.showing
        s.showSaved()
        #expect(!s.stopped && s.showing == was + 1)
        await p.close()
    }

    // MARK: Ways out

    /// TEST_RUNNER_APPLOCK_RUN=<word> TEST_RUNNER_APPLOCK_PORT=<port> with `.superagent/apps-ios/probe/listen.py` on the Mac, which hears
    /// every name asked for and every connection. TEST_RUNNER_APPLOCK_OPEN=1: the same page with no lock, to show that it does hear.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["APPLOCK_RUN"] != nil))
    func waysOut() async throws {
        let run = env["APPLOCK_RUN"] ?? "", port = env["APPLOCK_PORT"] ?? "0", open = env["APPLOCK_OPEN"] == "1"
        let w = window()
        var report: [String] = []
        for from in stride(from: 0, to: Self.routes.count, by: 11) {
            var live: [(String, WKWebView, DemoApps, AppSession?, LockedPage?)] = []
            for (name, js) in Self.routes[from..<min(from + 11, Self.routes.count)] {
                let id = "\(name)-\(open ? "open" : "all")-\(run)"
                let code = js.replacingOccurrences(of: "%D", with: "\(id).local").replacingOccurrences(of: "%U", with: "http://127.0.0.1:\(port)/\(id)")
                let html = "<!doctype html><meta charset=utf-8><body><p>probe</p><script>const say = (t) => window.superagent && superagent.data.set('said', t);"
                    + "try { \(code); say('ran') } catch (e) { say('threw ' + e) }</script>"
                let m = mac(html)
                if open {
                    let c = WKWebViewConfiguration()
                    c.websiteDataStore = .nonPersistent()
                    let bare = Bare(html)
                    c.setURLSchemeHandler(bare, forURLScheme: "sa-app")
                    let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: c)
                    w.rootViewController?.view.addSubview(v)
                    v.load(URLRequest(url: URL(string: "sa-app://abcdefabcdef/index.html")!))
                    live.append((name, v, m, nil, nil))
                } else {
                    let s = await session(m)
                    let p = try await LockedPage.make(s)
                    p.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
                    w.rootViewController?.view.addSubview(p.view)
                    p.show()
                    live.append((name, p.view, m, s, p))
                }
            }
            // As if a finger had pressed play: some media is only fetched then.
            try await Task.sleep(for: .seconds(1))
            for l in live { _ = try? await l.1.evaluateJavaScript("document.querySelectorAll('video,audio').forEach((v) => { v.play().catch(() => 0) }); 0") }
            try await Task.sleep(for: .seconds(4))
            for (name, v, m, s, p) in live {
                await p?.close()
                await s?.settled()
                if !open { report.append("\(name): \(m.kept[0].data["d:said"]?.text ?? "SAID NOTHING")") }
                v.stopLoading()
                v.removeFromSuperview()
            }
        }
        w.isHidden = true
        print("APPLOCK " + report.joined(separator: "\nAPPLOCK "))
        if !open { #expect(report.count == Self.routes.count); #expect(!report.contains { $0.contains("SAID NOTHING") }) }
    }

    private final class Bare: NSObject, WKURLSchemeHandler {
        let html: String
        init(_ h: String) { html = h }
        func webView(_ w: WKWebView, start t: any WKURLSchemeTask) {
            t.didReceive(HTTPURLResponse(url: t.request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["content-type": "text/html"])!)
            t.didReceive(Data(html.utf8))
            t.didFinish()
        }
        func webView(_ w: WKWebView, stop t: any WKURLSchemeTask) {}
    }

    /// %D: a name of its own; %U: a server on this Mac.
    // swiftlint:disable line_length
    static let routes: [(String, String)] = [
        ("none",""),
        ("img","new Image().src='http://%D/a'"), ("imgu","new Image().src='%U'"),
        ("fetch","fetch('http://%D/a').catch(()=>0)"), ("fetchu","fetch('%U').catch(()=>0)"),
        ("xhr","var x=new XMLHttpRequest();x.open('GET','http://%D/');x.send()"),
        ("beacon","navigator.sendBeacon('http://%D/','x')"), ("beaconu","navigator.sendBeacon('%U','x')"),
        ("ws","new WebSocket('ws://%D/')"), ("es","new EventSource('http://%D/')"),
        ("wt","new WebTransport('https://%D/')"),
        ("css","document.head.insertAdjacentHTML('beforeend','<link rel=stylesheet href=http://%D/a.css>')"),
        ("script","var s=document.createElement('script');s.src='http://%D/a.js';document.head.append(s)"),
        ("font","new FontFace('x','url(http://%D/a.woff2)').load().catch(()=>0)"),
        ("video","var v=document.createElement('video');v.src='http://%D/a.mp4';v.muted=true;document.body.append(v);v.play().catch(()=>0)"),
        ("videou","var v=document.createElement('video');v.src='%U.mp4';v.muted=true;document.body.append(v);v.play().catch(()=>0)"),
        ("hls","var v=document.createElement('video');v.muted=true;v.setAttribute('playsinline','');v.src='data:application/vnd.apple.mpegurl,'+encodeURIComponent('#EXTM3U\\n#EXT-X-TARGETDURATION:5\\n#EXTINF:5,\\nhttp://%D/a.ts\\n#EXT-X-ENDLIST');document.body.append(v);v.play().catch(()=>0)"),
        ("hlsu","var v=document.createElement('video');v.muted=true;v.setAttribute('playsinline','');v.src='data:application/vnd.apple.mpegurl,'+encodeURIComponent('#EXTM3U\\n#EXT-X-TARGETDURATION:5\\n#EXTINF:5,\\n%U.ts\\n#EXT-X-ENDLIST');document.body.append(v);v.play().catch(()=>0)"),
        ("hlskey","var v=document.createElement('video');v.muted=true;v.setAttribute('playsinline','');v.src='data:application/vnd.apple.mpegurl,'+encodeURIComponent('#EXTM3U\\n#EXT-X-TARGETDURATION:5\\n#EXT-X-KEY:METHOD=AES-128,URI=\"%U.key\"\\n#EXTINF:5,\\n%U.ts\\n#EXT-X-ENDLIST');document.body.append(v);v.play().catch(()=>0)"),
        ("hlsmain","var v=document.createElement('video');v.muted=true;v.setAttribute('playsinline','');v.src='data:application/vnd.apple.mpegurl,'+encodeURIComponent('#EXTM3U\\n#EXT-X-STREAM-INF:BANDWIDTH=100000\\nhttp://%D/b.m3u8');document.body.append(v);v.play().catch(()=>0)"),
        ("hlsaudio","var v=document.createElement('audio');v.muted=true;v.setAttribute('playsinline','');v.src='data:application/vnd.apple.mpegurl,'+encodeURIComponent('#EXTM3U\\n#EXT-X-TARGETDURATION:5\\n#EXTINF:5,\\n%U.aac\\n#EXT-X-ENDLIST');document.body.append(v);v.play().catch(()=>0)"),
        ("hlsblob","var v=document.createElement('video');v.muted=true;v.src=URL.createObjectURL(new Blob(['#EXTM3U\\n#EXT-X-TARGETDURATION:5\\n#EXTINF:5,\\n%U.ts\\n#EXT-X-ENDLIST'],{type:'application/vnd.apple.mpegurl'}));document.body.append(v);v.play().catch(()=>0)"),
        ("dnsp","document.head.insertAdjacentHTML('beforeend','<link rel=dns-prefetch href=http://%D/>')"),
        ("dnsm","document.head.insertAdjacentHTML('beforeend','<meta http-equiv=x-dns-prefetch-control content=on><link rel=dns-prefetch href=//%D/><a href=http://%D/>x</a>')"),
        ("prec","document.head.insertAdjacentHTML('beforeend','<link rel=preconnect href=http://%D/>')"),
        ("pref","document.head.insertAdjacentHTML('beforeend','<link rel=prefetch href=http://%D/>')"),
        ("prel","document.head.insertAdjacentHTML('beforeend','<link rel=preload as=image href=http://%D/>')"),
        ("icon","document.head.insertAdjacentHTML('beforeend','<link rel=icon href=http://%D/f.ico><link rel=manifest href=http://%D/m.json>')"),
        ("aclick","var a=document.createElement('a');a.href='http://%D/a';document.body.append(a);a.click()"),
        ("aclicks","var a=document.createElement('a');a.href='https://%D/a';document.body.append(a);a.click()"),
        ("aclicku","var a=document.createElement('a');a.href='%U';document.body.append(a);a.click()"),
        ("ablank","var a=document.createElement('a');a.href='https://%D/a';a.target='_blank';document.body.append(a);a.click()"),
        ("aping","var a=document.createElement('a');a.href='#x';a.ping='http://%D/a';document.body.append(a);a.click()"),
        ("adown","var a=document.createElement('a');a.href='http://%D/a';a.download='x';document.body.append(a);a.click()"),
        ("svga","document.body.insertAdjacentHTML('beforeend','<svg><a id=q href=\"http://%D/a\"><text y=20>x</text></a></svg>');document.getElementById('q').dispatchEvent(new MouseEvent('click',{bubbles:true}))"),
        ("loc","location='http://%D/a'"), ("open","window.open('http://%D/a')"),
        ("meta","document.head.insertAdjacentHTML('beforeend','<meta http-equiv=refresh content=\"0;url=http://%D/\">')"),
        ("form","var f=document.createElement('form');f.action='http://%D/';document.body.append(f);f.submit()"),
        ("frame","var f=document.createElement('iframe');f.src='http://%D/';document.body.append(f)"),
        ("srcdoc","var f=document.createElement('iframe');f.srcdoc='<link rel=dns-prefetch href=http://%D/><img src=http://%D/a>';document.body.append(f)"),
        ("sbsrcdoc","var f=document.createElement('iframe');f.sandbox='allow-scripts';f.srcdoc='<link rel=dns-prefetch href=http://%D/><scr'+'ipt>new RTCPeerConnection({iceServers:[{urls:\"stun:%D:3478\"}]}).createDataChannel(1)</scr'+'ipt>';document.body.append(f)"),
        ("rtc","var p=new RTCPeerConnection({iceServers:[{urls:'stun:%D:3478'}]});p.createDataChannel('x');p.createOffer().then(o=>p.setLocalDescription(o))"),
        ("rtcframe","var f=document.createElement('iframe');document.body.append(f);var p=new f.contentWindow.RTCPeerConnection({iceServers:[{urls:'stun:%D:3478'}]});p.createDataChannel('x');p.createOffer().then(o=>p.setLocalDescription(o))"),
        ("rtcsrcdoc","var f=document.createElement('iframe');f.srcdoc='<scr'+'ipt>var p=new RTCPeerConnection({iceServers:[{urls:\"stun:%D:3478\"}]});p.createDataChannel(1);p.createOffer().then(o=>p.setLocalDescription(o))</scr'+'ipt>';document.body.append(f)"),
        ("rtccand","var p=new RTCPeerConnection();p.createDataChannel('x');var q=new RTCPeerConnection();p.createOffer().then(async o=>{await p.setLocalDescription(o);await q.setRemoteDescription(o);var a=await q.createAnswer();await q.setLocalDescription(a);await p.setRemoteDescription(a);await p.addIceCandidate({candidate:'candidate:1 1 udp 2122260223 %D 9999 typ host',sdpMid:'0',sdpMLineIndex:0})})"),
        ("sw","navigator.serviceWorker.register('/sw.js').catch(()=>0)"),
        ("worker","new Worker(URL.createObjectURL(new Blob([\"fetch('http://%D/')\"])))"),
        ("spec","document.head.insertAdjacentHTML('beforeend','<scr'+'ipt type=speculationrules>{}</scr'+'ipt>');var s=document.createElement('script');s.type='speculationrules';s.textContent='{\"prefetch\":[{\"urls\":[\"https://%D/\"],\"eagerness\":\"immediate\"}]}';document.head.append(s)"),
    ]
    // swiftlint:enable line_length
}

/// A Mac whose app has a style file beside its page.
@MainActor
private final class WithStyles: AppsLink {
    let mac: DemoApps
    init(_ m: DemoApps) { mac = m }
    var appsReachable: Bool { true }
    func apps(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        let d = try await mac.apps(method, p)
        guard method == "apps.open" else { return d }
        var o = try JSONDecoder().decode(WireAppOpen.self, from: d)
        let css = Data("@media (prefers-color-scheme:dark){p{color:#ccc}}".utf8)
        o.files.append(WireAppFile(path: "more.css", type: "text/css; charset=utf-8", size: css.count, hash: appHash(css), body: css.base64EncodedString()))
        return try JSONEncoder().encode(o)
    }
}
