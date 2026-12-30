import Foundation

/// A single reduced snapshot. Never includes the pairing store or credentials.
enum CompanionSummaryStore {
    static let group = "group.dev.pungme.superagent.ios"
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("companion-summary-v1.json")
    }
    static func load() -> CompanionSummary {
        guard let url, let data = try? Data(contentsOf: url), data.count < 2_000_000,
              let value = try? JSONDecoder().decode(CompanionSummary.self, from: data),
              let valid = value.validated() else { return .empty }
        return valid
    }
    static func save(_ summary: CompanionSummary) throws {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let data = try JSONEncoder().encode(summary)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutableURL.setResourceValues(values)
    }
    static func remove(machineId: String) throws {
        var summary = load()
        summary.machines.removeAll { $0.id == machineId }
        if summary.machines.isEmpty, let url, FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        } else { try save(summary) }
    }
}
