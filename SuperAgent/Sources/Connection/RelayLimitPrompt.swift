import Foundation

/// Only transport quota and relay usage can trigger this; provider errors never enter it.
enum RelayLimitPrompt {
    static func isExhausted(state: Connection.State, usage: RelayUsage?) -> Bool {
        state == .quotaExhausted || usage?.isOver == true
    }

    static func offlineUsage(_ text: String) -> RelayUsage? {
        struct Frame: Decodable { let t: String; let reason: String?; let bytes: Int; let limit: Int }
        guard let data = text.data(using: .utf8),
              let frame = try? JSONDecoder().decode(Frame.self, from: data),
              frame.t == "offline", frame.reason == "quota" else { return nil }
        return RelayUsage(day: "", bytes: frame.bytes, limit: frame.limit)
    }

    static func offlineState(_ text: String) -> Connection.State? {
        struct Frame: Decodable { let t: String; let reason: String? }
        guard let data = text.data(using: .utf8),
              let frame = try? JSONDecoder().decode(Frame.self, from: data), frame.t == "offline" else { return nil }
        return frame.reason == "quota" ? .quotaExhausted : .machineOffline
    }
}

