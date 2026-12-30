import SwiftUI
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

    /// An approval's Allow must be where it is drawn or where the list has already put it, never somewhere between:
    /// while a card glides, a tap at its final place is a tap on that card.
    @MainActor
    func testATapDuringAGlideLandsOnTheCardThatBelongsThere() async throws {
        let model = GlidingRows()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: GlidingRowsView(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        // Longer than the pause a list needs between two glides.
        try await Task.sleep(for: .seconds(1))
        func button(_ tag: Int) throws -> UIView { try XCTUnwrap(window.viewWithTag(tag)) }
        func center(_ v: UIView) -> CGPoint { v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: window) }
        /// Where it is drawn now, every layer above it included.
        func drawn(_ v: UIView) throws -> CGPoint {
            let layer = try XCTUnwrap(v.layer.presentation()), root = try XCTUnwrap(window.layer.presentation())
            return layer.convert(CGPoint(x: layer.bounds.midX, y: layer.bounds.midY), to: root)
        }
        let top = center(try button(1))
        model.ids = [3, 1, 2]
        var sawItMoving = false
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(8))
            let moving = try button(3)
            guard abs(try drawn(moving).y - center(moving).y) > 4 else { continue }
            sawItMoving = true
            XCTAssertEqual(center(moving).y, top.y, accuracy: 1, "its place is final from the first frame")
            XCTAssertEqual(window.hitTest(top, with: nil)?.tag, 3)
        }
        XCTAssertTrue(sawItMoving, "the card glided")
    }
}

@Observable private final class GlidingRows { var ids = [1, 2, 3] }

private struct GlidingRowsView: View {
    let model: GlidingRows
    var body: some View {
        List(model.ids, id: \.self) { TaggedButton(tag: $0).frame(height: 80) }
            .motionRows(model.ids)
    }
}

private struct TaggedButton: UIViewRepresentable {
    let tag: Int
    func makeUIView(context: Context) -> UIButton { let b = UIButton(type: .system); b.setTitle("Allow", for: .normal); b.tag = tag; return b }
    func updateUIView(_ view: UIButton, context: Context) { view.tag = tag }
}
