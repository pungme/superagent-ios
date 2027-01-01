import Foundation

/// Where a share lands before anyone decides what to do with it.
///
/// The share extension writes here and knows nothing else — no relay, no
/// chats, no network. The app reads it when it next comes forward and asks
/// the user where the item should go. Items survive until they are used or
/// deleted, so "share now, decide in another session later" is the normal
/// path, not a special case.
///
/// This file is compiled into BOTH the app and the extension; keep it free
/// of anything but Foundation.
enum ShareInbox {
    /// Must match the app-group in both targets' entitlements.
    static let groupId = "group.dev.pungme.superagent.ios"

    struct Item: Codable, Identifiable, Hashable {
        var id: String
        /// The shared words: a URL as its absolute string, or the text itself.
        var text: String
        /// File name (inside the inbox directory) of the shared image, if any.
        var imageFile: String?
        /// New shares keep every selected image in one message. `imageFile`
        /// remains above so inboxes written by older builds still decode.
        var imageFiles: [String]? = nil
        var ts: Double
        /// Where this should go, when the share sheet already decided: the
        /// app delivers it silently on next launch instead of asking. nil
        /// chatId means "a new chat in that workspace".
        var machineId: String?
        var workspaceId: String?
        var chatId: String?
        /// The user's words, typed in the share sheet, sent above the item.
        var note: String?
        /// Files shared beside the words (a PDF, a document): uploaded to the
        /// Mac first, their paths sent as text, as the chat's own attach does.
        var files: [File]? = nil
        /// Aimed at a project's Conductor from the share sheet: the app shows
        /// it waiting in that Conductor and sends it as soon as the Mac is back.
        var conductor: Bool? = nil
        /// The workspace a new chat with no project goes in.
        var spaceId: String? = nil
        /// What the destination is called, for saying where it was going.
        var place: String? = nil
        /// The same, once it was deleted before this arrived: the item then has no destination,
        /// and the app asks for another one.
        var gone: String? = nil
        /// The first chat it was sent to. To another one it is another message (ShareDelivery.localId).
        var firstChat: String? = nil
        /// Where it was sent with no answer: it may be there already.
        var maybeIn: String? = nil

        struct File: Codable, Hashable {
            /// The name the person sees, as the sharing app gave it.
            var name: String
            /// Its bytes, inside the inbox directory.
            var stored: String
        }
    }

    static var dir: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupId)?
            .appendingPathComponent("inbox", isDirectory: true)
    }

    @discardableResult
    static func save(text: String, imageData: Data? = nil, destination: Item? = nil) -> Item? {
        save(text: text, imageDatas: imageData.map { [$0] } ?? [], destination: destination)
    }

    @discardableResult
    static func save(text: String, imageDatas: [Data], sharedFiles: [(name: String, data: Data)] = [],
                     destination: Item? = nil) -> Item? {
        guard let dir else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UUID().uuidString
        var item = Item(id: id, text: text, imageFile: nil, ts: Date().timeIntervalSince1970)
        if let destination {
            item.machineId = destination.machineId
            item.workspaceId = destination.workspaceId
            item.chatId = destination.chatId
            item.note = destination.note
            item.conductor = destination.conductor
            item.spaceId = destination.spaceId
            item.place = destination.place
        }
        var files: [String] = []
        for (index, imageData) in imageDatas.enumerated() {
            let name = id + "-\(index).img"
            if (try? imageData.write(to: dir.appendingPathComponent(name))) != nil {
                files.append(name)
            }
        }
        item.imageFiles = files.isEmpty ? nil : files
        var kept: [Item.File] = []
        for (index, file) in sharedFiles.enumerated() {
            let stored = id + "-file\(index)"
            if (try? file.data.write(to: dir.appendingPathComponent(stored))) != nil {
                kept.append(.init(name: file.name, stored: stored))
            }
        }
        item.files = kept.isEmpty ? nil : kept
        if let data = try? JSONEncoder().encode(item) {
            try? data.write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
        }
        return item
    }

    /** Re-write an item (e.g. a destination decided in the share sheet). One that has gone out stays gone. */
    static func update(_ item: Item) {
        guard let dir, let data = try? JSONEncoder().encode(item) else { return }
        let file = dir.appendingPathComponent(item.id + ".json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// The item as it is kept now: the app and the share sheet may both have it, and one wrote where it goes.
    static func current(_ item: Item) -> Item {
        guard let dir, let data = try? Data(contentsOf: dir.appendingPathComponent(item.id + ".json")) else { return item }
        return (try? JSONDecoder().decode(Item.self, from: data)) ?? item
    }

    /// Still here: not sent and not deleted meanwhile.
    static func has(_ item: Item) -> Bool {
        dir.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(item.id + ".json").path) } ?? false
    }

    static func items() -> [Item] {
        guard let dir,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path)
        else { return [] }
        return names.filter { $0.hasSuffix(".json") }
            .compactMap { name -> Item? in
                guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
                return try? JSONDecoder().decode(Item.self, from: data)
            }
            .sorted { $0.ts < $1.ts }
    }

    static func imageData(_ item: Item) -> Data? {
        imageDatas(item).first
    }

    static func imageDatas(_ item: Item) -> [Data] {
        guard let dir else { return [] }
        let files = item.imageFiles ?? item.imageFile.map { [$0] } ?? []
        return files.compactMap { try? Data(contentsOf: dir.appendingPathComponent($0)) }
    }

    static func fileDatas(_ item: Item) -> [(name: String, data: Data)] {
        guard let dir else { return [] }
        return (item.files ?? []).compactMap { f in
            (try? Data(contentsOf: dir.appendingPathComponent(f.stored))).map { (name: f.name, data: $0) }
        }
    }

    /// The words that go to the agent: the note on top, then what was shared.
    static func message(note: String, shared: String) -> String {
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = shared.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty { return body }
        return body.isEmpty ? words : words + "\n\n" + body
    }

    static func remove(_ item: Item) {
        guard let dir else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(item.id + ".json"))
        if let file = item.imageFile {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
        }
        for file in item.imageFiles ?? [] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
        }
        for file in item.files ?? [] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(file.stored))
        }
    }
}
