import CryptoKit
import Foundation

/// "Your apps": the person's own apps from their Mac (desktop `main/companion/apps-rpc.ts`). How they are listed, read and
/// saved is in AppsWire, AppSession and YourApps and knows nothing of web views; what draws one is an `AppSurface`
/// (LockedPage). So another way to show an app (a picture from the Mac) can take its place without touching the rest.
struct WireAppList: Codable, Hashable, Sendable {
    struct App: Codable, Hashable, Sendable, Identifiable {
        var id: String, name: String, icon: String, color: String
        var spaceId: String?
    }
    var apps: [App]
    /// How many more somebody else made. They open on the Mac only, and their names are not sent.
    var others: Int
}
struct WireAppFile: Codable, Hashable, Sendable {
    var path: String, type: String, size: Int, hash: String
    var body: String?
}
struct WireAppOpen: Codable, Sendable {
    struct Kept: Codable, Sendable { var rev: String; var bytes: Int; var text: String? }
    var page: String
    var files: [WireAppFile]
    var data: Kept
}
struct WireAppState: Codable, Sendable { var page: String; var data: String; var unsaved: Bool }
struct WireAppPiece: Codable, Sendable { var body: String?; var size: Int?; var changed: Bool? }
struct WireAppSaved: Codable, Sendable {
    var saved: Bool?, data: String?, was: String?
    var unsaved: Bool?, conflict: [String]?, full: Bool?, busy: Bool?, more: Bool?, again: Bool?
}

/// Whoever answers `apps.*`: the Mac, the demo's stand-in, or a test's.
@MainActor
protocol AppsLink: AnyObject {
    var appsReachable: Bool { get }
    func apps(_ method: String, _ params: [String: JSONValue]) async throws -> Data
}
extension AppsLink {
    func apps<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await apps(method, params))
    }
}
extension Connection: AppsLink {
    var appsReachable: Bool { state == .connected }
    func apps(_ method: String, _ params: [String: JSONValue]) async throws -> Data { try await rpcData(method, .object(params)) }
}

/// The same numbers as the Mac's (shared/user-app-data.ts, main/companion/apps-core.ts).
enum AppLimits {
    static let dataBytes = 5 * 1024 * 1024
    static let dataKeys = 5000
    static let keyLength = 300
    /// Letters (UTF-16) in one part of a save.
    static let part = 200_000
    static func fits(_ d: [String: String]) -> Bool {
        d.count <= dataKeys && d.reduce(2) { $0 + $1.key.utf8.count + $1.value.utf8.count + 8 } <= dataBytes
    }
    static func goodKey(_ k: String) -> Bool { !k.isEmpty && k.utf16.count <= keyLength }
    static func goodId(_ id: String) -> Bool { id.utf8.count == 12 && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) } }
}

func appHash(_ d: Data) -> String { String(SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined().prefix(32)) }
func appHash(_ s: String) -> String { appHash(Data(s.utf8)) }

extension String {
    /// In parts of at most `max` UTF-16 letters, never through the middle of one that takes two.
    func parts(_ max: Int) -> [String] {
        var out: [String] = [], from = startIndex
        while from < endIndex {
            var to = utf16.index(from, offsetBy: max, limitedBy: endIndex) ?? endIndex
            if to < endIndex, to.samePosition(in: unicodeScalars) == nil { to = utf16.index(before: to) }
            out.append(String(self[from..<to]))
            from = to
        }
        return out.isEmpty ? [""] : out
    }
}
