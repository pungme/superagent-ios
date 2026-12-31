import Network
import WebKit

/// What shuts an app's page in. The page was written by an agent and is treated as a stranger's: it may reach nothing but its
/// own files and its own entries. Every part is Apple's public interface. What each one holds, measured with a page that tries
/// 49 ways out: `.superagent/apps-ios/PLAN.md` and AppLockTests. Loosen none of it without an independent security review.
@MainActor
enum AppLock {
    static let scheme = "sa-app"
    static func address(_ id: String) -> String { "\(scheme)://\(id)/" }

    /// The Mac's own policy (user-app-files.ts, APP_CSP), word for word. `sandbox` leaves the page without an origin: it cannot
    /// reach into a frame it makes, which is where a script of ours might not be yet.
    static let policy = [
        "default-src 'none'", "script-src 'self' 'unsafe-inline'", "style-src 'self' 'unsafe-inline'",
        "img-src 'self' data: blob:", "font-src 'self' data:", "media-src 'self' data: blob:", "connect-src 'self'",
        "frame-src 'none'", "child-src 'none'", "worker-src 'none'", "object-src 'none'", "base-uri 'none'",
        "form-action 'none'", "frame-ancestors 'none'", "sandbox allow-scripts allow-forms"
    ].joined(separator: "; ")

    /// Every address is refused but the app's own. WebKit asks these also before `dns-prefetch`, `preconnect` and the look-up
    /// it does when a finger rests on a link, none of which a policy or a navigation delegate sees.
    static let rules = #"""
    [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^sa-app://"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}}]
    """#

    enum Failure: LocalizedError {
        case rules, notLocked
        var errorDescription: String? { "This agent was not opened, because it could not be shut off from the internet." }
    }

    private static var list: WKContentRuleList?
    private static func compiled() async throws -> WKContentRuleList {
        if let list { return list }
        guard let made = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "your-apps-1", encodedContentRuleList: rules)
        else { throw Failure.rules }
        list = made
        return made
    }

    /// A pressed link connects ahead without asking the rules (HTMLAnchorElement.cpp). It goes through the proxy, and this one
    /// leads nowhere: the name is handed to it and never looked up. Nothing else may be tried when it fails. It must prove itself
    /// (TLS) before it is told the name: another app on this device could listen there, and hears a greeting without it.
    static func deadProxy(port: NWEndpoint.Port = 9) -> [ProxyConfiguration] {
        var p = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port), tlsOptions: NWProtocolTLS.Options())
        p.allowFailover = false
        return [p]
    }

    /// Fresh for every page: storage in memory only, nothing shared with another app's.
    static func configuration(proxyPort: NWEndpoint.Port = 9) async throws -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = deadProxy(port: proxyPort)
        c.websiteDataStore = store
        c.defaultWebpagePreferences.isLockdownModeEnabled = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        c.preferences.isElementFullscreenEnabled = false
        c.preferences.isFraudulentWebsiteWarningEnabled = false
        c.allowsAirPlayForMediaPlayback = false
        c.allowsPictureInPictureMediaPlayback = false
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.dataDetectorTypes = []
        c.userContentController.add(try await compiled())
        c.userContentController.addUserScript(WKUserScript(source: AppPageScripts.takeOut, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        return c
    }

    private static var proven = false
    /// Once per start, before any app is opened: a page of ours in the same lock, asked whether the engine itself (no script
    /// of ours in it) has WebRTC off. Not locked is not opened.
    static func prove() async throws {
        if proven { return }
        let c = try await configuration()
        c.userContentController.removeAllUserScripts()
        let w = WKWebView(frame: .zero, configuration: c)
        let wait = Loaded()
        w.navigationDelegate = wait
        w.loadHTMLString("<!doctype html><title>x</title>", baseURL: nil)
        guard await wait.done(), c.websiteDataStore.proxyConfigurations.count == 1,
              let open = try? await w.evaluateJavaScript("Object.getOwnPropertyNames(window).some((k) => /^(webkit)?RTC/.test(k))") as? Bool, !open
        else { throw Failure.notLocked }
        proven = true
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        private var end: CheckedContinuation<Bool, Never>?
        private var result: Bool?
        func done() async -> Bool {
            if let result { return result }
            Task { try? await Task.sleep(for: .seconds(10)); self.say(false) }
            return await withCheckedContinuation { end = $0 }
        }
        private func say(_ ok: Bool) { guard result == nil else { return }; result = ok; end?.resume(returning: ok); end = nil }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { say(true) }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: any Error) { say(false) }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: any Error) { say(false) }
    }
}
