import Testing
import SwiftUI
@testable import SuperAgent

/// Hardware Return in the composer: Return sends, Shift+Return breaks the line.
struct ReturnKeyTests {
    @Test func returnSendsWords() {
        #expect(ReturnKey.action(shift: false, draft: "hello") == .send)
    }

    @Test func returnOnNothingSendsNothing() {
        #expect(ReturnKey.action(shift: false, draft: "  \n ") == .ignore)
    }

    @Test func shiftReturnBreaksTheLineEvenOnAnEmptyDraft() {
        #expect(ReturnKey.action(shift: true, draft: "hello") == .newline)
        #expect(ReturnKey.action(shift: true, draft: "") == .newline)
    }

    @Test func theBreakGoesAtTheCursor() {
        let r = ReturnKey.insertingNewline(into: "firstsecond", selected: 5..<5)
        #expect(r.text == "first\nsecond")
        #expect(r.cursor == 6)
    }

    @Test func theBreakReplacesASelection() {
        let r = ReturnKey.insertingNewline(into: "one XX two", selected: 4..<6)
        #expect(r.text == "one \n two")
        #expect(r.cursor == 5)
    }

    @Test func withNoKnownCursorTheBreakGoesAtTheEnd() {
        let r = ReturnKey.insertingNewline(into: "line", selected: nil)
        #expect(r.text == "line\n")
        #expect(r.cursor == 5)
    }

    @Test func aStaleSelectionIsClampedToTheText() {
        let r = ReturnKey.insertingNewline(into: "ab", selected: 7..<9)
        #expect(r.text == "ab\n")
    }

    @Test func offsetsCountCharactersNotBytes() {
        let text = "héllo 👋🏽 there"
        let at = text.index(text.startIndex, offsetBy: 7)
        let offsets = ReturnKey.offsets(of: TextSelection(insertionPoint: at), in: text)
        #expect(offsets == 7..<7)
        #expect(ReturnKey.insertingNewline(into: text, selected: offsets).text == "héllo 👋🏽\n there")
    }

    @Test func aSelectionFromLongerOlderTextIsClamped() {
        let old = "a much longer draft from before"
        let stale = TextSelection(insertionPoint: old.index(old.startIndex, offsetBy: 20))
        let offsets = ReturnKey.offsets(of: stale, in: "short")
        #expect(offsets == 5..<5)
    }
}
