import Foundation
import WatchConnectivity
import UserNotifications
import UIKit

/// Watch messages use the phone's existing encrypted connection. No keys cross WCSession.
@MainActor
final class WatchCompanion: NSObject, WCSessionDelegate {
    static let shared = WatchCompanion()
    private weak var app: AppState?
    private var inFlight = Set<UUID>()
    private var receipts: [UUID: WatchReceipt] = [:]
    private var receiptsLoaded = false
    private var receiptURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch-message-receipts.json")
    }
    private func loadReceipts() throws {
        guard !receiptsLoaded else { return }
        if FileManager.default.fileExists(atPath: receiptURL.path) {
            let saved = try JSONDecoder().decode([WatchReceipt].self, from: Data(contentsOf: receiptURL))
            receipts = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        receiptsLoaded = true
    }
    private func saveReceipts() throws {
        let cutoff = Date().addingTimeInterval(-86400)
        receipts = receipts.filter { $0.value.createdAt > cutoff }
        try FileManager.default.createDirectory(at: receiptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(receipts.values)).write(to: receiptURL, options: [.atomic, .completeFileProtection])
    }
    private var snapshot = CompanionSummary.empty

    func start(_ app: AppState) {
        self.app = app
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func invalidate(machineId: String? = nil) {
        if let machineId, (try? loadReceipts()) != nil {
            receipts = receipts.filter { $0.value.machineId != machineId }; try? saveReceipts()
        }
        snapshot = .empty
        publish(.empty)
    }
    private func publish(_ value: CompanionSummary) {
        guard WCSession.default.activationState == .activated,
              let data = try? JSONEncoder().encode(value.watchCountsOnly) else { return }
        try? WCSession.default.updateApplicationContext(["summary": data])
    }
    /// Consumes #795's phone-produced snapshot; never invents a second collector.
    private func refresh() async -> CompanionSummary {
        guard let app else { return .empty }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let privateText = (settings.showPreviewsSetting == .always || settings.showPreviewsSetting == .whenAuthenticated)
            && UIApplication.shared.isProtectedDataAvailable
        let paired = Set(app.machines.map(\.id))
        let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.pungme.superagent.ios")?
            .appendingPathComponent("companion-summary-v1.json")
        var value = CompanionSummary.empty
        if let url, let data = try? Data(contentsOf: url), data.count < 2_000_000,
           let decoded = try? JSONDecoder().decode(CompanionSummary.self, from: data), let valid = decoded.validated() {
            value = valid
        }
        value.machines.removeAll { !paired.contains($0.id) }
        // Request IDs and question text are never sent to Watch: every answer stays on iPhone.
        for m in value.machines.indices {
            for i in value.machines[m].items.indices {
                value.machines[m].items[i].question = nil
                value.machines[m].items[i].requestId = nil
            }
        }
        snapshot = privateText ? value : value.watchCountsOnly
        publish(snapshot)
        return snapshot
    }

    func publishWhileActive() async {
        while !Task.isCancelled {
            if WCSession.isSupported(), WCSession.default.isPaired, UIApplication.shared.applicationState == .active {
                _ = await refresh()
            }
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
        }
    }

    private func handle(_ request: WatchRequest) async -> WatchReply {
        guard let app else { return .init(outcome: .notSent, note: "Open Superagent on iPhone.") }
        if request.operation == .refresh { return .init(outcome: .snapshot, summary: await refresh()) }
        guard let machine = app.machines.first(where: { $0.id == request.machineId }) else {
            return .init(outcome: .notSent, note: "Pair your Mac on iPhone.")
        }
        if request.operation == .openOnPhone {
            app.selectedMachineId = machine.id
            app.openChatId = request.chatId
            return .init(outcome: .openOnPhone, note: "Open Superagent on iPhone to continue.")
        }
        guard request.validMessage, request.isTimely(at: Date()), UIApplication.shared.isProtectedDataAvailable else {
            return .init(outcome: .notSent, note: "Open on iPhone. This message is no longer available to send here.")
        }
        do { try loadReceipts() } catch {
            return .init(outcome: .notSent, note: "Unlock iPhone before sending.")
        }
        if let prior = receipts[request.id] {
            guard prior.matches(request) else { return .init(outcome: .notSent, note: "This message changed. Open on iPhone.") }
            return prior.state == .sent ? .init(outcome: .sent, note: "Sent")
                : .init(outcome: .uncertain, note: "Delivery not confirmed. Open iPhone to check. It will not be sent twice.")
        }
        guard !inFlight.contains(request.id) else { return .init(outcome: .uncertain, note: "Still sending. Check again.") }
        inFlight.insert(request.id)
        defer { inFlight.remove(request.id) }
        let c = app.connection(for: machine)
        c.connect()
        guard await c.waitUntilConnected() else { return .init(outcome: .notSent, note: "Cannot reach your Mac. Not sent.") }
        do {
            let state = try await c.conductorState(workspaceId: request.projectId!)
            let chatId = request.chatId == "$conductor" ? state.chatId : request.chatId!
            let target = state.sessions.first { $0.chatId == chatId }
            guard target != nil || state.chatId == chatId else {
                return .init(outcome: .notSent, note: "This agent is no longer available.")
            }
            // Fail closed on every question, approval or needs-you state, including relayed questions.
            let blocked = state.sessions.contains { $0.approval != nil || $0.ask != nil || $0.status == "needs-you" || $0.state == "needs-you" }
            guard !blocked else { return .init(outcome: .openOnPhone, note: "A question needs you. Open on iPhone to answer.") }
            guard app.machines.contains(where: { $0.id == machine.id }), UIApplication.shared.isProtectedDataAvailable else {
                return .init(outcome: .notSent, note: "Open on iPhone to continue.")
            }
            // Save BEFORE dispatch. A crash/timeout after this point can never cause a replay.
            receipts[request.id] = try WatchReceipt(request)
            do { try saveReceipts() } catch {
                receipts[request.id] = nil
                return .init(outcome: .notSent, note: "Could not keep a delivery receipt. Not sent.")
            }
            try await c.sendMessageNow(chatId: chatId, text: request.text!, localId: request.localId)
            receipts[request.id]?.state = .sent
            try saveReceipts()
            return .init(outcome: .sent, note: "Sent")
        } catch {
            // A timeout may happen after delivery. The durable attempted receipt forbids replay.
            return .init(outcome: .uncertain, note: "Delivery not confirmed. Open iPhone to check. It will not be sent twice.")
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        guard messageData.count <= 16_384, let request = try? JSONDecoder().decode(WatchRequest.self, from: messageData) else {
            replyHandler(Data()); return
        }
        let reply = ReplyHandler(replyHandler)
        Task { @MainActor in
            let result = await self.handle(request)
            reply.call((try? JSONEncoder().encode(result)) ?? Data())
        }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in self.invalidate(); WCSession.default.activate() }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        if !session.isPaired { Task { @MainActor in self.invalidate() } }
    }
}
private struct ReplyHandler: @unchecked Sendable {
    let call: (Data) -> Void
    init(_ call: @escaping (Data) -> Void) { self.call = call }
}
