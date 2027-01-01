import SwiftUI

/// The width a conversation is wrapped at: the one its column SETTLED at, not the one it has this frame. Dragging the
/// sidebar wider (or the window's edge) changes the width sixty times a second, and re-wrapping every line at each of
/// them is what made the drag stutter. It keeps its width while the edge moves and re-wraps once, when it stops.
///
/// The column's width comes from the layout itself (`SettledWidthLayout`), never from a geometry callback: SwiftUI
/// drops those after the second in one update ("tried to update multiple times per frame"). Unfolding or turning an
/// iPhone Duo gives the Conductor's chat the whole window's share first and less once the status column takes its
/// room; with the second one dropped, every message stayed 38 pt too wide, cut off under the agents (2026-12-27).
@MainActor
@Observable
final class SettledWidth {
    /// 0 until the first layout: wrapped at whatever the column has.
    private(set) var value: CGFloat = 0
    /// What the column measured in its latest layout.
    @ObservationIgnored private var column: CGFloat = 0
    @ObservationIgnored private var waiting: Task<Void, Never>?

    /// Layout can run on SwiftUI's AsyncRenderer. Send only the measured value
    /// to the main queue, in arrival order, without touching actor-owned state
    /// or changing the view during the layout pass (even when it runs on main).
    nonisolated func measured(_ width: CGFloat) {
        DispatchQueue.main.async { [weak self] in self?.settle(width) }
    }

    private func settle(_ width: CGFloat) {
        let w = width.rounded()
        guard w > 0, w != column else { return }
        column = w
        waiting?.cancel()
        guard w != value else { return }
        let first = value == 0
        waiting = Task { [weak self] in
            if !first { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, let self, value != column else { return }
            value = column
        }
    }
}

/// As wide as the column gives it, with its one child laid out at the settled width from the leading edge.
struct SettledWidthLayout: Layout {
    let width: SettledWidth
    /// `width.value`, read by the view that builds this, so that a new one lays it out again.
    let settled: CGFloat

    private func childProposal(_ column: CGFloat?) -> ProposedViewSize {
        ProposedViewSize(width: settled > 0 ? settled : column, height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(childProposal(proposal.width))
        // The column's own width, never the child's: a kept width must not hold the column open.
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = bounds.width
        width.measured(column)
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: childProposal(column))
    }
}

private struct WrappedAtSettledWidth: ViewModifier {
    let width: SettledWidth
    // `value` is read here, so a new width lays the conversation out again without re-running the whole chat's body.
    func body(content: Content) -> some View {
        SettledWidthLayout(width: width, settled: width.value) { content }
    }
}

extension View {
    func wrapped(at width: SettledWidth) -> some View { modifier(WrappedAtSettledWidth(width: width)) }
}
