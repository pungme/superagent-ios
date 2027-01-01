import Foundation
import Testing
import UIKit
@testable import SuperAgent

/// A message sent while its pasted picture is on its way: it goes with the picture and its own words, once.
@MainActor struct WaitingSendsTests {
    private let picture: Attachment = {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return Attachment(imageData: data)!
    }()
    private func message(_ text: String) -> WaitingSends.Message { .init(chatID: "c1", text: text) }

    @Test func thePictureGoesWithTheWordsOfItsOwnSend() {
        var w = WaitingSends(); let p = UUID()
        w.started(p)
        #expect(w.mustWait)
        w.hold(message("first"))
        #expect(!w.isDue)
        #expect(w.arrived(p, picture) == .message)
        #expect(w.isDue)
        let due = w.takeDue()
        #expect(due.go.map(\.text) == ["first"])
        #expect(due.go.first?.attachments.count == 1)
        #expect(due.go.first?.chatID == "c1")
        #expect(due.back.isEmpty)
        // Once.
        #expect(!w.isDue && !w.mustWait)
        #expect(w.takeDue().go.isEmpty)
    }

    @Test func aSecondMessageWaitsItsTurnAndHasNoPicture() {
        var w = WaitingSends(); let p = UUID()
        w.started(p); w.hold(message("first")); w.hold(message("second"))
        #expect(!w.isDue)
        _ = w.arrived(p, picture)
        let go = w.takeDue().go
        #expect(go.map(\.text) == ["first", "second"])
        #expect(go.map(\.attachments.count) == [1, 0])
    }

    @Test func aPicturePastedAfterTheSendStaysInTheBox() {
        var w = WaitingSends(); let (a, b) = (UUID(), UUID())
        w.started(a); w.hold(message("first")); w.started(b)
        #expect(w.arrived(b, picture) == .box)
        #expect(!w.isDue)
        #expect(w.arrived(a, picture) == .message)
        #expect(w.takeDue().go.first?.attachments.count == 1)
    }

    @Test func aMessageWaitsForAllItsPictures() {
        var w = WaitingSends(); let (a, b) = (UUID(), UUID())
        w.started(a); w.started(b); w.hold(message("both"))
        _ = w.arrived(b, picture)
        #expect(!w.isDue)
        _ = w.arrived(a, picture)
        #expect(w.takeDue().go.first?.attachments.count == 2)
    }

    @Test func aPictureThatNeverComesGivesTheWordsBackInOrder() {
        var w = WaitingSends(); let p = UUID()
        w.started(p); w.hold(message("first")); w.hold(message("second"))
        _ = w.arrived(p, nil)
        let due = w.takeDue()
        #expect(due.go.isEmpty)
        #expect(WaitingSends.words(due.back, before: "third") == "first\nsecond\nthird")
        #expect(!w.mustWait)
    }

    @Test func aFailureDoesNotHoldUpTheMessageBeforeIt() {
        var w = WaitingSends(); let (a, b) = (UUID(), UUID())
        w.started(a); w.hold(message("first")); w.started(b); w.hold(message("second"))
        _ = w.arrived(b, nil)
        #expect(w.takeDue().back.map(\.text) == ["second"])
        _ = w.arrived(a, picture)
        #expect(w.takeDue().go.map(\.text) == ["first"])
    }

    @Test func leavingTheChatTakesEverythingBackAndSendsNothing() {
        var w = WaitingSends(); let p = UUID()
        w.started(p); w.hold(message("first"))
        #expect(WaitingSends.words(w.takeBack(), before: "") == "first")
        // The picture still on its way is the box's now.
        #expect(w.arrived(p, picture) == .box)
        #expect(!w.isDue)
        // In another chat's box (a fresh one) it is nobody's.
        var other = WaitingSends()
        #expect(other.arrived(p, picture) == .unknown)
    }

    @Test func wordsAreNotJoinedToAnEmptyBox() {
        #expect(WaitingSends.words([message("first"), message("")], before: "  ") == "first")
    }
}
