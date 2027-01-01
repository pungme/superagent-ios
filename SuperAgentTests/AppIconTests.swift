import XCTest
@testable import SuperAgent

/// The app icon is a choice of its own, and the setting shows the icon iOS really uses.
@MainActor
final class AppIconTests: XCTestCase {
    private struct No: Error {}
    private var keptBefore = AppIconColour.original
    override func setUp() async throws { keptBefore = AppIconColour.kept }
    override func tearDown() async throws { AppIconColour.kept = keptBefore }

    func testEveryColourNamesABundledIcon() {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let bundled = Set((icons?["CFBundleAlternateIcons"] as? [String: Any] ?? [:]).keys)
        XCTAssertEqual(Set(AppIconColour.allCases.compactMap(\.iconName)), bundled)
        for c in AppIconColour.allCases { XCTAssertEqual(AppIconColour(iconName: c.iconName), c) }
        XCTAssertEqual(AppIconColour(iconName: "AppIconGone"), .original)
    }

    func testStartsWithTheIconInUseWhateverTheAccentIs() {
        let icon = AppIcon(current: { "AppIconTeal" }, change: { _ in })
        XCTAssertEqual(icon.colour, .teal)
        XCTAssertEqual(AppIconColour.kept, .teal, "the share sheet is told")
    }

    func testAChangeIsShownAtOnceAndKept() async {
        var worn: String?
        var during: AppIconColour?
        var icon: AppIcon!
        icon = AppIcon(current: { worn }, change: { during = icon.colour; worn = $0 })
        await icon.choose(.pink)
        XCTAssertEqual(during, .pink)
        XCTAssertEqual(icon.colour, .pink)
        XCTAssertEqual(AppIconColour.kept, .pink)
        XCTAssertFalse(icon.refused)
        await icon.choose(.original)
        XCTAssertNil(worn)
        XCTAssertEqual(icon.colour, .original)
    }

    func testARefusalShowsTheIconReallyInUse() async {
        let icon = AppIcon(current: { "AppIconBlue" }, change: { _ in throw No() })
        await icon.choose(.amber)
        XCTAssertEqual(icon.colour, .blue)
        XCTAssertTrue(icon.refused)
        XCTAssertEqual(AppIconColour.kept, .blue)
    }
}
