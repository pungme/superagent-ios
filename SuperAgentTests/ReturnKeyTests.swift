import Testing
import SwiftUI
import UIKit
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

    private typealias Field = LettersOnTheWay.Field
    private func field(_ text: String, at cursor: Int? = nil, selected: Int = 0) -> Field {
        Field(text: text, selection: NSRange(location: cursor ?? (text as NSString).length, length: selected))
    }

    /// Plays `shown` (the field after each change, cursor at its end) against the keys, from an empty field.
    private func played(_ keys: [LettersOnTheWay.Key], shown: [String], dropped: Bool = false)
        -> (letters: LettersOnTheWay, missing: [String]) {
        var letters = LettersOnTheWay(), last = field(""), missing: [String] = []
        keys.forEach { letters.pressed($0) }
        for text in shown {
            let now = field(text)
            missing += letters.changed(from: last, to: now, dropped: dropped).missing
            last = now
        }
        return (letters, missing)
    }

    /// The text after everything, with what would be put back once the field is still.
    private func final(_ keys: [LettersOnTheWay.Key], shown: [String]) -> String {
        let p = played(keys, shown: shown, dropped: true)
        return (shown.last ?? "") + p.letters.certain.compactMap(\.adds).joined()
    }

    // The two sequences from the review: a letter must never come twice.
    @Test func anAccentThatComesAsOneChangeIsNotFollowedByItsLetter() {
        #expect(final([.option, .letter("e")], shown: ["é"]) == "é")
    }

    @Test func twoLettersThatComeAsOneChangeAreNotPutInAgain() {
        #expect(final([.letter("a"), .letter("b")], shown: ["ab"]) == "ab")
        #expect(played([.letter("a"), .letter("b")], shown: ["ab"], dropped: true).missing.isEmpty)
        #expect(played([.letter("a"), .letter("b"), .letter("c")], shown: ["ab"], dropped: true).letters.keys == [.letter("c")])
    }

    @Test func aLetterNotInTheFieldYetIsStillOnItsWay() {
        #expect(played([.letter("f"), .letter("a"), .letter("s"), .letter("t")], shown: ["f", "fa", "fas"]).letters.keys == [.letter("t")])
        #expect(played([.letter("o"), .letter("k")], shown: ["o", "ok"]).letters.keys.isEmpty)
    }

    @Test func droppedLettersArePutBackWhenEverythingElseIsAccountedFor() {
        #expect(final([.letter("f"), .letter("a"), .letter("s"), .letter("t")], shown: ["f", "fa"]) == "fast")
        #expect(final([.shifted("o"), .letter("k")], shown: ["O"]) == "Ok")
    }

    @Test func aLaterLetterShowsWhichOnesAreMissing() {
        let p = played([.letter("d"), .letter("d"), .letter("b")], shown: ["b"], dropped: true)
        #expect(p.missing == ["d", "d"])
        #expect(p.letters.keys.isEmpty)
        // Not dropped by anything known: nothing is made of it.
        #expect(played([.letter("d"), .letter("d"), .letter("b")], shown: ["b"]).missing.isEmpty)
    }

    @Test func anUnknownKeyBeforeALaterLetterIsNotGuessed() {
        let p = played([.letter("d"), .shifted("/"), .letter("b")], shown: ["b"], dropped: true)
        #expect(p.missing.isEmpty)
        #expect(p.letters.certain.isEmpty)
    }

    @Test func nothingIsPutBackAfterAChangeNoKeyExplains() {
        // Autocorrection, smart punctuation, a paste, an emoji: all change more, or something else, than the key says.
        for shown in ["the", "“", "x pasted", "🙂", "ø"] {
            #expect(final([.letter("x"), .letter("y")], shown: [shown]) == shown)
        }
        // Also when a later letter fits again.
        #expect(final([.shifted("/"), .letter("a"), .letter("b")], shown: ["?", "?a"]) == "?a")
    }

    @Test func aTextPutThereByTheAppIsNotTakenForAKey() {
        var letters = LettersOnTheWay()
        "abc".forEach { letters.pressed(.letter($0)) }
        _ = letters.changed(from: field("other words"), to: field("a"), dropped: true)
        #expect(letters.certain.isEmpty)
    }

    @Test func theWholeTextCountsAlsoInTheMiddleAndOverASelection() {
        var letters = LettersOnTheWay()
        letters.pressed(.letter("X")); letters.pressed(.letter("Y"))
        #expect(letters.changed(from: field("abcd", at: 2), to: field("abXcd", at: 3), dropped: true).settled == 1)
        #expect(letters.certain == [.letter("Y")])
        letters = LettersOnTheWay()
        letters.pressed(.letter("X")); letters.pressed(.letter("Y"))
        #expect(letters.changed(from: field("abcd", at: 1, selected: 2), to: field("aXd", at: 2), dropped: true).settled == 1)
        #expect(letters.certain == [.letter("Y")])
    }

    @Test func autocorrectionDoesNotCountAsTheNextLetter() {
        // The space corrects the word first and comes after.
        #expect(played([.letter(" ")], shown: ["the"]).letters.keys == [.letter(" ")])
        #expect(played([.letter(" ")], shown: ["the", "the "]).letters.keys.isEmpty)
    }

    @Test func aKeyWithShiftNamesThePlainKey() {
        #expect(played([.shifted("a"), .shifted("/")], shown: ["A", "A?"]).letters.keys.isEmpty)
        #expect(played([.shifted("'"), .letter("-")], shown: ["“", "“—"]).letters.keys.isEmpty)
    }

    @Test func halfAnAccentAndItsLetterAreTwoKeys() {
        #expect(played([.option, .letter("e")], shown: ["´"]).letters.keys == [.letter("e")])
        #expect(played([.option, .letter("e")], shown: ["´", "é"]).letters.keys.isEmpty)
    }

    @Test func aDeletionInAnEmptyFieldIsNotWaitedFor() {
        #expect(played([.letter("a"), .deletion, .deletion, .letter("h")], shown: ["a", "", "h"]).letters.keys.isEmpty)
    }

    @Test func onlyAPlainLetterSaysWhatItAdds() {
        #expect(LettersOnTheWay.Key.letter("t").adds == "t")
        #expect(LettersOnTheWay.Key.shifted("t").adds == "T")
        for key in [LettersOnTheWay.Key.shifted("/"), .option, .deletion, .move] { #expect(key.adds == nil) }
    }

    // MARK: nothing is kept of a field that was left

    @MainActor @Test func leavingTheFieldLetsGoOfItAndOfItsSend() {
        weak var gone: UITextView?
        weak var held: NSObject?
        let keys = ReturnInOrder()
        autoreleasepool {
            let field = UITextView(), owner = NSObject()
            (gone, held) = (field, owner)
            keys.attach(to: field) { _ in _ = owner }
            keys.detach()
        }
        #expect(gone == nil)
        #expect(held == nil)
    }

    @MainActor @Test func aNewAttachmentKeepsTheSendItCameWith() {
        let keys = ReturnInOrder(), field = UITextView()
        var sent: [String] = []
        keys.attach(to: field) { _ in sent.append("old") }
        // SwiftUI puts its own delegate back: attached again, with a new send.
        field.delegate = nil
        keys.attach(to: field) { _ in sent.append("new") }
        keys.returned(shift: false, again: false)
        #expect(sent == ["new"])
        keys.returned(shift: false, again: true)
        #expect(sent == ["new"], "a held Return sends once")
        keys.detach()
        #expect(field.delegate == nil)
        keys.returned(shift: false, again: false)
        #expect(sent == ["new"])
    }
}
