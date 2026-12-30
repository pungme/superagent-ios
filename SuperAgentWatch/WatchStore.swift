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
            demo = true // The replay cannot dispatch any message.
            phoneReachable = true
            accept(reply)
        }
        if let n = ProcessInfo.processInfo.arguments.firstIndex(of: "-watchFixture") {
            let args = ProcessInfo.processInfo.arguments
            useDemo(count: n + 1 < args.count ? Int(args[n + 1]) ?? 17 : 17)
        }
        #endif
    }
    func hidePrivateText() { summary = summary.watchCountsOnly }
    func refresh() async {
        guard !demo else { return }
        let reply = await exchange(.init(operation: .refresh, id: UUID(), createdAt: Date()))
        if let reply { accept(reply) }
    }
    func accept(_ reply: WatchReply) {
        if let value = reply.summary?.validated() {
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
        phoneReachable = session.activationState == .activated && session.isReachable
        guard phoneReachable, let data = try? JSONEncoder().encode(request) else {
            note = "iPhone unavailable. Bring it nearby and open Superagent."
            return .init(outcome: .notSent, note: note)
        }
        return await withCheckedContinuation { continuation in
            session.sendMessageData(data, replyHandler: { data in
                continuation.resume(returning: try? JSONDecoder().decode(WatchReply.self, from: data))
            }, errorHandler: { _ in continuation.resume(returning: nil) })
        }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        Task { @MainActor in self.phoneReachable = reachable; await self.refresh() }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.phoneReachable = reachable }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["summary"] as? Data,
              let value = try? JSONDecoder().decode(CompanionSummary.self, from: data),
              let value = value.validated() else { return }
        Task { @MainActor in
            guard !self.demo else { return }
            self.summary = value.watchCountsOnly
            WatchCountCache.write(value)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    func useDemo(count: Int = 17) {
        demo = true
        phoneReachable = true
        let args = ProcessInfo.processInfo.arguments
        let old = args.contains("-stale")
        let date = Date().addingTimeInterval(old ? -7200 : 0)
        let states: [CompanionSummary.WorkState] = [.needsYou, .working, .ready, .done, .waiting]
        summary = .init(generatedAt: date, machines: [.init(id: "demo", observedAt: date,
            connection: args.contains("-macOffline") ? .offline : .connected,
            projects: [.init(id: "garden", name: "Gemeinschaftsgarten", symbol: args.contains("-noIcon") ? nil : "leaf.fill")],
            items: (0..<max(0, min(count, 100))).map { i in
                .init(id: "demo-\(i)", projectId: "garden", state: states[i % states.count], updatedAt: date,
                      title: i == 0 ? "Bewässerungszeit für den Gemeinschaftsgarten abstimmen" : ["Wochenplan vorbereiten", "Neue Beete planen", "Bericht ist fertig"][i % 3])
            })])
        if args.contains("-phoneAway") { phoneReachable = false }
    }
}
