import Foundation
import UIKit
import UserNotifications
import os

private let log = Logger(subsystem: "dev.superagent.ios", category: "push")

/// What a Superagent push carries besides the visible alert.
struct PushInfo: Sendable {
    var kind: String
    var chatId: String?
    var workspaceId: String?
    var approvalId: String?
    /// The Mac that sent it, when the push was sealed (older Macs don't say).
    var machineId: String?
    /// A question answered from the notification's buttons (Shared/AskActions.swift).
    var ask: PushAsk?

    /// `machines` is only read when the push is still sealed — the extension
    /// ran out of time or could not reach the pairing — so the app opens it.
    init?(userInfo: [AnyHashable: Any],
          machines: () -> [(id: String, secret: Data)] = { MachineStore.load().map { (id: $0.id, secret: $0.secret) } }) {
        var sa = userInfo["sa"] as? [String: Any]
        if sa?["kind"] == nil, let (id, c) = PushCrypto.open(userInfo: userInfo, machines: machines()) {
            sa = PushCrypto.routing(c, machineId: id)
        }
        guard let sa, let kind = sa["kind"] as? String else { return nil }
        self.kind = kind
        chatId = sa["chatId"] as? String
        workspaceId = sa["workspaceId"] as? String
        approvalId = sa["approvalId"] as? String
        machineId = sa["machineId"] as? String
        ask = PushAsk(routing: ["sa": sa])
    }
}

/// APNs registration and notification handling. The app state answers
/// approvals; this only routes.
final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by the App once AppState exists.
    @MainActor static weak var app: AppState?
    /// A tap on a notification before the UI is ready is kept here.
    @MainActor static var pendingOpen: PushInfo?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        NotificationCategory.register()
        return true
    }

    static func requestAuthorization() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            log.info("notifications granted=\(granted)")
            if granted { await MainActor.run { UIApplication.shared.registerForRemoteNotifications() } }
        } catch {
            log.error("authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        log.info("apns token \(token.prefix(8), privacy: .public)…")
        Task { @MainActor in Self.app?.registerPushToken(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        log.error("apns registration failed: \(error.localizedDescription, privacy: .public)")
    }

    // Keep explicit completion handlers here. The async Objective-C bridge can call
    // UIKit's completion on a concurrency worker even when route() hops to MainActor.
    // Build 415's device crash matches the return address of that generated call.
    // Foreground: show the banner anyway (the chat may not be the one on screen).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in completionHandler([.banner, .sound, .list]) }
    }

    // A tap or an action button. Runs in the background for actions.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        // Pull the Sendable bits out before hopping actors.
        let info = PushInfo(userInfo: response.notification.request.content.userInfo)
        let action = response.actionIdentifier
        Task { @MainActor in
            if let info { await Self.route(info: info, action: action) }
            // Invalid/unrecognized payloads must finish too, exactly once.
            completionHandler()
        }
    }

    @MainActor
    private static func route(info: PushInfo, action: String) async {
        switch action {
        case NotificationCategory.approve, NotificationCategory.deny:
            guard let approvalId = info.approvalId else { return }
            await answer(approvalId: approvalId, approve: action == NotificationCategory.approve)
        case _ where action.hasPrefix(AskActions.optionPrefix):
            guard let ask = info.ask, let label = AskActions.option(for: action, in: ask) else {
                pendingOpen = info
                app?.openFromPush(info)
                return
            }
            // "Other…": the person's own words, in the app.
            if AskActions.isFreeText(label) {
                pendingOpen = info
                app?.openFromPush(info)
                return
            }
            await answer(info: info, ask: ask, label: label)
        default:
            pendingOpen = info
            app?.openFromPush(info)
        }
    }

    /// Answer a question from its notification's button, in the background: only through the Mac
    /// that sent it, which claims the question first (a second tap, another phone or an answer given
    /// anywhere else sends nothing) and sends the answer to the agent itself. Says so when it could
    /// not: "Already answered", or "Couldn't reach your Mac".
    @MainActor
    static func answer(info: PushInfo, ask: PushAsk, label: String) async {
        let task = UIApplication.shared.beginBackgroundTask(withName: "ask")
        defer { UIApplication.shared.endBackgroundTask(task) }
        guard let app, let chatId = info.chatId,
              let machine = app.machines.first(where: { $0.id == info.machineId }) else {
            await notice(id: "sa-ask-\(info.chatId ?? "")", title: "Couldn't answer from here",
                         body: "Open Superagent to answer: \(ask.question)")
            return
        }
        let c = app.connection(for: machine)
        if c.state != .connected { c.connect() }
        for _ in 0..<40 where c.state != .connected { try? await Task.sleep(for: .milliseconds(250)) }
        let choices = AskChoices(question: ask.question, multiple: false,
                                 options: ask.options.map { AskChoices.Option(label: $0, hint: nil) })
        let outcome: AskButtonOutcome
        if c.state != .connected {
            outcome = .unreachable
        } else {
            do {
                let route = try await c.askAnswer(chatId: chatId, at: ask.at, choices: choices, text: label, deliver: true)
                outcome = route == nil ? .unreachable : .sent
            } catch let e as RpcError where e.code == "gone" {
                outcome = .gone
            } catch {
                outcome = .unreachable
            }
        }
        if let n = AskButtonOutcome.notice(outcome, question: ask.question) {
            await notice(id: "sa-ask-\(chatId)", title: n.title, body: n.body)
        }
    }

    private static func notice(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Answer an approval without bringing the app to the foreground: a short
    /// connection through the relay, inside the background time iOS grants.
    @MainActor
    static func answer(approvalId: String, approve: Bool) async {
        let task = UIApplication.shared.beginBackgroundTask(withName: "approval")
        defer { UIApplication.shared.endBackgroundTask(task) }
        guard let app else { return }
        var ok = false
        for machine in app.machines {
            let c = app.connection(for: machine)
            if c.state != .connected { c.connect() }
            for _ in 0..<40 where c.state != .connected { try? await Task.sleep(for: .milliseconds(250)) }
            guard c.state == .connected else { continue }
            if (try? await c.answerApproval(id: approvalId, approve: approve)) != nil {
                ok = true
                break
            }
        }
        if !ok {
            let content = UNMutableNotificationContent()
            content.title = "Couldn't reach your Mac"
            content.body = "Open Superagent to answer this from the app."
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "sa-fail-\(approvalId)", content: content, trigger: nil))
        }
    }
}

/// What a question's button did, and what the person is told about it (nothing when it went).
enum AskButtonOutcome: Equatable {
    case sent, gone, unreachable

    static func notice(_ o: AskButtonOutcome, question: String) -> (title: String, body: String)? {
        switch o {
        case .sent: return nil
        case .gone: return ("Already answered", "Nothing was sent: \(question) was answered, or the chat moved on. Open Superagent to see it.")
        case .unreachable: return ("Couldn't reach your Mac", "Nothing was sent. Open Superagent to answer: \(question)")
        }
    }
}
