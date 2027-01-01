import SwiftUI
import WatchConnectivity
import WidgetKit

@MainActor @Observable
final class WatchStore: NSObject, WCSessionDelegate {
    var summary = WatchCountCache.read()
    var phoneReachable = false
    var busy = false
    var note: String?
    var pending: WatchRequest?
    var demo = false

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-watchJoinedSnapshot"),
           let data = try? Data(contentsOf: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("watch-joined.json")),
           let reply = try? JSONDecoder().decode(WatchReply.self, from: data) {
            accept(reply)
            demo = true // The replay cannot dispatch any message.
            phoneReachable = true
        }
        if let n = ProcessInfo.processInfo.arguments.firstIndex(of: "-watchFixture") {
            let args = ProcessInfo.processInfo.arguments
            useDemo(count: n + 1 < args.count ? Int(args[n + 1]) ?? 17 : 17)
        }
        #endif
    }
    func hidePrivateText() { summary = summary.watchCountsOnly }
    func refresh() async {
        let reply = await exchange(.init(operation: .refresh, id: UUID(), createdAt: Date()))
        if let reply { accept(reply) }
    }
    func accept(_ reply: WatchReply) {
        if let value = reply.summary?.validated() {
            if demo {
                // Real data ends the demo; an iPhone with no Mac paired has none to show.
                guard !value.machines.isEmpty else { return }
                demo = false
                pending = nil
                note = nil
            }
            // An unconfirmed message stays pending through a refresh, so it is checked, not sent again.
            summary = value
            WatchCountCache.write(value)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    func send(_ request: WatchRequest) async {
        pending = request
        busy = true
        defer { busy = false }
        guard !demo else { note = "Demo only. Nothing was sent."; return }
        let reply = await exchange(request)
        note = reply?.note ?? "Delivery not confirmed. Check again with the same message."
        if reply?.outcome == .sent { pending = nil }
    }
    private func exchange(_ request: WatchRequest) async -> WatchReply? {
        let session = WCSession.default
        let reachable = session.activationState == .activated && session.isReachable
        if !demo { phoneReachable = reachable }
        guard reachable, let data = try? JSONEncoder().encode(request) else {
            let away = "iPhone unavailable. Bring it nearby and open Superagent."
            if !demo { note = away }
            return .init(outcome: .notSent, note: away)
        }
        return await withCheckedContinuation { continuation in
            // WatchConnectivity calls these on its own queue. Without @Sendable they belong to the main actor, and
            // Swift 6 ends the app the moment the iPhone answers.
            session.sendMessageData(data, replyHandler: { @Sendable data in
                continuation.resume(returning: try? JSONDecoder().decode(WatchReply.self, from: data))
            }, errorHandler: { @Sendable _ in continuation.resume(returning: nil) })
        }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        Task { @MainActor in
            if !self.demo { self.phoneReachable = reachable }
            await self.refresh()
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in if !self.demo { self.phoneReachable = reachable } }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["summary"] as? Data,
              let value = try? JSONDecoder().decode(CompanionSummary.self, from: data),
              let value = value.validated() else { return }
        Task { @MainActor in
            self.accept(.init(outcome: .snapshot, summary: value.watchCountsOnly))
        }
    }
    func leaveDemo() {
        demo = false
        summary = WatchCountCache.read()
        pending = nil
        note = nil
        Task { await refresh() }
    }
    func useDemo(count: Int = 17) {
        demo = true
        phoneReachable = true
        let date = Date()

        let states: [CompanionSummary.WorkState] = [.needsYou, .working, .ready, .done, .waiting]
        summary = .init(generatedAt: date, machines: [.init(id: "demo", observedAt: date,
            connection: .connected,
            projects: [.init(id: "garden", name: "Community garden", symbol: "leaf.fill")],
            items: (0..<max(0, min(count, 100))).map { i in
                .init(id: "demo-\(i)", projectId: "garden", state: states[i % states.count], updatedAt: date,
                      title: i == 0 ? "Agree on watering times for the community garden" : ["Prepare the weekly plan", "Plan the new flower beds", "Write the season report"][i % 3])
            })])
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-stale") { summary.machines[0].observedAt = date.addingTimeInterval(-172800) }
        if args.contains("-macOffline") { summary.machines[0].connection = .offline }
        if args.contains("-noIcon") { summary.machines[0].projects[0].symbol = nil }
        if args.contains("-phoneAway") { phoneReachable = false }
        #endif
    }
}
