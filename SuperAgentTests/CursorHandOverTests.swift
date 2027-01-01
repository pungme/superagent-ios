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

    /// It was a view SwiftUI never made: nothing held the keyboard, and letters typed right after Return were lost.
    func testAFieldInTheWindowHoldsTheKeyboardUntilStopped() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let hand = CursorHandOver()
        hand.opened(byKey: true)
        hand.picked(softwareUp: false, inSheet: false, in: window)
        let field = try XCTUnwrap(hand.catcher)
        XCTAssertTrue(field.window === window)
        XCTAssertTrue(field.isFirstResponder)
        // A closing sheet hands the keyboard back to the conversation under it.
        let other = UITextField(frame: CGRect(x: 0, y: 50, width: 100, height: 30))
        window.rootViewController?.view.addSubview(other)
        _ = other.becomeFirstResponder()
        XCTAssertTrue(field.isFirstResponder, "held until the picked conversation asks")
        hand.stop()
        XCTAssertNil(field.superview)
        XCTAssertFalse(field.isFirstResponder)
    }

    func testWhatIsTypedWaitsAndReturnDoesNothing() {
        let field = CursorHandOver.Catcher()
        XCTAssertFalse(field.textFieldShouldReturn(field))
    }
}
