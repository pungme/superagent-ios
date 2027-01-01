import SwiftUI
import Testing
import UIKit
@testable import SuperAgent

/// "allow should always be on the right" (2027-01-01): fails when the yes is not the last one.
@MainActor struct AnswerRowTests {
    @Observable final class Seen { var at: [String: CGRect] = [:] }

    private struct Mark: View {
        let name: String, width: CGFloat, seen: Seen
        var body: some View {
            Text(name).frame(minWidth: width, maxWidth: .infinity, minHeight: 40)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seen.at[name] = $0 }
        }
    }

    private func places(_ width: CGFloat, _ row: (Seen) -> some View) async throws -> [String: CGRect] {
        let seen = Seen()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 300))
        window.rootViewController = UIHostingController(rootView: row(seen).frame(width: width))
        window.isHidden = false
        window.layoutIfNeeded()
        for _ in 0..<40 where seen.at["yes"] == nil { try await Task.sleep(for: .milliseconds(25)) }
        window.isHidden = true
        return seen.at
    }

    @Test func theYesIsRightOfTheNo() async throws {
        let at = try await places(360) { s in
            AnswerRow { Mark(name: "no", width: 60, seen: s) } yes: { Mark(name: "yes", width: 60, seen: s) }
        }
        let no = try #require(at["no"]), yes = try #require(at["yes"])
        #expect(no.maxX <= yes.minX)
        #expect(abs(no.minY - yes.minY) < 1)
    }

    @Test(arguments: [700.0, 320.0]) func aWiderYesNeverTakesItsPlace(width: Double) async throws {
        let at = try await places(width) { s in
            AnswerRow { Mark(name: "no", width: 120, seen: s) } wider: { Mark(name: "wider", width: 160, seen: s) } yes: { Mark(name: "yes", width: 120, seen: s) }
        }
        let no = try #require(at["no"]), wider = try #require(at["wider"]), yes = try #require(at["yes"])
        #expect(no.maxX <= yes.minX)
        // Beside it on a wide card, above it on a narrow one: the yes is always the last, at the bottom right.
        if width > 500 { #expect(no.maxX <= wider.minX && wider.maxX <= yes.minX) } else { #expect(wider.maxY <= yes.minY) }
        #expect(yes.maxX >= wider.maxX - 1)
    }
}
