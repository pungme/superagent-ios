import XCTest
@testable import SuperAgent

@MainActor
final class CompanionSummaryPublisherTests: XCTestCase {
    func testTitlesNeedTheChoiceAndPreviews() {
        typealias P = CompanionSummaryPublisher
        XCTAssertFalse(P.showsTitles(chosen: false, previews: .always))
        XCTAssertTrue(P.showsTitles(chosen: true, previews: .always))
        XCTAssertTrue(P.showsTitles(chosen: true, previews: .whenAuthenticated))
        XCTAssertFalse(P.showsTitles(chosen: true, previews: .never))
    }
    func testDemoMacIsNeverPublished() {
        let demo = Connection.sidebarHarness().machine
        var real = demo; real.id = "real-mac"
        XCTAssertTrue(CompanionSummaryPublisher.published([demo]).isEmpty)
        XCTAssertEqual(CompanionSummaryPublisher.published([demo, real]).map(\.id), ["real-mac"])
    }
    /// Read from the built app: the version App Store Connect compares.
    func testWidgetCarriesTheAppsVersion() throws {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent("SuperAgentWidgets.appex")))
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            let app = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: key) as? String)
            XCTAssertEqual(widget.object(forInfoDictionaryKey: key) as? String, app)
        }
    }
}
