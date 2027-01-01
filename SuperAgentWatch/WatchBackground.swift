import WatchKit
import WatchConnectivity

/// Complete the system's connectivity wake after queued count snapshots have been consumed.
@MainActor
final class WatchBackground: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            guard task is WKWatchConnectivityRefreshBackgroundTask else {
                task.setTaskCompletedWithSnapshot(false)
                continue
            }
            Task { @MainActor in
                // No network work here. WCSession drains a small replacement context; give its
                // delegate a turn before finishing. Always complete within the background budget.
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(500))
                    if WCSession.default.activationState == .activated && !WCSession.default.hasContentPending { break }
                }
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
