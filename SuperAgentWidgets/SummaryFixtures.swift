import Foundation

/// Entirely invented preview data; never connects or creates a pairing.
enum SummaryFixtures {
    static func make(count: Int, now: Date = Date(), offline: Bool = false, stale: Bool = false, titles: Bool = false) -> CompanionSummary {
        let observed = now.addingTimeInterval(stale ? -3600 : -20)
        let items: [CompanionSummary.Item] = (0..<count).map { i in
            .init(id: "sample-chat-\(i)", projectId: "sample-project", requestId: i == 0 ? "sample-request" : nil,
                  state: i == 0 ? .needsYou : i % 4 == 0 ? .ready : .working,
                  updatedAt: observed.addingTimeInterval(Double(-i * 140)), startedAt: observed.addingTimeInterval(-600),
                  title: i == 0 ? "Mehrsprachige Benutzeroberfläche überprüfen" : "Kalender für die nächste Ausstellung vorbereiten",
                  question: nil, completedSteps: i % 3 == 2 ? nil : 3 + i % 4, totalSteps: i % 3 == 2 ? nil : 7)
        }
        return .init(generatedAt: observed, machines: [.init(id: "sample-mac", observedAt: observed,
            connection: offline ? .offline : .connected,
            projects: [.init(id: "sample-project", name: "Atelier Morgenlicht", symbol: nil)], items: items)]).titled(titles)
    }
    /// The Live Activity's states: working, needs you, finished, last seen, Mac away.
    static func work(now: Date = Date()) -> [WorkFacts] {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        return [
            .init(needsYou: 0, working: 3, ready: 4, at: ms - 0.3 * min, until: ms + 9 * min, since: ms - 42 * min, chat: "sample-chat-1"),
            .init(needsYou: 1, working: 2, ready: 4, at: ms - 0.3 * min, until: ms + 9 * min, since: ms - 42 * min, chat: "sample-chat-0", request: "sample-request"),
            .init(needsYou: 0, working: 0, ready: 4, at: ms - 0.3 * min, until: ms + 9 * min, finishedAt: ms - 2 * min),
            .init(needsYou: 0, working: 3, ready: 4, at: ms - 25 * min, until: ms - 15 * min, since: ms - 67 * min, chat: "sample-chat-1"),
            .init(needsYou: 0, working: 3, ready: 4, at: ms - 6 * min, until: ms + 4 * min, since: ms - 48 * min, away: true, chat: "sample-chat-1"),
        ]
    }
}
