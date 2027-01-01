import CryptoKit
import Foundation
import Testing
import UserNotifications
@testable import SuperAgent

/// End-to-end encrypted push: the phone opens exactly what the Mac sealed
/// (vector from the desktop's push-crypto.test.ts), and every failure leaves
/// the neutral alert alone.
struct PushCryptoTests {
    struct Vectors: Decodable {
        struct Push: Decodable {
            var keyHex: String
            var content: PushContent
            var blob: String
        }
        var machineId: String
        var secretHex: String
        var push: Push
    }
    private final class Marker {}

    private func vectors() throws -> Vectors {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "crypto-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    /// What APNs carries from a new Mac: a neutral alert and the sealed blob.
    private func neutral(blob: String) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = "Superagent"
        c.body = "An agent needs you"
        c.userInfo = ["aps": ["alert": ["title": "Superagent", "body": "An agent needs you"], "mutable-content": 1],
                      "sa": ["v": 1, "e": blob]]
        return c
    }

    @Test func derivesTheSamePushKeyAsTheMac() throws {
        let v = try vectors()
        let k = PushCrypto.key(secret: Data(hex: v.secretHex)!, machineId: v.machineId)
        #expect(k.withUnsafeBytes { Data($0).hex } == v.push.keyHex)
    }

    @Test func opensWhatTheMacSealed() throws {
        let v = try vectors()
        let c = PushCrypto.open(blob: v.push.blob, secret: Data(hex: v.secretHex)!, machineId: v.machineId)
        #expect(c == v.push.content)
    }

    @Test func showsTheRealNotificationAndRoutesIt() throws {
        let v = try vectors()
        let content = neutral(blob: v.push.blob)
        let other = (id: String(repeating: "cd", count: 32), secret: Data(repeating: 9, count: 32))
        let opened = PushCrypto.process(content) { [other, (id: v.machineId, secret: Data(hex: v.secretHex)!)] }
        #expect(opened)
        #expect(content.title == "Claude wants to act")
        #expect(content.subtitle == "Fixture Mac · rowfill")
        #expect(content.body == "rm -rf build")
        #expect(content.categoryIdentifier == "APPROVAL")
        #expect(content.threadIdentifier == "chat-1")
        #expect(content.interruptionLevel == .timeSensitive)
        #expect(content.userInfo["aps"] != nil)
        let info = try #require(PushInfo(userInfo: content.userInfo, machines: { [] }))
        #expect(info.kind == "approval")
        #expect(info.approvalId == "gate-3")
        #expect(info.chatId == "chat-1")
        #expect(info.workspaceId == "ws-1")
        #expect(info.machineId == v.machineId)
    }

    @Test func keepsTheNeutralAlertWhenItCannotOpen() throws {
        let v = try vectors()
        // Not paired with the sender, nothing readable yet (before first unlock), tampered.
        var tampered = Data(base64Encoded: v.push.blob)!
        tampered[20] ^= 1
        let cases: [(String, [(id: String, secret: Data)])] = [
            (v.push.blob, [(id: v.machineId, secret: Data(repeating: 9, count: 32))]),
            (v.push.blob, []),
            (tampered.base64EncodedString(), [(id: v.machineId, secret: Data(hex: v.secretHex)!)]),
            ("not base64", [(id: v.machineId, secret: Data(hex: v.secretHex)!)])
        ]
        for (blob, machines) in cases {
            let content = neutral(blob: blob)
            #expect(!PushCrypto.process(content) { machines })
            #expect(content.title == "Superagent")
            #expect(content.body == "An agent needs you")
            #expect(content.categoryIdentifier == "")
            // A tap still opens the app, it just can't say where to.
            #expect(PushInfo(userInfo: content.userInfo, machines: { machines }) == nil)
        }
    }

    @Test func leavesAnOlderMacsPlainPushAlone() {
        let content = UNMutableNotificationContent()
        content.title = "Claude is done"
        content.body = "Pushed v1.2"
        content.categoryIdentifier = "DONE"
        content.userInfo = ["aps": ["alert": ["title": "Claude is done"]],
                            "sa": ["kind": "done", "chatId": "c1", "workspaceId": "w1"]]
        var asked = false
        #expect(!PushCrypto.process(content) { asked = true; return [] })
        #expect(!asked)
        #expect(content.title == "Claude is done")
        let info = PushInfo(userInfo: content.userInfo, machines: { [] })
        #expect(info?.kind == "done")
        #expect(info?.chatId == "c1")
        #expect(info?.machineId == nil)
    }

    @Test func theAppOpensASealedPushTheExtensionMissed() throws {
        let v = try vectors()
        let info = try #require(PushInfo(userInfo: neutral(blob: v.push.blob).userInfo,
                                         machines: { [(id: v.machineId, secret: Data(hex: v.secretHex)!)] }))
        #expect(info.approvalId == "gate-3")
        #expect(info.machineId == v.machineId)
    }
}
