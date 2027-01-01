import SwiftUI
import Testing
@testable import SuperAgent

/// The conversation is wrapped at the width its column ends on, however many widths it went through on the way.
@MainActor
struct SettledWidthTests {
    private final class Seen { var width: CGFloat = 0 }

    /// A column that is `start` wide, then goes through `steps` one after the other from its own measurement,
    /// as an unfolding iPhone Duo's Conductor does: all inside one SwiftUI update.
    private struct Column: View {
        let settled: SettledWidth
        let seen: Seen
        let start: CGFloat
        let steps: [CGFloat]
        @State private var at = -1
        @State private var go = false

        var body: some View {
            ScrollView {
                Color.clear.frame(height: 900)
                    .background(GeometryReader { g in let _ = seen.width = g.size.width; Color.clear })
                    .wrapped(at: settled)
            }
            .frame(width: at < 0 ? start : steps[at])
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in if at >= 0, at < steps.count - 1 { at += 1 } }
            .task { try? await Task.sleep(for: .milliseconds(300)); at = 0 }
        }
    }

    private func finalWidth(start: CGFloat, steps: [CGFloat]) async throws -> (child: CGFloat, value: CGFloat) {
        let settled = SettledWidth(), seen = Seen()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Column(settled: settled, seen: seen, start: start, steps: steps))
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(1200))
        return (seen.width, settled.value)
    }

    @Test func threeWidthsInOneUpdateEndOnTheLast() async throws {
        let r = try await finalWidth(start: 300, steps: [338, 336, 300])
        #expect(r.child == 300)
        #expect(r.value == 300)
    }

    @Test func aNarrowerColumnIsTaken() async throws {
        let r = try await finalWidth(start: 340, steps: [336, 310])
        #expect(r.child == 310)
    }

    @Test func aWiderColumnIsTaken() async throws {
        let r = try await finalWidth(start: 280, steps: [290, 330])
        #expect(r.child == 330)
    }

    /// While the edge moves the text keeps its wrap; it re-wraps once, when the edge stops.
    @Test func keepsItsWidthWhileTheEdgeMoves() async throws {
        let w = SettledWidth()
        w.measured(300)
        try await Task.sleep(for: .milliseconds(30))
        #expect(w.value == 300)
        for x in stride(from: 301.0, through: 306, by: 1) {
            w.measured(x)
            #expect(w.value == 300)
        }
        try await Task.sleep(for: .milliseconds(400))
        #expect(w.value == 306)
    }
}
