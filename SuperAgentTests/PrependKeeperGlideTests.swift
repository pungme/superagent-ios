import UIKit
import XCTest
@testable import SuperAgent

/// "Sometimes the ios app lose scrolling inertia specially in conductor" (2026-12-16): a row above the
/// reader growing while a fling glides must not stop the glide (setContentOffset cancels it).
@MainActor
final class PrependKeeperGlideTests: XCTestCase {
    final class GlidingScrollView: UIScrollView {
        var gliding = false
        var hardWrites = 0
        override var isDecelerating: Bool { gliding }
        override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
            hardWrites += 1
            super.setContentOffset(contentOffset, animated: animated)
        }
    }

    private func setUp(gliding: Bool) -> (GlidingScrollView, [UIView], PrependKeeper) {
        let sv = GlidingScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        sv.contentSize = CGSize(width: 400, height: 6000)
        let window = UIWindow(frame: sv.frame)
        window.addSubview(sv)
        var rows: [UIView] = []
        for i in 0..<30 {
            let v = UIView(frame: CGRect(x: 0, y: CGFloat(i) * 200, width: 400, height: 200))
            sv.addSubview(v); rows.append(v)
        }
        let keeper = PrependKeeper()
        keeper.mayHold = { true }
        rows.forEach { keeper.register($0) }
        keeper.attach(sv)
        sv.contentOffset = CGPoint(x: 0, y: 2050) // reading in the middle: the anchor is captured
        sv.gliding = gliding
        return (sv, rows, keeper)
    }

    /// A row above the one on screen grows by 120: everything below slides down by 120.
    private func growAbove(_ rows: [UIView], from: Int) {
        for v in rows[from...] { v.frame.origin.y += 120 }
    }

    func testStillHoldsPlaceWhenNothingGlides() {
        let (sv, rows, keeper) = setUp(gliding: false)
        growAbove(rows, from: 10)
        XCTAssertEqual(sv.contentOffset.y, 2050 + 120, accuracy: 0.5, "the reader's row stays under their eye")
        _ = keeper
    }

    func testAGlideIsNeverStopped() {
        let (sv, rows, keeper) = setUp(gliding: true)
        growAbove(rows, from: 10)
        XCTAssertEqual(sv.hardWrites, 0, "no setContentOffset while the fling glides")
        XCTAssertEqual(sv.contentOffset.y, 2050, accuracy: 0.5)
        _ = keeper
    }
}
