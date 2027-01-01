import Foundation
import Observation

/// What shows an app: asked for what it still holds before it is shown something newer.
@MainActor
protocol AppSurface: AnyObject {
    /// Everything entered so far has reached the session when this returns.
    func handOver() async
    /// Somebody is in the middle of typing: showing it anew would throw that away.
    func isTyping() async -> Bool
}

/// One app on this phone: its page and entries as the Mac last had them, and what was entered here since. The Mac has the
/// one truth. What is entered is on this phone's disk before anything else happens, goes to the Mac with the value it
/// started from, and is let go of only when the Mac says it is on its disk. Nothing here writes over a newer entry.
@MainActor
@Observable
final class AppSession: Identifiable {
    struct Change: Codable, Equatable, Sendable {
        /// nil: removed.
        var value: Raw?
        /// Fingerprint of the value it took the place of; nil: there was none.
        var from: String?
    }
    struct File: Codable, Equatable, Sendable { var path: String; var type: String; var hash: String }
    enum Trouble: Equatable {
        /// Kept here, and the Mac could not take or write it yet. Tried again by itself.
        case notSaved(String)
        case full
        /// These were changed on the Mac too.
        case both([Raw])
        case gone(String)
        /// Shown as it was: what the Mac has now cannot be read here.
        case unreadable(String)
        /// This phone could not keep it either.
        case phoneFull
    }

    nonisolated let id: String
    private let link: any AppsLink
    private let folder: URL
    @ObservationIgnored weak var surface: (any AppSurface)?

    private(set) var files: [File] = []
    private var pageRev = ""
    private var macRev = ""
    /// As the page on screen took them from the Mac.
    private var mac: Entries = [:]
    /// On their way: sent again unchanged until the Mac gives an answer, or a lost one would look like a clash.
    private var sending: [Raw: Change] = [:]
    private var waiting: [Raw: Change] = [:]
    /// Newer on the Mac, shown once nobody is typing.
    private var newer: Fetched?

    /// Goes up when the surface has to show the app anew.
    private(set) var showing = 0
    private(set) var trouble: Trouble?
    /// The page shows something that is not kept. Said until the person has seen what is.
    private(set) var somethingLost = false
    /// Its page ended again and again: it is not started once more by itself.
    var stopped = false
    /// The first look at the Mac failed and there is nothing kept to show.
    private(set) var cannotOpen: String?
    private(set) var checked = false
    @ObservationIgnored private var pushing: Task<Void, Never>?
    @ObservationIgnored private var checking = false
    /// Tests make it short.
    @ObservationIgnored var pause: Duration = .seconds(4)

    var hasNewer: Bool { newer != nil }
    var isUnsaved: Bool { !sending.isEmpty || !waiting.isEmpty }
    /// For the person to keep elsewhere when the app is gone from the Mac.
    var unsavedText: String {
        sending.merging(waiting) { $1 }.sorted { $0.key < $1.key }.map { "\($0.key.text.dropFirst(2)): \($0.value.value?.text ?? "(removed)")" }.joined(separator: "\n")
    }
    var canShow: Bool { files.contains { $0.path == "index.html" } }

    init(id: String, folder: URL, link: any AppsLink) {
        self.id = id
        self.folder = folder
        self.link = link
        read()
        if canShow { showing = 1 }
    }

    // MARK: What the page sees

    /// Its entries now: the Mac's, with what was entered here on top.
    var entries: Entries {
        var all = mac
        for changes in [sending, waiting] { for (k, c) in changes { all[k] = c.value } }
        return all
    }
    func body(of path: String) -> (type: String, data: Data)? {
        guard let f = files.first(where: { $0.path == path }), let d = try? Data(contentsOf: blob(f.hash)) else { return nil }
        return (f.type, d)
    }

    struct Entered {
        var key: Raw, value: Raw?
        /// What the page had there before. Not what is here now: then the page is an older one, and it wins nothing in silence.
        var was: Raw?
    }
    /// From the page, which is a stranger: only what an app may keep is taken, all of it or nothing. What is not taken is said.
    func enter(_ changes: [Entered]) {
        guard !changes.isEmpty else { return }
        guard changes.allSatisfy({ AppLimits.goodKey($0.key) }) else { somethingLost = true; return }
        let now = entries
        var next = now
        for c in changes { next[c.key] = c.value }
        guard next != now else { return }
        guard AppLimits.fits(next) else { trouble = .full; somethingLost = true; return }
        for c in changes where now[c.key] != c.value {
            let onItsWay = waiting[c.key] ?? sending[c.key]
            if c.was != now[c.key], onItsWay != nil {
                // An older page, over what was entered here a moment ago and the Mac does not have yet: the newer one stays.
                somethingLost = true
                continue
            }
            if sending[c.key] == nil, c.value == mac[c.key] { waiting[c.key] = nil; continue }
            // From an older page this is an older value, and the Mac asks which one stays.
            let from: String?
            if let w = waiting[c.key] { from = w.from } else if let on = sending[c.key] { from = on.value.map(appHash) } else { from = c.was.map(appHash) }
            waiting[c.key] = Change(value: c.value, from: from)
        }
        keepUnsaved()
        if trouble == .full { trouble = nil }
        push()
    }
    /// Something from the page could not be read, or not be kept.
    func lostSomething() { somethingLost = true }
    /// The person asked to see what there is: the page starts again from it.
    func showSaved() {
        somethingLost = false
        stopped = false
        showing += 1
    }

    // MARK: To the Mac

    func push() {
        guard pushing == nil, isUnsaved else { return }
        switch trouble { case .full, .both, .gone: return; default: break }
        pushing = Task { [weak self] in
            await self?.pushAll()
            self?.pushing = nil
        }
    }
    /// Tests: until it has nothing to do any more, or cannot go on.
    func settled() async { while let p = pushing { await p.value } }

    private func pushAll() async {
        var tries = 0
        while isUnsaved, link.appsReachable {
            if sending.isEmpty { sending = waiting; waiting = [:]; keepUnsaved() }
            let sent = sending
            do {
                let a = try await send(sent)
                if a.saved == true {
                    tries = 0
                    for (k, c) in sent { mac[k] = c.value }
                    // Something else changed there too: the next look fetches it.
                    if a.was == macRev, let now = a.data { macRev = now }
                    sending = [:]
                    newer = nil
                    // The Mac's values first: were the phone to stop in between, an entry sent twice is only sent twice.
                    keepData()
                    keepUnsaved()
                    if trouble != .phoneFull { trouble = nil }
                    continue
                }
                if let keys = a.conflict { takeBack(); trouble = .both(keys.map { Raw($0) }); return }
                if a.full == true { takeBack(); trouble = .full; return }
                tries += 1
                if a.unsaved == true { trouble = .notSaved("Your Mac could not write it to its disk. Free some space there.") }
                else if tries > 3 { trouble = .notSaved("The agent on your Mac does not answer. It is tried again.") }
            } catch let e as RpcError where e != .notConnected && ["not-found", "unavailable", "bad-params"].contains(e.code) {
                trouble = .gone(e.message)
                return
            } catch {
                guard link.appsReachable else { return }
                tries += 1
                trouble = .notSaved("Your Mac did not answer. It is tried again.")
            }
            try? await Task.sleep(for: pause)
        }
    }

    /// The Mac said no to all of it: nothing is on its way, and it may be changed again.
    private func takeBack() {
        for (k, c) in sending { waiting[k] = Change(value: waiting[k] == nil ? c.value : waiting[k]!.value, from: c.from) }
        sending = [:]
        keepUnsaved()
    }

    private func send(_ changes: [Raw: Change]) async throws -> WireAppSaved {
        func j(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
        let rows = changes.sorted { $0.key < $1.key }.map { JSONValue.array([.string($0.key.text), j($0.value.value?.text), j($0.value.from)]) }
        let parts = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self).parts(AppLimits.part)
        let name = UUID().uuidString
        var last = WireAppSaved()
        for (i, text) in parts.enumerated() {
            last = try await link.apps("apps.save", ["id": .string(id), "save": .string(name), "part": .number(Double(i)),
                                                     "of": .number(Double(parts.count)), "text": .string(text)], as: WireAppSaved.self)
            if last.more != true { break }
        }
        return last
    }

    enum Keep { case phones, macs }
    /// The person's answer to "changed on both". What they did not choose is gone after this.
    func settle(_ keep: Keep) async {
        guard case .both(let keys) = trouble else { return }
        await surface?.handOver()
        guard let f = try? await fetch() else { return }
        if keep == .macs { for k in keys { waiting[k] = nil } }
        // Only what clashed may take the place of the Mac's; anything else keeps the value it started from.
        else { for k in keys where waiting[k] != nil { waiting[k]!.from = f.data[k].map(appHash) } }
        for (k, c) in waiting where c.value == f.data[k] { waiting[k] = nil }
        trouble = nil
        adopt(f)
        keepUnsaved()
        push()
    }

    // MARK: From the Mac

    private static let unreadable = "unreadable"
    struct Fetched { var page: String; var files: [File]; var rev: String; var data: Entries }

    /// Now and then while it is open: anything new there?
    func check() async {
        guard link.appsReachable, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            if canShow, checked {
                let s = try await link.apps("apps.state", ["id": .string(id)], as: WireAppState.self)
                if s.page == pageRev, s.data == macRev { readAgain() } else if case .gone = trouble { trouble = nil }
                if s.page == pageRev, s.data == macRev { newer = nil; push(); return }
                // What was entered here goes first: the Mac then says whether the two clash.
                if isUnsaved { push(); return }
            }
            let f = try await fetch()
            checked = true
            cannotOpen = nil
            readAgain()
            await show(f)
            push()
        } catch let e as RpcError where e != .notConnected && ["not-found", "unavailable"].contains(e.code) {
            if canShow { trouble = .gone(e.message) } else { cannotOpen = e.message }
        } catch let e as RpcError where e.code == Self.unreadable {
            if canShow { trouble = .unreadable(e.message) } else { cannotOpen = e.message }
        } catch {
            if !canShow, link.appsReachable { cannotOpen = "Your Mac did not answer. Check that it is awake." }
        }
    }

    /// The Mac answered with something that can be read: what was said about it before is over.
    private func readAgain() {
        switch trouble { case .gone, .unreadable: trouble = nil; default: break }
    }
    private func show(_ f: Fetched) async {
        if f.page == pageRev, f.data == mac { macRev = f.rev; keepData(); return }
        if showing > 0, let surface {
            await surface.handOver()
            if await surface.isTyping() { newer = f; return }
        }
        // Entered while it was fetched: that goes first (above), and this is asked for again.
        if isUnsaved, showing > 0, checked, f.data != mac { return }
        adopt(f)
    }
    /// The person pressed Show.
    func showNewer() async {
        guard newer != nil else { return }
        await surface?.handOver()
        if let f = newer { adopt(f) }
    }
    private func adopt(_ f: Fetched) {
        files = f.files
        pageRev = f.page
        mac = f.data
        macRev = f.rev
        newer = nil
        keepPage()
        keepData()
        showing += 1
    }

    private func fetch() async throws -> Fetched {
        for _ in 0..<4 {
            let have = Set(files.map(\.hash)).filter { FileManager.default.fileExists(atPath: blob($0).path) }
            let o = try await link.apps("apps.open", ["id": .string(id), "files": .array(have.map(JSONValue.string)),
                                                      "data": .string(macRev.isEmpty ? appHash(Data()) : macRev)], as: WireAppOpen.self)
            var got = have, whole = true
            for f in o.files where !got.contains(f.hash) {
                var d = f.body.flatMap { Data(base64Encoded: $0) }
                if d == nil { d = try await pieces(f.size, f.hash, path: f.path) }
                guard let d, appHash(d) == f.hash else { whole = false; break }
                try write(d, blob(f.hash))
                got.insert(f.hash)
            }
            guard whole else { continue }
            var data = mac
            if o.data.rev != macRev {
                var d = o.data.text.map { Data($0.utf8) }
                if d == nil { d = try await pieces(o.data.bytes, o.data.rev, path: nil) }
                guard let d else { continue }
                guard let read = Entries(object: d) else { throw RpcError(code: Self.unreadable, message: "What this agent keeps cannot be read on this device. It still opens on your Mac.") }
                data = read
            }
            return Fetched(page: o.page, files: o.files.map { File(path: $0.path, type: $0.type, hash: $0.hash) }, rev: o.data.rev, data: data)
        }
        throw RpcError(code: "timeout", message: "It keeps changing on your Mac. Try again in a moment.")
    }
    private func pieces(_ size: Int, _ hash: String, path: String?) async throws -> Data? {
        guard size <= 8 * 1024 * 1024 else { return nil }
        var all = Data()
        while all.count < size {
            var p: [String: JSONValue] = ["id": .string(id), "hash": .string(hash), "offset": .number(Double(all.count))]
            if let path { p["path"] = .string(path) }
            let a = try await link.apps("apps.piece", p, as: WireAppPiece.self)
            guard let d = a.body.flatMap({ Data(base64Encoded: $0) }), !d.isEmpty else { return nil }
            all.append(d)
        }
        return all
    }

    // MARK: On this phone

    private struct KeptPage: Codable { var rev: String; var files: [File] }
    private struct KeptData: Codable { var rev: String; var data: [[Raw]] }
    private struct Unsaved: Codable {
        struct Row: Codable { var key: Raw; var change: Change }
        var sending: [Row], waiting: [Row]
        init(_ s: [Raw: Change], _ w: [Raw: Change]) { sending = s.map { Row(key: $0.key, change: $0.value) }; waiting = w.map { Row(key: $0.key, change: $0.value) } }
        static func back(_ r: [Row]) -> [Raw: Change] { Dictionary(r.map { ($0.key, $0.change) }) { $1 } }
    }
    nonisolated static let unsavedName = "unsaved.json"

    private func blob(_ hash: String) -> URL { folder.appendingPathComponent("files/" + hash.filter { $0.isHexDigit }) }
    private func write(_ d: Data, _ to: URL) throws {
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try d.write(to: to, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private func put<T: Encodable>(_ v: T, _ name: String) -> Bool {
        do { try write(try JSONEncoder().encode(v), folder.appendingPathComponent(name)); return true } catch { return false }
    }
    private func get<T: Decodable>(_ name: String, as: T.Type) -> T? {
        (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private func read() {
        if let p = get("page.json", as: KeptPage.self) { files = p.files; pageRev = p.rev }
        if let d = get("data.json", as: KeptData.self), let e = Entries(pairs: d.data) { mac = e; macRev = d.rev }
        if let u = get(Self.unsavedName, as: Unsaved.self) { sending = Unsaved.back(u.sending); waiting = Unsaved.back(u.waiting) }
    }
    private func keepPage() {
        guard put(KeptPage(rev: pageRev, files: files), "page.json") else { return }
        let used = Set(files.map(\.hash))
        let dir = folder.appendingPathComponent("files")
        for n in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !used.contains(n) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
        }
    }
    private func keepData() {
        // An old copy under a new name would be taken for the Mac's: without it the next look fetches all.
        if !put(KeptData(rev: macRev, data: mac.pairs), "data.json") { try? FileManager.default.removeItem(at: folder.appendingPathComponent("data.json")) }
    }
    private func keepUnsaved() {
        if isUnsaved {
            if !put(Unsaved(sending, waiting), Self.unsavedName) { trouble = .phoneFull } else if trouble == .phoneFull { trouble = nil }
        } else {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.unsavedName))
            if trouble == .phoneFull { trouble = nil }
        }
    }
}
