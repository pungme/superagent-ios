import SwiftUI

/// The rows of the app's own list (the sidebar), drawn here once: SidebarView and the share sheet's place picker
/// both use them, so the two lists cannot drift apart. What a row does when tapped, its menus and its swipes stay
/// with the list it is in. Compiled into the app and the share extension: nothing here may need UIApplication.

extension EnvironmentValues {
    /// Rows are being drawn in the iPad's sidebar (see SidebarView.asSidebar),
    /// for the row types that live outside SidebarView to follow suit.
    @Entry var inSidebar: Bool = false
}

/// The columns every row of the list keeps, in points from its sides: the workspace, "Your agents", the headings,
/// the Conductor cards, chats and projects all start at `edge`, their words at `text`, and end at `edge` from the right.
enum SidebarGrid {
    static let edge: CGFloat = 16
    /// As wide as the workspace's badge: a tile fills it, a small glyph stands at its right behind its dot.
    static let icon: CGFloat = 34
    static let gap: CGFloat = 11
    static let text: CGFloat = edge + icon + gap
    /// The badge and the tiles grow with the text up to here; past it they would push the words away.
    static let iconMax: CGFloat = 52
}

/// A row of the sidebar that opens a place of its own ("Your agents", "Update ready", "Start Conductor…"): its glyph on
/// a tile under the workspace's badge, its words in the column of every other row, a chevron at the right edge.
struct SidebarEntryLabel: View {
    let icon: String
    var tint: Color = Theme.textSecondary
    let title: String
    var detail: String? = nil
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = SidebarGrid.icon

    var body: some View {
        let side = min(tile, SidebarGrid.iconMax)
        HStack(spacing: SidebarGrid.gap) {
            RoundedRectangle(cornerRadius: side * 0.25, style: .continuous).fill(Theme.hover)
                .frame(width: side, height: side)
                .overlay { Image(systemName: icon).font(.system(size: side * 0.47)).foregroundStyle(tint) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                if let detail { Text(detail).superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(2) }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    static let insets = EdgeInsets(top: 1, leading: SidebarGrid.edge, bottom: 1, trailing: SidebarGrid.edge)
}

/// One conversation, the way a message thread reads: who it is with (the
/// project), what was last said, when, and whether you have read it.
struct SidebarChatLabel: View {
    let connection: Connection
    let chat: WireChat
    var project: String?
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // Its project's icon, as the Mac's sidebar shows it: which app
            // or site a conversation belongs to, at a glance. Not in the Chats
            // section (compact): those have no project, every icon would be the
            // same, and the titles start under the section's own title instead.
            if !compact {
                UnreadDot(on: connection.unread.isUnread(chat)).padding(.top, 5)
                SearchHitGlyph(connection: connection, workspaceId: chat.workspaceId).padding(.top, 1)
                    // Dot, glyph and this make the words start at SidebarGrid.text.
                    .padding(.trailing, SidebarGrid.gap - 8)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(chat.displayTitle)
                        .superFont(14.5, weight: .medium)
                        .foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if chat.isPinned { Image(systemName: "pin.fill").superFont(9).foregroundStyle(Theme.textTertiary) }
                    if chat.live { ProgressView().controlSize(.mini) }
                    // After the title, as in the Chats list.
                    if compact { UnreadDot(on: connection.unread.isUnread(chat)) }
                    Spacer(minLength: 4)
                    Text(Date(timeIntervalSince1970: chat.updatedAt / 1000), format: .relative(presentation: .named))
                        .superFont(11).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
                if let p = project, !p.isEmpty {
                    Text(p).superFont(11.5).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
                // Compact: the title alone, for a list that sits above other
                // sections and must not push them off the screen.
                if !compact, let preview = chat.preview, !preview.isEmpty {
                    Text(preview).superFont(12.5).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
            }
        }
        .frame(minHeight: compact ? 30 : 40)
        .contentShape(Rectangle())
    }
}

/// A conversation under its project.
struct ChatTreeLabel: View {
    let connection: Connection
    let chat: WireChat
    var open = false

    var body: some View {
        HStack(spacing: 7) {
            if chat.live { ProgressView().controlSize(.mini) }
            Text(chat.displayTitle)
                .fontWeight(open ? .semibold : .regular)
                .lineLimit(1)
            if chat.isPinned { Image(systemName: "pin.fill").superFont(9).foregroundStyle(Theme.textTertiary) }
            Spacer()
            // Under its project's dot (the project row keeps 32 pt for its caret, 12 pt inset).
            UnreadDot(on: connection.unread.isUnread(chat)).padding(.trailing, 28)
        }
        .contentShape(Rectangle())
    }
}

/// One branch of a project: the conversation in it first, the branch to the right.
struct BranchRowLabel: View {
    let connection: Connection
    let chat: WireChat?
    let worktree: WireWorktree

    var body: some View {
        HStack(spacing: 7) {
            if chat?.live == true { ProgressView().controlSize(.mini) }
            if let chat {
                Text(chat.displayTitle).lineLimit(1)
            } else {
                Text("⎇ " + worktree.label).lineLimit(1).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 6)
            if chat != nil, let b = worktree.branch, !b.isEmpty {
                Text(worktree.main ? b : "⎇ " + b)
                    .superFont(10.5)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            } else if chat == nil {
                Text("no chat yet").superFont(10.5).foregroundStyle(Theme.textTertiary)
            }
            // Only there when it is on: the branch name needs the room.
            if let chat, connection.unread.isUnread(chat) { UnreadDot(on: true) }
        }
        .contentShape(Rectangle())
    }
}

/// A project's own row, without its caret.
struct ProjectRowLabel: View {
    let connection: Connection
    let ws: WireWorkspace
    let chats: [WireChat]

    var body: some View {
        HStack(spacing: 8) {
            // Status and glyph fill the icon column, so the name starts at SidebarGrid.text.
            HStack(spacing: 5) {
                StatusIndicator(status: ws.status).frame(width: 10)
                ProjectGlyph(connection: connection, workspace: ws)
            }
            .padding(.trailing, SidebarGrid.gap - 8)
            Text(ws.isBrowser ? (ws.host ?? ws.name) : ws.name)
                .superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
            Spacer(minLength: 6)
            if let b = ws.branch, !b.isEmpty {
                let level = connection.listsState.aheadBehind[ws.id]
                Text(["⎇ \(b)", level?.mark].compactMap { $0 }.joined(separator: " ")).superFont(10).foregroundStyle(Theme.textTertiary)
                    .accessibilityLabel(["Branch \(b)", level?.spoken].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(Theme.hover, in: Capsule()).lineLimit(1)
            }
            // Shown on the project too: a project you have not expanded is
            // exactly where an unread reply would otherwise sit unseen.
            UnreadDot(on: connection.unread.any(in: chats))
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }
}

/// The caret that folds what a project holds.
struct FoldCaret: View {
    let folded: Bool

    var body: some View {
        Image(systemName: "chevron.right").superFont(11, weight: .semibold)
            .foregroundStyle(Theme.textTertiary)
            .rotationEffect(.degrees(folded ? 0 : 90))
            // Its tip at the row's right edge, in line with the other arrows.
            .frame(width: 32, height: 40, alignment: .trailing).contentShape(Rectangle())
    }
}

/// The Projects heading.
struct ProjectsHeaderLabel: View {
    var body: some View {
        Text("Projects").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
            .foregroundStyle(Theme.textSecondary)
            .frame(minHeight: 36)
    }
}

/// The Chats heading, which folds its list.
struct ChatsHeaderLabel: View {
    let collapsed: Bool
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("Chats").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(Theme.textSecondary)
            if collapsed, count > 0 {
                Text("\(count)").font(.footnote).foregroundStyle(Theme.textTertiary)
            }
            Image(systemName: "chevron.right").superFont(10, weight: .semibold)
                .foregroundStyle(Theme.textTertiary)
                .rotationEffect(.degrees(collapsed ? 0 : 90))
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

/// A project group's heading.
struct GroupHeaderLabel: View {
    let title: String
    var caret = true
    let collapsed: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(Theme.textSecondary)
            // After the title, as in Chats and Conductor, so every heading starts at the same edge.
            if caret {
                Image(systemName: "chevron.right").superFont(10, weight: .semibold)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

/// The Conductor section's heading: a heading like Chats and Projects, its mark after the title so the words of all of
/// them start together; the caret, the count when folded, and who needs you at the right edge.
struct ConductorHeaderLabel: View {
    let rows: [WireConductorOverview]
    let open: Bool

    var body: some View {
        let needs = rows.reduce(0) { $0 + $1.needsYou }
        HStack(spacing: 6) {
            Text("Conductor").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(Theme.textSecondary).lineLimit(1)
            ConductorMark().frame(width: 12, height: 12).foregroundStyle(Theme.textTertiary)
            Image(systemName: "chevron.right").superFont(10, weight: .semibold).foregroundStyle(Theme.textTertiary)
                .rotationEffect(.degrees(open ? 90 : 0))
            if !open { Text("\(rows.count)").font(.footnote).monospacedDigit().foregroundStyle(Theme.textTertiary) }
            Spacer(minLength: 4)
            if needs > 0 { ConductorNeedsBadge(needs: needs) }
        }
        .frame(minHeight: 36).contentShape(Rectangle())
    }
}

/// Something happened here that you have not read. The Mac draws the same dot,
/// in the same place, for the same reason.
struct UnreadDot: View {
    let on: Bool
    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: 7, height: 7)
            .opacity(on ? 1 : 0)
            .accessibilityLabel(on ? "Unread" : "")
    }
}

/// .routine-tree-row: 11.5 pt, secondary, 3/8/3/10 padding, radius 6; the
/// elbow (8 px, at mid-height) meets the spine the parent draws.
struct TreeRow<Content: View>: View {
    @Environment(\.inSidebar) private var inSidebar
    var depth: Int = 1
    /// The tree ends here: the spine drops to this row's elbow and stops.
    var last: Bool = false
    @ViewBuilder let content: () -> Content

    /// Each of these is its own List row. The tree used to be one row holding
    /// them all in a VStack, which read fine but meant the row's single
    /// context-menu interaction was shared: holding any conversation lifted
    /// the whole block, and the menu could belong to a different row than the
    /// one under your finger. One row each gives every conversation its own
    /// menu and its own lift; the spine is drawn per-row so it still connects.
    var body: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: CGFloat(depth - 1) * 14)
            Rectangle().fill(Theme.border).frame(width: 8, height: 1).padding(.leading, 10)
            content()
                .superFont(13).foregroundStyle(Theme.textSecondary)
                .padding(.leading, SidebarGrid.text - 38 - 18).padding(.trailing, 8).padding(.vertical, 4)
        }
        .frame(minHeight: 34)
        .listRowInsets(EdgeInsets(top: 0, leading: 38, bottom: 0, trailing: 8))
        .listRowSeparator(.hidden)
        // The background receives the List cell's full height; the content
        // view above does not. Drawing the rail there left a gap around every
        // separator. One rail per nesting level also keeps repo children
        // connected to both their parent and their own elbow.
        .listRowBackground(
            ZStack(alignment: .topLeading) {
                // The panel itself in the iPad's sidebar; a phone's card elsewhere.
                inSidebar ? Theme.panel : Theme.card
                ForEach(0..<depth, id: \.self) { level in
                    Rectangle().fill(Theme.border)
                        .frame(width: 1)
                        .frame(maxHeight: level == depth - 1 && last ? 17 : .infinity,
                               alignment: .top)
                        .padding(.leading, 48 + CGFloat(level) * 14)
                }
            }
        )
    }
}

/// The kind glyph on a project row: folder, globe/favicon, or the Mac.
/// A data URI's own bytes, decoded — `nativeImage`/browser favicon fetches
/// on the Mac all produce these; this is the one place iOS unwraps one.
func decodeDataURI(_ uri: String) -> UIImage? {
    guard let comma = uri.firstIndex(of: ",") else { return nil }
    guard let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else { return nil }
    return UIImage(data: data)
}

/// A project's icon, as the sidebar shows it — also used by search results.
struct ProjectGlyph: View {
    @ScaledMetric(relativeTo: .footnote) private var scaledBox: CGFloat = 19

    let connection: Connection
    let workspace: WireWorkspace
    /// A fixed side (the Conductor rows' 30 pt tile); nil is the sidebar's small, scaled glyph.
    var size: CGFloat? = nil
    private var box: CGFloat { size ?? scaledBox }
    /// Kept across rows, screens and launches (ProjectIconCache): fetching it
    /// afresh for every row that appeared is why icons went missing and came
    /// back slowly, or not at all on a slow link.
    private var cache: ProjectIconCache { .shared }
    private var key: String { ProjectIconCache.key(machine: connection.machine.id, workspace: workspace) }

    var body: some View {
        Group {
            if workspace.isBrowser, let host = workspace.host, let url = URL(string: "https://\(host)/favicon.ico") {
                AsyncImage(url: url) { phase in
                    if let img = phase.image { img.resizable().scaledToFit() } else { Image(systemName: "globe") }
                }
            } else if workspace.isBrowser {
                Image(systemName: "globe")
            } else if workspace.isComputer {
                Image(systemName: "desktopcomputer")
            } else {
                switch cache.icon(for: key) {
                case let .image(img): Image(uiImage: img).resizable().scaledToFit()
                case let .kind(k): Image(systemName: glyphSystemName(for: k))
                case nil: Image(systemName: "folder")
                }
            }
        }
        .superFont(size.map { $0 * 0.55 } ?? 15).foregroundStyle(Theme.textSecondary)
        .frame(width: box, height: box)
        .clipShape(RoundedRectangle(cornerRadius: size == nil ? 0 : 8, style: .continuous))
        .task(id: key) {
            guard !workspace.isBrowser, !workspace.isComputer else { return }
            let c = connection, ws = workspace
            cache.refresh(key: key) { try await c.projectIcon(workspaceId: ws.id, path: ws.path) }
        }
    }
}

/// The icon of the project a search result is in, as the Mac's ⌘K shows it.
/// The one section label every list uses. Activity and the Chat tab said
/// "Pinned" and "Chats" in the system's larger grey, beside Projects' small
/// caps — three screens of the same rows with two kinds of heading.
/// The system leaves a hand's width above every plain-list section header; the Mac's sidebar has a few points.
enum SectionHeaderTuck { static let top: CGFloat = -14 }

struct SmallCapsHeader: View {
    let title: String
    /// How many are under it, quiet after the title; none for a list that does not count.
    var count = 0
    var tint: Color? = nil
    /// Pulls the title up into the gap the system leaves above a List section. Outside a List there is no such gap: pass 0.
    var tuck: CGFloat = SectionHeaderTuck.top
    /// A List's header height; 0 where the screen sets its own space around the title.
    var minHeight: CGFloat = 36
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(tint ?? Theme.textSecondary)
            if count > 0 {
                Text("\(count)").font(.footnote).monospacedDigit().foregroundStyle(tint?.opacity(0.8) ?? Theme.textTertiary)
            }
        }
            .frame(minHeight: minHeight, alignment: .leading)
            .padding(.top, tuck)
            .textCase(nil)
    }
}

struct SearchHitGlyph: View {
    let connection: Connection
    let workspaceId: String
    var body: some View {
        if let ws = connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == workspaceId }) {
            ProjectGlyph(connection: connection, workspace: ws)
        } else {
            Image(systemName: "bubble.left").superFont(13).foregroundStyle(Theme.textSecondary)
        }
    }
}
