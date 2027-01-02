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
    private func played(_ keys: [LettersOnTheWay.Key], shown: [String]) -> LettersOnTheWay {
        var letters = LettersOnTheWay(), last = field("")
        keys.forEach { letters.pressed($0) }
        for text in shown {
            _ = letters.changed(from: last, to: field(text))
            last = field(text)
        }
        return letters
    }

    /// Whether letters are missing once the field has got all it is going to get.
    private func missing(_ keys: [LettersOnTheWay.Key], shown: [String]) -> Bool {
        let letters = played(keys, shown: shown)
        return letters.missing(letters.keys.count, in: field(shown.last ?? ""))
    }

    @Test func aLetterNotInTheFieldYetIsStillOnItsWay() {
        #expect(played([.letter("f"), .letter("a"), .letter("s"), .letter("t")], shown: ["f", "fa", "fas"]).keys == [.letter("t")])
        #expect(played([.letter("o"), .letter("k")], shown: ["o", "ok"]).keys.isEmpty)
        #expect(played([.letter("a"), .letter("b"), .letter("c")], shown: ["ab"]).keys == [.letter("c")])
    }

    @Test func aLetterThatNeverCameIsMissing() {
        #expect(missing([.letter("f"), .letter("a"), .letter("s"), .letter("t")], shown: ["f", "fa"]))
        #expect(missing([.letter("x")], shown: []))
        // After a smart quote, where the keys no longer say exactly what the text should be.
        #expect(missing([.shifted("'"), .letter("t")], shown: ["“"]))
        #expect(missing([.letter("k"), .shifted("/")], shown: ["k"]))
        #expect(missing([.letter("a"), .deletion], shown: ["a"]))
    }

    @Test func nothingIsMissingAfterAnAccentAutocorrectionOrSmartPunctuation() {
        #expect(!missing([.option, .letter("e")], shown: ["é"]))
        #expect(!missing([.option, .letter("e")], shown: ["´", "é"]))
        #expect(!missing([.letter(" ")], shown: ["the", "the "]))
        #expect(!missing([.shifted("'"), .letter("-")], shown: ["“", "“—"]))
        #expect(!missing([.shifted("a"), .shifted("/")], shown: ["A", "A?"]))
        #expect(!missing([.letter("i")], shown: ["I"]))
    }

    @Test func aDeletionInAnEmptyFieldIsNotWaitedFor() {
        #expect(played([.letter("a"), .deletion, .deletion, .letter("h")], shown: ["a", "", "h"]).keys.isEmpty)
        #expect(!missing([.letter("a"), .deletion, .deletion], shown: ["a", ""]))
    }

    @Test func aLaterLetterShowsThatOneWasLost() {
        var letters = LettersOnTheWay()
        "ddb".forEach { letters.pressed(.letter($0)) }
        #expect(letters.changed(from: field(""), to: field("b")).lost)
        #expect(letters.keys.isEmpty)
    }

    @Test func theWholeTextCountsAlsoInTheMiddleAndOverASelection() {
        var letters = LettersOnTheWay()
        "XY".forEach { letters.pressed(.letter($0)) }
        var c = letters.changed(from: field("abcd", at: 2), to: field("abXcd", at: 3))
        #expect(c.taken == [.letter("X")] && c.exact)
        letters = LettersOnTheWay()
        "XY".forEach { letters.pressed(.letter($0)) }
        c = letters.changed(from: field("abcd", at: 1, selected: 2), to: field("aXd", at: 2))
        #expect(c.taken == [.letter("X")] && c.exact)
    }

    @Test func autocorrectionDoesNotCountAsTheNextLetter() {
        #expect(played([.letter(" ")], shown: ["the"]).keys == [.letter(" ")])
    }
}

/// Return in a real text view, with the keys and the text's changes played in a given order.
@MainActor struct ReturnInOrderTests {
    /// A box that sends, as the composer does; `open` false while a picture is loading.
    @MainActor private final class Box {
        let field = UITextView()
        let keys = ReturnInOrder()
        var sent: [String] = []
        var open = true

        init() {
            keys.attach(to: field) { [unowned self] words in
                if self.open { self.sent.append(words) }
                return self.open
            }
        }
        func press(_ letters: String) { letters.forEach { keys.typed(.letter($0)) } }
        func press(_ key: LettersOnTheWay.Key) { keys.typed(key) }
        func pressReturn(shift: Bool = false) { keys.returned(shift: shift, again: false) }
        /// UIKit's change: the text as it is then, the cursor at its end.
        func shows(_ text: String) {
            field.text = text
            NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: field)
        }
        func still() async { try? await Task.sleep(for: .milliseconds(900)) }
    }

    @Test func returnWaitsForTheLettersBeforeIt() {
        let box = Box()
        box.press("ok"); box.shows("o"); box.pressReturn()
        #expect(box.sent.isEmpty)
        box.shows("ok")
        #expect(box.sent == ["ok"])
        #expect(box.field.text == "")
    }

    // One change with letters from both sides of a Return.
    @Test func whatWasTypedAfterReturnIsTheNextMessage() {
        let box = Box()
        box.press("a"); box.pressReturn(); box.press("b")
        box.shows("ab")
        #expect(box.sent == ["a"])
        #expect(box.field.text == "b")
    }

    @Test func twoReturnsInOneChangeSendTwoMessages() {
        let box = Box()
        box.press("a"); box.pressReturn(); box.press("b"); box.pressReturn()
        box.shows("ab")
        #expect(box.sent == ["a", "b"])
        #expect(box.field.text == "")
    }

    @Test func aLineBreakInsideOneChangeGoesWhereItWasPressed() {
        let box = Box()
        box.press("a"); box.pressReturn(shift: true); box.press("b")
        box.shows("ab")
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "a\nb")
    }

    @Test func nothingIsSplitOffWhenTheBoxDoesNotSend() {
        let box = Box()
        box.open = false
        box.press("a"); box.pressReturn(); box.press("b")
        box.shows("ab")
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "ab")
    }

    @Test func aCutMessageStaysInTheBoxUntilReturnIsPressedAgain() async {
        let box = Box()
        box.press("fast"); box.shows("f"); box.shows("fa"); box.pressReturn()
        await box.still()
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "fa", "nothing is made up")
        box.pressReturn()
        #expect(box.sent == ["fa"])
    }

    @Test func aLetterThatComesVeryLateIsInTheTextOnce() async {
        let box = Box()
        box.press("a"); box.pressReturn()
        await box.still()
        box.shows("a")
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "a")
        box.pressReturn()
        #expect(box.sent == ["a"])
    }

    @Test func aLostLetterHoldsTheReturnAlsoWhenLaterOnesCome() {
        let box = Box()
        box.press("ab"); box.pressReturn()
        box.shows("b")
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "b")
    }

    @Test func aLineBreakDoesNotHideALostLetter() async {
        let box = Box()
        box.press("ab"); box.shows("a"); box.pressReturn(shift: true)
        await box.still()
        #expect(box.field.text == "a\n")
        box.press("c"); box.shows("a\nc"); box.pressReturn()
        #expect(box.sent.isEmpty, "held once, so that it is seen")
        box.pressReturn()
        #expect(box.sent == ["a\nc"])
    }

    @Test func anAccentIsSentOnceItIsStill() async {
        let box = Box()
        box.press(.option); box.press("e"); box.pressReturn()
        box.shows("é")
        await box.still()
        #expect(box.sent == ["é"])
        #expect(box.field.text == "")
    }

    @Test func typingOnAfterAnAccentIsTheNextMessage() {
        let box = Box()
        box.press(.option); box.press("e"); box.pressReturn()
        box.shows("é")
        box.press("n"); box.shows("én")
        #expect(box.sent == ["é"])
        #expect(box.field.text == "n")
    }

    // MARK: an older copy of the text, written into the field without a word when the app is left

    /// Types `text`, a letter at a time, each one in the field before the next.
    private func type(_ text: String, into box: Box) {
        var shown = box.field.text ?? ""
        for c in text { box.press(.letter(c)); shown.append(c); box.shows(shown) }
    }

    /// The older copy, and the next letter at a cursor inside it.
    private func showsOlder(_ text: String, cursor: Int, in box: Box) {
        box.field.text = text
        box.field.selectedRange = NSRange(location: cursor, length: 0)
        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: box.field)
    }

    @Test func lettersTypedOnAnOlderCopyAreNotSentAndNothingIsLost() {
        let box = Box()
        type("leaving b n", into: box)
        box.press("ow")
        showsOlder("leavinog", cursor: 7, in: box)
        #expect(box.field.text == "leaving b no")
        box.shows("leaving b now")
        box.pressReturn()
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "leaving b now")
        box.pressReturn()
        #expect(box.sent == ["leaving b now"], "held once")
    }

    @Test func theCursorOfAnOlderCopyDoesNotMixTheLetters() {
        let box = Box()
        type("some more wor", into: box)
        box.press("ds")
        // First the older cursor, then the older text, then a letter in it.
        box.field.selectedRange = NSRange(location: 5, length: 0)
        showsOlder("some mord", cursor: 9, in: box)
        #expect(box.field.text == "some more word")
        box.field.selectedRange = NSRange(location: 5, length: 0)
        #expect(box.field.selectedRange.location == 14)
        box.shows("some more words")
        box.pressReturn()
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "some more words")
    }

    @Test func anArrowStillMovesTheCursorAmongFastLetters() {
        let box = Box()
        type("abd", into: box)
        box.press(.move)
        box.field.selectedRange = NSRange(location: 2, length: 0)
        #expect(box.field.selectedRange.location == 2)
        box.press("c")
        showsOlder("abcd", cursor: 3, in: box)
        box.pressReturn()
        #expect(box.sent == ["abcd"])
    }

    @Test func aReturnThatWaitsIsHeldWhenAnOlderCopyShowsUp() async {
        let box = Box()
        type("leaving b n", into: box)
        box.press("ow"); box.pressReturn()
        showsOlder("leavingo", cursor: 8, in: box)
        box.shows("leaving b now")
        await box.still()
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "leaving b now")
    }

    @Test func anOlderCopyBeforeReturnIsNotSent() {
        let box = Box()
        type("leaving b now", into: box)
        box.field.text = "leaving"
        box.pressReturn()
        #expect(box.sent.isEmpty)
        #expect(box.field.text == "leaving b now")
    }

    @Test func anOlderCopyOfASentMessageDoesNotJoinTheNextOne() {
        let box = Box()
        type("leaving d now", into: box)
        box.pressReturn()
        box.press("x")
        box.shows("leaving d nx")
        #expect(box.sent == ["leaving d now"])
        #expect(box.field.text == "x")
    }

    @Test func wordsTheAppPutsBackAreNotAnOlderCopy() {
        let box = Box()
        type("look at this", into: box)
        box.pressReturn()
        // Its file did not reach the Mac.
        box.field.text = "look at this"
        box.press("x"); box.shows("look at thisx")
        #expect(box.field.text == "look at thisx")
    }

    /// What SwiftUI does with a new draft: the text and the cursor, and no word of it.
    private func appPuts(_ text: String, into box: Box) {
        box.field.text = text
        box.field.selectedRange = NSRange(location: text.utf16.count, length: 0)
    }

    private func turn() async { try? await Task.sleep(for: .milliseconds(50)) }

    // Sent with a space at its end, and back without it.
    @Test func wordsThatComeBackWithoutTheirLastSpaceStay() async {
        let box = Box()
        type("look at this ", into: box)
        box.pressReturn()
        appPuts("look at this", into: box)
        await turn()
        #expect(box.field.text == "look at this")
        box.pressReturn()
        #expect(box.sent == ["look at this ", "look at this"])
    }

    // The Mac's draft, which is what stood here a moment ago.
    @Test func aTextTheAppWritesOnPurposeStays() async {
        let box = Box()
        type("hello", into: box)
        box.keys.appWrites("hell")
        appPuts("hell", into: box)
        await turn()
        #expect(box.field.text == "hell")
        box.pressReturn()
        #expect(box.sent == ["hell"])
    }

    @Test func aTextNobodyAnnouncedIsStillAnOlderCopy() async {
        let box = Box()
        type("hello", into: box)
        box.keys.appWrites("something else")
        appPuts("hell", into: box)
        await turn()
        #expect(box.field.text == "hello")
    }

    // Vietnamese Telex: a second "s" takes the accent back and is a letter.
    @Test func aKeyThatTakesBackTheLastOneStays() {
        let box = Box()
        type("cla", into: box)
        box.press("s"); box.shows("clá")
        box.press("s"); box.shows("clas")
        #expect(box.field.text == "clas")
    }

    @Test func accentsDashesDeletionsAndRetypingAreNotAnOlderCopy() {
        let box = Box()
        type("caf", into: box)
        box.press(.option); box.shows("caf´"); box.press("e"); box.shows("café")
        #expect(box.field.text == "café")
        box.press("-"); box.shows("café-"); box.press("-"); box.shows("café—")
        #expect(box.field.text == "café—")
        box.press(.deletion); box.shows("café"); box.press("s"); box.shows("cafés")
        #expect(box.field.text == "cafés")
        // Cleared by the Send button, and the same word again.
        box.field.text = ""
        type("caf", into: box)
        box.pressReturn()
        #expect(box.sent == ["caf"])
    }

    // MARK: nothing is kept of a field that was left

    @Test func leavingTheFieldLetsGoOfItAndOfItsSend() {
        weak var gone: UITextView?
        weak var held: NSObject?
        let keys = ReturnInOrder()
        autoreleasepool {
            let field = UITextView(), owner = NSObject()
            (gone, held) = (field, owner)
            keys.attach(to: field) { _ in _ = owner; return true }
            keys.detach()
        }
        #expect(gone == nil)
        #expect(held == nil)
    }

    @Test func aNewAttachmentKeepsTheSendItCameWith() {
        let keys = ReturnInOrder(), field = UITextView()
        field.text = "hi"
        var sent: [String] = []
        keys.attach(to: field) { _ in sent.append("old"); return false }
        // SwiftUI puts its own delegate back: attached again, with a new send.
        field.delegate = nil
        keys.attach(to: field) { _ in sent.append("new"); return false }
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
