import Foundation

/// What the phone remembers about a Mac between launches: the sidebar, the
/// conversation list and the recent transcript of chats you opened. With the
/// Mac asleep the app still reads; nothing here is ever sent anywhere (but UnsentStore's own folder in it).
enum OfflineCache {
    private static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("cache", isDirectory: true)
    }()

    /// The list (projects, conversations, workspaces, Conductors) is kept in the app group: the share sheet shows
    /// the same one, from the same files. Everything else stays the app's own.
    private static let listNames: Set<String> = ["machine", "tree", "chats", "splits", "spaces", "conductors", "worktrees"]
    private static let listRoot = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: ShareInbox.groupId)?
        .appendingPathComponent("list", isDirectory: true)

    /// Events kept per chat; older ones come back from the Mac on demand.
    static let transcriptLimit = 400

    private static func url(_ machineId: String, _ name: String) -> URL {
        (listNames.contains(name) ? listFolder(machineId) : folder(machineId)).appendingPathComponent(name + ".json")
    }
    private static func listFolder(_ machineId: String) -> URL {
        listRoot?.appendingPathComponent(machineId, isDirectory: true) ?? folder(machineId)
    }

    static func folder(_ machineId: String) -> URL { root.appendingPathComponent(machineId, isDirectory: true) }

    static func load<T: Decodable>(_ machineId: String, _ name: String, as type: T.Type) -> T? {
        // Builds before 2026-12-27 kept the list in the app's own folder.
        guard let data = (try? Data(contentsOf: url(machineId, name)))
                ?? (try? Data(contentsOf: folder(machineId).appendingPathComponent(name + ".json"))) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Encodes and writes off the main thread: a busy turn would otherwise
    /// re-encode the whole transcript between frames.
    static func save<T: Encodable & Sendable>(_ machineId: String, _ name: String, _ value: T) {
        let target = url(machineId, name)
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            try? data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    static func removeTranscript(_ machineId: String, chatId: String) {
        try? FileManager.default.removeItem(at: url(machineId, "chat-" + chatId))
    }

    /// Everything about one Mac — for when it's unpaired.
    static func remove(_ machineId: String) {
        try? FileManager.default.removeItem(at: folder(machineId))
        try? FileManager.default.removeItem(at: listFolder(machineId))
        ListLook.forget(machineId)
    }
}
