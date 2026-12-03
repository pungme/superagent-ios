import Foundation

/// When a closed agent is deleted by the Mac's automatic cleanup, in the Mac's words
/// (`deletesLabel` / `closedRuleLine` in the desktop's shared/conductor-cleanup.ts; keep them
/// word for word). The Mac decides; the phone only reads `deletesAt` / `keptReason` /
/// `cleanupDays` / `cleanupAsks` from `conductor.get` and words them the same way.
enum ConductorCleanupWords {
    /// "deletes in 5 days", "deletes tomorrow", "deletes today"; once due "deletes soon" (the next
    /// daily run takes it), or "waits for your OK" before the person's first OK of a clean-up.
    static func deletesLabel(at: Double, now: Date = Date(), asks: Bool = false, calendar: Calendar = .current) -> String {
        let due = Date(timeIntervalSince1970: at / 1000)
        if due <= now { return asks ? "waits for your OK" : "deletes soon" }
        let n = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
        if n <= 0 { return "deletes today" }
        if n == 1 { return "deletes tomorrow" }
        return "deletes in \(n) days"
    }

    /// The line on top of Closed.
    static func closedRuleLine(days: Int, asks: Bool = false) -> String {
        days > 0 ? "Closed agents are deleted after \(days) days\(asks ? " (asks first)" : "")" : "Kept until you delete them"
    }

    /// A closed card's word: why the cleanup keeps it, else when it deletes it; nothing when the
    /// cleanup is Off, the agent is open, or the Mac is too old to say.
    static func word(for s: WireConductorSession, days: Int?, asks: Bool, now: Date = Date()) -> String? {
        guard s.status == "closed", let days, days > 0 else { return nil }
        if let k = s.keptReason, !k.isEmpty { return k }
        guard let at = s.deletesAt else { return nil }
        return deletesLabel(at: at, now: now, asks: asks)
    }
}
