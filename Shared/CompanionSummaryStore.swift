import Foundation

/// A single reduced snapshot. Never includes the pairing store or credentials.
enum CompanionSummaryStore {
    static let group = "group.dev.pungme.superagent.ios"
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("companion-summary-v1.json")
    }
    static func load(from file: URL? = url, now: Date = Date()) -> CompanionSummary {
        read(file)?.dropExpired(at: now) ?? .empty
    }
    private static func read(_ file: URL?) -> CompanionSummary? {
        guard let file, let data = try? Data(contentsOf: file), data.count < 2_000_000 else { return nil }
        return try? JSONDecoder().decode(CompanionSummary.self, from: data).validated()
    }
    static func save(_ summary: CompanionSummary, to file: URL? = url, now: Date = Date()) throws {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        guard !summary.machines.isEmpty else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        let data = try JSONEncoder().encode(summary.dropExpired(at: now))
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var mutableURL = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutableURL.setResourceValues(values)
    }
    static func remove(machineId: String, from file: URL? = url) throws {
        var summary = load(from: file)
        summary.machines.removeAll { $0.id == machineId }
        try save(summary, to: file)
    }
    /// Takes old titles and ids off the disk, not only off the screen. The widget calls it too,
    /// so it also happens while the app stays closed.
    static func cleanUp(_ file: URL? = url, now: Date = Date()) {
        guard let old = read(file) else { return }
        let kept = old.dropExpired(at: now)
        if kept != old { try? save(kept, to: file, now: now) }
    }
}
