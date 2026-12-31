import Foundation

#if DEBUG
/// `-macUpdate idle|upToDate|checking|downloading|ready|failed|old` with `-sidebarHarness`: a stand-in Mac whose update
/// stands there. `notInstalled` is a Mac that came back without it; a restart asked for is taken and nothing follows. `old` is a Mac from before `mac.updateCheck`, with an update waiting. "Check for updates" walks
/// checking, downloading, ready, one step each time the phone asks.
extension Connection {
    static var harnessUpdateState: String? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: "-macUpdate").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }

    func seedHarnessUpdate() {
        guard let state = Self.harnessUpdateState else { return }
        var p = info?.packages ?? WireMachine.Packages()
        p.macSettings = state == "old" ? 1 : 2
        info?.packages = p
        macSettingsState.update = Self.harnessUpdate(state)
        if state == "notInstalled" { macSettingsState.notInstalled = macSettingsState.update?.current }
    }

    static func harnessUpdate(_ state: String) -> WireUpdate {
        var u = WireUpdate(current: "2.1.38-beta.9", working: 2, routines: 0, incognito: 0)
        if state == "old" || state == "ready" { u.ready = "2.1.38-beta.10" }
        if state == "old" { return u }
        u.state = state == "notInstalled" ? "idle" : state
        if state == "downloading" { u.next = "2.1.38-beta.10"; u.percent = 42 }
        if state == "failed" { u.problem = "Couldn't reach the update server. Check the Mac's internet connection." }
        return u
    }

    func harnessUpdate(_ method: String) throws -> Data {
        if method == "mac.updateInstall" { return Data("{}".utf8) }
        let now = macSettingsState.update
        let next: WireUpdate
        switch (method, now?.state) {
        case ("mac.updateCheck", _) where Self.harnessUpdateState != "old": next = Self.harnessUpdate("checking")
        case ("mac.update", "checking") where Self.harnessUpdateState != "checking": next = Self.harnessUpdate("downloading")
        case ("mac.update", "downloading") where Self.harnessUpdateState != "downloading": next = Self.harnessUpdate("ready")
        case ("mac.update", _) where now != nil: next = now!
        default: throw RpcError(code: "bad-params", message: "unknown method")
        }
        return try JSONEncoder().encode(next)
    }
}
#endif
