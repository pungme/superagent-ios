import SwiftUI
import Testing
@testable import SuperAgent

/// The icon of who the message goes to, in the empty space above the + (ComposerRecipient).
@MainActor
struct ComposerRecipientTests {
    /// The message box's own sums: its lines in the 15.5 pt font and 7 pt above and under them, never under the +.
    private func box(lines: Int, well: CGFloat = 34, line: CGFloat = 18.5) -> CGFloat { max(well, CGFloat(lines) * line + 14) }

    @Test func itComesWithTheFourthLine() {
        let shown = (1...6).map { ComposerRecipient.fits(height: box(lines: $0), well: 34) }
        #expect(shown == [false, false, false, true, true, true])
    }

    @Test(arguments: [CGFloat(28), 34, 40, 46]) func itNeverTouchesTheButtonUnderIt(well: CGFloat) {
        let side = ComposerRecipient.side(well: well)
        #expect(side <= well)
        let least = (0...400).map { CGFloat($0) / 2 }.first { ComposerRecipient.fits(height: $0, well: well) }!
        #expect(least - well - side >= ComposerRecipient.gap)
        #expect(!ComposerRecipient.fits(height: well, well: well))
    }

    /// Half a pixel of rounding in a line's height does not switch it at any number of lines.
    @Test func noLineCountSitsOnTheLimit() {
        for lines in 1...6 {
            let h = box(lines: lines)
            #expect(ComposerRecipient.fits(height: h - 0.34, well: 34) == ComposerRecipient.fits(height: h + 0.34, well: 34))
        }
    }

    private func chat(_ conductor: String?, title: String = "Fix the login") -> WireChat {
        WireChat(id: "c", workspaceId: "w", title: title, updatedAt: 0, live: false, conductor: conductor)
    }

    @Test func anAgentWearsItsOwnIconEveryOtherChatItsProjects() {
        #expect(ComposerRecipient.topic(chat: chat("session"), icon: "design") == .design)
        #expect(ComposerRecipient.topic(chat: chat("session"), icon: nil) == .bug, "none given: the guess the lists make")
        #expect(ComposerRecipient.topic(chat: chat("main"), icon: nil) == nil)
        #expect(ComposerRecipient.topic(chat: chat(nil), icon: nil) == nil)
        #expect(ComposerRecipient.topic(chat: nil, icon: nil) == nil)
    }

    @Test func aTakenBackIconIsForgotten() {
        let c = Connection(machine: PairedMachine(id: "w-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 1, count: 32), token: "t", pairedAt: .now))
        c.noteIcons([("a", "bug"), ("b", nil)])
        #expect(c.agentIcons == ["a": "bug"])
        c.noteIcons([("b", "docs")])
        #expect(c.agentIcons == ["a": "bug", "b": "docs"], "an answer about some agents leaves the others")
        c.noteIcons([("a", nil)])
        #expect(c.agentIcons == ["b": "docs"])
    }
}
