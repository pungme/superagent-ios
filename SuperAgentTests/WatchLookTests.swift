import SwiftUI
import XCTest
@testable import SuperAgent

/// The Watch app writes small words in the card's colours, on black and on the list's dark grey rows.
@MainActor
final class WatchLookTests: XCTestCase {
    func testTheCardsColoursReadOnTheWatch() {
        func light(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGFloat {
            let l = [r, g, b].map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        for word in [CardLook(dark: true).ask, CardLook.working, CardLook.done] {
            var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            UIColor(word).getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(a, 1)
            for ground in [0, 0.14] as [CGFloat] {
                XCTAssertGreaterThanOrEqual((light(r, g, b) + 0.05) / (light(ground, ground, ground) + 0.05), 4.5)
            }
        }
    }
}
