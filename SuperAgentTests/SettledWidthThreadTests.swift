import SwiftUI
import Testing
@testable import SuperAgent

@MainActor
struct SettledWidthThreadTests {
    private func wait(for expected: CGFloat, in width: SettledWidth) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while width.value != expected, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(width.value == expected)
    }

    @Test func measurementFromRendererThreadReachesMainActor() async throws {
        let width = SettledWidth()
        await Task.detached { width.measured(301.4) }.value
        try await wait(for: 301, in: width)
    }

    @Test func rendererBurstSettlesOnLastMeasurement() async throws {
        let width = SettledWidth()
        width.measured(300)
        try await wait(for: 300, in: width)
        await Task.detached {
            for value: CGFloat in [338, 336, 310, 329] { width.measured(value) }
        }.value
        try await wait(for: 329, in: width)
        // A cancelled older debounce must not overwrite the latest result.
        try await Task.sleep(for: .milliseconds(200))
        #expect(width.value == 329)
    }

    @Test func mainThreadLayoutDoesNotPublishDuringItsPass() async throws {
        let width = SettledWidth()
        width.measured(320)
        #expect(width.value == 0)
        try await wait(for: 320, in: width)
    }
}
