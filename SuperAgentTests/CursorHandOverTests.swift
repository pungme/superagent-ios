import XCTest
@testable import SuperAgent

@MainActor
final class CursorHandOverTests: XCTestCase {
    func testOnlyAHardwareKeyboardHandsTheCursorOn() {
        XCTAssertTrue(CursorHandOver.hands(byKey: true, attached: false, softwareUp: false), "⌘K is proof, whatever GameController says")
        XCTAssertTrue(CursorHandOver.hands(byKey: true, attached: true, softwareUp: true))
        XCTAssertTrue(CursorHandOver.hands(byKey: false, attached: true, softwareUp: false))
        XCTAssertFalse(CursorHandOver.hands(byKey: false, attached: true, softwareUp: true), "a phantom keyboard")
        XCTAssertFalse(CursorHandOver.hands(byKey: false, attached: false, softwareUp: true), "a phone: the keyboard stays down")
    }

    func testAPickWithoutAKeyboardStartsNothing() {
        let hand = CursorHandOver()
        hand.opened(byKey: false)
        hand.picked(softwareUp: true, inSheet: true)
        hand.aim(at: "c1")
        XCTAssertFalse(hand.active)
        XCTAssertNil(hand.target)
    }

    func testAPickByKeyAimsAtTheConversationUntilStopped() {
        let hand = CursorHandOver()
        hand.opened(byKey: true)
        hand.picked(softwareUp: false, inSheet: false)
        hand.aim(at: "c1")
        XCTAssertTrue(hand.active)
        XCTAssertEqual(hand.target, "c1")
        hand.stop()
        XCTAssertFalse(hand.active)
        XCTAssertNil(hand.target)
    }

    func testWhatIsTypedWaitsAndReturnDoesNothing() {
        let field = CursorHandOver.Catcher()
        XCTAssertFalse(field.textFieldShouldReturn(field))
    }
}
