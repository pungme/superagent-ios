import Foundation
import Observation

/// The Mac's prompt library on this phone: the last list it sent, kept so it can be read and inserted
/// without the Mac, and the changes asked of the Mac, which holds the one real copy (`prompts.*`, desktop
/// companion/library-rpc.ts). Only for a Mac that says `promptLibrary` (`Connection.promptLibraryOn`).
@MainActor
@Observable
final class PromptLibrary {
    struct Kept: Codable, Sendable, Equatable {
        var rev: String
        var total: Int
        var prompts: [WireLibraryPrompt]
    }
    enum Saved: Equatable {
        /// `existed`: that text was in the library already; this is the prompt that holds it.
        case saved(WireLibraryPrompt, existed: Bool)
        /// Changed on the Mac since the person opened it: the Mac's version. Nothing was written over.
        case changedOnMac(WireLibraryPrompt)
        case goneOnMac
    }
    typealias Ask = @MainActor (String, JSONValue) async throws -> Data

    private struct Listed: Decodable { var rev: String; var same: Bool?; var total: Int?; var prompts: [WireLibraryPrompt]? }
    private struct Answered: Decodable {
        var prompt: WireLibraryPrompt?; var existed: Bool?; var conflict: WireLibraryPrompt?; var gone: Bool?
    }

    private(set) var kept: Kept?
    /// Deleted here and not brought back, the last one at the end: Undo.
    private(set) var deleted: [WireLibraryPrompt] = []
    private(set) var refreshing = false
    /// The library is on screen: a change on the Mac is fetched at once, else when it is next opened.
    @ObservationIgnored var onScreen = 0
    @ObservationIgnored private var again = false
    @ObservationIgnored private var removing: Set<String> = []
    @ObservationIgnored private var read = false
    @ObservationIgnored private let ask: Ask
    @ObservationIgnored private let load: () -> Kept?
    @ObservationIgnored private let store: (Kept) -> Void

    init(ask: @escaping Ask, load: @escaping () -> Kept? = { nil }, store: @escaping (Kept) -> Void = { _ in }) {
        self.ask = ask; self.load = load; self.store = store
    }

    var prompts: [WireLibraryPrompt] { kept?.prompts ?? [] }

    /// The copy from last time, read from disk the first time it is needed (not while a chat opens).
    func readKept() {
        guard !read else { return }
        read = true
        if kept == nil { kept = load() }
    }

    /// Ask the Mac for the list; it answers "the same" when this phone holds its version.
    func refresh() async {
        readKept()
        if refreshing { again = true; return }
        refreshing = true
        defer { refreshing = false }
        repeat {
            again = false
            let have: [String: JSONValue] = kept.map { ["have": .string($0.rev)] } ?? [:]
            guard let data = try? await ask("prompts.list", .object(have)),
                  let new = try? JSONDecoder().decode(Listed.self, from: data) else { return }
            guard new.same != true, var list = new.prompts else { continue }
            list.removeAll { removing.contains($0.id) }
            // A long prompt fetched whole stays whole while it has not changed.
            let whole = Dictionary(prompts.filter { !$0.isCut }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in list.indices where list[i].isCut {
                if let w = whole[list[i].id], w.updatedAt == list[i].updatedAt {
                    list[i].text = w.text; list[i].blanks = w.blanks; list[i].cut = nil; list[i].length = nil
                }
            }
            keep(Kept(rev: new.rev, total: new.total ?? list.count, prompts: list))
        } while again
    }

    /// The Mac says there is a new version.
    func heard(rev: String) {
        guard onScreen > 0, rev != kept?.rev else { return }
        Task { await refresh() }
    }

    /// The prompt with all of its text.
    func whole(_ p: WireLibraryPrompt) async throws -> WireLibraryPrompt {
        guard p.isCut else { return p }
        let full = try JSONDecoder().decode(WireLibraryPrompt.self, from: await ask("prompts.get", id(p.id)))
        change { list in if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = full } }
        return full
    }

    /// A new prompt, or with an id a change to that one; `base` is the version the person started from.
    func save(id: String?, base: Double?, name: String, text: String) async throws -> Saved {
        var params: [String: JSONValue] = ["name": .string(name), "text": .string(text)]
        if let id { params["id"] = .string(id); params["base"] = .number(base ?? 0) }
        let a = try JSONDecoder().decode(Answered.self, from: await ask("prompts.save", .object(params)))
        if a.gone == true {
            change { $0.removeAll { $0.id == id } }
            return .goneOnMac
        }
        if let theirs = a.conflict {
            put(theirs)
            return .changedOnMac(theirs)
        }
        guard let p = a.prompt else { throw RpcError(code: "internal", message: "The Mac did not say it was saved.") }
        put(p)
        return .saved(p, existed: a.existed == true)
    }

    /// Keep all the words before deleting. A lost reply can mean the Mac already deleted it.
    func remove(_ p: WireLibraryPrompt) async throws {
        guard !removing.contains(p.id) else { return }
        removing.insert(p.id)
        defer { removing.remove(p.id) }
        let recovery = try await whole(p)
        guard !recovery.isCut else {
            throw RpcError(code: "incomplete", message: "The full prompt could not be kept for Undo. Try again before deleting it.")
        }
        guard let at = prompts.firstIndex(where: { $0.id == p.id }) else { return }
        change { $0.remove(at: at) }
        do { _ = try await ask("prompts.remove", id(p.id)) } catch {
            // These errors do not establish whether the mutation ran. Keep Undo even after refresh.
            if let e = error as? RpcError, ["dropped", "timeout"].contains(e.code) {
                deleted.append(recovery)
            }
            change { list in if !list.contains(where: { $0.id == p.id }) { list.insert(recovery, at: min(at, list.count)) } }
            throw error
        }
        deleted.append(recovery)
    }

    /// Undo the last delete. A Mac restarted since has forgotten it: then it is saved again from the words here.
    func restoreLast() async throws {
        guard let p = deleted.last else { return }
        do {
            let a = try JSONDecoder().decode(Answered.self, from: await ask("prompts.restore", id(p.id)))
            guard let back = a.prompt else { throw RpcError(code: "internal", message: "The Mac did not confirm Undo. Your recovery copy is still here.") }
            put(back)
        } catch let e as RpcError where e.code == "gone" && !p.isCut {
            _ = try await save(id: nil, base: nil, name: p.name, text: p.text)
        }
        deleted.removeAll { $0.id == p.id }
    }

    /// It went into a message box: the Mac moves it to the top. Nothing waits for this.
    func used(_ p: WireLibraryPrompt) {
        Task { _ = try? await ask("prompts.used", id(p.id)) }
    }

    func addExamples() async throws {
        _ = try await ask("prompts.examples", .object([:]))
        await refresh()
    }

    /// Why it did not work, for the person. "Not saved" and the like come first, from the caller.
    /// A Mac from before the library, or gone back to one.
    static let noLibrary = "Superagent on your Mac is too old for the prompt library. Update it there."

    static func why(_ error: Error) -> String {
        guard let e = error as? RpcError else { return "The Mac answered something this app does not know." }
        if e.message.hasPrefix("unknown method") { return noLibrary }
        let away = ["dropped", "timeout"].contains(e.code) || e.message == "not connected"
        return away ? "Your Mac is not connected." : e.message
    }

    private func id(_ id: String) -> JSONValue { .object(["id": .string(id)]) }

    private func put(_ p: WireLibraryPrompt) {
        change { list in
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = p } else { list.insert(p, at: 0) }
        }
    }

    /// A change here keeps the old `rev`: the next refresh then brings the Mac's own list and order.
    private func change(_ edit: (inout [WireLibraryPrompt]) -> Void) {
        readKept()
        var k = kept ?? Kept(rev: "", total: 0, prompts: [])
        let before = k.prompts.count
        edit(&k.prompts)
        k.total += k.prompts.count - before
        keep(k)
    }

    private func keep(_ k: Kept) {
        guard k != kept else { return }
        kept = k
        store(k)
    }
}
