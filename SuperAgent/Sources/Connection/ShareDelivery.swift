import Foundation

/// Sends one shared item from the app-group inbox into its chat — a project's
/// Conductor, an agent, any other chat, or a new one — over a connected link.
///
/// One path for both callers: the share sheet (live, while it is on screen)
/// and the app (an item that waited for the Mac). The item's id travels as
/// the message's localId, so if both get to it, the Mac takes it once.
@MainActor
enum ShareDelivery {
    enum Outcome: Equatable { case sent, notConnected, gone, failed(String) }

    /// Items this process is sending right now: the welcome and a foreground can both ask.
    private static var inFlight: Set<String> = []

    static func localId(_ item: ShareInbox.Item) -> String { "share-" + item.id }

    @discardableResult
    static func deliver(_ item: ShareInbox.Item, via conn: Connection) async -> Outcome {
        guard conn.state == .connected else { return .notConnected }
        guard inFlight.insert(item.id).inserted else { return .failed("already sending") }
        defer { inFlight.remove(item.id) }
        do {
            try await hand(item, via: conn)
            ShareInbox.remove(item)
            return .sent
        } catch is Gone {
            letGo(item)
            return .gone
        } catch let e as RpcError {
            return .failed(e.message)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// The chat (or a new chat's project) is no longer on the Mac.
    private struct Gone: Error {}
    private static func there<T>(_ ask: () async throws -> T) async throws -> T {
        do { return try await ask() } catch let e as RpcError where e.code == "not-found" { throw Gone() }
    }

    /// Kept with no destination: the app's inbox sheet asks for another one.
    private static func letGo(_ item: ShareInbox.Item) {
        var item = ShareInbox.current(item)
        item.gone = item.place ?? "The chat it was for"
        item.chatId = nil
        item.workspaceId = nil
        item.spaceId = nil
        item.conductor = nil
        ShareInbox.update(item)
    }

    /// Uploads what has to be uploaded and sends the message; returns once the Mac said it has it.
    private static func hand(_ item: ShareInbox.Item, via conn: Connection) async throws {
        let item = ShareInbox.current(item)
        var lines: [String] = []
        for f in ShareInbox.fileDatas(item) {
            let r = try await conn.uploadFile(name: f.name, data: f.data)
            lines.append("Attached file: " + r.path)
        }
        let shared = ([item.text] + lines).filter { !$0.isEmpty }.joined(separator: "\n")
        let text = ShareInbox.message(note: item.note ?? "", shared: shared)
        let images = ShareInbox.imageDatas(item).map { (mediaType: "image/jpeg", data: $0) }
        let target: String
        if let chatId = item.chatId {
            target = chatId
        } else if let ws = item.workspaceId {
            target = try await there { try await conn.createChat(workspaceId: ws, space: item.spaceId, requestId: localId(item)) }
            // From here on it is for this chat: sent again, it must not make another one.
            var made = item
            made.chatId = target
            ShareInbox.update(made)
        } else {
            throw RpcError(code: "bad-params", message: "no destination")
        }
        try await there { try await conn.sendMessageNow(chatId: target, text: text, images: images, localId: localId(item)) }
    }

    /// Everything waiting for this Mac, oldest first. Items without a
    /// destination stay for the app's inbox sheet, which asks where. True when one lost its
    /// destination now (deleted on the Mac meanwhile) and has to be asked about.
    @discardableResult
    static func deliverWaiting(via conn: Connection) async -> Bool {
        var ask = false
        for item in ShareInbox.items() where item.machineId == conn.machine.id && (item.chatId != nil || item.workspaceId != nil) {
            switch await deliver(item, via: conn) {
            case .notConnected: return ask
            case .gone: ask = true
            case .sent, .failed: break
            }
        }
        return ask
    }

    // MARK: From the share sheet

    /// How it went, as the sheet says it. Everything but `sent` stays in the inbox and goes out, under
    /// the same id, the next time the app is open with the Mac reachable.
    enum Ending: Equatable {
        case sent
        /// The relay said so: the Mac is not on it.
        case offline
        /// The relay's allowance for today is used up.
        case limit
        /// This phone never got a line out.
        case noLine
        /// The Mac was there and no word came back in time: it may have it already.
        case unconfirmed
        /// The chat was deleted on the Mac. Nothing went; it is kept with no destination.
        case gone
        /// The Mac answered, and said no.
        case refused(String)
    }

    /// Send now, for as long as someone may reasonably wait. The line dropping is not the end of it: it
    /// comes back and the item goes again under the same id, which the Mac takes once. "Offline" is only
    /// what the relay says, and only when it still says so a few seconds later (a Mac waking up, or
    /// changing networks, is back on it by then).
    static func sendNow(_ item: ShareInbox.Item, via conn: Connection, patience: TimeInterval? = nil,
                        offlineAfter: TimeInterval = 5) async -> Ending {
        let start = Date()
        // A picture is one message, asked once (a request's own limit is 30 s). A file goes up in
        // slices at about 1 MB a second (`uploadFile`): that long on top.
        let patience = patience ?? 28 + Double(ShareInbox.fileDatas(item).reduce(0) { $0 + $1.data.count }) / 300_000
            // The person was just looking at the list and it is still coming: the answer waits behind it.
            + (conn.listAsked > 0 ? 30 : 0)
        var asked = false
        var offlineSince: Date?
        while Date().timeIntervalSince(start) < patience {
            switch conn.state {
            case .quotaExhausted: return .limit
            case .failed(let why): return .refused(why)
            case .machineOffline:
                let since = offlineSince ?? Date()
                offlineSince = since
                if Date().timeIntervalSince(since) >= offlineAfter { return .offline }
            default: break
            }
            guard conn.canAsk else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            // Not a sign of the Mac by itself: the relay opens the line first and says "offline" after.
            if conn.state == .connected { offlineSince = nil }
            asked = true
            let left = patience - Date().timeIntervalSince(start)
            switch await limited(left, { await attempt(item, via: conn) }) {
            case nil: return .unconfirmed
            case .sent?: return .sent
            case .again?: try? await Task.sleep(for: .milliseconds(300))
            case .gone?: return .gone
            case .no(let why)?: return .refused(why)
            }
        }
        return offlineSince != nil ? .offline : asked ? .unconfirmed : .noLine
    }

    private enum Attempt: Sendable { case sent, again, gone, no(String) }

    private static func attempt(_ item: ShareInbox.Item, via conn: Connection) async -> Attempt {
        do {
            try await hand(item, via: conn)
            ShareInbox.remove(item)
            return .sent
        } catch let e as RpcError where [RpcError.dropped, "timeout", "closed", "unavailable"].contains(e.code) {
            return .again
        } catch is Gone {
            letGo(item)
            return .gone
        } catch {
            return .no(error.localizedDescription)
        }
    }

    /// `work`'s answer, or nil once the time is up (it is left to finish by itself).
    private static func limited(_ seconds: TimeInterval, _ work: @escaping @MainActor () async -> Attempt) async -> Attempt? {
        await withCheckedContinuation { (c: CheckedContinuation<Attempt?, Never>) in
            var waiting: CheckedContinuation<Attempt?, Never>? = c
            let clock = Task { @MainActor in
                try? await Task.sleep(for: .seconds(max(0, seconds)))
                waiting?.resume(returning: nil)
                waiting = nil
            }
            Task { @MainActor in
                let r = await work()
                clock.cancel()
                waiting?.resume(returning: r)
                waiting = nil
            }
        }
    }
}
