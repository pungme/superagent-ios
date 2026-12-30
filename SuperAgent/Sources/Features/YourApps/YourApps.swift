import Foundation
import Observation

/// The list, and the apps opened on this phone. One per Mac, made when first asked for, so Connection carries nothing of it.
@MainActor
@Observable
final class YourApps {
    private static let all = NSMapTable<Connection, YourApps>.weakToStrongObjects()
    static func of(_ c: Connection) -> YourApps {
        if let have = all.object(forKey: c) { return have }
        let made = YourApps(c)
        all.setObject(made, forKey: c)
        return made
    }

    private let machineId: String
    @ObservationIgnored private let link: any AppsLink
    @ObservationIgnored private weak var connection: Connection?
    private(set) var list: WireAppList?
    /// Deleted on the Mac, with entries here that never got there: said in the list, not thrown away.
    private(set) var lost: [WireAppList.App] = []
    /// Deleted on the Mac while still open here: what it has not handed over yet decides whether it is lost.
    @ObservationIgnored private var closing: [WireAppList.App] = []
    private(set) var failed: String?
    private(set) var sessions: [String: AppSession] = [:]
    var isOpen = false
    @ObservationIgnored private var onScreen: [String: Int] = [:]
    private struct KeptList: Codable, Sendable { var list: WireAppList; var lost: [WireAppList.App]; var closing: [WireAppList.App]? }

    private init(_ c: Connection) {
        machineId = c.machine.id
        connection = c
        link = c.machine.id == "harness" ? DemoApps.shared : WeakLink(c)
        if c.machine.id != "harness", let k = OfflineCache.load(machineId, "apps", as: KeptList.self) { list = k.list; lost = k.lost; closing = k.closing ?? [] }
    }
    /// Tests.
    init(machineId: String, link: any AppsLink) { self.machineId = machineId; self.link = link }

    /// `machine.packages.apps`. 0 from a Mac from before: nothing of it shows, and nothing is asked.
    static func offered(_ c: Connection) -> Bool {
        if c.machine.id == "harness" { return DemoApps.offered }
        return (c.info?.packages?.apps ?? 0) >= 1
    }
    /// The Mac can be asked now.
    var reachable: Bool { link.appsReachable }

    /// The ones of the workspace on this phone, as in the Mac's list; one whose workspace is gone shows everywhere.
    var shown: [WireAppList.App] {
        let spaces = Set(connection?.spaces.map(\.id) ?? []), now = connection?.currentSpaceId
        return (list?.apps ?? []).filter { a in
            guard let s = a.spaceId, spaces.contains(s) else { return true }
            return s == now
        }
    }

    func load() async {
        guard link.appsReachable else { return }
        do {
            let r = try await link.apps("apps.list", as: WireAppList.self)
            let ok = WireAppList(apps: r.apps.filter { AppLimits.goodId($0.id) }, others: r.others)
            failed = nil
            let there = Set(ok.apps.map(\.id)), gone = (lost + closing + (list?.apps ?? [])).filter { !there.contains($0.id) }
            forget(there)
            let stillLost = gone.filter { sessions[$0.id]?.isUnsaved == true }
            let stillOpen = gone.filter { sessions[$0.id]?.isUnsaved != true && onScreen[$0.id, default: 0] > 0 }
            guard list != ok || lost != stillLost || closing != stillOpen else { return }
            list = ok
            lost = stillLost
            closing = stillOpen
            keepList()
        } catch { if link.appsReachable { failed = "Your Mac did not answer." } }
    }

    func session(_ id: String) -> AppSession {
        if let s = sessions[id] { return s }
        let s = AppSession(id: id, folder: folder(id), link: link)
        sessions[id] = s
        return s
    }
    func opened(_ id: String) { onScreen[id, default: 0] += 1 }
    /// The app went off screen. What still waits for the Mac keeps going there.
    func left(_ id: String) {
        onScreen[id, default: 1] -= 1
        if onScreen[id] == 0, let a = closing.first(where: { $0.id == id }) {
            closing.removeAll { $0.id == id }
            if sessions[id]?.isUnsaved == true { lost.append(a) }
            keepList()
        }
        if onScreen[id] == 0, sessions[id]?.isUnsaved == false { sessions[id] = nil }
    }
    private func keepList() { if machineId != "harness", let list { OfflineCache.save(machineId, "apps", KeptList(list: list, lost: lost, closing: closing)) } }

    /// Entered before the app was closed or the Mac went away: sent as soon as the Mac is there, opened or not.
    func sendLeftOver() {
        for id in kept() where FileManager.default.fileExists(atPath: folder(id).appendingPathComponent(AppSession.unsavedName).path) {
            session(id).push()
        }
    }
    func discard(_ id: String) {
        sessions[id] = nil
        try? FileManager.default.removeItem(at: folder(id))
        if lost.contains(where: { $0.id == id }) { lost.removeAll { $0.id == id }; keepList() }
    }

    private var root: URL {
        machineId == "harness" ? FileManager.default.temporaryDirectory.appendingPathComponent("demo-apps-\(ProcessInfo.processInfo.processIdentifier)")
            : OfflineCache.folder(machineId).appendingPathComponent("apps")
    }
    private func folder(_ id: String) -> URL { root.appendingPathComponent(id) }
    private func kept() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter(AppLimits.goodId) }
    private func forget(_ there: Set<String>) {
        for id in kept() where !there.contains(id) && onScreen[id, default: 0] == 0 { if !session(id).isUnsaved { discard(id) } }
    }
}

/// A session may outlive the link it was made with.
@MainActor
private final class WeakLink: AppsLink {
    private weak var c: Connection?
    init(_ c: Connection) { self.c = c }
    var appsReachable: Bool { c?.appsReachable ?? false }
    func apps(_ method: String, _ params: [String: JSONValue]) async throws -> Data {
        guard let c else { throw RpcError.notConnected }
        return try await c.apps(method, params)
    }
}
