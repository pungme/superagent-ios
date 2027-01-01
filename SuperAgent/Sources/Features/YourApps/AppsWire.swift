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
    static func fits(_ d: Entries) -> Bool {
        d.count <= dataKeys && d.reduce(2) { $0 + $1.key.text.utf8.count + $1.value.text.utf8.count + 8 } <= dataBytes
    }
    static func goodKey(_ k: Raw) -> Bool { !k.text.isEmpty && k.text.utf16.count <= keyLength }
    static func goodId(_ id: String) -> Bool { id.utf8.count == 12 && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) } }
}

func appHash(_ d: Data) -> String { String(SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined().prefix(32)) }
func appHash(_ s: Raw) -> String { appHash(Data(s.text.utf8)) }

/// Text the way a page has it: the same only when every byte is. A Swift String calls the two ways to write "é" equal, and
/// then a change from one to the other is never sent, and two entries become one.
struct Raw: Hashable, Comparable, Sendable, Codable, ExpressibleByStringLiteral {
    var text: String
    init(_ s: String) { text = s }
    init(stringLiteral s: String) { text = s }
    init(from d: any Decoder) throws { text = try d.singleValueContainer().decode(String.self) }
    func encode(to e: any Encoder) throws {
        var c = e.singleValueContainer()
        try c.encode(text)
    }
    static func == (a: Raw, b: Raw) -> Bool { a.text.utf8.elementsEqual(b.text.utf8) }
    static func < (a: Raw, b: Raw) -> Bool { a.text.utf8.lexicographicallyPrecedes(b.text.utf8) }
    func hash(into h: inout Hasher) {
        var t = text
        t.withUTF8 { h.combine(bytes: UnsafeRawBufferPointer($0)) }
    }
}
/// What an app keeps. Written as pairs, never as a JSON object: a reader may take two of its names for one.
typealias Entries = [Raw: Raw]
extension Entries {
    var pairs: [[Raw]] { sorted { $0.key < $1.key }.map { [$0.key, $0.value] } }
    init?(pairs: [[Raw]]) {
        self.init()
        for p in pairs { guard p.count == 2 else { return nil }; self[p[0]] = p[1] }
    }
    /// The Mac's own file: one JSON object. NSDictionary tells its names apart by their letters, Swift's would not.
    init?(object data: Data) {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? NSDictionary else { return nil }
        self.init()
        for (k, v) in d { guard let k = k as? NSString, let v = v as? NSString else { return nil }; self[Raw(k as String)] = Raw(v as String) }
    }
}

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
