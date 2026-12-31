import Foundation

/// Reduction at the trusted, decrypted boundary. Never copies approval text or transcripts.
enum CompanionSummaryBuilder {
    static func item(_ session: WireConductorSession, projectId: String) -> CompanionSummary.Item? {
        let state: CompanionSummary.WorkState
        switch session.group {
        case .needsYou: state = .needsYou
        case .working: state = .working
        case .ready: state = .ready
        case .done: state = .done
        case .idle, .later: state = .waiting
        case .closed, .stopped: return nil
        }
        let total = session.progress?.total
        let done = session.progress?.done
        let validProgress = total != nil && done != nil && total! > 0 && done! >= 0 && done! <= total!
        return .init(id: session.chatId, projectId: projectId, requestId: session.approval?.requestId,
                     state: state, updatedAt: Date(timeIntervalSince1970: session.activityAt / 1000),
                     title: String(session.title.prefix(120)), question: nil,
                     completedSteps: validProgress ? done : nil, totalSteps: validProgress ? total : nil)
    }
}
