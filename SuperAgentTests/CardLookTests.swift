import SwiftUI
import XCTest
@testable import SuperAgent

/// The Live Activity and the widgets cannot use Theme (it knows the whole app), so their copies are held to it here.
@MainActor
final class CardLookTests: XCTestCase {
    private func rgba(_ c: Color, dark: Bool) -> [CGFloat] {
        let u = UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        u.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a]
    }
    private func same(_ a: Color, _ b: Color, dark: Bool, line: UInt = #line) {
        for (x, y) in zip(rgba(a, dark: dark), rgba(b, dark: dark)) { XCTAssertEqual(x, y, accuracy: 0.004, line: line) }
    }
    func testTheColoursAreTheApps() {
        for dark in [false, true] {
            let look = CardLook(dark: dark)
            same(look.ground, Theme.panel, dark: dark)
            same(look.askEdge, ConductorSidebarRow.amberEdge, dark: dark)
            same(CardLook.working, CD.working, dark: dark)
            same(CardLook.done, CD.done, dark: dark)
            same(CardLook.idle, CD.idle, dark: dark)
        }
        same(CardLook(dark: true).ask, ConductorSidebarRow.askTint, dark: true)
    }
    /// The first card's grey line could hardly be read.
    func testEveryWordReadsOnItsGround() {
        func light(_ c: [CGFloat]) -> CGFloat {
            let l = c.prefix(3).map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        func contrast(_ word: Color, _ ground: [CGFloat], dark: Bool) -> CGFloat {
            let w = rgba(word, dark: dark)
            let over = (0..<3).map { w[$0] * w[3] + ground[$0] * (1 - w[3]) }
            let (a, b) = (light(over), light(ground))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        for dark in [false, true] {
            let look = CardLook(dark: dark), ground = rgba(look.ground, dark: dark)
            for word in [look.text, look.quiet, look.ask, look.danger] {
                XCTAssertGreaterThanOrEqual(contrast(word, ground, dark: dark), 4.5, "dark: \(dark)")
            }
        }
    }
    func testTheMarkIsTheIconThePhoneWears() throws {
        for c in AppIconColour.allCases {
            let r = ImageRenderer(content: SuperagentMark(size: 40, colour: c))
            r.scale = 2
            let image = try XCTUnwrap(r.uiImage?.cgImage)
            XCTAssertEqual([image.width, image.height], [80, 80])
        }
        XCTAssertNotEqual(SuperagentMark.ground(.original), SuperagentMark.ground(.pink))
    }
}
