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
                    keys.attach(to: field) { shift in act(field, shift: shift) }
                }
                guard press.key == .return else { keys.typed(press); return .ignored }
                guard keys.attached else { return atThePress(press) }
                keys.returned(shift: press.modifiers.contains(.shift), again: press.phase == .repeat)
                return .handled
            }
    }

    /// Every letter pressed before this Return is in `field`.
    private func act(_ field: UITextView, shift: Bool) {
        switch ReturnKey.action(shift: shift, draft: field.text) {
        case .newline:
            if let at = field.selectedTextRange { field.replace(at, withText: "\n") }
        case .send:
            let words: String = field.text
            text = words
            send(words)
            // Gone from UIKit's side as well, before the next letter comes: that one starts the next message.
            if text.isEmpty { field.text = "" }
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
        /// With Option: a sign or half an accent, no telling which.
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

    private(set) var keys: [Key] = []
    /// A change came that no key explains yet: autocorrection, or a key that gave something else than it names.
    private(set) var unsure = false

    mutating func pressed(_ key: Key) { keys.append(key) }

    /// The field changed and now has `before` left of the cursor: how many of the keys that settles. Autocorrection
    /// changes the field once more than there are keys, so a change that does not end in the next key's letter settles
    /// nothing yet. With `dropped`, UIKit may have thrown some away, and a later key's letter means the ones before it are gone.
    mutating func changed(before: Character?, shorter: Bool, dropped: Bool) -> Int {
        // A deletion or an arrow with nowhere to go changes nothing, and the next change is another key's.
        while keys.first == .move || (keys.first == .deletion && !shorter) { keys.removeFirst() }
        guard let next = keys.first else { return 0 }
        var count = 0
        if next == .deletion || next.gave(before) {
            count = 1
        } else if let at = keys.firstIndex(where: { $0 != .option && $0.gave(before) }), dropped || (unsure && at == 1) {
            count = at + 1
        }
        unsure = count == 0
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
/// UIKit's queue. The field says no to that (`StayingDelegate`). UIKit can drop some of them all the same, so the ones
/// that never come are put in from the keys pressed.
@MainActor final class ReturnInOrder {
    private var letters = LettersOnTheWay()
    private var waiting: [(shift: Bool, letters: Int)] = []
    /// UIKit may have dropped letters that were on their way.
    private var dropped = false
    /// The text at its last change.
    private var known = ""
    private var editing = false
    private var watching = false
    private var lastMoved = Date.distantPast
    private weak var field: UITextView?
    private var observer: (any NSObjectProtocol)?
    private let stay = StayingDelegate()
    private var act: (Bool) -> Void = { _ in }

    var attached: Bool { field != nil && field === FirstResponder.current }

    func attach(to field: UITextView, act: @escaping (Bool) -> Void) {
        self.act = act
        guard self.field !== field || field.delegate !== stay else { return }
        detach()
        self.field = field
        stay.original = field.delegate
        stay.refused = { [weak self] in self?.refusedToEnd() }
        stay.moved = { [weak self] in self?.cursorMoved() }
        field.delegate = stay
        known = field.text
        observer = NotificationCenter.default.addObserver(forName: UITextView.textDidChangeNotification, object: field, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.fieldChanged() }
        }
    }

    func detach() {
        if let field, field.delegate === stay { field.delegate = stay.original }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        stay.returnHeld = nil
        observer = nil; field = nil; waiting = []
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
        letters.pressed(deletion ? .deletion : arrow ? .move : press.modifiers.contains(.option) ? .option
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
        let (text, cursor): (String, NSRange) = (field.text, field.selectedRange)
        RunLoop.main.perform(inModes: [.common]) { [weak self, weak field] in
            MainActor.assumeIsolated {
                guard let self, let field, self.field === field, self.known == text, field.text != text,
                      let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) else { return }
                self.edit { $0.replace(all, withText: text) }
                field.selectedRange = cursor
                self.mayHaveDropped()
            }
        }
    }

    private func mayHaveDropped() {
        guard !letters.keys.isEmpty, !composes else { return }
        dropped = true
        watch()
    }

    private func watch() {
        guard !watching else { return }
        watching = true
        Task { @MainActor [weak self] in
            while let self, !self.waiting.isEmpty || self.dropped {
                if self.isStill { self.finish(); break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            self?.watching = false
        }
    }

    private func finish() {
        let missing = dropped && !letters.unsure ? letters.keys : []
        forget()
        for key in missing { put(key); settle(1) }
        settle(.max)
    }

    private func fieldChanged() {
        guard !editing, let field else { return }
        lastMoved = .now
        if composes {
            if field.text != known { letters.changedByOne() }
            known = field.text
            return
        }
        let text = field.text as NSString
        let before = text.substring(to: min(field.selectedRange.location, text.length)).last
        // The end of half an accent changes nothing one sees.
        guard field.text != known else { return }
        let shorter = text.length < (known as NSString).length
        known = field.text
        let (keys, sure) = (letters.keys, !letters.unsure)
        let came = letters.changed(before: before, shorter: shorter, dropped: dropped)
        let passed = keys.count - letters.keys.count - came
        if passed > 0 { settle(passed) }
        if came > 1, dropped, sure {
            // The one that came belongs after the ones that did not.
            let last = before.map(String.init) ?? ""
            edit { $0.deleteBackward() }
            for key in keys.dropFirst(passed).prefix(came - 1) { put(key); settle(1) }
            edit { field in if let at = field.selectedTextRange { field.replace(at, withText: last) } }
            settle(1)
        } else if came > 0 {
            settle(came)
        }
        if letters.keys.isEmpty { dropped = false }
    }

    private func cursorMoved() {
        guard !editing, let field, field.text == known else { return }
        settle(letters.moved())
    }

    private func put(_ key: LettersOnTheWay.Key) {
        edit { field in
            if key == .deletion { field.deleteBackward() }
            if let letter = key.adds, let at = field.selectedTextRange { field.replace(at, withText: letter) }
        }
    }

    private func edit(_ change: (UITextView) -> Void) {
        guard let field else { return }
        editing = true
        change(field)
        editing = false
        known = field.text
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
        known = field?.text ?? ""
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
