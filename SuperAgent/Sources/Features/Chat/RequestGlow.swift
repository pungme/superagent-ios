import SwiftUI

/// The agent's open request is what you came for (opened from a Needs you card): it glows.
private struct HighlightRequestKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var highlightRequest: Bool {
        get { self[HighlightRequestKey.self] }
        set { self[HighlightRequestKey.self] = newValue }
    }
}

/// The glow: an amber ring and wash around the open request, while `on`.
struct RequestGlow: ViewModifier {
    let on: Bool
    private let ring = RoundedRectangle(cornerRadius: 12, style: .continuous)
    private var fade: Animation? { AppMotion.animation(.acknowledge) }
    func body(content: Content) -> some View {
        content
            // Highlight without changing the request's padding or button positions.
            .background { ring.fill(CD.needsYou.opacity(0.10)).opacity(on ? 1 : 0).animation(fade, value: on) }
            .overlay { ring.stroke(CD.needsYou.opacity(0.8), lineWidth: 2).opacity(on ? 1 : 0).animation(fade, value: on).allowsHitTesting(false) }
            .accessibilityValue(on ? "Waiting for you" : "")
    }
}
