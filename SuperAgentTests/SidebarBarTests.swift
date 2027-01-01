import CoreGraphics
import Testing
@testable import SuperAgent

/// The sidebar's bar beside a chat: the search is always a button of its own, and whatever the width, the buttons and
/// the status share the column without lying over each other.
struct SidebarBarTests {
    @Test func buttonsAndStatusFitEveryColumn() {
        for phone in [false, true] {
            for column in stride(from: CGFloat(280), through: 420, by: 1) {
                let folded = SidebarBar.foldsActions(column: column, phone: phone)
                let room = SidebarBar.statusRoom(column: column, lead: SidebarBar.margin, folded: folded)
                #expect(SidebarBar.margin * 2 + room + SidebarBar.buttons(folded: folded) <= column)
                // A dot always has its place.
                #expect(room >= 24)
            }
        }
    }

    /// An open iPhone Duo keeps New chat and Settings as buttons; a narrow iPad column puts them behind one ⋯.
    @Test func actionsFoldOnlyOnANarrowIPadColumn() {
        #expect(SidebarBar.foldsActions(column: 280, phone: false))
        #expect(!SidebarBar.foldsActions(column: 320, phone: false))
        #expect(!SidebarBar.foldsActions(column: 280, phone: true))
    }

    /// A windowed iPad's own buttons stand first in the bar: the status gives way, never below its dot.
    @Test func windowButtonsTakeFromTheStatus() {
        let plain = SidebarBar.statusRoom(column: 320, lead: 10, folded: false)
        #expect(SidebarBar.statusRoom(column: 320, lead: 60, folded: false) < plain)
        #expect(SidebarBar.statusRoom(column: 280, lead: 120, folded: false) == 8)
    }

    /// Each status says no more than the one before it, and the last leaves out the same-Wi-Fi icon's room too.
    @Test func wifiIconGivesWayLast() {
        #expect(SidebarBar.Status.allCases.map(\.percent) == [true, true, true, false, false])
        #expect(SidebarBar.Status.allCases.map(\.wifi) == [true, true, true, true, false])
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
