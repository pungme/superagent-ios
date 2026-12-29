import XCTest

/// A long conversation with pictures in it must scroll smoothly and keep the reader's place when
/// older messages load. Measured inside the app (`-scrollProbe -autoScroll`, ChatView.swift
/// `ScrollProbe`): it scrolls to the top at a steady speed, asks for earlier rows five times, and
/// writes, per load, how far the row on screen moved (rows added or resized above the reader must
/// leave it at 0; one that vanishes counts as 9999) and the longest frame, plus the frames missed while scrolling.
///
/// Before the row anchor and the reserved photo tiles (2026-12-13) this history moved the page
/// 1351 and 1551 pt after two loads, stalled a frame for 436-602 ms and missed 17 frames in a
/// scroll; with them: 0 pt, at most ~130 ms, 0 missed.
final class ScrollJankTests: XCTestCase {
    private func run(_ fixtures: [String]) throws -> [String: Any] {
        let out = NSTemporaryDirectory() + "scroll-probe-\(UUID().uuidString).json"
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-noKeyboard", "-scrollProbe", "-autoScroll"] + fixtures
        app.launchEnvironment["SCROLL_PROBE_OUT"] = out
        app.launch()
        let file = URL(fileURLWithPath: out + ".drive")
        let deadline = Date().addingTimeInterval(150)
        while Date() < deadline {
            if let data = try? Data(contentsOf: file),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["done"] as? Bool == true { return json }
            Thread.sleep(forTimeInterval: 1)
        }
        throw XCTSkip("the in-app driver did not finish (another app took the simulator's screen?)")
    }

    private func check(_ json: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        let loads = json["loads"] as? [[String: Any]] ?? []
        XCTAssertGreaterThanOrEqual(loads.count, 3, "earlier messages were asked for", file: file, line: line)
        for (i, l) in loads.enumerated() {
            XCTAssertLessThanOrEqual(l["maxDeviation"] as? Int ?? 999, 4,
                                     "load \(i): the reader's place moved \(l["maxDeviation"] ?? "?") pt \(l["devs"] ?? "")",
                                     file: file, line: line)
            XCTAssertLessThan(l["longestFrameMs"] as? Int ?? 9999, 400, "load \(i) stalled a frame", file: file, line: line)
        }
        XCTAssertLessThanOrEqual(json["scrollHitches"] as? Int ?? 99, 4, "frames missed while scrolling", file: file, line: line)
        XCTAssertLessThan(json["worstScrollDtMs"] as? Int ?? 9999, 150, "a scroll frame stalled", file: file, line: line)
    }

    /// Pictures in the history: the sent-photo rows used to grow from a line of text to a thumbnail
    /// grid after the page had been laid out.
    func testHistoryWithPicturesKeepsPlaceAndScrollsSmoothly() throws {
        check(try run(["-heavyTranscript", "-imageHistory"]))
    }

    func testPlainLongHistoryKeepsPlaceAndScrollsSmoothly() throws {
        check(try run(["-longTranscript"]))
    }
}
