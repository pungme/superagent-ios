import XCTest

/// The moment a reply finishes: the streaming bubble (and its pulsing dot) goes,
/// the finished message takes its place, and nothing is left over or flashes.
///
/// The dot used to pulse with a repeatForever animation that SwiftUI also applied
/// to its position, so it slid about on its own; and the bubble vanished a few
/// frames before the finished row was built, flashing "Working" in its place.
/// `-finishTurn -once` plays one real-shaped turn: text streams, three tools run,
/// text streams again, the message lands, the turn ends.
final class ReplyFinishTests: XCTestCase {
    func testAFinishedReplyLeavesNoIndicatorBehind() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-finishTurn", "-once", "-openChat", "c1", "-tab", "projects"]
        app.launch()

        let streaming = app.descendants(matching: .any)["streaming-reply"].firstMatch
        XCTAssertTrue(streaming.waitForExistence(timeout: 15), "the reply streams in first")

        let reply = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Fixed: the logo has a fixed width'"))
        XCTAssertTrue(reply.firstMatch.waitForExistence(timeout: 20), "the finished reply is on screen")

        // Sample the finish: from the moment the stream ends, the reply is never
        // missing and the Working row never comes back while the turn wraps up.
        let working = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Working ·'")).firstMatch
        let deadline = Date().addingTimeInterval(4)
        var sawGap = false
        var sawWorkingAfterFinish = false
        var finishedOnce = false
        while Date() < deadline {
            let streamingNow = streaming.exists
            if !streamingNow { finishedOnce = true }
            if finishedOnce {
                if reply.count == 0 { sawGap = true }
                if working.exists { sawWorkingAfterFinish = true }
            }
        }
        XCTAssertTrue(finishedOnce, "the stream ended")
        XCTAssertFalse(sawGap, "the reply never vanished between the stream ending and its row being built")
        XCTAssertFalse(sawWorkingAfterFinish, "no Working row flashed in after the reply finished")

        // Settled: one copy of the reply, no streaming or held bubble, no dot.
        XCTAssertEqual(reply.count, 1, "the reply is shown once, not as a held copy beside its row")
        XCTAssertFalse(streaming.exists)
        XCTAssertFalse(app.descendants(matching: .any)["finished-reply"].exists, "the held bubble gave way to the row")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "reply-finished"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
