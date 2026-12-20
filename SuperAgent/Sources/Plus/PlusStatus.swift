import Foundation

/// Where Plus stands for one Mac, from the two sources that know: the relay (the only one that can
/// say Plus is ON, because it is what gives the 5 GB) and the App Store (whether this Apple Account
/// pays for Plus for this Mac). The screen shows exactly one of these, never "on" from a hope.
enum PlusStatus: Equatable {
    /// The relay confirms Plus for this Mac.
    case active(until: Date?)
    /// The purchase was just handed over; waiting for the relay to confirm.
    case switching
    /// The App Store has an active subscription for this Mac, the relay still says free.
    case notOn
    /// Paid, but the Mac can't be reached to confirm it right now.
    case offline
    /// Still asking the App Store or the relay.
    case checking
    /// No subscription: offer one.
    case free

    /// - relayTier: the plan in the relay's latest word (`nil`: none yet this session).
    /// - reachable: connected to the Mac through the relay right now.
    /// - storeHasPlus: the App Store's answer (`nil`: not asked yet).
    /// - justSent: a purchase or a fix was handed over moments ago.
    static func resolve(relayTier: String?, reachable: Bool, storeHasPlus: Bool?, justSent: Bool) -> PlusStatus {
        if relayTier == "plus" { return .active(until: nil) }
        switch storeHasPlus {
        case false?: return .free
        case nil: return .checking
        case true?:
            if justSent { return .switching }
            if relayTier == nil { return reachable ? .checking : .offline }
            return .notOn
        }
    }
}
