import Foundation
import Observation

/// Stands in for a Mac that answers `apps.*`: in the demo on the Welcome screen (so App Review can open these without a Mac),
/// and in tests. Two of our own ready apps, kept in memory, saved by the same rules as `apps-rpc.ts`.
@MainActor
@Observable
final class DemoApps: AppsLink {
    static let shared = DemoApps(ProcessInfo.processInfo.arguments)
    /// Always in the demo. The look-at-it harness (`-sidebarHarness`) shows it with `-macApps 1`, or is a Mac from before.
    static var offered: Bool {
        let a = ProcessInfo.processInfo.arguments
        return !a.contains("-sidebarHarness") || a.firstIndex(of: "-macApps").map { $0 + 1 < a.count && a[$0 + 1] == "1" } == true
    }

    struct Kept { var app: WireAppList.App; var page: String; var data: Entries }
    var kept: [Kept]
    var others = 0
    var appsReachable = true
    /// Tests: what goes wrong next. Asked before each answer; the second after a save was done, so its answer is lost.
    @ObservationIgnored var before: (@MainActor (DemoApps, String) async throws -> Void)?
    @ObservationIgnored var after: (@MainActor (DemoApps, String) async throws -> Void)?
    @ObservationIgnored var saveAnswer: WireAppSaved?
    @ObservationIgnored private var parts: [String] = []
    @ObservationIgnored private(set) var asked: [String] = []

    init(_ args: [String] = []) {
        func page(_ n: String) -> String { Bundle.main.url(forResource: n, withExtension: "html").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
        kept = [
            Kept(app: .init(id: "demofreezer1", name: "Freezer", icon: "food", color: "blue"), page: page("DemoFreezer"), data: Self.freezer(3)),
            Kept(app: .init(id: "demohabits12", name: "Habits", icon: "check", color: "green"), page: page("DemoHabits"), data: [:])
        ]
        #if DEBUG
        // Another page in place of the first one: the lock's tests put a hostile one there.
        if let i = args.firstIndex(of: "-appsPage"), i + 1 < args.count, let p = try? String(contentsOfFile: args[i + 1], encoding: .utf8) { kept[0].page = p }
        if args.contains("-appsNone") { kept = [] }
        if args.contains("-appsOthers") { others = 2 }
        if args.contains("-appsUnsaved") { saveAnswer = WireAppSaved(unsaved: true) }
        if args.contains("-appsOffline") { after = { d, m in if m == "apps.open" { Task { try? await Task.sleep(for: .seconds(1)); d.appsReachable = false } } } }
        // The Mac's own page added something just before the phone's entry got there.
        if args.contains("-appsBoth") { before = { d, m in if m == "apps.save" { d.before = nil; d.kept[0].data = Self.freezer(4) } } }
        // Deleted on the Mac just before the phone's entry got there.
        if args.contains("-appsGone") { before = { d, m in if m == "apps.save", d.kept.count > 1 { d.kept.removeFirst() } } }
        if args.contains("-appsNewer") { after = { d, m in if m == "apps.state" { d.kept[0].data = Self.freezer(4) } } }
        #endif
    }

    static func freezer(_ n: Int) -> Entries {
        func day(_ d: Int) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: Date(timeIntervalSinceNow: Double(d) * 86_400))
        }
        let all: [(String, String, String, String, Int, Int)] = [
            ("Chicken stock", "meal", "top", "1 litre", -80, 11), ("Blueberries", "fruit", "middle", "500 g", -40, 260),
            ("Sourdough, sliced", "bread", "bottom", "1 loaf", -12, 78), ("Salmon fillets", "fish", "middle", "2 portions", -3, 88)
        ]
        let items = all.prefix(n).enumerated().map { i, x in
            ["id": "demo\(i)", "name": x.0, "kind": x.1, "drawer": x.2, "qty": x.3, "frozen": day(x.4), "best": day(x.5)]
        }
        return ["d:items": Raw(Self.text(items))]
    }
    private static func text<T: Encodable>(_ v: T) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// One JSON object, as the Mac writes it, with every name its own.
    private static func object(_ d: Entries) -> String {
        "{" + d.pairs.map { p in p.map { text([$0]).dropFirst().dropLast() }.joined(separator: ":") }.joined(separator: ",") + "}"
    }

    func apps(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        asked.append(method)
        try await before?(self, method)
        guard appsReachable else { throw RpcError.notConnected }
        let a = try answer(method, p)
        try await after?(self, method)
        return a
    }

    private func answer(_ method: String, _ p: [String: JSONValue]) throws -> Data {
        if method == "apps.list" { return try JSONEncoder().encode(WireAppList(apps: kept.map(\.app), others: others)) }
        guard let i = kept.firstIndex(where: { $0.app.id == p["id"]?.stringValue }) else {
            throw RpcError(code: "not-found", message: "This agent is not on your Mac any more.")
        }
        let page = Data(kept[i].page.utf8), data = Self.object(kept[i].data), rev = appHash(Raw(data))
        switch method {
        case "apps.state": return try JSONEncoder().encode(WireAppState(page: appHash(page), data: rev, unsaved: false))
        case "apps.open":
            let file = WireAppFile(path: "index.html", type: "text/html; charset=utf-8", size: page.count, hash: appHash(page), body: page.base64EncodedString())
            return try JSONEncoder().encode(WireAppOpen(page: appHash(page), files: [file], data: .init(rev: rev, bytes: data.utf8.count, text: data)))
        case "apps.save":
            if let saveAnswer { return try JSONEncoder().encode(saveAnswer) }
            if p["part"]?.numberValue == 0 { parts = [] }
            parts.append(p["text"]?.stringValue ?? "")
            if Double(parts.count) < p["of"]?.numberValue ?? 1 { return try JSONEncoder().encode(WireAppSaved(more: true)) }
            let rows = try JSONDecoder().decode([[Raw?]].self, from: Data(parts.joined().utf8))
            var next = kept[i].data, clash: [String] = []
            for r in rows {
                guard r.count == 3, let k = r[0] else { continue }
                if next[k] == r[1] { continue }
                if next[k].map(appHash) != r[2]?.text { clash.append(k.text) } else { next[k] = r[1] }
            }
            if !clash.isEmpty { return try JSONEncoder().encode(WireAppSaved(conflict: clash)) }
            kept[i].data = next
            return try JSONEncoder().encode(WireAppSaved(saved: true, data: appHash(Raw(Self.object(next))), was: rev))
        default: throw RpcError(code: "bad-params", message: "unknown method")
        }
    }
}

private extension JSONValue {
    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var numberValue: Double? { if case .number(let n) = self { return n }; return nil }
}
