import Foundation
import Testing
import UserNotifications
@testable import SuperAgent

@Suite(.serialized)
struct PushCompletionTests {
    @Test @MainActor
    func foregroundCompletionReturnsToMainThread() async {
        let delegate: any UNUserNotificationCenterDelegate = PushDelegate()
        let notification = Self.notification(userInfo: [:])
        let result = await Task.detached {
            await withCheckedContinuation { continuation in
                // Call the Objective-C protocol requirement, including its completion.
                // Calling an async Swift overload would hide the bridge that crashed.
                delegate.userNotificationCenter?(UNUserNotificationCenter.current(), willPresent: notification) { options in
                    continuation.resume(returning: (Thread.isMainThread, options.rawValue))
                }
            }
        }.value
        #expect(result.0)
        #expect(result.1 == UNNotificationPresentationOptions([.banner, .sound, .list]).rawValue)
    }

    @Test @MainActor
    func responseCompletesOnMainAfterRouting() async {
        let oldApp = PushDelegate.app
        let oldPending = PushDelegate.pendingOpen
        PushDelegate.app = nil
        PushDelegate.pendingOpen = nil
        defer { PushDelegate.app = oldApp; PushDelegate.pendingOpen = oldPending }
        let result = await Self.respond(userInfo: ["sa": ["kind": "chat", "chatId": "completion-test"]])
        #expect(result.onMain)
        #expect(result.chatId == "completion-test")
    }

    @Test @MainActor
    func unrecognizedResponseStillCompletesOnMain() async {
        let oldPending = PushDelegate.pendingOpen
        PushDelegate.pendingOpen = nil
        defer { PushDelegate.pendingOpen = oldPending }
        // A non-string kind is invalid but does not attempt to open a sealed push.
        let result = await Self.respond(userInfo: ["sa": ["kind": 1]])
        #expect(result.onMain)
        #expect(result.chatId == nil)
    }

    @MainActor
    private static func respond(userInfo: [AnyHashable: Any]) async -> (onMain: Bool, chatId: String?) {
        let delegate: any UNUserNotificationCenterDelegate = PushDelegate()
        let response = UNNotificationResponse(coder: NotificationCoder([
            "notification": notification(userInfo: userInfo),
            "actionIdentifier": UNNotificationDefaultActionIdentifier,
        ]))!
        return await Task.detached {
            await withCheckedContinuation { continuation in
                delegate.userNotificationCenter?(UNUserNotificationCenter.current(), didReceive: response) {
                    let onMain = Thread.isMainThread
                    let chatId = onMain ? MainActor.assumeIsolated { PushDelegate.pendingOpen?.chatId } : nil
                    continuation.resume(returning: (onMain, chatId))
                }
            }
        }.value
    }

    private static func notification(userInfo: [AnyHashable: Any]) -> UNNotification {
        let content = UNMutableNotificationContent()
        content.userInfo = userInfo
        return UNNotification(coder: NotificationCoder([
            "date": Date(),
            "request": UNNotificationRequest(identifier: "completion-test", content: content, trigger: nil),
        ]))!
    }
}

/// These framework objects expose NSSecureCoding but no public value initializer.
/// Decode local test values without delivering a real system notification.
private final class NotificationCoder: NSCoder {
    private let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }
    override var allowsKeyedCoding: Bool { true }
    override func decodeObject(forKey key: String) -> Any? { values[key] }
}
