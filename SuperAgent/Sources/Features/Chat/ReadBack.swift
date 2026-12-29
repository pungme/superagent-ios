import SwiftUI

/// Reading a chat back to its start: where the list of rows begins, and began.
///
/// While someone reads further up the list only ever grows at its top, one held stretch or one page from the Mac at a
/// time. `breaks` are the numbers it began with, oldest first: a turn cut by one of them keeps the name it had on
/// screen (TurnBuilder.build), or every row of it would be a new one and the reader's place gone.
struct ReadBack: Equatable {
    var breaks: [Int]
    var from: Int { breaks.first ?? 0 }
    /// This view, among those that read the same chat (Connection.startReadingBack).
    let reader = ChatReader()

    /// Who reads says nothing about what is shown.
    static func == (a: ReadBack, b: ReadBack) -> Bool { a.breaks == b.breaks }

    mutating func begin(at seq: Int) {
        guard seq < from else { return }
        breaks.insert(seq, at: 0)
    }

    /// What the list is made of now.
    func events(_ t: Transcript) -> [WireEvent] {
        let older = t.older ?? []
        guard let i = older.firstIndex(where: { $0.seq >= from }) else {
            return t.events.first.map { $0.seq >= from } == true ? t.events : Array(t.events.drop { $0.seq < from })
        }
        return Array(older[i...]) + t.events
    }
}

/// What a held message can do beyond Copy and Reply. One object for the whole chat, so a change of it redraws the
/// message it concerns and not every row.
@MainActor
@Observable
final class MessageActions {
    /// The number of the person's last message, the only one that can be edited (as on the Mac).
    var lastOwn: Int?
    @ObservationIgnored var pin: (WireEvent, Bool) -> Void = { _, _ in }
    @ObservationIgnored var edit: (WireEvent) -> Void = { _ in }

    /// The Mac's rule: the last thing the person wrote here, unless the Conductor wrote after it.
    nonisolated static func lastOwn(in events: [WireEvent]) -> Int? {
        for e in events.reversed() {
            if case let .user(_, _, _, from, _) = e.data { return from == .conductor ? nil : e.seq }
        }
        return nil
    }
}

private struct MessageActionsKey: EnvironmentKey { static let defaultValue: MessageActions? = nil }
/// The row a pin was tapped for: it glows for a moment.
private struct FoundRowKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var messageActions: MessageActions? {
        get { self[MessageActionsKey.self] }
        set { self[MessageActionsKey.self] = newValue }
    }
    var foundRow: String? {
        get { self[FoundRowKey.self] }
        set { self[FoundRowKey.self] = newValue }
    }
}

/// Pin and Edit & Resend, in a message's menu. Nothing from a Mac that has neither.
struct MessageMenuEntries: View {
    let connection: Connection
    let event: WireEvent
    let text: String
    @Environment(\.messageActions) private var actions

    var body: some View {
        if let actions, connection.historyLevel >= 1 {
            let pinned = connection.historyState.pins[event.chatId]?.contains { $0.seq == event.seq } ?? false
            Button { actions.pin(event, !pinned) } label: {
                Label(pinned ? "Unpin" : "Pin to Top of Chat", systemImage: pinned ? "pin.slash" : "pin")
            }
            // Never one this phone holds only the start of: sent again it would be cut short.
            if actions.lastOwn == event.seq, !text.hasSuffix(WireText.clippedEnd) {
                Button { actions.edit(event) } label: { Label("Edit & Resend", systemImage: "pencil") }
            }
        }
    }
}

/// A row that was looked for: tinted, and fading as it has been seen.
struct FoundGlow: ViewModifier {
    let name: String
    @Environment(\.foundRow) private var found
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(found == name ? 0.14 : 0))
                .padding(.horizontal, -8).padding(.vertical, -6)
                .animation(.easeOut(duration: 0.5), value: found == name)
        }
    }
}

/// The top of the transcript: more to load, on its way, why not, or the very beginning.
struct EarlierRow: View {
    /// Rows held here and not laid out.
    let hidden: Int
    /// The Mac has more before them.
    let more: Bool
    let loading: Bool
    let trouble: String?
    let atStart: Bool
    let show: () -> Void

    var body: some View {
        if hidden > 0 || more {
            Button(action: show) {
                HStack(spacing: 8) {
                    if hidden == 0, loading { ProgressView().controlSize(.small) }
                    Text(words).font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 20)
                .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("show-earlier")
        } else if atStart {
            Text("Start of the conversation").superFont(12).foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .accessibilityIdentifier("chat-start")
        }
    }

    private var words: String {
        if hidden == 0, loading { return "Loading earlier messages" }
        if hidden == 0, let trouble { return "Earlier messages did not load: \(trouble). Try again" }
        return more ? "Show earlier messages" : "Show \(hidden) earlier \(hidden == 1 ? "message" : "messages")"
    }
}

/// The Mac's pinned strip, over the top of the conversation: a tap goes to that message, the next one to the next pin.
struct PinStrip: View {
    let pins: [WirePin]
    let finding: Bool
    let go: (WirePin) -> Void
    let unpin: (WirePin) -> Void
    @State private var cursor = 0
    @State private var shown = 0

    var body: some View {
        // On its way to one: that one's words, not the next one's.
        let at = max(0, min(finding ? shown : cursor, pins.count - 1)), pin = pins[at]
        HStack(spacing: 0) {
            Button {
                // The next one only once this one was gone to.
                if !finding { shown = at; cursor = (at + 1) % pins.count }
                go(pin)
            } label: {
                HStack(spacing: 8) {
                    if finding { ProgressView().controlSize(.small) }
                    else { Image(systemName: "pin.fill").superFont(11).foregroundStyle(Theme.accent) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(finding ? "Going back to it · tap to stop" : pins.count > 1 ? "Pinned \(at + 1) of \(pins.count)" : "Pinned")
                            .superFont(11, weight: .semibold).foregroundStyle(Theme.textSecondary)
                        Text(Self.words(pin.text)).superFont(13).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pinned message: \(Self.words(pin.text))")
            .accessibilityHint("Goes to it")
            .accessibilityIdentifier("pin-strip")
            Button { unpin(pin) } label: {
                Image(systemName: "xmark").superFont(12, weight: .semibold).foregroundStyle(Theme.textTertiary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Unpin this message")
            .accessibilityIdentifier("pin-strip-unpin")
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 10).padding(.top, 6)
    }

    /// Plain words, as the lines in the Chats list: no Markdown marks.
    static func words(_ text: String) -> String {
        ChatsListView.previewText(text) ?? (text.contains("![") ? "Picture" : text.collapsingWhitespace)
    }

    /// What it covers of the page, kept free above the first message.
    static let room: CGFloat = 50
}

/// Above the box while a sent message is changed: what sending it does, before it does.
struct EditBar: View {
    let edit: EditTarget
    /// Something newer of the person's own is in the chat: this goes as a message of its own.
    let late: Bool
    /// Pictures or files wait in the box, which an edit cannot carry.
    let blocked: Bool
    let cancel: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "pencil").superFont(13, weight: .semibold).foregroundStyle(Theme.accent).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Editing your last message").superFont(12, weight: .semibold).foregroundStyle(Theme.accent)
                Text(words).superFont(12).foregroundStyle(blocked ? Theme.danger : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("edit-warning")
            }
            Spacer(minLength: 0)
            Button(action: cancel) {
                Image(systemName: "xmark").superFont(12, weight: .semibold).foregroundStyle(Theme.textTertiary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.vertical, -8)
            .accessibilityLabel("Cancel editing")
            .accessibilityIdentifier("edit-cancel")
        }
        .padding(.leading, 14).padding(.trailing, 2).padding(.vertical, 8)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var words: String {
        if blocked { return "An edit carries words only. Take the pictures and files out of the box to send it." }
        if late { return "You have written since, so this goes as a new message. Nothing is removed." }
        return "Sending removes this message and everything after it, here and on your Mac. The agent may still remember it."
            + (edit.bare ? " Its pictures or quote are not sent again." : "")
    }
}

/// "@" and the start of a file's name, where the cursor is: the Mac's rule for what counts as one.
enum MentionRules {
    struct Asked: Equatable { var start: Int; var end: Int; var query: String }

    static func asked(in text: String, caret: Int?) -> Asked? {
        let chars = Array(text), end = min(max(caret ?? chars.count, 0), chars.count)
        var i = end
        while i > 0, chars[i - 1] != "@" {
            let c = chars[i - 1]
            guard c.isLetter || c.isNumber || "_./~-".contains(c) else { return nil }
            i -= 1
        }
        guard i > 0 else { return nil }
        // "me@example.com" is an address.
        if i > 1, !(chars[i - 2].isWhitespace || "([{\"'".contains(chars[i - 2])) { return nil }
        return Asked(start: i - 1, end: end, query: String(chars[i..<end]))
    }

    /// The file in place of what was typed, and the cursor after it.
    static func put(_ path: String, for a: Asked, in text: String) -> (text: String, caret: Int) {
        let chars = Array(text), start = min(a.start, chars.count), end = min(a.end, chars.count)
        let rest = String(chars[end...]), word = "@" + path + (rest.first?.isWhitespace == true ? "" : " ")
        return (String(chars[..<start]) + word + rest, start + word.count + (rest.first?.isWhitespace == true ? 1 : 0))
    }
}

/// The files an @ finds, over the box.
struct MentionList: View {
    let files: [String]
    let pick: (String) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var row: CGFloat = 44

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(files, id: \.self) { f in
                    let cut = f.lastIndex(of: "/")
                    Button { pick(f) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc").superFont(12).foregroundStyle(Theme.textTertiary)
                            Text(cut.map { String(f[f.index(after: $0)...]) } ?? f).superFont(14).foregroundStyle(Theme.textPrimary)
                                .lineLimit(1).layoutPriority(1)
                            if let cut {
                                Text(String(f[..<cut])).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1).truncationMode(.head)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).frame(height: row).contentShape(Rectangle())
                    }
                    .buttonStyle(.hoverPlain)
                    .accessibilityLabel(f)
                    .accessibilityIdentifier("mention-file")
                }
            }
        }
        // Half a row more than fits says there are others.
        .frame(height: files.count > 4 ? row * 4.5 : row * CGFloat(files.count))
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border))
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mention-list")
    }
}
