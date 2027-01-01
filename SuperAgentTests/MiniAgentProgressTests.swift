import Testing
import SwiftUI
import UIKit
@testable import SuperAgent

@MainActor
struct MiniAgentProgressTests {
    private func session(_ pct: Int? = 76) -> WireConductorSession {
        var s = WireConductorSession(chatId: "progress", title: "WD-579 VAT correction, 4 deals", ticket: 579,
                                     summary: "", status: "working", updatedAt: 0)
        s.progress = pct.map { WireProgress(pct: $0) }
        return s
    }

    @Test func onlyActiveKnownProgressIsShown() {
        var s = session()
        for status in ["working", "needs-you"] {
            s.status = status
            #expect(MiniAgents.progress(s)?.pct == 76)
        }
        s.status = "idle"
        for state in ["later", "waiting", "ready", "done", "stopped"] {
            s.state = state
            #expect(MiniAgents.progress(s) == nil)
            #expect(!MiniAgents.accessibilityLabel(s).contains("76%"))
        }
        s.status = "closed"
        #expect(MiniAgents.progress(s) == nil)
        s.status = "working"; s.queued = true
        #expect(MiniAgents.progress(s) == nil)
        #expect(MiniAgents.progress(session(nil)) == nil)
    }

    @Test func voiceOverUsesTheFullCardsProgressWords() {
        var s = session(7)
        #expect(MiniAgents.accessibilityLabel(s).hasSuffix("Working, 7% done"))
        s.status = "needs-you"; s.progress?.approx = true
        #expect(MiniAgents.accessibilityLabel(s).hasSuffix("Needs you, ~7% done"))
        #expect(MiniAgents.accessibilityLabel(s).contains("WD-579"))
    }

    @Test func percentageChangesKeepTheSameCardSize() throws {
        let column = MiniAgentsColumn(state: nil, open: { _ in }, showAll: {})
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            let columnImage = ImageRenderer(content: column.frame(height: 1).environment(\.dynamicTypeSize, size))
            let width = try #require(columnImage.uiImage).size.width
            var heights: [CGFloat] = []
            for pct in [7, 76, 100] {
                let content = column.card(session(pct)).frame(width: width).environment(\.dynamicTypeSize, size)
                let renderer = ImageRenderer(content: content)
                let image = try #require(renderer.uiImage)
                #expect(image.size.width == width)
                heights.append(image.size.height)
            }
            #expect(Set(heights).count == 1)
        }
    }

    /// Optional real-store export, plus explicit edge cases: the exact narrow column in the report.
    @Test func picturesOfRealColumn() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], let path = env["CONDUCTOR_STATES"] else { return }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let real = try JSONDecoder().decode([String: [WireConductorSession]].self, from: data).values.flatMap { $0 }
        #expect(real.count >= 17)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for (sizeName, size) in [("normal", DynamicTypeSize.large), ("large-text", .accessibility5)] {
                let state = WireConductorState(chatId: "main", routing: "confirm", sessions: real)
                // A real window: ImageRenderer leaves a ScrollView's contents out, and the column is one.
                let column = MiniAgentsColumn(state: state, open: { _ in }, showAll: {})
                    .environment(\.dynamicTypeSize, size).ignoresSafeArea()
                let host = UIHostingController(rootView: column)
                host.safeAreaRegions = [] // the Duo's side inset pushed the column out of its own picture
                let width = host.sizeThatFits(in: CGSize(width: 1000, height: 1100)).width
                #expect(width >= MiniAgents.columnWidth)
                let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: width, height: 1100)
                window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
                window.rootViewController = host
                window.isHidden = false
                defer { window.isHidden = true }
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 2
                let png = UIGraphicsImageRenderer(bounds: window.bounds, format: format).pngData { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("narrow-progress-\(name)-\(sizeName).png"))
            }
        }
    }
}
