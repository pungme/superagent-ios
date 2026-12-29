import XCTest
@testable import SuperAgent

final class MotionTests: XCTestCase {
    func testEveryAccessibilityOrPowerRestrictionSuppressesEffects() {
        for reduced in [false, true] {
            for lowPower in [false, true] {
                for voiceOver in [false, true] {
                    let policy = MotionPolicy(reduceMotion: reduced, lowPower: lowPower, voiceOver: voiceOver)
                    XCTAssertEqual(policy.responds(from: "working", to: "done"), !(reduced || lowPower || voiceOver))
                }
            }
        }
    }

    func testLoadedHistoryAndUnchangedPollsAreNotEvents() {
        let policy = MotionPolicy.full
        XCTAssertFalse(policy.responds(from: Optional<String>.none, to: "done"))
        XCTAssertFalse(policy.responds(from: "done", to: "done"))
        XCTAssertTrue(policy.responds(from: "working", to: "done"))
        XCTAssertFalse(policy.responds(from: Optional<Int>.none, to: 98))
        XCTAssertFalse(policy.responds(from: 98, to: 98))
        XCTAssertTrue(policy.responds(from: 98, to: 99))
    }

    @MainActor
    func testAllFeedbackFinishesWithinTheMotionBudget() {
        XCTAssertLessThanOrEqual(AppMotion.Pace.press.rawValue * 2, 0.35, "the full acknowledgement finishes within budget")
        for pace in AppMotion.Pace.allCases {
            XCTAssertGreaterThanOrEqual(pace.rawValue, 0.15)
            XCTAssertLessThanOrEqual(pace.rawValue, 0.35)
        }
    }
}
