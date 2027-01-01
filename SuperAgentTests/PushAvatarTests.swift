import Foundation
import Intents
import Testing
import UIKit
import UserNotifications
@testable import SuperAgent

/// A push shows its project's icon: the app leaves the picture where the
/// notification extension reads it, and a push that names no project, or a
/// project nothing is known about, is left exactly as it arrived.
struct PushAvatarTests {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("push-icons-\(UUID().uuidString)", isDirectory: true)
    }

    private func picture(_ side: CGFloat, _ color: UIColor = .red) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func content(workspaceId: String?) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = "Claude needs you"
        c.subtitle = "MacBook · wepush"
        c.body = "Allow git push?"
        c.threadIdentifier = "chat-1"
        var sa: [String: Any] = ["kind": "approval", "machineId": "m1", "chatId": "chat-1"]
        if let workspaceId { sa["workspaceId"] = workspaceId }
        c.userInfo = ["sa": sa]
        return c
    }

    @Test func keepsAProjectsPictureAndForgetsIt() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!PushAvatarStore.has(workspaceId: "ws-1", in: dir))
        let png = try #require(PushAvatarStore.normalized(picture(512)))
        PushAvatarStore.save(workspaceId: "ws-1", png: png, in: dir)
        #expect(PushAvatarStore.has(workspaceId: "ws-1", in: dir))
        #expect(PushAvatarStore.png(workspaceId: "ws-1", in: dir) == png)
        // Another project's picture is its own.
        #expect(PushAvatarStore.png(workspaceId: "ws-2", in: dir) == nil)
        // Back to a plain folder on the Mac: the picture goes.
        PushAvatarStore.save(workspaceId: "ws-1", png: nil, in: dir)
        #expect(!PushAvatarStore.has(workspaceId: "ws-1", in: dir))
    }

    @Test func storesASmallSquareWhateverCameIn() throws {
        for image in [picture(1024), picture(32)] {
            let png = try #require(PushAvatarStore.normalized(image))
            let stored = try #require(UIImage(data: png))
            #expect(stored.size.width * stored.scale == PushAvatarStore.side)
            #expect(stored.size.height * stored.scale == PushAvatarStore.side)
        }
    }

    /// Every project's icon is asked for once when the phone connects (not only
    /// rows that were drawn), and not again for the same icon.
    @MainActor @Test func everyProjectsIconIsAskedForOncePerIcon() async throws {
        let ws = "ws-\(UUID().uuidString)"
        let key = "mac-1|\(ws)|/Users/x/p|rev1"
        final class Count: @unchecked Sendable { var n = 0 }
        let calls = Count()
        let fetch: () async throws -> ProjectIconResult? = { calls.n += 1; return .kind("music") }
        ProjectIconCache.shared.keepForPushes(key: key, fetch: fetch)
        for _ in 0..<100 where calls.n == 0 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(calls.n == 1)
        ProjectIconCache.shared.keepForPushes(key: key, fetch: fetch)
        try await Task.sleep(for: .milliseconds(100))
        #expect(calls.n == 1)
        // A new icon on the Mac (new iconRev) is a new key: asked for again.
        let next = "mac-1|\(ws)|/Users/x/p|rev2"
        ProjectIconCache.shared.keepForPushes(key: next, fetch: fetch)
        for _ in 0..<100 where calls.n == 1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(calls.n == 2)
    }

    @Test func readsTheProjectOutOfTheCacheKey() {
        #expect(ProjectIconCache.workspaceId(inKey: "mac-1|ws-9|/Users/x/code|rev3") == "ws-9")
        #expect(ProjectIconCache.workspaceId(inKey: "mac-1|ws-9|/Users/x/a|b") == "ws-9")
        #expect(ProjectIconCache.workspaceId(inKey: "mac-1") == nil)
        #expect(ProjectIconCache.workspaceId(inKey: "mac-1||/p") == nil)
    }

    @Test func aPushWithoutAProjectHasNoPicture() {
        #expect(PushAvatar.picture(for: content(workspaceId: nil).userInfo, stored: { _ in Data([1]) }, name: { _ in "x" }) == nil)
        #expect(PushAvatar.picture(for: ["sa": ["v": 1, "e": "sealed"]], stored: { _ in Data([1]) }, name: { _ in "x" }) == nil)
        #expect(PushAvatar.picture(for: [:], stored: { _ in Data([1]) }, name: { _ in "x" }) == nil)
    }

    @Test func theProjectsOwnPictureWinsThenItsInitialThenNothing() throws {
        let info = content(workspaceId: "ws-1").userInfo
        let own = Data([9, 9, 9])
        #expect(PushAvatar.picture(for: info, stored: { $0 == "ws-1" ? own : nil }, name: { _ in "wepush" }) == own)
        let tile = try #require(PushAvatar.picture(for: info, stored: { _ in nil }, name: { _ in "wepush" }))
        #expect(UIImage(data: tile) != nil)
        // Unknown project (never seen in the app): leave the notification alone.
        #expect(PushAvatar.picture(for: info, stored: { _ in nil }, name: { _ in nil }) == nil)
        #expect(PushAvatar.picture(for: info, stored: { _ in nil }, name: { _ in "  " }) == nil)
    }

    @Test func initialsAndColoursAreSteady() {
        #expect(PushAvatar.initial(of: "wepush") == "W")
        #expect(PushAvatar.initial(of: " 2go") == "2")
        #expect(PushAvatar.initial(of: "(älpha)") == "Ä")
        #expect(PushAvatar.initial(of: "—") == nil)
        #expect(PushAvatar.hue(for: "ws-1") == PushAvatar.hue(for: "ws-1"))
    }

    @Test func theSenderCarriesTheTitleTheBodyAndThePicture() throws {
        let png = try #require(PushAvatarStore.normalized(picture(64)))
        let intent = PushAvatar.intent(title: "Claude needs you", body: "Allow git push?", threadId: "chat-1",
                                       workspaceId: "ws-1", picture: png)
        // iOS titles a communication notification with the sender's name.
        #expect(intent.sender?.displayName == "Claude needs you")
        #expect(intent.content == "Allow git push?")
        #expect(intent.conversationIdentifier == "chat-1")
        #expect(intent.sender?.image != nil)
        // Two projects are two senders.
        let other = PushAvatar.intent(title: "Claude needs you", body: "x", threadId: "", workspaceId: "ws-2", picture: png)
        #expect(other.sender?.personHandle?.value == "ws-2")
        #expect(other.conversationIdentifier == "ws-2")
    }

    @Test func theProjectsNameLeadsTheTitle() {
        // iOS drops the subtitle of a notification with a picture.
        #expect(PushAvatar.title("Claude needs you", subtitle: "MacBook · wepush") == "wepush · Claude needs you")
        #expect(PushAvatar.title("Claude is done", subtitle: "MacBook · opencrew") == "opencrew · Claude is done")
        #expect(PushAvatar.title("Approve git push?", subtitle: "Pung's Mac · a · b") == "a · b · Approve git push?")
        #expect(PushAvatar.title("Claude needs you", subtitle: "MacBook") == "Claude needs you")
        #expect(PushAvatar.title("Claude needs you", subtitle: "") == "Claude needs you")
        #expect(PushAvatar.title("Claude needs you", subtitle: "MacBook ·  ") == "Claude needs you")
        // A very long project name is cut, so the title stays on one line.
        let long = PushAvatar.title("Claude is done", subtitle: "MacBook · " + String(repeating: "x", count: 60))
        #expect(long == String(repeating: "x", count: 23) + "… · Claude is done")
    }

    @Test func dressingKeepsEverythingTheAppRoutesOn() throws {
        let png = try #require(PushAvatarStore.normalized(picture(64)))
        let before = content(workspaceId: "ws-1")
        let after = PushAvatar.dress(before) { _ in png }
        #expect(after.body == "Allow git push?")
        #expect(after.subtitle == "MacBook · wepush")
        #expect(after.threadIdentifier == "chat-1")
        #expect((after.userInfo["sa"] as? [String: Any])?["chatId"] as? String == "chat-1")
        #expect((after.userInfo["sa"] as? [String: Any])?["workspaceId"] as? String == "ws-1")
    }

    @Test func noPictureMeansTheVerySameNotification() {
        let before = content(workspaceId: "ws-1")
        #expect(PushAvatar.dress(before) { _ in nil } === before)
        let noProject = content(workspaceId: nil)
        #expect(PushAvatar.dress(noProject) { _ in Data([1]) } === noProject)
    }
}
