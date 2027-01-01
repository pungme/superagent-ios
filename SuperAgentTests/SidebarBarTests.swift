import CoreGraphics
import Testing
@testable import SuperAgent

/// The sidebar's bar beside a chat: the search is always a button of its own, and whatever the width, the buttons and
/// the status share the column without lying over each other.
struct SidebarBarTests {
    @Test func buttonsAndStatusFitEveryColumn() {
        for column in stride(from: CGFloat(280), through: 420, by: 1) {
            let folded = SidebarBar.foldsActions(column: column)
            let room = SidebarBar.statusRoom(column: column, lead: SidebarBar.margin, folded: folded)
            #expect(SidebarGrid.edge + room + SidebarBar.clear + SidebarBar.buttons(folded: folded) + SidebarBar.margin <= column)
            // The Wi-Fi sign and a charging battery at 100 % (about 86) always have their place.
            #expect(room >= 88)
        }
    }

    /// New chat and Settings share our ⋯ at the usual width, where iOS folded them by itself, and stand alone in a wide column.
    @Test func actionsFoldUntilTheColumnIsWide() {
        #expect(SidebarBar.foldsActions(column: 280))
        #expect(SidebarBar.foldsActions(column: 320))
        #expect(!SidebarBar.foldsActions(column: 420))
    }

    /// A windowed iPad's own buttons stand first in the bar: the status gives way, never below its dot.
    @Test func windowButtonsTakeFromTheStatus() {
        let plain = SidebarBar.statusRoom(column: 320, lead: 10, folded: false)
        #expect(SidebarBar.statusRoom(column: 320, lead: 60, folded: false) < plain)
        #expect(SidebarBar.statusRoom(column: 280, lead: 120, folded: false) == 8)
    }

    @Test func shortWordsForANarrowBar() {
        #expect(ConnectionPill.shortLabel(for: .connected) == "Live")
        #expect(ConnectionPill.shortLabel(for: .connecting, everConnected: true) == "Connecting")
        #expect(ConnectionPill.shortLabel(for: .quotaExhausted) == "Relay limit")
        #expect(ConnectionPill.shortLabel(for: .machineOffline) == "Mac asleep")
    }

    /// Dot, glyph and gap of a row add up to the column its words start in.
    @Test func oneTextColumn() {
        #expect(SidebarGrid.text == SidebarGrid.edge + 7 + 8 + 19 + SidebarGrid.gap) // a pinned chat: unread dot, icon
        #expect(SidebarGrid.text == SidebarGrid.edge + 10 + 5 + 19 + SidebarGrid.gap) // a project: status, icon
    }
}
