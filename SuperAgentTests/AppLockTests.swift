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

    private func mac(_ page: String, _ data: [String: String] = [:]) -> DemoApps {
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
    private func run(_ body: String, seconds: Double = 2) async throws -> [String: String] {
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
        return m.kept[0].data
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

    /// Its messages can name entries and nothing else, and too much or something odd changes nothing.
    @Test func theOneThingItCanSay() async throws {
        let kept = try await run("""
        const post = (t) => webkit.messageHandlers.saApp.postMessage(t)
        post('{"apps.list":1}'); post(7); post('[["a"]]'); post('[[null,"x"]]'); post('[["","x"]]')
        post(JSON.stringify([['x'.repeat(301), 'x']])); post(JSON.stringify([['big', 'x'.repeat(6 * 1024 * 1024)]]))
        say('good', 1)
        """)
        #expect(kept == ["d:good": "\"1\""])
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
            try await Task.sleep(for: .seconds(4))
            for (name, v, m, s, p) in live {
                await p?.close()
                await s?.settled()
                if !open { report.append("\(name): \(m.kept[0].data["d:said"] ?? "SAID NOTHING")") }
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
