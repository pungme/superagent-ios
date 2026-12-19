import Foundation
import UserNotifications

/// Opens an end-to-end encrypted push (Shared/PushCrypto.swift) and shows the
/// real title and body. The relay and Apple only ever carried a neutral alert
/// and a sealed blob; this runs on the phone, with the pairing secret from the
/// app group's Keychain.
///
/// Then it gives the notification its project's icon (Shared/PushAvatar.swift).
///
/// Anything that goes wrong (no pairing readable yet — the phone has not been
/// unlocked since it restarted — an unknown Mac, a tampered blob, the system's
/// time running out) delivers the neutral alert as it arrived. The work is a
/// Keychain read and one AES-GCM open per paired Mac: milliseconds, well
/// inside the extension's time and memory.
final class NotificationService: UNNotificationServiceExtension {
    private var deliver: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        deliver = contentHandler
        original = request.content
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            finish(request.content)
            return
        }
        PushCrypto.process(content) { MachineStore.peek().map { (id: $0.id, secret: $0.secret) } }
        // Its project's icon, large, with ours as the badge (Shared/PushAvatar.swift).
        // Whatever stops that leaves the notification as it is here.
        finish(PushAvatar.dress(content))
    }

    override func serviceExtensionTimeWillExpire() {
        // Out of time: the neutral alert, never a half-made one.
        if let original { finish(original) }
    }

    private func finish(_ content: UNNotificationContent) {
        guard let deliver else { return }
        self.deliver = nil
        deliver(content)
    }
}
