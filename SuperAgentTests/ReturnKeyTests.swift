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

    // MARK: letters still on their way into the field when Return is pressed

    /// Plays `shown` (the field after each change) against the keys; what is still on its way after.
    private func left(_ keys: [LettersOnTheWay.Key], shown: [String], dropped: Bool = false) -> LettersOnTheWay {
        var letters = LettersOnTheWay(), last = ""
        keys.forEach { letters.pressed($0) }
        for text in shown {
            _ = letters.changed(before: text.last, shorter: text.count < last.count, dropped: dropped)
            last = text
        }
        return letters
    }

    @Test func aLetterNotInTheFieldYetIsStillOnItsWay() {
        #expect(left([.letter("f"), .letter("a"), .letter("s"), .letter("t")], shown: ["f", "fa", "fas"]).keys == [.letter("t")])
        #expect(left([.letter("o"), .letter("k")], shown: ["o", "ok"]).keys.isEmpty)
    }

    @Test func autocorrectionDoesNotCountAsTheNextLetter() {
        // The space corrects the word first and comes after.
        #expect(left([.letter(" ")], shown: ["the"]).keys == [.letter(" ")])
        #expect(left([.letter(" ")], shown: ["the", "the "]).keys.isEmpty)
    }

    @Test func aKeyWithShiftNamesThePlainKey() {
        #expect(left([.shifted("a"), .shifted("/")], shown: ["A", "A?"]).keys.isEmpty)
        #expect(left([.shifted("'"), .letter("-")], shown: ["“", "“—"]).keys.isEmpty)
    }

    @Test func halfAnAccentAndItsLetterAreTwoKeys() {
        #expect(left([.option, .letter("e")], shown: ["´"]).keys == [.letter("e")])
        #expect(left([.option, .letter("e")], shown: ["´", "é"]).keys.isEmpty)
    }

    @Test func aDeletionInAnEmptyFieldIsNotWaitedFor() {
        #expect(left([.letter("a"), .deletion, .deletion, .letter("h")], shown: ["a", "", "h"]).keys.isEmpty)
    }

    @Test func onlyWhatIsCertainIsPutBack() {
        #expect(LettersOnTheWay.Key.letter("t").adds == "t")
        #expect(LettersOnTheWay.Key.shifted("t").adds == "T")
        #expect(LettersOnTheWay.Key.shifted("/").adds == nil)
        #expect(LettersOnTheWay.Key.option.adds == nil)
        // A change no key explains: nothing is put back then, or it could come twice.
        #expect(left([.letter("x")], shown: ["ø"], dropped: true).unsure)
    }

    @Test func aLaterLetterMeansTheDroppedOnesAreGone() {
        var letters = LettersOnTheWay()
        for c in "ddb" { letters.pressed(.letter(c)) }
        #expect(letters.changed(before: "b", shorter: false, dropped: false) == 0)
        letters = LettersOnTheWay()
        for c in "ddb" { letters.pressed(.letter(c)) }
        #expect(letters.changed(before: "b", shorter: false, dropped: true) == 3)
    }
}
