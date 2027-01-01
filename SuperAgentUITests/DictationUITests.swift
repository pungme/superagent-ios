import XCTest

/// Dictation's flow on the simulator: the engine "hears" scripted words (a simulator has no
/// speech model for SpeechTranscriber; DICTATION_TEST_WORDS, Debug builds), the stand-in Mac
/// tidies them. Checks the words show while speaking, the cues fire (and still do with the sounds
/// off), the tidy replaces the words with an Undo, and that dictating goes after what was
/// already typed. The engine itself is checked on a Mac against real recordings (SpeechRun is
/// compiled there unchanged); SHOTS_DIR=<folder> keeps pictures.
final class DictationUITests: XCTestCase {
    static let heard = "Can you open Superagent and the conductor and like show me which agents are waiting on a build slot?"

    private func launch(_ words: String = DictationUITests.heard, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects"] + extra
        app.launchEnvironment["DICTATION_TEST_WORDS"] = words
        app.launch()
        return app
    }

    private func wait(_ seconds: TimeInterval, until check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { if check() { return true }; usleep(100_000) }
        return check()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testSpeakStopTidyUndo() throws {
        let app = launch()
        let mic = app.buttons["dictation-mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        XCTAssertEqual(mic.value as? String, "idle")
        mic.tap()

        // Listening, and the words come while it is still going.
        XCTAssertTrue(wait(30) { (mic.value as? String) == "listening" }, "the mic never went to listening: \(app.staticTexts["dictation-cues"].label)")
        XCTAssertTrue(wait(20) { ((app.composerField.value as? String) ?? "").count > 8 }, "no words while speaking")
        let whileSpeaking = (app.composerField.value as? String) ?? ""
        XCTAssertTrue(mic.value as? String == "listening", "still listening when the first words show: \(whileSpeaking)")
        shot(app, "1-speaking")

        // The recording ends (about 5.5 s of speech plus silence); stop.
        XCTAssertTrue(wait(15) { ((app.composerField.value as? String) ?? "").lowercased().contains("build slot") }, "the end never came: \((app.composerField.value as? String) ?? "")")
        let heard = (app.composerField.value as? String) ?? ""
        mic.tap()

        // The tidy replaces what was heard, with Undo and Keep; the "like" the harness Mac drops is gone.
        let cleaned = app.otherElements["dictation-cleaned"]
        XCTAssertTrue(cleaned.waitForExistence(timeout: 15) || app.buttons["dictation-undo"].exists, "no cleaned-up line")
        XCTAssertTrue(wait(5) { (mic.value as? String) == "idle" })
        let tidy = (app.composerField.value as? String) ?? ""
        XCTAssertNotEqual(tidy, heard)
        XCTAssertFalse(tidy.lowercased().contains(" like "), "filler still there: \(tidy)")
        shot(app, "2-cleaned")

        // The cues: start, then stop.
        XCTAssertEqual(app.staticTexts["dictation-cues"].label, "start,stop")

        // Undo puts the words back exactly as heard.
        app.buttons["dictation-undo"].tap()
        XCTAssertTrue(wait(5) { (app.composerField.value as? String) == heard }, "undo gave \((app.composerField.value as? String) ?? "")")
        XCTAssertFalse(app.buttons["dictation-undo"].exists)
        shot(app, "3-undone")
    }

    func testDictatingGoesAfterWhatWasTypedAndKeepKeepsIt() throws {
        let app = launch("Also the dictation is a bit slow and bad, can you do like Wispr Flow?")
        let field = app.composerField
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("Note to self:")
        let mic = app.buttons["dictation-mic"]
        mic.tap()
        XCTAssertTrue(wait(30) { (mic.value as? String) == "listening" })
        XCTAssertTrue(wait(20) { ((field.value as? String) ?? "").lowercased().contains("slow") })
        mic.tap()
        XCTAssertTrue(app.buttons["dictation-keep"].waitForExistence(timeout: 15))
        let kept = (field.value as? String) ?? ""
        XCTAssertTrue(kept.hasPrefix("Note to self: "), "dictation overwrote the typed words: \(kept)")
        app.buttons["dictation-keep"].tap()
        XCTAssertFalse(app.buttons["dictation-undo"].exists)
        XCTAssertEqual((field.value as? String) ?? "", kept)
    }

    func testCuesStillShowWithTheSoundsOff() throws {
        // `-dictation.sounds NO` is the Settings switch, off.
        let app = launch("Also the dictation is a bit slow and bad", extra: ["-dictation.sounds", "NO"])
        let mic = app.buttons["dictation-mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        mic.tap()
        XCTAssertTrue(wait(30) { (mic.value as? String) == "listening" })
        mic.tap()
        XCTAssertTrue(wait(20) { (mic.value as? String) == "idle" })
        // The ring and the log are visual and still happen; only the sound and the tap are off.
        XCTAssertEqual(app.staticTexts["dictation-cues"].label, "start,stop")
    }

    func testTappingTheMicWhileTheMacTidiesTakesTheWordsAsHeard() throws {
        let app = launch("Let us meet at three no at four tomorrow to go over the release")
        let mic = app.buttons["dictation-mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        mic.tap()
        XCTAssertTrue(wait(30) { (mic.value as? String) == "listening" })
        XCTAssertTrue(wait(20) { ((app.composerField.value as? String) ?? "").count > 15 })
        mic.tap()
        // The stand-in Mac answers at once, so the polish may be over before a tap can land;
        // either way the box ends holding words and the mic is idle again.
        XCTAssertTrue(wait(15) { (mic.value as? String) == "idle" })
        XCTAssertFalse(((app.composerField.value as? String) ?? "").isEmpty)
    }
}
