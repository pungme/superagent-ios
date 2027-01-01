import XCTest
@testable import SuperAgent

/// The per-Conductor "Answers: Off / Obvious" over the phone link (Mac level 14).
@MainActor
final class ConductorAnswersTests: XCTestCase {
    func testStateCarriesAnswersAndOlderMacsLeaveItOut() throws {
        let on = #"{"chatId":"cm","routing":"confirm","sessions":[],"selfAnswer":true}"#
        XCTAssertEqual(try JSONDecoder().decode(WireConductorState.self, from: Data(on.utf8)).selfAnswer, true)
        let old = #"{"chatId":"cm","routing":"confirm","sessions":[]}"#
        XCTAssertNil(try JSONDecoder().decode(WireConductorState.self, from: Data(old.utf8)).selfAnswer)
    }

    func testOneConductorsSwitchDoesNotReachAnother() async {
        let c = Connection(machine: PairedMachine(id: "harness", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 1, count: 32),
                                                  token: "t", pairedAt: .now))
        XCTAssertTrue(c.conductorAnswersSupported)
        let before = await c.conductorSelfAnswer(workspaceId: "w-site")
        XCTAssertEqual(before, false)
        await c.conductorSetSelfAnswer(workspaceId: "w-site", on: true)
        XCTAssertEqual(c.conductorAnswers["w-site"], true)
        XCTAssertNotEqual(c.conductorAnswers["w-api"], true)
        let after = await c.conductorSelfAnswer(workspaceId: "w-site")
        XCTAssertEqual(after, true)
        await c.conductorSetSelfAnswer(workspaceId: "w-site", on: false)
        XCTAssertEqual(c.conductorAnswers["w-site"], false)
    }
}
