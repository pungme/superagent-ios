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
}
