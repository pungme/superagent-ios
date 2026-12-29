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
    func body(content: Content) -> some View {
        content
            // Highlight without changing the request's padding or button positions.
            .background(on ? CD.needsYou.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(on ? CD.needsYou.opacity(0.8) : .clear, lineWidth: 2))
            .motionAcknowledgement(on)
            .accessibilityValue(on ? "Waiting for you" : "")
    }
}
