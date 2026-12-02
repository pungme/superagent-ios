import SwiftUI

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
/// The line break is put in here rather than left to the field: passed on, UIKit
/// takes any hardware Return as the end of editing, so no line appeared and the
/// field let go of the keyboard — the next words typed went nowhere. That is
/// also why focus is taken back afterwards, for a break and for a send alike.
struct HardwareReturn: ViewModifier {
    @Binding var text: String
    @Binding var selection: TextSelection?
    var focused: FocusState<Bool>.Binding
    /// Called on Return with words in the field. Return on an empty field does nothing.
    let send: () -> Void

    func body(content: Content) -> some View {
        content.onKeyPress(.return, phases: [.down, .repeat]) { press in
            switch ReturnKey.action(shift: press.modifiers.contains(.shift), draft: text) {
            case .newline:
                let (new, cursor) = ReturnKey.insertingNewline(
                    into: text, selected: ReturnKey.offsets(of: selection, in: text))
                text = new
                selection = TextSelection(insertionPoint: new.index(new.startIndex, offsetBy: cursor))
                Task { @MainActor in await holdFocus(cursor: cursor) }
                return .handled
            case .send:
                // A held Return sends once, not once per repeat.
                guard press.phase == .down else { return .handled }
                send()
                Task { @MainActor in await holdFocus(cursor: nil) }
                return .handled
            case .ignore:
                return .ignored
            }
        }
    }

    /// UIKit lets go of the field a run-loop turn or more after the key, after
    /// this handler has returned `.handled`, and setting focus while it still
    /// reads as held does nothing — so ask a few times, only once it is lost.
    /// Focus coming back puts the cursor at the end; put it back after a break.
    @MainActor private func holdFocus(cursor: Int?) async {
        for wait in [0, 60, 200, 450] {
            if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
            if !focused.wrappedValue {
                focused.wrappedValue = true
                if let cursor, cursor <= text.count {
                    selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: cursor))
                }
            }
        }
    }
}

extension View {
    func hardwareReturn(text: Binding<String>, selection: Binding<TextSelection?>,
                        focused: FocusState<Bool>.Binding, send: @escaping () -> Void) -> some View {
        modifier(HardwareReturn(text: text, selection: selection, focused: focused, send: send))
    }
}
