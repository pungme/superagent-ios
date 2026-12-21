import CryptoKit
import Foundation
import Intents
import UIKit
import UserNotifications

// A push shows its project's icon, large, with the app's own icon as the small
// badge at its corner — what iOS calls a communication notification.
//
// A push is far too small to carry a picture, so the app leaves each project's
// icon in the app group as it learns it (ProjectIconCache), keyed by the
// project's id, and the Notification Service Extension picks it up from there
// once it has opened the push and knows which project it is from. A project
// with no picture of its own gets its initial on a colour. A push that names
// no project (a test, an older Mac) is left exactly as it arrived.
//
// Needs the com.apple.developer.usernotifications.communication entitlement
// and INSendMessageIntent in the app's NSUserActivityTypes; without them iOS
// shows the same notification with the plain app icon.

/// Project icons where the notification extension can read them.
enum PushAvatarStore {
    /// Lock-screen avatars are drawn at about 40 pt; this covers 3x with room.
    static let side: CGFloat = 180

    static var directory: URL? {
        guard let base = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: ShareInbox.groupId) else { return nil }
        return base.appendingPathComponent("push-icons", isDirectory: true)
    }

    static func file(workspaceId: String, in dir: URL? = directory) -> URL? {
        let name = SHA256.hash(data: Data(workspaceId.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir?.appendingPathComponent("\(name.prefix(32)).png")
    }

    /// Keeps `png` as the project's picture; nil forgets it (the project went back to a plain folder).
    static func save(workspaceId: String, png: Data?, in dir: URL? = directory) {
        guard let dir, let url = file(workspaceId: workspaceId, in: dir) else { return }
        guard let png else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? png.write(to: url, options: .atomic)
    }

    /// A project with no picture but a kind (design, music…): the share sheet draws the app's glyph for it.
    static func saveKind(workspaceId: String, kind: String?, in dir: URL? = directory) {
        guard let dir, let url = file(workspaceId: workspaceId, in: dir)?.deletingPathExtension().appendingPathExtension("kind") else { return }
        guard let kind, !kind.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? kind.write(to: url, atomically: true, encoding: .utf8)
    }

    static func kind(workspaceId: String, in dir: URL? = directory) -> String? {
        guard let url = file(workspaceId: workspaceId, in: dir)?.deletingPathExtension().appendingPathExtension("kind") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func has(workspaceId: String, in dir: URL? = directory) -> Bool {
        file(workspaceId: workspaceId, in: dir).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    static func png(workspaceId: String, in dir: URL? = directory) -> Data? {
        file(workspaceId: workspaceId, in: dir).flatMap { try? Data(contentsOf: $0) }
    }

    /// The picture as stored: square, no larger than `side`, so the extension never decodes a big one.
    static func normalized(_ image: UIImage) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let box = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: box, format: format).pngData { _ in
            let s = image.size
            guard s.width > 0, s.height > 0 else { return }
            let k = min(side / s.width, side / s.height)
            let fit = CGSize(width: s.width * k, height: s.height * k)
            image.draw(in: CGRect(x: (side - fit.width) / 2, y: (side - fit.height) / 2,
                                  width: fit.width, height: fit.height))
        }
    }
}

enum PushAvatar {
    /// The project's name as the app last heard it, for the initial of a project without a picture.
    static func projectName(workspaceId: String) -> String? {
        for machine in ShareSnapshot.load() {
            if let w = machine.workspaces.first(where: { $0.id == workspaceId }) { return w.name }
        }
        return nil
    }

    /// The first letter or digit of a name, upper-cased ("wepush" → "W", " 2go" → "2").
    static func initial(of name: String) -> String? {
        name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() }
    }

    /// The same colour for the same project every time, from a short fixed set.
    static func hue(for workspaceId: String) -> CGFloat {
        let hues: [CGFloat] = [0.58, 0.72, 0.86, 0.96, 0.07, 0.12, 0.38, 0.48]
        let first = SHA256.hash(data: Data(workspaceId.utf8)).first(where: { _ in true }) ?? 0
        return hues[Int(first) % hues.count]
    }

    /// A project without a picture: its initial, white on its colour.
    static func tile(initial: String, workspaceId: String) -> Data {
        let side = PushAvatarStore.side
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { ctx in
            UIColor(hue: hue(for: workspaceId), saturation: 0.62, brightness: 0.82, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let text = NSAttributedString(string: initial, attributes: [
                .font: UIFont.systemFont(ofSize: side * 0.5, weight: .semibold),
                .foregroundColor: UIColor.white
            ])
            let size = text.size()
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        }
    }

    /// The project a (decrypted or plain) push is from.
    static func workspaceId(in userInfo: [AnyHashable: Any]) -> String? {
        guard let sa = userInfo["sa"] as? [String: Any], let id = sa["workspaceId"] as? String, !id.isEmpty
        else { return nil }
        return id
    }

    /// The picture for a push: the project's own, else its initial; nil when
    /// the push names no project or nothing is known about it.
    static func picture(for userInfo: [AnyHashable: Any],
                        stored: (String) -> Data? = { PushAvatarStore.png(workspaceId: $0) },
                        name: (String) -> String? = { projectName(workspaceId: $0) }) -> Data? {
        guard let id = workspaceId(in: userInfo) else { return nil }
        if let png = stored(id) { return png }
        guard let n = name(id), let letter = initial(of: n) else { return nil }
        return tile(initial: letter, workspaceId: id)
    }

    /// iOS shows no second line on a notification with a picture, and that
    /// line ("MacBook · wepush") is where the project's name was. So the name
    /// leads the title, which is what you look for first: "wepush · Claude
    /// needs you". A very long name is cut so the title stays one line.
    static let projectMax = 24

    static func title(_ title: String, subtitle: String) -> String {
        guard let dot = subtitle.range(of: " · ") else { return title }
        var project = subtitle[dot.upperBound...].trimmingCharacters(in: .whitespaces)
        if project.isEmpty { return title }
        if project.count > projectMax { project = String(project.prefix(projectMax - 1)) + "…" }
        return "\(project) · \(title)"
    }

    /// The message "from the project" that carries the picture. The sender's
    /// name is what iOS shows as the title.
    static func intent(title: String, body: String, threadId: String, workspaceId: String,
                       picture: Data) -> INSendMessageIntent {
        let image = INImage(imageData: picture)
        let handle = INPersonHandle(value: workspaceId, type: .unknown)
        let sender = INPerson(personHandle: handle, nameComponents: nil, displayName: title, image: image,
                              contactIdentifier: nil, customIdentifier: workspaceId)
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText,
                                         content: body, speakableGroupName: nil,
                                         conversationIdentifier: threadId.isEmpty ? workspaceId : threadId,
                                         serviceName: nil, sender: sender, attachments: nil)
        intent.setImage(image, forParameterNamed: \.sender)
        return intent
    }

    /// The notification with its project's icon, or the same notification
    /// untouched when there is no project, no picture, or iOS says no.
    static func dress(_ content: UNNotificationContent,
                      picture: ([AnyHashable: Any]) -> Data? = { PushAvatar.picture(for: $0) }) -> UNNotificationContent {
        guard let id = workspaceId(in: content.userInfo), let png = picture(content.userInfo) else { return content }
        let intent = intent(title: title(content.title, subtitle: content.subtitle), body: content.body, threadId: content.threadIdentifier,
                            workspaceId: id, picture: png)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate(completion: nil)
        return (try? content.updating(from: intent)) ?? content
    }
}
