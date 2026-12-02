import GameController
import SwiftUI
import UIKit

/// Whether the conversation should make room for the keyboard.
///
/// A hardware keyboard leaves only the system's thin shortcuts strip on
/// screen, and SwiftUI's keyboard-avoidance reserves a full keyboard's room
/// for it anyway — so the conversation stops avoiding the keyboard while one
/// is attached. But "attached" is only what GameController says, and it says
/// so in cases where the on-screen keyboard comes up regardless: a phone that
/// Xcode's Device Hub has lent a "Generic Keyboard", a simulator borrowing the
/// Mac's, a Bluetooth keyboard with the on-screen one called back up. Trusting
/// it alone put that keyboard straight over the composer. What the keyboard
/// actually covers decides; the attached keyboard only explains a strip.
enum KeyboardRoom {
    /// Taller than any shortcuts strip, shorter than any real keyboard (a
    /// phone's in landscape is about 160pt).
    static let stripLimit: CGFloat = 120

    static var hardwareAttached: Bool {
        #if DEBUG
        // `-hardwareKeyboard`: claim one, the way a phantom keyboard does, on
        // a simulator that still shows the on-screen keyboard.
        if ProcessInfo.processInfo.arguments.contains("-hardwareKeyboard") { return true }
        #endif
        return GCKeyboard.coalesced != nil
    }

    /// How much of the screen the keyboard takes once it has settled at `frame`
    /// (screen coordinates, as the keyboard notifications give it).
    static func covered(frame: CGRect, screenHeight: CGFloat) -> CGFloat {
        max(0, min(frame.maxY, screenHeight) - max(frame.minY, 0))
    }

    /// Only a hardware keyboard's shortcuts strip is showing: something is on
    /// screen, and it is too short to be a keyboard.
    static func isStrip(frame: CGRect, screenHeight: CGFloat) -> Bool {
        let h = covered(frame: frame, screenHeight: screenHeight)
        return h > 0 && h <= stripLimit
    }

    /// A real keyboard is on screen, whatever is attached.
    static func onScreen(frame: CGRect, screenHeight: CGFloat) -> Bool {
        covered(frame: frame, screenHeight: screenHeight) > stripLimit
    }

    /// Leave the conversation where it is: there is a hardware keyboard and
    /// nothing on screen but its strip.
    static func ignoresKeyboard(hardwareAttached: Bool, onScreen: Bool) -> Bool {
        hardwareAttached && !onScreen
    }
}

extension KeyboardRoom {
    /// Put the keyboard away: whatever field holds it lets go.
    ///
    /// Going somewhere else (Back, a swipe back, another tab, another agent)
    /// is leaving the message box. Without this the keyboard stayed up over the
    /// screen you arrived on, covering it: the field it belonged to was gone
    /// from view, so there was nothing left to tap away from.
    @MainActor
    static func dismiss() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The whole window's answer to a hardware keyboard's strip (iPadOS's floating keyboard / dictation bar, about
/// 80 pt): SwiftUI reports it as a keyboard and every column above it gave up that much height, so the window's
/// black background showed as a band across the bottom (the iPad Conductor, 1.0.5 build 236). With only the strip
/// on screen the layout keeps the full height and the composer steps up over it on its own (ChatView); a real
/// on-screen keyboard is still made room for as usual.
struct KeyboardStripRoom: ViewModifier {
    @State private var onScreen = false
    @State private var strip = false
    @State private var attached = KeyboardRoom.hardwareAttached

    func body(content: Content) -> some View {
        content
            .ignoresSafeArea(.keyboard, edges: KeyboardRoom.ignoresKeyboard(hardwareAttached: attached || strip, onScreen: onScreen) ? .bottom : [])
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let screen = (note.object as? UIScreen)?.bounds.height ?? UIScreen.main.bounds.height
                let up = KeyboardRoom.onScreen(frame: frame, screenHeight: screen)
                if up != onScreen { onScreen = up }
                let isStrip = KeyboardRoom.isStrip(frame: frame, screenHeight: screen)
                if isStrip != strip { strip = isStrip }
                let a = KeyboardRoom.hardwareAttached
                if a != attached { attached = a }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                if onScreen { onScreen = false }
                if strip { strip = false }
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in attached = true }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in attached = KeyboardRoom.hardwareAttached }
    }
}
