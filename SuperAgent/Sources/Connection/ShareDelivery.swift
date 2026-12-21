import Foundation

/// Sends one shared item from the app-group inbox into its chat — a project's
/// Conductor, or any chat the older inbox flow picked — over a connected link.
///
/// One path for both callers: the share sheet (live, while it is on screen)
/// and the app (an item that waited for the Mac). The item's id travels as
/// the message's localId, so if both get to it, the Mac takes it once.
@MainActor
enum ShareDelivery {
    enum Outcome: Equatable { case sent, notConnected, failed(String) }

    /// Items this process is sending right now: the welcome and a foreground can both ask.
    private static var inFlight: Set<String> = []

    static func localId(_ item: ShareInbox.Item) -> String { "share-" + item.id }

    @discardableResult
    static func deliver(_ item: ShareInbox.Item, via conn: Connection) async -> Outcome {
        guard conn.state == .connected else { return .notConnected }
        guard inFlight.insert(item.id).inserted else { return .failed("already sending") }
        defer { inFlight.remove(item.id) }
        do {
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
                target = try await conn.createChat(workspaceId: ws)
            } else {
                return .failed("no destination")
            }
            try await conn.sendMessageNow(chatId: target, text: text, images: images, localId: localId(item))
            ShareInbox.remove(item)
            return .sent
        } catch let e as RpcError {
            return .failed(e.message)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Everything waiting for this Mac, oldest first. Items without a
    /// destination stay for the app's inbox sheet, which asks where.
    static func deliverWaiting(via conn: Connection) async {
        for item in ShareInbox.items() where item.machineId == conn.machine.id && (item.chatId != nil || item.workspaceId != nil) {
            if await deliver(item, via: conn) == .notConnected { return }
        }
    }
}
