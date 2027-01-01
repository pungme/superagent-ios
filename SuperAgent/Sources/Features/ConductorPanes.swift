import CoreGraphics

/// Which pane of the Conductor comes first. The chat is the primary pane and the agents the secondary one: on a
/// wide layout the chat is the left pane, and when the room is too narrow for two panes (a fold, a turn, a
/// resize) the single pane is the chat, with the agents one tap away in its header. Never the list first.
enum ConductorPanes {
    enum Pane: Equatable { case chat, agents }

    /// Below this the two panes do not fit side by side.
    static let splitMinWidth: CGFloat = 700

    static func isSplit(width: CGFloat) -> Bool { width >= splitMinWidth }

    /// The pane a Conductor opens on, for any width.
    static func first(width: CGFloat) -> Pane { .chat }

    /// The panes on screen: both, or only the first.
    static func visible(width: CGFloat) -> [Pane] { isSplit(width: width) ? [.chat, .agents] : [first(width: width)] }

    /// The chat's share of a split: fixed, so an agent's wider conversation on the right never pushes it off screen.
    static func chatWidth(in total: CGFloat) -> CGFloat { max(320, min(total * 0.45, 560)) }
}
