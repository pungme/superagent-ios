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
        keeper.shown = true
        keeper.away = true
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

    func testAGlideIsNeverStoppedAndKeepsItsRow() {
        let (sv, rows, keeper) = setUp(gliding: true)
        growAbove(rows, from: 10)
        XCTAssertEqual(sv.hardWrites, 0, "no setContentOffset while the fling glides")
        XCTAssertEqual(sv.contentOffset.y, 2050 + 120, accuracy: 0.5, "the glide goes on from the same row")
        _ = keeper
    }

    /// Older messages arriving above, their rows placed after the content has grown.
    func testRowsAddedAboveKeepThePlaceMidGlide() {
        let (sv, rows, keeper) = setUp(gliding: true)
        sv.contentSize.height += 2000
        let new = UIView(frame: .zero); sv.addSubview(new); keeper.register(new)
        for v in rows { v.frame.origin.y += 2000 }
        new.frame = CGRect(x: 0, y: 0, width: 400, height: 2000)
        XCTAssertEqual(sv.contentOffset.y, 2050 + 2000, accuracy: 0.5)
        XCTAssertEqual(sv.hardWrites, 0)
    }

    /// SwiftUI may move the page itself for a row above that grew (a picture's real height): not a second time then.
    func testAPageSomebodyElseAlreadyMovedIsNotMovedTwice() {
        for by: CGFloat in [120, 119.5, 90] {
            let (sv, rows, keeper) = setUp(gliding: true)
            sv.contentSize.height += 120
            sv.contentOffset.y += by
            // A row that did not move by itself says so in between.
            rows[0].frame.origin.y += 1; rows[0].frame.origin.y -= 1
            growAbove(rows, from: 10)
            XCTAssertEqual(sv.contentOffset.y, 2050 + 120, accuracy: 0.5, "moved by \(by) before")
            _ = keeper
        }
    }

    /// The content gets shorter than the page is down: UIKit pulls the page back before the rows have moved.
    func testAPagePulledBackForShorterContentIsNotMovedTwice() {
        let (sv, rows, keeper) = setUp(gliding: false)
        sv.contentSize.height -= 1000
        sv.contentOffset.y -= 700
        for v in rows[10...] { v.frame.origin.y -= 1000 }
        XCTAssertEqual(sv.contentOffset.y, 2050 - 1000, accuracy: 0.5)
        _ = keeper
    }

    /// The glide's own way between two looks at the same layout stands.
    func testTheGlidesOwnWayInsideAPassStands() {
        let (sv, rows, keeper) = setUp(gliding: true)
        sv.contentSize.height += 120
        rows[29].frame.origin.y += 1; rows[29].frame.origin.y -= 1
        sv.contentOffset.y -= 15
        rows[29].frame.origin.y += 1; rows[29].frame.origin.y -= 1
        growAbove(rows, from: 10)
        XCTAssertEqual(sv.contentOffset.y, 2050 - 15 + 120, accuracy: 0.5)
        _ = keeper
    }

    /// After a stall the glide goes far in one pass, while a row above changes a little: the glide stands whole.
    func testALongGlideIsNotTakenBackForASmallRowChange() {
        for (glide, row) in [(-355, -1), (-632, -23), (99, 20)] as [(CGFloat, CGFloat)] {
            let (sv, rows, keeper) = setUp(gliding: true)
            sv.contentSize.height += row
            sv.contentOffset.y += glide
            // All rows: the reader's is the topmost on screen before the glide.
            for v in rows { v.frame.origin.y += row }
            XCTAssertEqual(sv.contentOffset.y, 2050 + glide + row, accuracy: 0.5, "glide \(glide), row \(row)")
            XCTAssertEqual(sv.hardWrites, 0)
            _ = keeper
        }
    }

    /// One older message can be many screens tall (a sent one is never folded): the place holds all the same.
    func testAVeryTallMessageAddedAboveMovesNobody() {
        for gliding in [false, true] {
            let (sv, rows, keeper) = setUp(gliding: gliding)
            sv.contentSize.height += 90_000
            for v in rows { v.frame.origin.y += 90_000 }
            XCTAssertEqual(sv.contentOffset.y, 2050 + 90_000, accuracy: 0.5)
            // Let go of again.
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            for v in rows { v.frame.origin.y -= 90_000 }
            XCTAssertEqual(sv.contentOffset.y, 2050, accuracy: 0.5)
            XCTAssertEqual(sv.hardWrites, 0)
            _ = keeper
        }
    }

    /// A list made anew: the view now shows another row, and where that one sits is not the reader's place.
    func testAViewThatShowsAnotherRowIsNotFollowed() {
        let (sv, rows, keeper) = setUp(gliding: false)
        for (i, v) in rows.enumerated() { keeper.register(v, name: "row \(i)") }
        sv.contentOffset.y = 2051
        sv.contentSize.height += 1
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        for (i, v) in rows.enumerated() { keeper.register(v, name: "other \(i)") }
        for v in rows { v.frame.origin.y += 30_000 }
        XCTAssertEqual(sv.contentOffset.y, 2051, accuracy: 0.5)
    }

    /// What arrives at the end moves nobody, right after older messages were loaded too (it did for up to 12 s).
    func testTextArrivingAtTheEndMovesNobody() {
        let (sv, rows, keeper) = setUp(gliding: false)
        sv.contentSize.height += 2000
        for v in rows { v.frame.origin.y += 2000 }
        XCTAssertEqual(sv.contentOffset.y, 4050, accuracy: 0.5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        for _ in 0..<5 { sv.contentSize.height += 90 }
        XCTAssertEqual(sv.contentOffset.y, 4050, accuracy: 0.5)
        _ = keeper
    }

    /// The row being read is let go (its group changed): the next one takes over.
    func testARowThatGoesAwayDoesNotLoseThePlace() {
        let (sv, rows, keeper) = setUp(gliding: false)
        rows[10].removeFromSuperview()
        for v in rows[11...] { v.frame.origin.y -= 200 }
        XCTAssertEqual(sv.contentOffset.y, 1850, accuracy: 0.5)
        _ = keeper
    }
}
