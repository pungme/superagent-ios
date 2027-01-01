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
/// counts once the letters pressed before it are in (`ReturnInOrder`).
struct HardwareReturn: ViewModifier {
    @Binding var text: String
    @Binding var selection: TextSelection?
    var focused: FocusState<Bool>.Binding
    /// Called on Return with the words in the field. Return on an empty field does nothing.
    let send: (String) -> Void
    @State private var keys = ReturnInOrder()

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
                    keys.attach(to: field) { [text = $text, send = send, weak field] shift in
                        if let field { Self.act(field, shift: shift, text: text, send: send) }
                    }
                }
                guard press.key == .return else { keys.typed(press); return .ignored }
                guard keys.attached else { return atThePress(press) }
                keys.returned(shift: press.modifiers.contains(.shift), again: press.phase == .repeat)
                return .handled
            }
    }

    /// Every letter pressed before this Return is in `field`.
    private static func act(_ field: UITextView, shift: Bool, text: Binding<String>, send: (String) -> Void) {
        switch ReturnKey.action(shift: shift, draft: field.text) {
        case .newline:
            if let at = field.selectedTextRange { field.replace(at, withText: "\n") }
        case .send:
            let words: String = field.text
            text.wrappedValue = words
            send(words)
            // Gone from UIKit's side as well, before the next letter comes: that one starts the next message.
            if text.wrappedValue.isEmpty { field.text = "" }
        case .ignore: break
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
            if press.phase == .down { send(text) }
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
    /// itself): from then on nobody can say which letters are missing. Until the field has been still.
    private(set) var unsure = false

    /// The letters that are missing for certain, if the field has all it is going to get.
    var certain: [Key] { unsure ? [] : Array(keys.prefix { $0.adds != nil }) }

    mutating func pressed(_ key: Key) { keys.append(key) }
    mutating func doubt() { unsure = true }

    /// The field changed: how many keys that settles, and which letters before the one that came are missing for certain
    /// (only with `dropped`: UIKit may have thrown some away).
    ///
    /// The whole text is compared. Where it is not exactly what the keys make of it, the count goes by the letter before
    /// the cursor, which is good enough to know when a Return is due, and nothing is put back any more.
    mutating func changed(from old: Field, to new: Field, dropped: Bool) -> (settled: Int, missing: [String]) {
        // An arrow with nowhere to go changes nothing, and this change is another key's.
        let arrows = keys.prefix { $0 == .move }.count
        keys.removeFirst(arrows)
        guard !keys.isEmpty else { unsure = true; return (arrows, []) }
        if !unsure {
            var field = old
            for (at, key) in keys.enumerated() {
                guard let next = field.after(key) else { break }
                field = next
                if field == new { return (arrows + take(at + 1), []) }
            }
            if dropped, let at = keys.firstIndex(where: { $0.adds != nil && old.after($0) == new }) {
                let missing = keys[..<at].compactMap(\.adds)
                if missing.count == at { return (arrows + take(at + 1), missing) }
            }
        }
        unsure = true
        let text = new.text as NSString
        let before = text.substring(to: min(new.selection.location, text.length)).last
        let shorter = text.length < (old.text as NSString).length
        // Nor does a deletion with nothing to delete.
        let idle = shorter ? 0 : keys.prefix { $0 == .deletion }.count
        keys.removeFirst(idle)
        guard let next = keys.first else { return (arrows + idle, []) }
        var count = 0
        if next == .deletion || next.gave(before) {
            count = 1
        } else if let at = keys.firstIndex(where: { $0 != .option && $0.gave(before) }), dropped || (unmatched && at == 1) {
            count = at + 1
        }
        unmatched = count == 0
        return (arrows + idle + take(count), [])
    }

    private mutating func take(_ count: Int) -> Int {
        if count > 0 { unmatched = false }
        keys.removeFirst(count)
        return count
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
/// UIKit's queue. The field says no to that (`StayingDelegate`). UIKit can drop some of them all the same: the ones that
/// never come are put in from the keys pressed, if the whole text shows for certain which they are. In doubt nothing is.
@MainActor final class ReturnInOrder {
    private var letters = LettersOnTheWay()
    private var waiting: [(shift: Bool, letters: Int)] = []
    /// UIKit may have dropped letters that were on their way.
    private var dropped = false
    /// The field at its last change.
    private var known = LettersOnTheWay.Field()
    private var editing = false
    private var watching = false
    private var lastMoved = Date.distantPast
    private weak var field: UITextView?
    private var observer: (any NSObjectProtocol)?
    private let stay = StayingDelegate()
    private var act: (Bool) -> Void = { _ in }

    var attached: Bool { field != nil && field === FirstResponder.current }

    func attach(to field: UITextView, act: @escaping (Bool) -> Void) {
        guard self.field !== field || field.delegate !== stay else { self.act = act; return }
        detach()
        self.act = act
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
        observer = nil; field = nil; waiting = []
        act = { _ in }
        forget()
    }

    func typed(_ press: KeyPress) {
        stay.returnHeld = nil
        guard field != nil, press.modifiers.isDisjoint(with: [.command, .control]), let c = press.characters.first,
              let code = c.unicodeScalars.first?.value else { return }
        let deletion = code == 0x7F || code == 0x08, arrow = (0xF700...0xF703).contains(code)
        guard deletion || arrow || (code >= 0x20 && !(0xF700...0xF8FF).contains(code)) else { return }
        // A key that added nothing (half an accent) is not waited for by a later Return.
        if isStill, waiting.isEmpty, !dropped { forget() }
        letters.pressed(deletion ? .deletion : arrow ? .move : !press.modifiers.isDisjoint(with: [.option, .capsLock]) ? .option
            : press.modifiers.contains(.shift) ? .shifted(c) : .letter(c))
        lastMoved = .now
    }

    func returned(shift: Bool, again: Bool) {
        stay.returnHeld = .now
        // A held Return sends once, not once per repeat.
        guard field != nil, shift || !again else { return }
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

    private func finish() {
        // Changed by the app since (no notification of that): then it is not known what is missing.
        let asKnown = field.map { Self.state(of: $0) == known && $0.markedTextRange == nil } ?? false
        let missing = dropped && asKnown ? letters.certain.compactMap(\.adds) : []
        forget()
        for letter in missing { put(letter); settle(1) }
        settle(.max)
    }

    private static func state(of field: UITextView) -> LettersOnTheWay.Field {
        .init(text: field.text, selection: field.selectedRange)
    }

    private func fieldChanged() {
        guard !editing, let field else { return }
        lastMoved = .now
        let now = Self.state(of: field), old = known
        known = now
        // The end of half an accent changes nothing one sees.
        guard now.text != old.text else { letters.doubt(); return }
        if composes { letters.changedByOne(); return }
        if field.markedTextRange != nil { letters.doubt() }
        let came = letters.changed(from: old, to: now, dropped: dropped)
        if came.missing.isEmpty {
            settle(came.settled)
        } else {
            // The one that came belongs after the ones that did not: the field as it was, and then all in order.
            let start = old.selection.location
            let inserted = NSRange(location: start, length: now.selection.location - start)
            let last = (now.text as NSString).substring(with: inserted)
            edit { field in
                field.selectedRange = inserted
                if let at = field.selectedTextRange { field.replace(at, withText: (old.text as NSString).substring(with: old.selection)) }
                field.selectedRange = old.selection
            }
            settle(came.settled - came.missing.count - 1)
            for letter in came.missing + [last] { put(letter); settle(1) }
        }
        if letters.keys.isEmpty { dropped = false }
    }

    private func cursorMoved() {
        guard !editing, let field, field.text == known.text, field.selectedRange != known.selection else { return }
        known = Self.state(of: field)
        let arrows = letters.moved()
        // Moved by hand: where the letters still to come belong is not known.
        if arrows == 0 { letters.doubt() }
        settle(arrows)
    }

    private func put(_ letter: String) {
        edit { field in
            if let at = field.selectedTextRange { field.replace(at, withText: letter) }
        }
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
        editing = true
        act(shift)
        editing = false
        known = field.map(Self.state) ?? .init()
        // Setting the field's text throws away what is on its way.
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
                        focused: FocusState<Bool>.Binding, send: @escaping (String) -> Void) -> some View {
        modifier(HardwareReturn(text: text, selection: selection, focused: focused, send: send))
    }
}
