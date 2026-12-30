import Network
import SwiftUI
import WebKit

/// One app's page in its lock (AppLock), on screen. It has the session's files to read and one thing to say: changed entries.
/// Which app is speaking is known from the view we made, never from what the page says.
@MainActor
final class LockedPage: NSObject, AppSurface {
    let session: AppSession
    let view: WKWebView
    private let own: String
    private let bin: Bin
    private var ends: [Date] = []
    /// Every start of the page has a number, and each page says as it opens which one it got: WebKit may open one before it
    /// has the newest. What the last few were given is kept to see that.
    private var ready = 0, given: [Int: Entries] = [:]
    /// This was done: a page that puts something away each time it goes would start for ever.
    private var startedOnceMore = false
    private(set) var onWhite = false
    /// A start with older entries, until another has opened in its place. What it makes of them is held here, not dropped: the
    /// page can keep the next one from coming (a jump, a link, window.stop()), and then it is what the person sees and uses.
    private struct Behind { var start: Int; var since = ContinuousClock.now; var tries = 0; var load: WKNavigation?; var held: [AppSession.Entered] = []; var late = false }
    private var behind: Behind?
    /// What such a page held, once another has opened: most of it that one writes again by itself. What it does not was the
    /// person's, or done once.
    private struct Replaced { var by: Int; var held: [AppSession.Entered] }
    private var replaced: Replaced?

    static func make(_ session: AppSession, proxyPort: NWEndpoint.Port = 9) async throws -> LockedPage {
        try await AppLock.prove()
        return LockedPage(session, try await AppLock.configuration(proxyPort: proxyPort))
    }

    private init(_ session: AppSession, _ c: WKWebViewConfiguration) {
        self.session = session
        own = AppLock.address(session.id)
        bin = Bin()
        c.setURLSchemeHandler(bin, forURLScheme: AppLock.scheme)
        c.userContentController.add(bin, name: "saApp")
        view = WKWebView(frame: .zero, configuration: c)
        super.init()
        bin.page = self
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsLinkPreview = false
        view.allowsBackForwardNavigationGestures = false
        view.isFindInteractionEnabled = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.underPageBackgroundColor = UIColor(Theme.content)
        view.accessibilityIdentifier = "your-app-page"
        session.surface = self
    }

    func show() {
        prepare()
        view.load(URLRequest(url: URL(string: own + "index.html")!))
    }
    /// The entries as they are now, for the page about to load.
    private func prepare() {
        ready += 1
        given[ready] = session.entries
        given[ready - 4] = nil
        let c = view.configuration.userContentController
        c.removeAllUserScripts()
        c.addUserScript(WKUserScript(source: AppPageScripts.takeOut, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        c.addUserScript(WKUserScript(source: AppPageScripts.bridge(entries: session.entries, start: ready), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.addUserScript(WKUserScript(source: AppPageScripts.fit, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
    }

    func handOver() async {
        // A page that does not answer (a loop without an end) does not hold anything up.
        await withLimit { [view] in _ = try? await view.evaluateJavaScript("window.__saHandOver && window.__saHandOver(); 0") }
    }
    /// iOS may end the app from here on: nothing is held in memory any more.
    func putAway() async {
        await handOver()
        letGo()
        // A start still on its way has what was there before this.
        startedOnceMore = false
    }
    private func letGo() {
        keepBehind()
        let left = notWrittenAgain
        replaced = nil
        // Nobody sees a word said now: it is kept, and the person is asked about it.
        session.enter(left)
    }
    func isTyping() async -> Bool {
        var yes = false
        await withLimit { [view] in yes = (try? await view.callAsyncJavaScript(AppPageScripts.typing, contentWorld: .defaultClient)) as? Bool ?? false }
        return yes
    }
    private func withLimit(_ work: @escaping @MainActor () async -> Void) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var open = true
            func end() { if open { open = false; c.resume() } }
            Task { await work(); end() }
            Task { try? await Task.sleep(for: .seconds(2)); end() }
        }
    }

    /// Off screen for good, with what it still held and what it puts away as it goes.
    func close() async {
        await withLimit { [view] in _ = try? await view.evaluateJavaScript("window.__saLeave && window.__saLeave(); 0") }
        letGo()
        view.stopLoading()
        let c = view.configuration.userContentController
        c.removeAllScriptMessageHandlers()
        c.removeAllUserScripts()
        view.removeFromSuperview()
        if session.surface === self { session.surface = nil }
    }

    fileprivate func said(_ m: WKScriptMessage) {
        guard m.webView === view, m.frameInfo.request.url?.absoluteString.hasPrefix(own) == true,
              m.frameInfo.isMainFrame else { return }
        // Never in silence: the page shows it, so the person has to hear that it is not kept.
        guard let text = m.body as? String, text.utf8.count <= AppLimits.dataBytes * 6,
              let said = try? JSONDecoder().decode(Said.self, from: Data(text.utf8)) else { return session.lostSomething() }
        var changes: [AppSession.Entered] = []
        for r in said.rows { guard r.count == 3, let k = r[0] else { return session.lostSomething() }; changes.append(.init(key: k, value: r[1], was: r[2])) }
        if var b = behind, said.start == b.start {
            let now = session.entries, older = changes.filter { $0.was != now[$0.key] }
            changes.removeAll { $0.was != now[$0.key] }
            b.held += older
            if !older.isEmpty, .now - b.since > .milliseconds(500) { b.late = true }
            behind = b
        }
        session.enter(changes)
        if said.opened == true { opened(said.start) }
    }
    private struct Said: Decodable { var start: Int; var opened: Bool?; var rows: [[Raw?]] }
    private func opened(_ start: Int) {
        guard let g = given[start] else { return }
        if let b = behind, start > b.start {
            behind = nil
            // In its first moment mostly the page itself wrote, and the next one does that again: looked at below. Later it can
            // have been the person.
            if b.late { session.lostSomething() } else if !b.held.isEmpty { look(b.held, by: start) }
        }
        guard g != session.entries else { startedOnceMore = false; return }
        guard !startedOnceMore else { return }
        startedOnceMore = true
        behind = Behind(start: start)
        startAgain()
    }
    private func look(_ held: [AppSession.Entered], by start: Int) {
        replaced = Replaced(by: start, held: notWrittenAgain + held)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            // Answered once the page is done with its own start.
            await self?.handOver()
            guard let self, replaced?.by == start else { return }
            if !notWrittenAgain.isEmpty { session.lostSomething() }
            replaced = nil
        }
    }
    /// By its value: an app that keeps all in one entry, and counts its starts in it, writes that entry each time without what
    /// was held. So this can say too much, never too little.
    private var notWrittenAgain: [AppSession.Entered] {
        guard let r = replaced else { return [] }
        let now = session.entries, last = Dictionary(r.held.map { ($0.key, $0) }) { $1 }
        return last.values.filter { now[$0.key] != $0.value }
    }
    private func startAgain() {
        guard let b = behind else { return }
        guard b.tries < 5 else { return keepBehind() }
        behind?.tries += 1
        behind?.load = view.reload()
        // Longer each time: a slow phone gets there too.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400 * (b.tries + 1)))
            guard let self, behind?.start == b.start, behind?.tries == b.tries + 1 else { return }
            startAgain()
        }
    }
    /// No other came: this page stays, and what it held goes the way of everything from an older page: asked about, or said.
    private func keepBehind() {
        guard let b = behind else { return }
        behind = nil
        session.enter(b.held)
    }

    fileprivate func answer(_ task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        let say = { (status: Int, type: String, body: Data) in
            task.didReceive(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: Self.headers(type, body.count))!)
            task.didReceive(body)
            task.didFinish()
        }
        guard (task.request.httpMethod ?? "GET") == "GET", let f = file(at: url) else { return say(404, "text/plain", Data()) }
        say(200, f.type, f.data)
    }
    /// One of the app's own files, or nothing.
    private func file(at url: URL?) -> (type: String, data: Data)? {
        guard let url, url.absoluteString.hasPrefix(own), let path = url.path(percentEncoded: false).removingPrefix("/") else { return nil }
        return session.body(of: path.isEmpty ? "index.html" : path)
    }
    private static func headers(_ type: String, _ length: Int) -> [String: String] {
        ["content-type": type, "content-length": String(length), "content-security-policy": AppLock.policy, "x-content-type-options": "nosniff",
         "access-control-allow-origin": "null", "x-dns-prefetch-control": "off", "referrer-policy": "no-referrer", "cache-control": "no-store"]
    }
}

extension LockedPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences p: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        p.isLockdownModeEnabled = true
        // It stays at its own address, in its one frame. No link opens anything, here or in another app.
        guard let to = a.request.url?.absoluteString, to.hasPrefix(own), a.targetFrame?.isMainFrame == true, !a.shouldPerformDownload else { return (.cancel, p) }
        // Every start of a page of its own is with the entries as they are by then, also the same address once more. Only a jump
        // within the page is no start.
        let jump = to.contains("#") && to.prefix { $0 != "#" } == w.url?.absoluteString.prefix { $0 != "#" } && a.navigationType != .reload
            && a.navigationType != .backForward
        if !jump {
            if a.navigationType != .reload { startedOnceMore = false }
            await handOver()
            prepare()
        }
        return (.allow, p)
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        r.canShowMIMEType && r.response.url?.absoluteString.hasPrefix(own) == true ? .allow : .cancel
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: any Error) {
        if let n, n === behind?.load { startAgain() }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        #if DEBUG
        // `-appsStops`: said to have ended each time it is there, as WebKit says it, to look at what the person is told.
        if ProcessInfo.processInfo.arguments.contains("-appsStops") { return webViewWebContentProcessDidTerminate(w) }
        #endif
        Task { await setGround() }
    }
    /// A page that does not say it is made for the dark has the engine's black words and nothing behind them: it is on white.
    private func setGround() async {
        guard let r = try? await view.callAsyncJavaScript(AppPageScripts.saysDark, contentWorld: .defaultClient) else { return }
        let dark = (r as? [String]).map { $0.contains { u in file(at: URL(string: u)).map { AppPageScripts.hasDarkRule(String(decoding: $0.data, as: UTF8.self)) } ?? false } }
            ?? (r as? Bool ?? false)
        onWhite = !dark
        view.backgroundColor = dark ? .clear : .white
        view.underPageBackgroundColor = dark ? UIColor(Theme.content) : .white
    }
    /// Started again, but not for ever: one that ends three times within half a minute waits for the person.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        ends = ends.filter { $0.timeIntervalSinceNow > -30 } + [.now]
        if ends.count >= 3 { ends = []; keepBehind(); session.stopped = true } else { show() }
    }
    func webView(_ w: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    /// With its answer handed back: a near miss is never called, and iOS would ask the person (AppLockTests checks every one).
    func webView(_ w: WKWebView, requestDeviceOrientationAndMotionPermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
    @available(iOS 27.0, *)
    func webView(_ w: WKWebView, requestGeolocationPermissionFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo) async -> WKPermissionDecision { .deny }
    /// A file input would offer the camera and the photos.
    @available(iOS 18.4, *)
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo) async -> [URL]? { nil }
    func webView(_ w: WKWebView, contextMenuConfigurationFor e: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? { nil }
}

/// WebKit keeps its handlers for as long as the page's settings live: this one holds the page weakly.
@MainActor
private final class Bin: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    weak var page: LockedPage?
    func webView(_ w: WKWebView, start t: any WKURLSchemeTask) { if let page { page.answer(t) } else { t.didFailWithError(URLError(.cancelled)) } }
    func webView(_ w: WKWebView, stop t: any WKURLSchemeTask) {}
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { page?.said(m) }
}

private extension String {
    func removingPrefix(_ p: String) -> String? { hasPrefix(p) ? String(dropFirst(p.count)) : nil }
}

struct LockedPageView: UIViewRepresentable {
    let page: LockedPage
    func makeUIView(context: Context) -> WKWebView { page.view }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
