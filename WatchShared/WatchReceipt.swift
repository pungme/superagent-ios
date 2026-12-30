import Foundation
import CryptoKit

/// Durable at-most-once dispatch. An uncertain RPC is never sent a second time, even after the
/// phone restarts. The Mac's localId dedup is additional protection, not our only protection.
struct WatchReceipt: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case attempted, sent }
    var id: UUID
    var machineId: String
    var fingerprint: String
    var createdAt: Date
    var state: State
    init(_ request: WatchRequest) throws {
        id = request.id
        machineId = request.machineId ?? ""
        fingerprint = try Self.fingerprint(request)
        createdAt = request.createdAt
        state = .attempted
    }
    func matches(_ request: WatchRequest) -> Bool { fingerprint == (try? Self.fingerprint(request)) }
    private static func fingerprint(_ request: WatchRequest) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return SHA256.hash(data: try encoder.encode(request)).map { String(format: "%02x", $0) }.joined()
    }
}
