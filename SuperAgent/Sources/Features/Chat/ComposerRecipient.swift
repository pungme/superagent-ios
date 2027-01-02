import SwiftUI

/// Who the message goes to, in the empty space a tall message leaves above the + (2027-01-02): an agent's own icon in
/// its chat, the project's in every other. A picture only, never a button. It lies over the row, so the message box
/// keeps its size and place, and it is its own view: a key press that adds no line does nothing here.
struct ComposerRecipient: View, Equatable {
    let connection: Connection
    let workspace: WireWorkspace
    let chatID: String
    /// The + button's side.
    var well: CGFloat = 34
    @State private var height: CGFloat = 0
    @State private var shown = false

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.connection === b.connection && a.workspace == b.workspace && a.chatID == b.chatID && a.well == b.well
    }

    /// The space kept between the icon and the +.
    nonisolated static let gap: CGFloat = 8
    /// A rounded square looks larger than a circle of the same side, so a little under the +.
    nonisolated static func side(well: CGFloat) -> CGFloat { (well * 0.82).rounded() }
    /// The row has room for the icon, the gap and the +. Half a point over, so a rounded height cannot sit on the line.
    nonisolated static func fits(height: CGFloat, well: CGFloat) -> Bool {
        height >= well + gap + side(well: well) + 0.5
    }

    /// An agent's icon as its card shows it; nil for a chat that is no agent's, which wears its project's.
    static func topic(chat: WireChat?, icon: String?) -> AgentTopic? {
        guard let chat, chat.conductor == "session" else { return nil }
        return AgentTopic.of(title: chat.title ?? "", icon: icon)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if shown { icon.transition(.opacity) }
        }
        .frame(width: well)
        // Only above the +: sending a long message folds the row at once, and the fading icon must not cross it.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .clipped()
        .padding(.bottom, well)
        // The height, not a yes or no made from it: a draft restored as the chat opens measures tall, short, tall
        // within one frame, and the last yes never arrived (as for the bookmark).
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0; settle() }
        .onChange(of: well) { _, _ in settle() }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func settle() {
        let fits = Self.fits(height: height, well: well)
        guard fits != shown else { return }
        withAnimation(AppMotion.animation(.press)) { shown = fits }
    }

    @ViewBuilder private var icon: some View {
        let side = Self.side(well: well)
        if let topic = Self.topic(chat: connection.chats.first { $0.id == chatID }, icon: connection.agentIcons[chatID]) {
            AgentTile(topic: topic, size: side)
        } else {
            ProjectTileView(connection: connection, workspace: workspace, size: side)
        }
    }
}
