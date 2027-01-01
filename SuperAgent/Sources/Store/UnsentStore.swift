import Foundation

/// One thing written on this phone that its Mac does not have yet, as it is kept on disk.
struct Kept: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case message, held, saved, report
        /// A saved prompt taken away here that the Mac may still hold: its list must not bring it back.
        case removed
    }
    var kind: Kind
    var id: String
    var chatId: String
    var text: String
    /// When it was written (ms).
    var at: Double
    /// Why the last attempt failed; nil while it waits.
    var why: String?
    /// It was on its way when this was written.
    var going = false
    /// The Mac may have it all the same.
    var unsure = false
    /// Attempts made on its own, for what stops trying after a few.
    var tries = 0

    // A message's own.
    var model: String?
    var mode: String?
    var replyTo: ReplyQuote?
    /// Media types; the bytes are files of their own beside this one.
    var images: [String]?
    var triedAt: Double?
    var route: AgentRoute?
    /// Edit & resend: the message it replaces.
    var edits: Int?
    // A report's own.
    var title: String?
    // A removed prompt's own: the Mac's id for it, when known.
    var macId: String?

    var name: String { kind.rawValue + "-" + id }
}

/// Unsent words on this phone's disk, per Mac, until the Mac has them (code audit B1: they lived in
/// memory only, so an app closed by iOS lost them while the screen said "Saved on this phone").
///
/// In the Mac's folder of the offline cache, so unpairing takes them too, and protected like the
/// chats there; left out of backups, since a restored copy could send something a second time.
/// Written at once and not from a background task: the box is emptied right after.
struct UnsentStore: Sendable {
    let dir: URL

    init(machineId: String) {
        dir = OfflineCache.folder(machineId).appendingPathComponent("unsent", isDirectory: true)
    }

    private func file(_ name: String) -> URL { dir.appendingPathComponent(name + ".json") }
    private func picture(_ name: String, _ n: Int) -> URL { dir.appendingPathComponent("\(name).\(n).img") }

    /// What is kept, oldest first, and whether some of it could not be read yet (a phone not unlocked
    /// since it started). `skip`: names already held.
    func load(skip: Set<String> = []) -> (items: [(kept: Kept, images: [Data])], unread: Bool) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return ([], false) }
        var items: [(kept: Kept, images: [Data])] = [], unread = false
        for n in names where n.hasSuffix(".json") && !skip.contains(String(n.dropLast(5))) {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(n)) else { unread = true; continue }
            guard let k = try? JSONDecoder().decode(Kept.self, from: data) else { continue }
            let pictures = (k.images ?? []).indices.map { try? Data(contentsOf: picture(k.name, $0)) }
            // Never without its pictures: a message that says "this one" must not go alone.
            guard !pictures.contains(where: { $0 == nil }) else { unread = true; continue }
            items.append((k, pictures.compactMap { $0 }))
        }
        return (items.sorted { $0.kept.at < $1.kept.at }, unread)
    }

    /// `images`: only for one not written before; its pictures never change.
    @discardableResult
    func write(_ k: Kept, images: [Data]?) -> Bool {
        do {
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                var d = dir, v = URLResourceValues()
                v.isExcludedFromBackup = true
                try d.setResourceValues(v)
            }
            let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            // Pictures first: the message file is what says they belong to something.
            for (n, data) in (images ?? []).enumerated() { try data.write(to: picture(k.name, n), options: options) }
            try JSONEncoder().encode(k).write(to: file(k.name), options: options)
            return true
        } catch {
            return false
        }
    }

    func remove(_ k: Kept) {
        try? FileManager.default.removeItem(at: file(k.name))
        for n in (k.images ?? []).indices { try? FileManager.default.removeItem(at: picture(k.name, n)) }
    }
}
