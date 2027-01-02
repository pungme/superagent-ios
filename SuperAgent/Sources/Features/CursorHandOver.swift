import SwiftUI
import UIKit

/// The cursor's way out of ⌘K, as on the Mac: pick a conversation and you type in its message box, cancel and the
/// cursor is back where it was.
///
/// Between the palette going and the conversation's message box being there nothing on screen has the keyboard, and
/// what is typed then goes nowhere. A field nobody sees (`Catcher`) holds it for that moment and hands over the words.
/// Its Return does nothing, so a key meant for the search never sends. Only with a hardware keyboard: a pick by touch
/// leaves the on-screen keyboard down, as before. Any sheet or alert ends it: the cursor is never taken from one.
@MainActor @Observable
final class CursorHandOver {
    static let shared = CursorHandOver()

    /// The conversation whose message box gets the cursor, and which hand-over this is.
    private(set) var target: String?
    private(set) var serial = 0
    private(set) var active = false

    @ObservationIgnored private(set) var arrived = false
    @ObservationIgnored private var claiming = false
    /// The box whose cursor is at the end of its words already.
    @ObservationIgnored private weak var placed: UIResponder?
    /// ⌘K, an arrow or Return came from a real keyboard. GameController often does not report an iPad's.
    @ObservationIgnored private var byKey = false
    @ObservationIgnored private weak var previous: UIResponder?
    @ObservationIgnored private weak var paletteSheet: UIViewController?
    /// In the window for the length of a hand-over. Put there by hand: as a 0 by 0 view in a SwiftUI background it was
    /// never made at all, and everything typed before the message box had the cursor was lost.
    @ObservationIgnored private(set) var catcher: Catcher?
    @ObservationIgnored private var deadline = Date.distantPast
    @ObservationIgnored private var watch: Task<Void, Never>?

    /// Hand the cursor on after a pick? A key press is proof of a keyboard; "attached" alone is not while the
    /// on-screen one is up (KeyboardRoom).
    nonisolated static func hands(byKey: Bool, attached: Bool, softwareUp: Bool) -> Bool {
        byKey || (attached && !softwareUp)
    }

    /// The palette is about to open: remember where the cursor is.
    func opened(byKey: Bool) {
        stop()
        self.byKey = byKey
        previous = FirstResponder.current
    }

    func keyUsed() { byKey = true }

    /// A row that leads to a conversation was chosen; said before the palette goes. `aim` names the conversation.
    func picked(softwareUp: Bool, inSheet: Bool, in window: UIWindow? = CursorHandOver.window) {
        stop()
        previous = nil
        guard Self.hands(byKey: byKey, attached: KeyboardRoom.hardwareAttached, softwareUp: softwareUp) else { return }
        serial += 1
        target = nil
        arrived = false
        claiming = false
        placed = nil
        paletteSheet = inSheet ? window?.rootViewController?.presentedViewController : nil
        deadline = .now + 10
        active = true
        let field = Catcher()
        catcher = field
        // The window's own, behind everything: in no screen that comes or goes.
        window?.insertSubview(field, at: 0)
        field.becomeFirstResponder()
        watch?.cancel()
        watch = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.active {
                self.look()
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    func aim(at chatId: String) {
        guard active else { return }
        target = chatId
        deadline = .now + 3
    }

    /// Nothing to give back: the row did something else.
    func forget() { previous = nil }

    /// The palette has gone. Cancelled: the cursor goes back to where it was.
    func closed(inSheet: Bool) {
        guard !active, byKey, let field = previous else { return }
        previous = nil
        paletteSheet = inSheet ? Self.window?.rootViewController?.presentedViewController : nil
        Task { @MainActor [weak field] in
            for wait in [0, 60, 200, 450] {
                if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
                guard let field, !self.active, KeyboardRoom.away == 0, !self.sheetStands(but: self.paletteSheet) else { return }
                if let view = field as? UIView, view.window == nil { return }
                if field.isFirstResponder { continue }
                field.becomeFirstResponder()
            }
        }
    }

    func stop() {
        guard active else { return }
        active = false
        watch?.cancel()
        // Typed for a conversation whose box never came: kept as its draft.
        if let words = catcher?.text, !words.isEmpty, !arrived, let target {
            let key = "draft:" + target
            UserDefaults.standard.set((UserDefaults.standard.string(forKey: key) ?? "") + words, forKey: key)
        }
        catcher?.text = ""
        catcher?.holds = false
        if let catcher, catcher.isFirstResponder { _ = catcher.resignFirstResponder() }
        catcher?.removeFromSuperview()
        catcher = nil
        target = nil
    }

    private func look() {
        if KeyboardRoom.away > 0 || sheetStands(but: paletteSheet) || Date.now > deadline { stop(); return }
        // The sheet going away on a phone gives the keyboard back to the conversation under it: not yet.
        let now = FirstResponder.current
        if claiming ? !(now is UITextInput) : now !== catcher { catcher?.becomeFirstResponder() }
    }

    /// The message box of `chatId` takes the cursor, and keeps it while the columns settle around it (they can build
    /// the conversation anew).
    func give(_ chatId: String, _ focused: FocusState<Bool>.Binding) async {
        // A box can count as focused while the hidden field has the keyboard (on screen already, or it asked too early):
        // let go and asked again, it takes it. At once the first time, then after a moment for it to come.
        var waited = 4
        while !Task.isCancelled, active, target == chatId {
            // Not while the search still closes: the hidden field letting go then put the cursor, and the next letters,
            // in the conversation being left.
            if paletteSheet?.presentingViewController != nil { try? await Task.sleep(for: .milliseconds(25)); continue }
            claiming = true
            let now = FirstResponder.current
            if focused.wrappedValue, now is UITextInput, now !== catcher {
                if !arrived { arrived = true; deadline = .now + 1.2 }
                deliver()
            } else if arrived, now is UITextInput, now !== catcher {
                // The person went on to another field.
                stop()
            } else if !focused.wrappedValue {
                catcher?.holds = false
                focused.wrappedValue = true
                waited = 0
            } else {
                waited += 1
                if waited > 4 { focused.wrappedValue = false }
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// What was typed meanwhile, as if typed into the field that has the cursor now: after the draft that waits there.
    /// A box that takes the cursor with a draft in it can have it behind the first letter.
    fileprivate func deliver() {
        guard active, claiming, let field = FirstResponder.current as? (any UIResponder & UITextInput), field !== catcher else { return }
        let words = catcher?.text ?? ""
        guard !words.isEmpty || field !== placed else { return }
        placed = field
        catcher?.text = ""
        field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        if !words.isEmpty { field.insertText(words) }
    }

    /// Anything presented over the window, other than the palette's own sheet on its way out.
    private func sheetStands(but palette: UIViewController?) -> Bool {
        var next = (catcher?.window ?? Self.window)?.rootViewController?.presentedViewController
        while let shown = next {
            if shown !== palette, !shown.isBeingDismissed, !(shown is UISearchController) { return true }
            next = shown.presentedViewController
        }
        return false
    }

    static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    /// The field nobody sees.
    final class Catcher: UITextField, UITextFieldDelegate {
        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            delegate = self
            autocorrectionType = .no
            autocapitalizationType = .none
            spellCheckingType = .no
            tintColor = .clear
            textColor = .clear
            isAccessibilityElement = false
            accessibilityElementsHidden = true
        }
        required init?(coder: NSCoder) { nil }

        /// Nobody else's until the picked conversation asks: a closing sheet gives the keyboard back to the conversation
        /// under it, and the next letters went there.
        var holds = true
        override var canResignFirstResponder: Bool { !holds && super.canResignFirstResponder }

        override func resignFirstResponder() -> Bool {
            guard !holds else { return false }
            let gone = super.resignFirstResponder()
            // Before the next key arrives, so the letters stay in order.
            if gone { DispatchQueue.main.async { CursorHandOver.shared.deliver() } }
            return gone
        }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool { false }
    }
}

/// A shortcut that opens and closes the same thing, told from its own repeats: iOS repeats a key that is held, and one
/// let go of while the app was busy drawing. ⌘K's search opened and was gone again.
struct HeldKey {
    /// Longer than iOS waits before the first repeat.
    static let gap: TimeInterval = 0.6
    private var last = Date.distantPast

    mutating func saw(at now: Date) { last = now }
    /// Pressed anew? Every repeat starts the wait again, however long the key is down.
    mutating func isNew(at now: Date) -> Bool {
        defer { last = now }
        return now.timeIntervalSince(last) > Self.gap
    }
}

/// A conversation that takes the cursor when ⌘K leads to it, also when it was already on screen.
struct TakesCursor: ViewModifier {
    let chatId: String
    let onScreen: Bool
    var focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        let hand = CursorHandOver.shared
        let mine = onScreen && hand.active && hand.target == chatId ? hand.serial : 0
        content.task(id: mine) { if mine != 0 { await hand.give(chatId, focused) } }
    }
}
