import Foundation

/// Only transport quota and relay usage can trigger this; provider errors never enter it.
enum RelayLimitPrompt {
    static func isExhausted(state: Connection.State, usage: RelayUsage?) -> Bool {
        state == .quotaExhausted || usage?.isOver == true
    }

    /// The plan comes from today's usage when the relay sent one; otherwise from the plan this Mac was
    /// last seen on; otherwise free, as an old relay that names no plan is (`RelayUsage.tier`). Only a
    /// free plan is upsold: Plus and any plan this build doesn't know never are.
    static func offersUpgrade(state: Connection.State, usage: RelayUsage?, lastKnownTier: String? = nil) -> Bool {
        isExhausted(state: state, usage: usage) && (usage?.tier ?? lastKnownTier ?? "free") == "free"
    }

    private static func tierKey(_ machineId: String) -> String { "relayTier.\(machineId)" }

    static func rememberTier(_ tier: String?, machineId: String, defaults: UserDefaults = .standard) {
        guard !machineId.isEmpty else { return }
        defaults.set(tier, forKey: tierKey(machineId))
    }

    static func rememberedTier(machineId: String, defaults: UserDefaults = .standard) -> String? {
        machineId.isEmpty ? nil : defaults.string(forKey: tierKey(machineId))
    }

    static func offlineUsage(_ text: String) -> RelayUsage? {
        struct Frame: Decodable { let t: String; let reason: String?; let tier: String; let bytes: Int; let limit: Int }
        guard let data = text.data(using: .utf8),
              let frame = try? JSONDecoder().decode(Frame.self, from: data),
              frame.t == "offline", frame.reason == "quota" else { return nil }
        return RelayUsage(day: "", bytes: frame.bytes, limit: frame.limit, tier: frame.tier)
    }

    static func offlineState(_ text: String) -> Connection.State? {
        struct Frame: Decodable { let t: String; let reason: String? }
        guard let data = text.data(using: .utf8),
              let frame = try? JSONDecoder().decode(Frame.self, from: data), frame.t == "offline" else { return nil }
        return frame.reason == "quota" ? .quotaExhausted : .machineOffline
    }
}

