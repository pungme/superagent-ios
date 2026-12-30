import ActivityKit
import Foundation

/// No title, question, command, key name or project name can enter a Lock Screen activity.
struct WorkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var needsYou: Int
        var working: Int
        var ready: Int
        var observedAt: Date
        var completedSteps: Int?
        var totalSteps: Int?
        var route: URL?
        var ended = false
    }
    var startedAt: Date
}
