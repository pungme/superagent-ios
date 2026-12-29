import XCTest

/// "Sometimes the scrolling just stopped working. The scrolling inertial" and "when i scroll up it jumps for no
/// reason" (2026-12-28). Real flicks up through a long chat while the agent in it goes on working, read frame by frame
/// inside the app (`-glideProbe`): a flick must run its course, and the page must never move unlike the glide it is in.
final class GlideUITests: XCTestCase {
    struct Frame { let ms: Int, y: Double, h: Double, phase: Int, moved: Double?, dt: Int }
    struct Glide { let from: Int, ms: Int, startV: Double, endV: Double, atEdge: Bool }
    struct Jump { let ms: Int, moved: Double, expected: Double, phase: Int }

    struct Trace {
        let frames: [Frame], view: Double, top: Double, bottom: Double

        init?(_ path: String) {
            guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let raw = o["frames"] as? [[Any]] else { return nil }
            func n(_ v: Any) -> Double? { (v as? NSNumber)?.doubleValue }
            frames = raw.map { Frame(ms: Int(n($0[0]) ?? 0), y: n($0[1]) ?? 0, h: n($0[2]) ?? 0, phase: Int(n($0[3]) ?? 0), moved: n($0[4]), dt: Int(n($0[5]) ?? 0)) }
            view = n(o["view"] ?? 0) ?? 0; top = n(o["top"] ?? 0) ?? 0; bottom = n(o["bottomInset"] ?? 0) ?? 0
        }

        /// Points a second the rows moved on screen, over the frames `r`.
        private func speed(_ r: ArraySlice<Frame>) -> Double {
            let t = r.reduce(0) { $0 + $1.dt }
            return t == 0 ? 0 : r.reduce(0) { $0 + abs($1.moved ?? 0) } / Double(t) * 1000
        }

        /// One per finger lifted at speed. Still counted when no glide followed at all: that is a flick stopped at once.
        var glides: [Glide] {
            var out: [Glide] = []
            var i = 1
            while i < frames.count {
                guard frames[i - 1].phase == 1, frames[i].phase != 1 else { i += 1; continue }
                // Its fastest frame: in a short column the finger is up again after two.
                let lifted = (max(0, i - 4)...i).map { speed(frames[$0...$0]) }.max() ?? 0
                var j = i
                while j < frames.count, frames[j].phase == 2 { j += 1 }
                if lifted > 600, j < frames.count {
                    // The last three frames that glided (the one where the phase ended may already stand still).
                    let end = speed(frames[max(i, j - 4)..<max(i, j - 1)])
                    let f = frames[max(i, j - 1)]
                    let edge = f.y <= top + 2 || f.y >= f.h + bottom - view - 2
                    out.append(Glide(from: frames[i].ms, ms: frames[j].ms - frames[i].ms, startV: lifted,
                                     endV: j - i < 4 ? lifted : end, atEdge: edge || frames[j].phase == 1))
                }
                i = max(j, i + 1)
            }
            return out
        }

        /// The page moved in a way no reader asked for. At rest (and not at the end, where it follows what arrives):
        /// at all. In a glide: back against it, or further than its own speed could take it. Over five frames, because
        /// one late frame is made up for by the next ones.
        var jumps: [Jump] {
            var out: [Jump] = []
            var lifted = 0.0, way = 0.0
            for i in frames.indices.dropFirst(5) {
                let f = frames[i]
                if frames[i - 1].phase == 1 {
                    lifted = speed(frames[max(0, i - 4)..<i])
                    way = frames[max(0, i - 4)..<i].reduce(0) { $0 + ($1.moved ?? 0) }
                }
                // Under the finger: further than the finger went.
                if f.phase == 1, let m = f.moved, abs(m) > 1800 * Double(f.dt) / 1000 * 1.5 + 60 { out.append(Jump(ms: f.ms, moved: m, expected: 0, phase: 1)) }
                // The first frames after the finger lifts are not judged: one of them stands still.
                guard let m = f.moved, frames[(i - 4)...i].allSatisfy({ $0.phase != 1 }) else { continue }
                let gap = frames[i - 1].h + bottom - view - frames[i - 1].y, overTop = f.y < top + 2
                if f.phase == 0 {
                    if gap > 60, !overTop, frames[i - 1].phase == 0, abs(m) > 4 { out.append(Jump(ms: f.ms, moved: m, expected: 0, phase: 0)) }
                } else if !overTop, gap > 0 {
                    let five = frames[(i - 4)...i], went = five.reduce(0) { $0 + ($1.moved ?? 0) }
                    let most = max(lifted, 1800) * Double(five.reduce(0) { $0 + $1.dt }) / 1000 * 1.3 + 24
                    if m * way < 0, abs(m) > 4 { out.append(Jump(ms: f.ms, moved: m, expected: 0, phase: 2)) }
                    else if abs(went) > most, abs(m) > 24 { out.append(Jump(ms: f.ms, moved: m, expected: most, phase: 2)) }
                }
            }
            return out
        }
        var lateFrames: Int { frames.filter { $0.phase == 2 && $0.dt > 34 }.count }
    }

    private func run(_ fixture: [String], name: String, flicks: Int = 8, pause: useconds_t = 2_300_000,
                     down: Bool = false, first: (XCUIApplication) -> Void = { _ in }, then: (XCUIApplication) -> Void = { _ in }) throws -> Trace {
        let env = ProcessInfo.processInfo.environment
        let out = (env["GLIDE_OUT_DIR"] ?? NSTemporaryDirectory()) + "/glide-\(name).json"
        try? FileManager.default.removeItem(atPath: out)
        let app = XCUIApplication()
        var args = ["-sidebarHarness", "-noKeyboard", "-glideProbe",
                    "-hang.chats", "{}", "-diagnostics.askedAt", "99999999999"] + (fixture.contains("-glideList") ? [] : ["-openChat", "c1"]) + fixture
        if let real = env["GLIDE_TRANSCRIPT"] { args += ["-transcriptFile", real] }
        app.launchArguments = args
        app.launchEnvironment["GLIDE_PROBE_OUT"] = out
        if let states = env["CONDUCTOR_STATES"], fixture.contains("-glideList") { app.launchEnvironment["CONDUCTOR_STATES"] = states }
        app.launch()
        first(app)
        let list = fixture.contains("-glideList") ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        sleep(4)
        let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let f = list.frame
        for _ in 0..<flicks {
            // Short and fast, the finger off the glass while it moves.
            let from = window.withOffset(CGVector(dx: f.midX, dy: f.minY + f.height * 0.40))
            let to = window.withOffset(CGVector(dx: f.midX, dy: f.minY + f.height * 0.62))
            (down ? to : from).press(forDuration: 0.01, thenDragTo: down ? from : to, withVelocity: 1800, thenHoldForDuration: 0)
            usleep(pause)
        }
        then(app)
        sleep(2)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        app.terminate()
        return try XCTUnwrap(Trace(out), "the app wrote no trace")
    }

    private func check(_ t: Trace, file: StaticString = #filePath, line: UInt = #line) {
        let glides = t.glides, free = glides.filter { !$0.atEdge }
        for g in glides { print("GLIDE at \(g.from) ms: \(g.ms) ms, from \(Int(g.startV)) to \(Int(g.endV)) pt/s\(g.atEdge ? " (edge)" : "")") }
        for j in t.jumps { print("JUMP at \(j.ms) ms: moved \(j.moved), expected \(Int(j.expected)), phase \(j.phase)") }
        print("GLIDE late frames (over 34 ms) while gliding: \(t.lateFrames), longest \(t.frames.filter { $0.phase == 2 }.map(\.dt).max() ?? 0) ms")
        XCTAssertGreaterThanOrEqual(free.count, 4, "flicks that glided", file: file, line: line)
        let dead = free.filter { $0.endV > 150 }
        XCTAssertTrue(dead.isEmpty, "\(dead.count) of \(free.count) flicks were stopped at speed: \(dead.map { "\(Int($0.endV)) pt/s after \($0.ms) ms" })", file: file, line: line)
        XCTAssertTrue(t.jumps.isEmpty, "the page jumped \(t.jumps.count) times: \(t.jumps.map { "\(Int($0.moved)) pt" })", file: file, line: line)
    }

    /// Up through the history, then back with the arrow: at the newest message, and it stays there as more arrives.
    func testBackAtTheEndItFollowsAgain() throws {
        let t = try run(["-heavyTranscript", "-imageHistory", "-liveChat"], name: "back", flicks: 4, then: { app in
            let arrow = app.buttons["scroll-to-latest"]
            XCTAssertTrue(arrow.waitForExistence(timeout: 5))
            arrow.tap()
            sleep(6)
        })
        let last = t.frames.filter { $0.ms > t.frames.last!.ms - 4_000 }
        let gaps = last.map { $0.h + t.bottom - t.view - $0.y }
        XCTAssertGreaterThan(Set(last.map(\.h)).count, 3, "more arrived meanwhile")
        XCTAssertLessThan(gaps.filter { $0 > 60 }.count, gaps.count / 20, "it follows the end: furthest \(gaps.max() ?? 0) pt away")
        XCTAssertLessThan(gaps.last ?? 999, 60)
    }

    /// The keyboard coming up at the end keeps the end in view while the agent writes.
    func testTheKeyboardKeepsTheEndInView() throws {
        let t = try run(["-longTranscript", "-liveChat"], name: "keyboard", flicks: 0, then: { app in
            app.composerField.tap()
            sleep(5)
            if !app.keyboards.firstMatch.exists { print("KEYBOARD not on screen (hardware keyboard)") }
        })
        let last = t.frames.filter { $0.ms > t.frames.last!.ms - 3_000 }
        let gaps = last.map { $0.h + t.bottom - t.view - $0.y }
        XCTAssertLessThan(gaps.filter { $0 > 60 }.count, gaps.count / 20, "furthest \(gaps.max() ?? 0) pt from the end")
    }

    /// Today, with the agents asked for again and again while it glides.
    func testFlicksThroughToday() throws {
        let t = try run(["-withConductor", "-conductorMany", "-storm", "-tab", "activity", "-glideList", "-conductorPollFast", "-conductorChurn"],
                        name: "today", flicks: 3, down: true)
        for g in t.glides { print("GLIDE at \(g.from) ms: \(g.ms) ms, from \(Int(g.startV)) to \(Int(g.endV)) pt/s\(g.atEdge ? " (edge)" : "")") }
        let dead = t.glides.filter { !$0.atEdge && $0.endV > 150 }
        XCTAssertFalse(t.glides.isEmpty)
        XCTAssertTrue(dead.isEmpty, "stopped at speed: \(dead.map { "\(Int($0.endV)) pt/s after \($0.ms) ms" })")
    }

    func testFlicksThroughAQuietChat() throws { check(try run(["-heavyTranscript", "-imageHistory"], name: "quiet")) }
    func testFlicksWhileTheAgentWorks() throws { check(try run(["-heavyTranscript", "-imageHistory", "-liveChat"], name: "live")) }
    /// Older pages come from the Mac under the flicks, thousands of messages before the ones held (package B, row 2).
    /// Pages take 400 ms, and what is laid out moves up with the reader.
    func testFlicksWhileOlderPagesLoad() throws {
        let t = try run(["-heavyTranscript", "-macHistory", "1", "-historyEvents", "4000", "-historySlow", "400"], name: "older",
                        flicks: 40, pause: 350_000)
        check(t)
    }
    /// The same while the agent goes on writing at the other end, then all the way back down by hand.
    func testFlicksThroughOlderPagesWhileTheAgentWorks() throws {
        let t = try run(["-longTranscript", "-liveChat", "-macHistory", "1", "-historyEvents", "4000", "-historySlow", "400"], name: "older-live",
                        flicks: 30, pause: 350_000)
        check(t)
    }
    func testFlicksBackDownThroughWhatWasLeftOut() throws {
        let t = try run(["-longTranscript", "-macHistory", "1", "-historyEvents", "4000", "-historyPins"], name: "down",
                        flicks: 24, pause: 350_000, down: true, first: { app in
            let strip = app.buttons["pin-strip"]
            XCTAssertTrue(strip.waitForExistence(timeout: 15))
            strip.tap()
            sleep(6)
        })
        check(t)
    }
    func testQuickFlicksWhileTheAgentWorks() throws {
        check(try run(["-heavyTranscript", "-imageHistory", "-liveChat"], name: "quick", flicks: 14, pause: 250_000))
    }
}
