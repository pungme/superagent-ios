import SwiftUI

/// A part of a large screen, built in its own turn instead of inside its parent's `body`.
///
/// A `some View` property read in `body` puts its whole value, with everything nested in it, in the stack frame of every
/// caller above it. The chat's chain (body, chrome, conversation, its column, the transcript) came to more than 1 MB that
/// way. An iPhone's main thread has 1008 KB, so 1.0.20 crashed as a chat opened; the simulator has 8 MB and never showed
/// it. Held as a closure, a part costs its parent a few bytes and starts from a shallow stack. See MainStackTests.
struct OwnStack<Content: View>: View {
    private let content: () -> Content
    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }
    var body: some View { content() }
}
