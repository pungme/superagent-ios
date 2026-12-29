import Foundation
import Observation

/// Phone work package B. Chat: nothing in a chat needs the Mac (rows 2, 7, 10, 25).
/// The Mac's side is desktop `main/companion/history-rpc.ts`.

/// A message kept at the top of its conversation until it is unpinned. The Mac's, as is its order.
struct WirePin: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var role: String
    var text: String
    var at: Double?
    /// Its number in the chat; nil when the message is only in the Mac's saved copy.
    var seq: Int?
}

/// "Until done": the agent is sent on when it stops, until it says it is done.
struct WireUntilDone: Codable, Hashable, Sendable {
    var on: Bool
    var count: Int
    var max: Int
    /// Why it waits or stopped, in the Mac's words.
    var note: String?
    var hint: String
}

struct WireHistoryPage: Codable, Sendable {
    var events: [WireEvent]
    var atStart: Bool
}

/// The person's last message, back in the box to be changed and sent again.
struct EditTarget: Codable, Equatable, Sendable {
    /// Its number in the chat.
    var seq: Int
    var text: String
    /// It had pictures or a quote, which an edit does not carry.
    var bare: Bool
}

/// One view that reads a chat back (ReadBack), known by which object it is.
final class ChatReader: Sendable {}

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.historyState` holds the one copy.
@MainActor
@Observable
final class HistoryState {
    /// Chats a page of older events is on its way for.
    var loading: Set<String> = []
    /// Why the last page did not come, by chat.
    var trouble: [String: String] = [:]
    var pins: [String: [WirePin]] = [:]
    var untilDone: [String: WireUntilDone] = [:]
    var edits: [String: EditTarget] = [:]
    /// How often the Mac said a chat's pins or "Until done" changed: a chat on screen asks again when it moves.
    var changes: [String: Int] = [:]
    /// Who reads a chat back now. The same chat can be open in two tiles of an iPad; held weakly, so a view that
    /// went away without a word holds nothing.
    @ObservationIgnored var readers: [String: NSHashTable<ChatReader>] = [:]
    #if DEBUG
    @ObservationIgnored var harness = HistoryHarness()
    #endif
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.history`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var historyLevel: Int { info?.packages?.history ?? 0 }

    /// `history.*`, through one door, so the harness's stand-in Mac answers them too.
    private func history<T: Decodable>(_ method: String, _ params: [String: JSONValue], as type: T.Type) async throws -> T {
        #if DEBUG
        if machine.id == "harness" { return try JSONDecoder().decode(T.self, from: await harnessHistory(method, params)) }
        #endif
        return try await rpc(method, .object(params), as: type)
    }

    // MARK: Reading back (row 2)

    /// There is more before what is held, and this Mac can say what.
    func canReadBack(_ chatId: String) -> Bool {
        guard historyLevel >= 1, let t = transcripts[chatId], let first = t.firstSeq else { return false }
        return !t.atStart && first > 1
    }

    /// One page of older events, put before the ones held. True when it changed anything.
    @discardableResult
    func loadOlder(chatId: String) async -> Bool {
        guard canReadBack(chatId), !historyState.loading.contains(chatId), let first = transcripts[chatId]?.firstSeq else { return false }
        historyState.loading.insert(chatId)
        defer { historyState.loading.remove(chatId) }
        do {
            let page = try await history("history.before", ["chatId": .string(chatId), "before": .number(Double(first))], as: WireHistoryPage.self)
            historyState.trouble[chatId] = nil
            // Let go of meanwhile, or another conversation by now (cleared on the Mac): this page belongs to neither.
            guard transcripts[chatId]?.older != nil, transcripts[chatId]?.firstSeq == first else { return false }
            transcripts[chatId]!.prepend(page.events, atStart: page.atStart || page.events.isEmpty)
            return true
        } catch {
            historyState.trouble[chatId] = (error as? RpcError) == .notConnected ? "your Mac is not connected" : error.localizedDescription
            return false
        }
    }

    /// From here on nothing old is let go of (see `Transcript.older`), until the last reader is done.
    func startReadingBack(chatId: String, by reader: ChatReader) {
        let all = historyState.readers[chatId] ?? .weakObjects()
        all.add(reader)
        historyState.readers[chatId] = all
        if transcripts[chatId] != nil, transcripts[chatId]!.older == nil { transcripts[chatId]!.older = [] }
    }

    /// `reader` is done; without one: let go of what is left from a view that is gone.
    func stopReadingBack(chatId: String, by reader: ChatReader? = nil) {
        if let reader { historyState.readers[chatId]?.remove(reader) }
        guard historyState.readers[chatId]?.allObjects.isEmpty ?? true else { return }
        historyState.readers[chatId] = nil
        if transcripts[chatId]?.older != nil { transcripts[chatId]!.letGoOfOlder() }
        if historyState.trouble[chatId] != nil { historyState.trouble[chatId] = nil }
    }

    // MARK: Until done (row 7) and pins (row 25)

    /// What both say now. Asked when the chat opens and when a turn ends; a failure leaves what was known.
    func refreshHistory(chatId: String) async {
        guard historyLevel >= 1 else { return }
        async let u = try? history("history.untilDone", ["chatId": .string(chatId)], as: WireUntilDone.self)
        async let p = try? history("history.pins", ["chatId": .string(chatId)], as: PinList.self)
        let (until, pins) = await (u, p)
        if let until, historyState.untilDone[chatId] != until { historyState.untilDone[chatId] = until }
        if let pins, historyState.pins[chatId] != pins.pins { historyState.pins[chatId] = pins.pins }
    }
    private struct PinList: Decodable { var pins: [WirePin] }

    func setUntilDone(chatId: String, on: Bool) async throws {
        historyState.untilDone[chatId] = try await history("history.untilDone", ["chatId": .string(chatId), "on": .bool(on)], as: WireUntilDone.self)
    }

    /// By its number, or by the Mac's own id for one that has none here.
    func setPinned(chatId: String, seq: Int?, id: String? = nil, on: Bool) async throws {
        var params: [String: JSONValue] = ["chatId": .string(chatId), "on": .bool(on)]
        if let id { params["id"] = .string(id) } else if let seq { params["seq"] = .number(Double(seq)) }
        historyState.pins[chatId] = try await history("history.pin", params, as: PinList.self).pins
    }

    // MARK: Files for an @ (row 10)

    func mentionFiles(chatId: String, query: String) async -> [String] {
        struct Files: Decodable { var files: [String] }
        guard historyLevel >= 1 else { return [] }
        return (try? await history("history.files", ["chatId": .string(chatId), "query": .string(query)], as: Files.self))?.files ?? []
    }

    // MARK: Edit & resend (row 25)

    private func editKey(_ chatId: String) -> String { "edit:\(machine.id):\(chatId)" }

    /// The message being edited, kept as it is written: leaving the chat or the app loses none of it.
    func keepEdit(_ chatId: String, _ edit: EditTarget?) {
        historyState.edits[chatId] = edit
        if let edit, let d = try? JSONEncoder().encode(edit) { UserDefaults.standard.set(d, forKey: editKey(chatId)) }
        else { UserDefaults.standard.removeObject(forKey: editKey(chatId)) }
    }

    /// The one left from before, when the chat opens.
    func restoreEdit(_ chatId: String) {
        guard historyState.edits[chatId] == nil, let d = UserDefaults.standard.data(forKey: editKey(chatId)) else { return }
        historyState.edits[chatId] = try? JSONDecoder().decode(EditTarget.self, from: d)
    }

    /// The outbox's way to send one (`Connection.deliver`): under the message's own id, so a repeat after a lost
    /// answer cuts nothing twice. The Mac refuses in words, and then nothing was removed.
    func sendEdit(chatId: String, seq: Int, _ message: [String: JSONValue]) async throws {
        guard historyLevel >= 1 else {
            throw RpcError(code: "unavailable", message: "this Mac's Superagent cannot change a sent message yet, so nothing was removed")
        }
        var params = message
        params["seq"] = .number(Double(seq))
        params["images"] = nil
        params["replyTo"] = nil
        _ = try await history("history.editResend", params, as: JSONValue.self)
    }

    /// The Mac would not cut: the same words as an ordinary message.
    func sendEditAsNew(chatId: String, id: String) {
        changeOutgoing(chatId: chatId, id: id) { $0.edits = nil }
        retry(chatId: chatId, id: id)
    }
}
