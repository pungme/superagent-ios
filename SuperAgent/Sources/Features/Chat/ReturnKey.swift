import SwiftUI
import UIKit

/// What a hardware Return does in the composer, the same as the desktop app:
/// Return sends, Shift+Return starts a new line. Every other modifier
/// (Cmd, Option, Ctrl) sends too, as on the Mac, where only Shift is held back.
enum ReturnKey {
    enum Action: Equatable { case send, newline, ignore }

    static func action(shift: Bool, draft: String) -> Action {
        if shift { return .newline }
        return draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .ignore : .send
    }

    /// `text` with a line break in place of the selected characters (or at the
    /// cursor), and the cursor just after it. Offsets are in Characters. With
    /// no known selection the break goes at the end, where one types.
    static func insertingNewline(into text: String, selected: Range<Int>?) -> (text: String, cursor: Int) {
        let count = text.count
        let lower = min(max(selected?.lowerBound ?? count, 0), count)
        let upper = min(max(selected?.upperBound ?? count, lower), count)
        let start = text.index(text.startIndex, offsetBy: lower)
        let end = text.index(text.startIndex, offsetBy: upper)
        var out = text
        out.replaceSubrange(start..<end, with: "\n")
        return (out, lower + 1)
    }

    /// The selected range of `selection` in `text`, as Character offsets, if it
    /// is a single range. The selection can be older than the text (dictation,
    /// a draft from the Mac), so an index past its end counts as the end
    /// instead of being used on it.
    static func offsets(of selection: TextSelection?, in text: String) -> Range<Int>? {
        guard let selection, case let .selection(range) = selection.indices else { return nil }
        func offset(_ i: String.Index) -> Int {
            guard i < text.endIndex else { return text.count }
            return text[..<i].count
        }
        let lower = offset(range.lowerBound)
        return lower..<max(lower, offset(range.upperBound))
    }
}

/// A hardware keyboard's Return in a multi-line message field, the same as the
/// desktop app: Return (and ⌘Return) sends, Shift+Return starts a new line at
/// the cursor. The on-screen keyboard's Return never comes through a key press
/// and still breaks the line, as it always has.
///
/// A key press is ahead of the text: UIKit puts letters in one by one through a
/// queue of its own, and with fast typing the last ones are not in the field yet
/// when Return is seen. Sent there, the message went without its end. So Return
/// counts once the letters pressed before it are in, and if one never comes the
/// words stay in the box (`ReturnInOrder`).
struct HardwareReturn: ViewModifier {
    @Binding var text: String
    @Binding var selection: TextSelection?
    var focused: FocusState<Bool>.Binding
    /// Called on Return with the words in the field; whether it took them and the box is to be empty now. It has to say
    /// so itself: read back inside a key press, `text` can still be what it was. Return on an empty field does nothing.
    let send: (String) -> Bool
    /// The owner's, so that it can say what it writes into the field itself (`appWrites`).
    let keys: ReturnInOrder

    func body(content: Content) -> some View {
        content
            .onChange(of: focused.wrappedValue) { _, on in if !on { keys.detach() } }
            .onDisappear { keys.detach() }
            .onKeyPress(phases: .all) { press in
                if press.phase == .up {
                    if press.key == .return { keys.released() }
                    return .ignored
                }
                if let field = FirstResponder.current as? UITextView {
                    // Without the modifier itself: it holds `keys`, which holds this.
                    keys.attach(to: field) { [text = $text, send = send] words in
                        text.wrappedValue = words
                        return send(words)
                    }
                }
                guard press.key == .return else { keys.typed(press); return .ignored }
                guard keys.attached else { return atThePress(press) }
                keys.returned(shift: press.modifiers.contains(.shift), again: press.phase == .repeat)
                return .handled
            }
    }

    /// No UIKit field to be found: at the press.
    private func atThePress(_ press: KeyPress) -> KeyPress.Result {
        switch ReturnKey.action(shift: press.modifiers.contains(.shift), draft: text) {
        case .newline:
            let (new, cursor) = ReturnKey.insertingNewline(
                into: text, selected: ReturnKey.offsets(of: selection, in: text))
            text = new
            selection = TextSelection(insertionPoint: new.index(new.startIndex, offsetBy: cursor))
            return .handled
        case .send:
            // A held Return sends once, not once per repeat.
            if press.phase == .down { _ = send(text) }
            return .handled
        case .ignore:
            return .ignored
        }
    }
}

/// The keys pressed whose letters are still on their way into the field.
struct LettersOnTheWay {
    enum Key: Equatable {
        case letter(Character)
        /// With Shift a key press still names the plain key ("/" for "?"): a capital, or some sign.
        case shifted(Character)
        /// With Option (a sign or half an accent) or Caps Lock: no telling what it gives.
        case option
        case deletion
        /// An arrow: moves the cursor, changes no text.
        case move

        /// What the key puts in, when that is certain.
        var adds: String? {
            switch self {
            case .letter(let c): String(c)
            case .shifted(let c): c.isASCII && c.isLetter ? c.uppercased() : nil
            case .option, .deletion, .move: nil
            }
        }

        /// A key that always leaves something in the text.
        var isLetter: Bool {
            switch self {
            case .letter, .shifted: true
            case .option, .deletion, .move: false
            }
        }

        func gave(_ shown: Character?) -> Bool {
            switch self {
            case .deletion, .move: return false
            case .option: return shown != nil
            case .letter(let c):
                guard let shown else { return false }
                // Half an accent and its letter become one; smart punctuation has its own quotes and dashes.
                return Self.plain(c) == Self.plain(shown) || ["\"“”„«»'‘’‚", "-–—"].contains { $0.contains(c) && $0.contains(shown) }
            case .shifted(let c):
                guard let shown else { return false }
                return Self.plain(c) == Self.plain(shown) || !(shown.isLetter || shown.isWhitespace)
            }
        }

        private static func plain(_ c: Character) -> String {
            String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
    }

    /// The text and the cursor.
    struct Field: Equatable {
        var text = ""
        var selection = NSRange(location: 0, length: 0)

        /// The character before the cursor.
        var before: Character? { (text as NSString).substring(to: min(selection.location, (text as NSString).length)).last }

        /// What the field is after `key`, and nothing else; nil when that is not certain.
        func after(_ key: Key) -> Field? {
            let text = text as NSString
            guard NSMaxRange(selection) <= text.length else { return nil }
            if key == .deletion {
                var gone = selection
                if gone.length == 0 {
                    guard gone.location > 0 else { return self }
                    gone = text.rangeOfComposedCharacterSequence(at: gone.location - 1)
                }
                return Field(text: text.replacingCharacters(in: gone, with: ""), selection: NSRange(location: gone.location, length: 0))
            }
            guard let adds = key.adds else { return nil }
            return Field(text: text.replacingCharacters(in: selection, with: adds),
                         selection: NSRange(location: selection.location + adds.utf16.count, length: 0))
        }
    }

    private(set) var keys: [Key] = []
    /// The last change was not the next key's: autocorrection comes before the key it belongs to.
    private var unmatched = false
    /// Something changed that the keys do not account for to the letter (an accent, autocorrection, a paste, the app
    /// itself). From then on it goes by the letter before the cursor, until the field has been still.
    private(set) var unsure = false

    mutating func pressed(_ key: Key) { keys.append(key) }
    mutating func doubt() { unsure = true }

    /// What a change of the field settles: the keys it was, whether the text is exactly what they make of it, and
    /// whether it shows that a letter before the one that came was lost.
    struct Change { var taken: [Key] = [], exact = false, lost = false }

    mutating func changed(from old: Field, to new: Field) -> Change {
        // An arrow with nowhere to go changes nothing, and this change is another key's.
        let arrows = take(keys.prefix { $0 == .move }.count)
        guard !keys.isEmpty else { unsure = true; return Change(taken: arrows) }
        if !unsure {
            var field = old
            for (at, key) in keys.enumerated() {
                guard let next = field.after(key) else { break }
                field = next
                if field == new { return Change(taken: arrows + take(at + 1), exact: true) }
            }
            if let at = keys.firstIndex(where: { $0.adds != nil && old.after($0) == new }) {
                let lost = missing(at, in: old)
                if !lost { unsure = true }
                return Change(taken: arrows + take(at + 1), lost: lost)
            }
        }
        unsure = true
        let text = new.text as NSString
        // Nor does a deletion with nothing to delete.
        let idle = text.length < (old.text as NSString).length ? [] : take(keys.prefix { $0 == .deletion }.count)
        var count = 0
        if let next = keys.first, next == .deletion || next.gave(new.before) {
            count = 1
        } else if unmatched, keys.count > 1, keys[1] != .option, keys[1].gave(new.before) {
            count = 2
        }
        let settled = take(count)
        unmatched = count == 0
        return Change(taken: arrows + idle + settled)
    }

    /// Whether one of the first `count` keys is not in `field`, which has got all it is going to get.
    func missing(_ count: Int, in field: Field) -> Bool {
        let left = keys.prefix(count)
        if !unsure {
            return left.contains { $0.isLetter || ($0 == .deletion && field.after($0) != field) }
        }
        // An accent or a correction can leave a key uncounted that is there all the same: then it ends the text.
        var text = (field.text as NSString).substring(to: min(field.selection.location, (field.text as NSString).length))
        for key in left.reversed() where key != .option {
            guard key.isLetter else { return false }
            guard key.gave(text.last) else { return true }
            text.removeLast()
        }
        return false
    }

    @discardableResult mutating func take(_ count: Int) -> [Key] {
        let taken = Array(keys.prefix(count))
        if !taken.isEmpty { unmatched = false }
        keys.removeFirst(taken.count)
        return taken
    }

    /// The cursor moved and the text stayed.
    mutating func moved() -> Int {
        guard keys.first == .move else { return 0 }
        keys.removeFirst()
        return 1
    }

    /// Composed input shows other letters than the keys: one change is one key.
    mutating func changedByOne() { if !keys.isEmpty { keys.removeFirst() } }
}

/// Holds each Return back until the letters pressed before it are in the field, and keeps the field's cursor meanwhile.
///
/// SwiftUI ends the editing when Return is let go, also when the press was handled, and with it go the letters still in
/// UIKit's queue. The field says no to that (`StayingDelegate`), but UIKit can drop some of them all the same. Nothing
/// is made up for them: a message known to be cut is not sent, its words stay in the box to be seen, and the next
/// Return sends them as they are.
@MainActor final class ReturnInOrder {
    private var letters = LettersOnTheWay()
    private var waiting: [(shift: Bool, letters: Int)] = []
    /// UIKit may have dropped letters that were on their way.
    private var dropped = false
    /// Letters are missing from what is in the field: the next Return is held, once.
    private var cut = false
    /// The field at its last change.
    private var known = LettersOnTheWay.Field()
    /// What the field showed in the last moments, oldest first: an older copy of the text is known by it.
    private var recent: [(field: LettersOnTheWay.Field, at: Date)] = []
    /// When an older copy was last undone: the older place of the cursor comes after it.
    private var undone = Date.distantPast
    /// When a shortcut that can move the cursor was last pressed.
    private var steered = Date.distantPast
    private var editing = false
    private var watching = false
    private var lastMoved = Date.distantPast
    private weak var field: UITextView?
    private var observer: (any NSObjectProtocol)?
    private let stay = StayingDelegate()
    /// Sends the words; whether the box took them and is empty now.
    private var send: (String) -> Bool = { _ in false }

    var attached: Bool { field != nil && field === FirstResponder.current }

    func attach(to field: UITextView, send: @escaping (String) -> Bool) {
        guard self.field !== field || field.delegate !== stay else { self.send = send; return }
        detach()
        self.send = send
        self.field = field
        stay.original = field.delegate
        stay.refused = { [weak self] in self?.refusedToEnd() }
        stay.moved = { [weak self] in self?.cursorMoved() }
        field.delegate = stay
        known = Self.state(of: field)
        observer = NotificationCenter.default.addObserver(forName: UITextView.textDidChangeNotification, object: field, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.fieldChanged() }
        }
    }

    func detach() {
        if let field, field.delegate === stay { field.delegate = stay.original }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        stay.returnHeld = nil
        observer = nil; field = nil; waiting = []; cut = false; recent = []
        send = { _ in false }
        forget()
    }

    func typed(_ press: KeyPress) {
        if !press.modifiers.isDisjoint(with: [.command, .control, .option]) { steered = .now }
        guard press.modifiers.isDisjoint(with: [.command, .control]), let c = press.characters.first,
              let code = c.unicodeScalars.first?.value else { return }
        let deletion = code == 0x7F || code == 0x08, arrow = (0xF700...0xF703).contains(code)
        guard deletion || arrow || (code >= 0x20 && !(0xF700...0xF8FF).contains(code)) else { return }
        typed(deletion ? .deletion : arrow ? .move : !press.modifiers.isDisjoint(with: [.option, .capsLock]) ? .option
            : press.modifiers.contains(.shift) ? .shifted(c) : .letter(c))
    }

    func typed(_ key: LettersOnTheWay.Key) {
        guard field != nil else { return }
        stay.returnHeld = nil
        // Someone is putting it right.
        if key == .deletion || key == .move { cut = false }
        // A key that added nothing (half an accent) is not waited for by a later Return.
        if isStill, waiting.isEmpty, !dropped { forget() }
        letters.pressed(key)
        lastMoved = .now
    }

    func returned(shift: Bool, again: Bool) {
        stay.returnHeld = .now
        // A held Return sends once, not once per repeat.
        guard field != nil, shift || !again else { return }
        undoOlderCopy()
        if letters.keys.isEmpty, waiting.isEmpty { perform(shift); return }
        // Composed input can change more than once for a key: there the field has to be still.
        waiting.append((shift, composes ? .max : letters.keys.count))
        lastMoved = .now
        watch()
    }

    /// SwiftUI ends the editing right after this, in the same turn.
    func released() {
        let pressed = stay.returnHeld
        DispatchQueue.main.async { [stay] in if stay.returnHeld == pressed { stay.returnHeld = nil } }
    }

    private var language: String { String((field?.textInputMode?.primaryLanguage ?? "").prefix(2)) }
    private var composes: Bool { confirms || language == "ko" }
    private var confirms: Bool { ["ja", "zh"].contains(language) }

    /// No key and no letter for a moment: what was on its way has come, or never will.
    private var isStill: Bool { Date.now.timeIntervalSince(lastMoved) > 0.3 }

    private func forget() { letters = LettersOnTheWay(); dropped = false }

    /// SwiftUI goes on and writes its own copy of the text into the field, which can be older than the field's when the
    /// main thread is behind.
    private func refusedToEnd() {
        mayHaveDropped()
        guard let field else { return }
        let before = Self.state(of: field)
        RunLoop.main.perform(inModes: [.common]) { [weak self, weak field] in
            MainActor.assumeIsolated {
                guard let self, let field, self.field === field, self.known == before, field.text != before.text,
                      let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) else { return }
                self.edit {
                    $0.replace(all, withText: before.text)
                    $0.selectedRange = before.selection
                }
                self.mayHaveDropped()
            }
        }
    }

    private func mayHaveDropped() {
        guard !letters.keys.isEmpty, !composes else { return }
        dropped = true
        watch()
    }

    /// Until the field has been still for fifteen looks in a row. Looks and not the clock: with the main thread held up
    /// time passes and the letters are still to come.
    private func watch() {
        guard !watching else { return }
        watching = true
        Task { @MainActor [weak self] in
            var looks = 0, seen = Date.distantPast
            while let self, !self.waiting.isEmpty || self.dropped {
                looks = seen == self.lastMoved ? looks + 1 : 0
                seen = self.lastMoved
                if looks >= 15 { self.finish(); break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            self?.watching = false
        }
    }

    /// The field is still: what was on its way has come, or never will.
    private func finish() {
        undoOlderCopy()
        // Changed by the app meanwhile (there is no notification of that): not what the person wrote.
        if let field, !composes, field.text != known.text { cut = true }
        while let first = waiting.first {
            let count = min(first.letters, letters.keys.count)
            if !composes, letters.missing(count, in: known) { cut = true }
            letters.take(count)
            waiting.removeFirst()
            for i in waiting.indices { waiting[i].letters -= min(first.letters, waiting[i].letters) }
            perform(first.shift)
        }
        if dropped, !composes, letters.missing(letters.keys.count, in: known) { cut = true }
        forget()
    }

    private static func state(of field: UITextView) -> LettersOnTheWay.Field {
        .init(text: field.text, selection: field.selectedRange)
    }

    private func fieldChanged() {
        guard !editing, let field else { return }
        lastMoved = .now
        let now = Self.state(of: field), old = known
        known = now
        defer { remember() }
        // The end of half an accent changes nothing one sees.
        guard now.text != old.text else { letters.doubt(); return }
        if composes { letters.changedByOne(); return }
        if field.markedTextRange != nil { letters.doubt() }
        if let whole = typedOnOlderCopy(from: old, to: now) {
            undone = .now
            show(whole)
            if waiting.isEmpty { cut = true } else { hold() }
        } else if !typedOn(from: old, to: now) {
            let change = letters.changed(from: old, to: now)
            if change.lost { cut = true }
            if let first = waiting.first, first.letters < change.taken.count {
                // Letters from both sides of a Return in one change.
                if change.exact { replay(change.taken, from: old) } else { hold() }
            } else {
                settle(change.taken.count)
            }
        }
        if letters.keys.isEmpty { dropped = false }
    }

    /// The app is about to put `text` into the field on purpose: also when it stood there a moment ago, it is not an older
    /// copy. Nothing in the field tells the two apart.
    func appWrites(_ text: String) { forget(text) }

    /// Without the spaces around it: a message goes, and comes back, without them.
    private func forget(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        recent.removeAll { $0.field.text.trimmingCharacters(in: .whitespacesAndNewlines) == words }
    }

    private func remember() {
        recent.removeAll { Date.now.timeIntervalSince($0.at) > 2 }
        if !known.text.isEmpty, recent.last?.field != known { recent.append((known, .now)) }
    }

    /// The field after the last letter, with the cursor where that letter left it.
    private func asTyped(_ field: LettersOnTheWay.Field) -> LettersOnTheWay.Field {
        guard let last = recent.last, last.field.text == field.text, Date.now.timeIntervalSince(last.at) < 2 else { return field }
        return last.field
    }

    /// When the app is left in the middle of fast typing, SwiftUI can write a copy of the text into the field that is some
    /// letters old, and first the cursor of that copy; nothing tells of the text. Seen before the next letter: the field is
    /// put back as it was.
    private func undoOlderCopy() {
        guard !editing, !composes, let field, field.markedTextRange == nil, field.text != known.text, isRecent(field.text) else { return }
        undone = .now
        show(asTyped(known))
        if !known.text.isEmpty { cut = true }
    }

    private func isRecent(_ text: String) -> Bool {
        recent.contains { $0.field.text == text && Date.now.timeIntervalSince($0.at) < 2 }
    }

    /// Seen with the next letter already in the old copy: what the field was, with that letter. Nil when it is not that.
    private func typedOnOlderCopy(from old: LettersOnTheWay.Field, to new: LettersOnTheWay.Field) -> LettersOnTheWay.Field? {
        guard field?.markedTextRange == nil, new.selection.length == 0, NSMaxRange(new.selection) <= (new.text as NSString).length,
              NSMaxRange(old.selection) <= (old.text as NSString).length else { return nil }
        let without = (old.text as NSString).replacingCharacters(in: old.selection, with: "")
        var typed = ""
        for (at, key) in letters.keys.enumerated() {
            // The next keys' letters end at the cursor, and what is left without them was there a moment ago.
            var signs = ""
            switch key {
            case .letter(let c): signs = String(c)
            case .shifted: signs = key.adds ?? (at == 0 ? new.before.map(String.init) ?? "" : "")
            case .option, .deletion, .move: return nil
            }
            guard !signs.isEmpty else { return nil }
            typed += signs
            let range = NSRange(location: new.selection.location - typed.utf16.count, length: typed.utf16.count)
            guard range.location >= 0 else { return nil }
            guard (new.text as NSString).substring(with: range) == typed else { continue }
            let base = (new.text as NSString).replacingCharacters(in: range, with: "")
            if base == old.text || base == without { return nil }
            // As long as what was there: a key that took back what the one before it did (Vietnamese "cla", "clá", "clas").
            if (base as NSString).length == (old.text as NSString).length { return nil }
            guard isRecent(base) else { continue }
            let old = asTyped(old)
            letters.take(at + 1)
            for i in waiting.indices { waiting[i].letters -= min(at + 1, waiting[i].letters) }
            return .init(text: (old.text as NSString).replacingCharacters(in: old.selection, with: typed),
                         selection: NSRange(location: old.selection.location + typed.utf16.count, length: 0))
        }
        return nil
    }

    /// The first letter after a Return that still waits, where an accent or a correction left the count behind: everything
    /// before it was in the field already, so the Return was due there. False when it is not that.
    private func typedOn(from old: LettersOnTheWay.Field, to new: LettersOnTheWay.Field) -> Bool {
        guard letters.unsure, let first = waiting.first, letters.keys.indices.contains(first.letters), first.letters > 0,
              letters.keys[first.letters].gave(new.before), !letters.missing(first.letters, in: old) else { return false }
        let added = NSRange(location: old.selection.location, length: max(0, new.selection.location - old.selection.location))
        let text = new.text as NSString
        guard added.length > 0, NSMaxRange(added) <= text.length, !letters.keys[0].gave(new.before),
              let letter = new.before, text.substring(with: added) == String(letter),
              text.replacingCharacters(in: added, with: (old.text as NSString).substring(with: old.selection)) == old.text
        else { hold(); return false }
        letters.take(first.letters + 1)
        replay([], from: old, then: letter)
        return true
    }

    /// The field again from before the change, key by key, with each Return where it was pressed.
    private func replay(_ keys: [LettersOnTheWay.Key], from old: LettersOnTheWay.Field, then rest: Character? = nil) {
        var field = old
        func due() {
            while let first = waiting.first, first.letters == 0 {
                waiting.removeFirst()
                field = after(first.shift, in: field)
            }
        }
        for key in keys {
            field = field.after(key) ?? field
            for i in waiting.indices { waiting[i].letters -= min(1, waiting[i].letters) }
            due()
        }
        if let rest {
            let passed = waiting.first?.letters ?? 0
            for i in waiting.indices { waiting[i].letters -= passed }
            due()
            for i in waiting.indices { waiting[i].letters -= min(1, waiting[i].letters) }
            field = field.after(.letter(rest)) ?? field
            due()
        }
        show(field)
    }

    /// What Return makes of `field`.
    private func after(_ shift: Bool, in field: LettersOnTheWay.Field) -> LettersOnTheWay.Field {
        switch ReturnKey.action(shift: shift, draft: field.text) {
        case .newline: return field.after(.letter("\n")) ?? field
        case .ignore:
            // Nothing came at all: that is seen too, and does not hold back the next message.
            if cut { hold() }
            return field
        case .send:
            if cut { hold(); return field }
            editing = true
            defer { editing = false }
            guard send(field.text) else { return field }
            // It can come back whole, when its file did not reach the Mac.
            forget(field.text)
            return .init()
        }
    }

    /// A message known to be cut, or nobody can say where it ends: it stays in the box. The next Return sends what is there.
    private func hold() {
        waiting = []
        cut = false
        Haptics.warning()
    }

    /// The cursor of an older copy, and not somebody's: a place it had a moment ago, with no key for it, as the app is left
    /// or faster after a letter than a hand.
    private func isOlderCursor(_ selection: NSRange) -> Bool {
        let now = Date.now
        guard !composes, field?.markedTextRange == nil, letters.keys.first != .move, now.timeIntervalSince(steered) > 0.5,
              let last = recent.last, last.field.text == known.text, last.field.selection != selection,
              recent.contains(where: { $0.field.selection == selection && now.timeIntervalSince($0.at) < 2 }) else { return false }
        return now.timeIntervalSince(undone) < 1 || now.timeIntervalSince(last.at) < 0.1 || UIApplication.shared.applicationState != .active
    }

    private func cursorMoved() {
        guard !editing, let field else { return }
        guard field.text == known.text else {
            // A letter says so itself in this same turn; an older copy of the text never does.
            RunLoop.main.perform(inModes: [.common]) { [weak self] in MainActor.assumeIsolated { self?.undoOlderCopy() } }
            return
        }
        guard field.selectedRange != known.selection else { return }
        if isOlderCursor(field.selectedRange) {
            let typed = asTyped(known)
            edit { $0.selectedRange = typed.selection }
            cut = true
            return
        }
        known = Self.state(of: field)
        let arrows = letters.moved()
        // Moved by hand: where the letters still to come belong is not known.
        if arrows == 0 { letters.doubt(); cut = false }
        settle(arrows)
    }

    private func edit(_ change: (UITextView) -> Void) {
        guard let field else { return }
        editing = true
        change(field)
        editing = false
        known = Self.state(of: field)
    }

    /// `count` more keys are in the field: the Returns pressed right after them are due.
    private func settle(_ count: Int) {
        for i in waiting.indices { waiting[i].letters -= min(count, waiting[i].letters) }
        while let first = waiting.first, first.letters == 0 {
            waiting.removeFirst()
            perform(first.shift)
        }
    }

    private func perform(_ shift: Bool) {
        if let field, field.markedTextRange != nil {
            // Never passed on for the keyboard to confirm: on that way the composed words can be lost.
            edit { field in
                // Pinyin is shown in syllables ("ni hao"), and confirmed without the gaps.
                if language == "zh", let range = field.markedTextRange, let shown = field.text(in: range) {
                    let typed = shown.filter { !$0.isWhitespace }
                    field.setMarkedText(typed, selectedRange: NSRange(location: typed.utf16.count, length: 0))
                }
                field.unmarkText()
            }
            // In Japanese and Chinese this Return was to confirm them, and the next one sends.
            if confirms { return }
        }
        if shift {
            edit { field in if let at = field.selectedTextRange { field.replace(at, withText: "\n") } }
            mayHaveDropped()
            return
        }
        guard let field else { return }
        let now = Self.state(of: field), next = after(shift, in: now)
        if next != now { show(next) }
    }

    /// Setting the field's text throws away what is on its way.
    private func show(_ new: LettersOnTheWay.Field) {
        edit { field in
            if new.text.isEmpty {
                field.text = ""
            } else if let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) {
                field.replace(all, withText: new.text)
                field.selectedRange = new.selection
            }
        }
        mayHaveDropped()
    }
}

/// SwiftUI's own delegate for the field, except that the field does not let go while Return is down.
@MainActor private final class StayingDelegate: NSObject, UITextViewDelegate {
    /// Only ever touched on the main thread, as UIKit asks a delegate.
    nonisolated(unsafe) weak var original: (any UITextViewDelegate)?
    /// When Return was last seen down; a release that never came does not keep the field for good.
    var returnHeld: Date?
    var refused: () -> Void = {}
    var moved: () -> Void = {}

    func textViewDidChangeSelection(_ textView: UITextView) {
        original?.textViewDidChangeSelection?(textView)
        moved()
    }

    func textViewShouldEndEditing(_ textView: UITextView) -> Bool {
        if let returnHeld, Date.now.timeIntervalSince(returnHeld) < 2 { refused(); return false }
        return original?.textViewShouldEndEditing?(textView) ?? true
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? { original }
}

extension View {
    func hardwareReturn(text: Binding<String>, selection: Binding<TextSelection?>,
                        focused: FocusState<Bool>.Binding, keys: ReturnInOrder, send: @escaping (String) -> Bool) -> some View {
        modifier(HardwareReturn(text: text, selection: selection, focused: focused, send: send, keys: keys))
    }
}
