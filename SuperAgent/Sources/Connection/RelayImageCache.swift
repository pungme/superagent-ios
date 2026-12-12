import Foundation
import CryptoKit
import os

/// Pictures that came through the relay, kept on this phone so the same bytes
/// are never pulled twice.
///
/// A reply's pictures (an agent's screenshots, a thumbnail of a PDF) are laid out
/// when the conversation opens, and each one is a file read through the relay of
/// up to ~800 KB on the wire. They were kept in memory at best — so reopening a
/// chat, relaunching the app, or the system reclaiming memory pulled them all
/// again, which is how a phone that does nothing but look at its agents spends
/// the relay's daily byte budget. Memory first, then a folder in Caches (the
/// system may reclaim it; the next look just fetches again).
/// One line per picture or PDF page that really crossed the relay (a cache miss), so a
/// relaunch that shows the same chat can be seen to cost none:
/// `log stream --predicate 'subsystem == "superagent.relay"'`.
enum RelayFetchLog {
    private static let logger = Logger(subsystem: "superagent.relay", category: "fetch")
    static func note(_ what: String, _ path: String) {
        logger.notice("RELAYFETCH \(what, privacy: .public) \((path as NSString).lastPathComponent, privacy: .public)")
    }
}

enum RelayImageCache {
    /// Where the files live. Tests point it somewhere of their own.
    nonisolated(unsafe) static var root: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("relay-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Over this much on disk, the oldest files go.
    static let diskBudget = 120_000_000

    private nonisolated(unsafe) static let memory: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>(); c.totalCostLimit = 40_000_000; return c
    }()

    /// A name for what is cached: the same file in the same chat on the same Mac.
    static func key(machine: String, chatId: String, path: String) -> String {
        let digest = SHA256.hash(data: Data("\(machine)|\(chatId)|\(path)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func get(_ key: String) -> Data? {
        if let hit = memory.object(forKey: key as NSString) { return hit as Data }
        guard let url = root?.appendingPathComponent(key), let data = try? Data(contentsOf: url) else { return nil }
        memory.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        return data
    }

    static func set(_ key: String, _ data: Data) {
        memory.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        guard let url = root?.appendingPathComponent(key) else { return }
        Task.detached(priority: .utility) {
            try? data.write(to: url, options: .atomic)
            trim()
        }
    }

    static func remove(_ key: String) {
        memory.removeObject(forKey: key as NSString)
        if let url = root?.appendingPathComponent(key) { try? FileManager.default.removeItem(at: url) }
    }

    /// Delete the oldest files until the folder is back under its budget.
    static func trim(budget: Int = diskBudget) {
        guard let root,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        var items = files.compactMap { u -> (URL, Date, Int)? in
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return (u, v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0)
        }
        var total = items.reduce(0) { $0 + $1.2 }
        guard total > budget else { return }
        items.sort { $0.1 < $1.1 }
        for (u, _, size) in items where total > budget {
            try? FileManager.default.removeItem(at: u)
            total -= size
        }
    }
}

extension Connection {
    /// An image the Mac holds, as its phone-sized JPEG: from this phone when it
    /// has been fetched before, else through the relay once.
    @MainActor
    func cachedFileImage(workspaceId: String, chatId: String, path: String) async -> Data? {
        let key = RelayImageCache.key(machine: machine.id, chatId: chatId, path: path)
        if let hit = RelayImageCache.get(key) { return hit }
        RelayFetchLog.note("image", path)
        guard case let .image(_, _, _, b64)? = try? await readFile(workspaceId: workspaceId, path: path, chatId: chatId),
              let data = Data(base64Encoded: b64) else { return nil }
        RelayImageCache.set(key, data)
        return data
    }

    /// The Mac's thumbnail of one picture on a message, fetched once.
    @MainActor
    func cachedChatImage(messageId: String, index: Int) async -> Data? {
        let key = RelayImageCache.key(machine: machine.id, chatId: "sent", path: "\(messageId)#\(index)")
        if let hit = RelayImageCache.get(key) { return hit }
        RelayFetchLog.note("sent-thumb", "\(messageId)#\(index)")
        guard let wire = try? await chatImage(messageId: messageId, index: index),
              let data = Data(base64Encoded: wire.data) else { return nil }
        RelayImageCache.set(key, data)
        return data
    }
}
