import Foundation
import SwiftUI

/// What a round of a loop is called where its instructions used to be shown:
/// "Loop", with the interval when it has one.
func loopLabel(_ note: String) -> String {
    StringMemo.loopLabel.value(note) { note in
        guard note.hasPrefix("(/loop"),
              let r = note.range(of: #"^\(/loop\s+\d+\s*[smhd]\b"#, options: .regularExpression) else { return "Loop" }
        let every = note[r].dropFirst("(/loop".count).filter { !$0.isWhitespace }
        return "Loop · every \(every)"
    }
}

/// A round a loop sent. Not a message typed just now, so not the solid bubble
/// of one: an outline, quieter, marked as a loop, and without the paragraph of
/// instructions that goes to the agent with it.
struct LoopRoundBubble: View {
    let text: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(loopLabel(note).uppercased(), systemImage: "arrow.clockwise")
                .labelStyle(.titleAndIcon)
                .superFont(10, weight: .semibold)
                .foregroundStyle(Theme.textTertiary)
            if !text.isEmpty {
                Text(text)
                    .superFont(14)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous)
                .strokeBorder(Theme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("loop-round")
    }
}

/// The `/loop` skill's own mechanical reminder, appended verbatim to every
/// round's user message — "(/loop, self-paced: …)" or "(/loop 5m: …)". Split
/// off the trailing parenthetical so it renders as a note, not as part of
/// what the user actually typed.
/// "(/loop" anywhere in the text, by bytes: a scan of utf8 with no Character segmentation.
private func mentionsLoop(_ text: String) -> Bool {
    var s = text
    return s.withUTF8 { buf in
        let n = buf.count
        guard n >= 6 else { return false }
        var i = 0
        while i <= n - 6 {
            if buf[i] == 0x28, buf[i+1] == 0x2F, buf[i+2] == 0x6C, buf[i+3] == 0x6F, buf[i+4] == 0x6F, buf[i+5] == 0x70 { return true }
            i += 1
        }
        return false
    }
}

func splitLoopNote(_ text: String) -> (main: String, note: String?) {
    // Almost no message is a loop round: skip the regex (it scans the whole text) for those.
    guard mentionsLoop(text) else { return (text, nil) }
    guard let range = text.range(of: #"\n\n\(/loop\b[\s\S]*\)\s*$"#, options: .regularExpression) else {
        return (text, nil)
    }
    let note = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    let main = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    return (main, note)
}

/// One turn: the user's message, the collapsed steps, the reply, a quiet footer.
///
/// Equatable so SwiftUI can skip a turn whose content has not changed. Without
/// it, any re-render of the transcript (a streamed delta, a poll, activity in
/// another chat) re-runs EVERY turn's body — which re-parses all their Markdown.
/// Comparing turn + its pending-approval state means an unchanged turn does
/// nothing while a reply streams into the tail. The closures and `connection`
/// are deliberately not compared: they are stable for the life of the chat.
struct TurnView: View, Equatable {
    /// Only so a picture on a message this phone did not send can be fetched
    /// from the Mac; nothing else down here talks to it.
    let connection: Connection
    let turn: Turn
    let approvals: ApprovalStates
    /// WireEvent.id of every message that shows its own timestamp — see
    /// MessageTimeGroups. A message NOT in here is a quick follow-up to the
    /// next one, so the row that comes after it sits closer, iMessage-style.
    let timeIds: Set<String>
    /// The questions of this turn's replies that have been answered, and with what (AskAnswers).
    var askAnswers: AskAnswers.Map = [:]
    /// What the Mac says happened to a question answered elsewhere ("You chose: … on its card").
    var askNotes: AskLink.Notes = [:]
    /// Of `askAnswers`, what the conversation itself says (the rest is the Mac's word).
    var askSaid: AskAnswers.Map = [:]
    /// Answers tapped here and still on their way, or not sent (AskSends).
    var askHolds = AskHolds()
    let answer: (String, Bool, Bool) -> Void
    let choose: (ChoicePick) -> Void
    /// Hold a message to answer that one specifically.
    let reply: (ReplyQuote) -> Void
    @Environment(\.rowAnchors) private var rowAnchors

    nonisolated static func == (lhs: TurnView, rhs: TurnView) -> Bool {
        lhs.turn == rhs.turn && lhs.approvals == rhs.approvals && lhs.timeIds == rhs.timeIds
            && lhs.askAnswers == rhs.askAnswers && lhs.askNotes == rhs.askNotes
            && lhs.askSaid == rhs.askSaid && lhs.askHolds == rhs.askHolds
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(turn.items.enumerated()), id: \.element.id) { i, item in
                Group {
                    switch item {
                    case .event(let e):
                        EventRow(connection: connection, event: e,
                                 approvals: approvals,
                                 showTime: timeIds.contains(e.id),
                                 answered: askAnswers,
                                 notes: askNotes, said: askSaid, holds: askHolds,
                                 answer: answer, choose: choose, reply: reply)
                    case .steps(let g):
                        StepGroupRow(connection: connection, group: g)
                    }
                }
                .modifier(FoundGlow(name: item.id))
                .background(RowAnchorProbe(keeper: rowAnchors, name: item.id))
                .padding(.top, i == 0 ? 0 : topGap(before: turn.items[i - 1]))
            }
        }
    }

    /// The previous row groups with this one (its own timestamp hidden, a
    /// quick follow-up) — sit close, the way desktop's tightened margin does.
    private func topGap(before previous: TurnItem) -> CGFloat {
        guard case .event(let e) = previous, isMessage(e), !timeIds.contains(e.id) else { return 10 }
        return 4
    }

    private func isMessage(_ e: WireEvent) -> Bool {
        switch e.data {
        case .user, .assistant: true
        default: false
        }
    }

}

private extension View {
    /// Something that opens in the transcript shows only inside its own growing box: its lines never lie over the
    /// message below while that still moves out of the way. The chevron may lean out at the sides.
    func opensInside() -> some View { padding(.horizontal, 8).clipped().padding(.horizontal, -8) }
}

struct StepGroupRow: View {
    let connection: Connection
    let group: StepGroup
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(AppMotion.animation(.change)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .superFont(10, weight: .bold)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(Theme.textTertiary)
                    Text(headline).superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                    if !group.summary.isEmpty {
                        Text("· " + group.summary).superFont(13).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    }
                    if group.failed > 0 {
                        Text("· \(group.failed) failed").superFont(13).foregroundStyle(Theme.danger)
                    }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group.events) { e in
                        StepRow(connection: connection, event: e, result: result(for: e))
                    }
                }
                .padding(.leading, 16)
                .transition(.opacity)
            }
        }
        .opensInside()
    }

    private var headline: String {
        let n = group.toolCount + group.editCount
        var parts = ["\(n) step\(n == 1 ? "" : "s")"]
        if group.editCount > 0 { parts.append("\(group.editCount) edit\(group.editCount == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private func result(for e: WireEvent) -> (ok: Bool, summary: String)? {
        let id: String
        switch e.data {
        case .tool(let i, _, _, _, _, _): id = i
        case .diff(let i, _, _): id = i
        default: return nil
        }
        for r in group.events { if case let .toolResult(toolId, ok, summary, _) = r.data, toolId == id { return (ok, summary) } }
        return nil
    }
}

/// One tool call / edit / thought inside an expanded step group.
struct StepRow: View {
    let connection: Connection
    let event: WireEvent
    let result: (ok: Bool, summary: String)?

    var body: some View {
        switch event.data {
        case let .tool(_, name, detail, _, about, _):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: result?.ok == false ? "xmark.circle" : icon(for: name))
                    .superFont(11).foregroundStyle(result?.ok == false ? Theme.danger : Theme.textTertiary)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(StepGroup.verb(for: name)).superFont(12.5, weight: .medium).foregroundStyle(Theme.textSecondary)
                        Text(prettyName(name)).superFont(11.5).foregroundStyle(Theme.textTertiary)
                    }
                    if let about, !about.isEmpty {
                        Text(about).superFont(12.5).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    }
                    if !detail.isEmpty {
                        Text(detail).superFont(12, design: .monospaced).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    }
                    if let r = result, !r.ok, !r.summary.isEmpty {
                        Text(r.summary).superFont(11.5, design: .monospaced).foregroundStyle(Theme.danger.opacity(0.85)).lineLimit(3)
                    }
                }
            }
        case let .file(_, path, name, workspaceId, size, mediaType):
            FileHandoffCard(connection: connection, path: path, name: name, workspaceId: workspaceId,
                            chatId: event.chatId, size: size, mediaType: mediaType)
        case let .diff(_, file, hunks):
            DiffCard(file: file, hunks: hunks)
        case let .thinking(_, text):
            DisclosureGroup {
                Text(text).superFont(12.5).foregroundStyle(Theme.textSecondary).padding(.top, 4)
            } label: {
                Label("Thought", systemImage: "sparkle").superFont(12.5).foregroundStyle(Theme.textTertiary)
            }
            .tint(Theme.textTertiary)
        case let .toolResult(toolId, _, _, images):
            if !images.isEmpty {
                SentImagesRow(connection: connection, messageId: toolId, count: images.count)
            }
        default:
            EmptyView()
        }
    }

    private func icon(for tool: String) -> String {
        switch StepGroup.verb(for: tool) {
        case "Running": "terminal"
        case "Reading": "doc.text.magnifyingglass"
        case "Editing": "pencil"
        case "Browsing": "globe"
        case "Delegating": "person.2"
        case "Planning": "checklist"
        default: "wrench.and.screwdriver"
        }
    }
    private func prettyName(_ tool: String) -> String {
        tool.replacingOccurrences(of: "mcp__cove-browser__", with: "")
    }
}

struct SelectedText: Identifiable {
    let id = UUID()
    let text: String
}

struct DiffCard: View {
    let file: String
    let hunks: [DiffHunk]
    @State private var open = false
    var body: some View {
        let added = hunks.reduce(0) { $0 + $1.added.count }
        let removed = hunks.reduce(0) { $0 + $1.removed.count }
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(AppMotion.animation(.change)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text").superFont(11).foregroundStyle(Theme.textTertiary).frame(width: 14)
                    Text(file).superFont(12.5, weight: .medium).foregroundStyle(Theme.textSecondary)
                    Text("+\(added)").superFont(11.5, design: .monospaced).foregroundStyle(Theme.added)
                    Text("−\(removed)").superFont(11.5, design: .monospaced).foregroundStyle(Theme.removed)
                    Spacer()
                    Image(systemName: "chevron.right").superFont(10, weight: .bold).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Theme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            if open {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(hunks.enumerated()), id: \.offset) { hi, h in
                            ForEach(Array(h.removed.enumerated()), id: \.offset) { _, l in DiffLine(text: l, sign: "-") }
                            ForEach(Array(h.added.enumerated()), id: \.offset) { _, l in DiffLine(text: l, sign: "+") }
                            if hi < hunks.count - 1 { Divider().padding(.vertical, 2) }
                        }
                    }
                }
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        .opensInside()
    }
}

struct DiffLine: View {
    let text: String
    let sign: String
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(sign).foregroundStyle(sign == "+" ? Theme.added : Theme.removed)
            Text(text.isEmpty ? " " : text)
        }
        .superFont(11.5, design: .monospaced)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((sign == "+" ? Theme.added : Theme.removed).opacity(0.09))
    }
}

/// A message, notice or approval — the rows that are not steps.
struct EventRow: View {
    let connection: Connection
    let event: WireEvent
    let approvals: ApprovalStates
    /// This message is the last in its burst (or sent alone) — show its own
    /// timestamp. See MessageTimeGroups.
    var showTime: Bool = false
    /// Answered questions by message id and block (AskAnswers).
    var answered: AskAnswers.Map = [:]
    /// The Mac's line for a question settled elsewhere (AskLink).
    var notes: AskLink.Notes = [:]
    var said: AskAnswers.Map = [:]
    var holds = AskHolds()
    let answer: (String, Bool, Bool) -> Void
    let choose: (ChoicePick) -> Void
    let reply: (ReplyQuote) -> Void

    private var timestamp: Date { Date(timeIntervalSince1970: event.ts / 1000) }
    /// The message opened in "Select Text", if any.
    @State private var selecting: SelectedText?
    /// A sent message on its way into the prompt library.
    @State private var keeping: PromptForm.Start?

    /// Not for a message this phone holds only the start of, nor with a Mac that has no library.
    @ViewBuilder
    private func saveAsPrompt(_ text: String) -> some View {
        if connection.promptLibraryOn, let kept = PromptRules.fromMessage(text) {
            Button { keeping = .init(text: kept) } label: { Label("Save as Prompt", systemImage: "books.vertical") }
        }
    }

    /// Pictures in a reply live on the Mac: ask it for them, through the same
    /// files.read the Files screen uses.
    private var imageLoader: @Sendable (String) async -> Data? {
        let connection = connection
        let chatId = event.chatId
        return { path in await Self.fetchImage(connection, chatId: chatId, path: path) }
    }

    @MainActor
    private static func fetchImage(_ connection: Connection, chatId: String, path: String) async -> Data? {
        guard let ws = connection.chats.first(where: { $0.id == chatId })?.workspaceId else { return nil }
        return await connection.cachedFileImage(workspaceId: ws, chatId: chatId, path: path)
    }

    /// What you have said in this conversation, oldest first.
    private var userTexts: [String] {
        (connection.transcripts[event.chatId]?.events ?? []).compactMap {
            if case let .user(_, text, _, _, _) = $0.data { return text }
            return nil
        }
    }

    var body: some View {
        content.sheet(item: $selecting) { SelectTextSheet(text: $0.text) }
            .sheet(item: $keeping) { PromptForm(library: connection.library, start: $0) }
    }

    @ViewBuilder
    private var content: some View {
        switch event.data {
        case let .tool(_, name, detail, _, _, route):
            if let r = ConductorReceipt.of(name),
               let said = ConductorReceipt.said(tool: name, route: route, detail: detail, chats: connection.chats,
                                                workspaceId: connection.chats.first { $0.id == event.chatId }?.workspaceId ?? "") {
                let target = ConductorReceipt.target(route: route, chats: connection.chats,
                                                     workspaceId: connection.chats.first { $0.id == event.chatId }?.workspaceId ?? "")
                ReceiptCard(look: r, head: said.head, target: target, preview: target == nil ? "" : detail, fallback: said.tail)
            }
        case let .user(messageId, text, images, from, replyTo):
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 6) {
                    // The quote sits above the message that answers it, the way
                    // every messaging app puts it.
                    if let replyTo { ReplyQuoteChip(quote: replyTo) }
                    // What you sent, above what you said about it — the order
                    // they were picked in, and the order the agent got them.
                    // The message's own id, not event.id — that is
                    // "chatId#seq", a synthetic identity for SwiftUI, and it
                    // matches nothing. Thumbnails are kept under the id the
                    // message was sent with and the Mac knows the same one, so
                    // passing event.id missed both the local cache and the
                    // Mac's copy, every time.
                    SentImagesRow(connection: connection, messageId: messageId, count: images.count)
                    if !text.isEmpty {
                        let (mainText, loopNote) = splitLoopNote(text)
                        if let loopNote {
                            LoopRoundBubble(text: mainText, note: loopNote)
                                .contextMenu {
                                    Button { UIPasteboard.general.string = mainText } label: {
                                        Label("Copy", systemImage: "doc.on.doc")
                                    }
                                    Button { selecting = SelectedText(text: mainText) } label: {
                                        Label("Select Text", systemImage: "selection.pin.in.out")
                                    }
                                    Button { reply(ReplyQuote(role: .user, text: mainText)) } label: {
                                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                                    }
                                    MessageMenuEntries(connection: connection, event: event, text: text)
                                }
                                .swipeToReply { reply(ReplyQuote(role: .user, text: mainText)) }
                        } else if !mainText.isEmpty, from == .conductor {
                            // The Conductor's brief or follow-up to this agent: a quiet bubble with its
                            // name on it, never the person's dark one (as the Mac draws it).
                            ConductorSentBubble(text: mainText)
                                .contextMenu {
                                    Button { UIPasteboard.general.string = mainText } label: {
                                        Label("Copy", systemImage: "doc.on.doc")
                                    }
                                    Button { selecting = SelectedText(text: mainText) } label: {
                                        Label("Select Text", systemImage: "selection.pin.in.out")
                                    }
                                    Button { reply(ReplyQuote(role: .user, text: text)) } label: {
                                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                                    }
                                    MessageMenuEntries(connection: connection, event: event, text: text)
                                }
                                .swipeToReply { reply(ReplyQuote(role: .user, text: text)) }
                        } else if !mainText.isEmpty {
                            // An agent named the way a card dropped into the Conductor's box writes it
                            // ("agent WD-516 (#251) \"title\"") reads as a chip, as on the Mac.
                            Group {
                                if AgentChips.hasRefs(mainText) {
                                    Text(AgentChips.attributed(mainText, chipBackground: Color.white.opacity(0.22)))
                                        .accessibilityIdentifier("sent-agent-chip")
                                } else {
                                    Text(mainText)
                                }
                            }
                                .superFont(15.5)
                                .foregroundStyle(Theme.accentFg)
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
                                .contextMenu {
                                    // Copy first: it is what a long press on a
                                    // message is for, and the menu takes the
                                    // press that text selection would have had.
                                    Button { UIPasteboard.general.string = mainText } label: {
                                        Label("Copy", systemImage: "doc.on.doc")
                                    }
                                    Button { selecting = SelectedText(text: mainText) } label: {
                                        Label("Select Text", systemImage: "selection.pin.in.out")
                                    }
                                    Button { reply(ReplyQuote(role: .user, text: text)) } label: {
                                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                                    }
                                    MessageMenuEntries(connection: connection, event: event, text: text)
                                    saveAsPrompt(mainText)
                                }
                                .swipeToReply { reply(ReplyQuote(role: .user, text: text)) }
                        }
                    }
                    if from == .ios {
                        Text(MessageOrigin.label(forMessage: messageId))
                            .superFont(11).foregroundStyle(Theme.textTertiary)
                    }
                    if showTime {
                        Text(messageTimeLabel(timestamp))
                            .superFont(10).foregroundStyle(Theme.textTertiary)
                    }
                }
            }
        case let .assistant(id, text):
            // A reply that opens by quoting one of your messages is an answer
            // to that message: the quote goes in a chip above it, as a
            // messaging app shows a reply. What you have said is only looked
            // up for a reply that opens with a quote at all, so an ordinary
            // one does not come to depend on the whole transcript.
            let answering = text.drop(while: { $0 == " " || $0 == "\n" }).hasPrefix(">")
                ? AgentReply.replyingTo(text, userTexts: userTexts)
                : nil
            let parts = AskBlock.split(answering?.rest ?? text)
            let body = AskBlock.prose(parts)
            VStack(alignment: .leading, spacing: 8) {
                if let answering {
                    ReplyQuoteChip(quote: ReplyQuote(role: .user, text: answering.quote))
                        .accessibilityIdentifier("answering-quote")
                }
                if !body.isEmpty {
                    AssistantBubble(text: body, streaming: false)
                        .environment(\.markdownImageLoader, imageLoader)
                        .environment(\.markdownPdfConnection, connection)
                        .environment(\.markdownPdfChatId, event.chatId)
                        .contextMenu {
                            Button { UIPasteboard.general.string = body } label: {
                                Label("Copy", systemImage: "doc.on.doc")
                            }
                            Button { reply(ReplyQuote(role: .assistant, text: body)) } label: {
                                Label("Reply", systemImage: "arrowshape.turn.up.left")
                            }
                            MessageMenuEntries(connection: connection, event: event, text: text)
                        }
                        .swipeToReply { reply(ReplyQuote(role: .assistant, text: body)) }
                    if showTime {
                        Text(messageTimeLabel(timestamp))
                            .superFont(10).foregroundStyle(Theme.textTertiary)
                    }
                }
                AskParts(parts: parts, answered: answered[id] ?? [:], notes: notes[id] ?? [:], said: said[id] ?? [:],
                         holds: holds, askedAt: event.ts,
                         retry: { connection.retryAsk(chatId: event.chatId, choices: $0) }) { choices, picked in
                    // With what it answers, should it turn out to be
                    // answered late: the question, else what was said.
                    choose(ChoicePick(picked: picked, messageId: id,
                                      question: choices.question.isEmpty ? body : choices.question,
                                      choices: choices, at: event.ts))
                }
            }
        case let .file(_, path, name, workspaceId, size, mediaType):
            FileHandoffCard(connection: connection, path: path, name: name, workspaceId: workspaceId,
                            chatId: event.chatId, size: size, mediaType: mediaType)
        case let .notice(text):
            Text(text).superFont(12.5).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
        case let .secureAsk(ask, _):
            SecureAskCard(ask: ask, states: approvals, seq: event.seq,
                          answer: { try await connection.answerSecure(ask, approve: $0) },
                          again: { try await connection.askAgain(id: ask.id) })
        case let .approval(id, toolName, preview, kind, expiresAt, line, risk, why):
            ApprovalCard(id: id, toolName: toolName, preview: preview, kind: kind, line: line, risk: risk, why: why,
                         expiresAt: expiresAt, pending: approvals.waits(id, event.seq), end: approvals.end(id, event.seq),
                         seq: event.seq, newest: approvals.isNewest(id, event.seq),
                         answer: { id, approve, turn in
                             // Face ID took its time, and another request has the id by now: that one was not read.
                             guard connection.isStillAsked(event) else { return }
                             answer(id, approve, turn)
                         },
                         again: { try await connection.askAgain(id: id) },
                         verify: {
                             // Letting an agent use the Mac's mouse and keyboard: Face ID
                             // (or the passcode) first, so a phone left unlocked is not enough.
                             let r = await FaceID.confirm(connection: connection, reason: "Let Claude use your Mac")
                             guard case .ok = r else { return false }
                             connection.noteFaceIdChecked(id)
                             return true
                         })
        // The card itself says that it ran out, and has the way back.
        case .approvalEnd(_, .expired, _, _): EmptyView()
        case let .approvalEnd(_, outcome, by, _):
            Text("\(outcome == .approved ? "Allowed" : "Denied") · \(by == .ios ? "from \(thisDevice)" : "on the Mac")")
                .superFont(11).foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
        default:
            EmptyView()
        }
    }
}

struct AssistantBubble: View {
    let text: String
    let streaming: Bool
    /// The reply is being written: new words fade in rather than appear.
    var arriving = false
    /// A reply longer than this is laid out only as far as `foldAt`, with a button for the
    /// rest. Every freeze report from the phone with a single reply of 10 000+ characters
    /// (up to 8 s, once killed by iOS) was in a chat with one; the ones without were about 1 s.
    static let foldAbove = 5_000
    static let foldAt = 3_500
    /// The fade repaints the whole paragraph for every new word, on the main thread. Past this many characters that
    /// kept the thread full while a reply was written, and an agent card held to be dragged did not lift (2026-12-22):
    /// from there the words come in at the same pace without the fade.
    static let fadeUpTo = 400
    @State private var showAll = false

    private var fades: Bool {
        guard arriving else { return false }
        let tail = text.suffix(Self.fadeUpTo + 1)
        return tail.count <= Self.fadeUpTo || tail.contains("\n")
    }

    /// The text up to a paragraph break near `foldAt`, when it is long and folded.
    private var shown: (text: String, hidden: Int) {
        guard !showAll, !streaming, text.count > Self.foldAbove else { return (text, 0) }
        let head = String(text.prefix(Self.foldAt))
        let cut = head.range(of: "\n\n", options: .backwards)?.lowerBound ?? head.endIndex
        let kept = String(head[..<cut])
        return (kept, text.count - kept.count)
    }

    var body: some View {
        let view = shown
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                MarkdownView(text: view.text)
                    .superFont(15.5)
                    .foregroundStyle(Theme.textPrimary)
                    // Text being written changes layout with every word: no animation reaches it. As one group, so
                    // it still travels with its bubble when a step opened above moves both.
                    .contentTransition(.identity)
                    .transaction { if streaming { $0.animation = nil } }
                    .geometryGroup()
                if view.hidden > 0 {
                    Button { showAll = true } label: {
                        Text("Show the rest · \(view.hidden.formatted()) more characters")
                            .superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain).padding(.top, 8)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.assistantBubble, in: RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if streaming { StreamingDot().padding(9) }
            }
            Spacer(minLength: 28)
        }
    }
}

/// A stable streaming mark. No display clock or animation transaction reaches the transcript.
struct StreamingDot: View {
    var body: some View {
        Circle().fill(Theme.textSecondary).frame(width: 6, height: 6)
            .opacity(0.7)
            .transaction { $0.animation = nil }
            .accessibilityHidden(true)
    }
}

/// An option picked from an agent's question, with the question it was picked from.
struct ChoicePick {
    let picked: [String]
    /// The id of the agent's message that asked.
    let messageId: String
    let question: String
    /// The question itself and when it was asked (the event's ts): the Mac claims it before the
    /// answer goes, so a copy answered elsewhere never sends a second one (AskLink).
    let choices: AskChoices
    var at: Double? = nil
}

/// A reply's ask blocks, under its words: each question with its options, a quiet line for one
/// still being written or one that does not read. Never the block's JSON.
struct AskParts: View {
    let parts: [AskBlock.Part]
    /// Block index → the labels already picked.
    var answered: [Int: Set<String>] = [:]
    var notes: [Int: String] = [:]
    /// Of `answered`, what the conversation itself says.
    var said: [Int: Set<String>] = [:]
    var holds = AskHolds()
    var askedAt: Double? = nil
    var retry: (AskChoices) -> Void = { _ in }
    let choose: (AskChoices, [String]) -> Void
    @Environment(\.answerRest) private var rest

    /// The same words at the same spot are the same question, being written or finished.
    private static func key(_ i: Int, _ c: AskChoices) -> String { "ask \(i) \(c.question) \(c.options.count)" }

    var body: some View {
        let asks = AskBlock.asks(parts)
        ForEach(Array(asks.enumerated()), id: \.offset) { i, part in
            switch part {
            case let .ask(c):
                ChoicesView(choices: c, shown: AskShown(said: said[i], mac: answered[i], note: notes[i],
                                                        hold: holds.hold(c, askedAt: askedAt)),
                            retry: { if rest?.takesAnswer(Self.key(i, c)) != false { retry(c) } },
                            choose: {
                                guard rest?.takesAnswer(Self.key(i, c)) != false else { return }
                                #if DEBUG
                                if TapWatch.arrive != nil { return TapWatch.shared.answered(c.question, key: Self.key(i, c)) }
                                #endif
                                choose(c, $0)
                            })
                    .modifier(AnswerPlace(rest: rest, key: Self.key(i, c), request: "ask"))
                    #if DEBUG
                    .background { if TapWatch.arrive != nil { TapWatch.Mark(id: c.question) } }
                    #endif
            case .pending:
                AskPlaceholder(text: "Writing a question…")
            case .unreadable:
                AskPlaceholder(text: "A question that could not be read. Answer in the chat.")
            case .text:
                EmptyView()
            }
        }
    }
}

/// Where a question will be once it has been written (or the note that it could not be read).
struct AskPlaceholder: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.bullet.circle").foregroundStyle(Theme.textTertiary)
            Text(text).superFont(13).foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask-placeholder")
    }
}

/// The desktop's ```ask block: a question with tappable options. One tap answers a single-choice
/// question; several are ticked and sent together. Once answered, the pick stays marked, the rest
/// dim, and nothing more can be sent from it.
struct ChoicesView: View {
    let choices: MarkdownParser.Choices
    /// Where it stands: open, picked (and whether that has arrived), or not sent. Held outside this
    /// view, which may be built again at any moment.
    var shown = AskShown()
    /// "Try again" after an answer that was not sent.
    var retry: () -> Void = {}
    let choose: ([String]) -> Void
    /// "Not now": put the question aside without answering. Nothing is sent and the agent keeps
    /// asking; nil where the question cannot be put aside (inside the chat's own history).
    var dismiss: (() -> Void)? = nil
    /// The Conductor's small card: a description is one line, cleanly cut, and the rows are tighter.
    var compact = false
    /// Each option's own picture, by its place (nil: none). It stands over the button and answers nothing.
    var media: ((Int) -> AskOptionPicture)? = nil
    /// They are phone screens or sheets: two fit beside each other on a phone.
    var tallMedia = false
    /// The agent's own summary of a technical question (`Ask.plainWords`): it stands first, the question right under it.
    var plain: String? = nil
    /// What is ticked and not sent, kept by who shows this: a card that goes and comes back has it still. nil: kept here.
    var kept: Binding<Set<String>>? = nil
    @State private var here: Set<String> = []
    private var picked: Set<String> {
        get { kept?.wrappedValue ?? here }
        nonmutating set { if let kept { kept.wrappedValue = newValue } else { here = newValue } }
    }
    @Environment(\.highlightRequest) private var highlight

    private var done: Set<String>? { shown.done }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let plain, !choices.question.isEmpty {
                PlainQuestion(plain: plain, question: choices.question)
            } else if !choices.question.isEmpty {
                Text(choices.question).superFont(14, weight: .medium).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if media != nil {
                let n = choices.options.count
                ViewThatFits(in: .horizontal) {
                    if n <= 4 { withPictures(columns: n) }
                    if n > 2 { withPictures(columns: 2) }
                    withPictures(columns: 1)
                }
            } else {
                ForEach(choices.options, id: \.label) { opt in option(opt) }
            }
            if choices.multiple && done == nil {
                // The one thing left to do once the boxes are ticked, so it
                // looks like it: as plain text under the options it read as a
                // caption and was missed.
                Button { send(choices.options.map(\.label).filter(picked.contains)) } label: {
                    Text(picked.isEmpty ? "Pick one or more" : "Send \(picked.count) choice\(picked.count == 1 ? "" : "s")")
                        .superFont(15, weight: .semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg)
                .disabled(picked.isEmpty)
                .padding(.top, 2)
                .accessibilityIdentifier("ask-send")
            }
            if let f = shown.failure {
                VStack(alignment: .leading, spacing: 4) {
                    Label("“\(f.answer)” was not sent: \(f.why).", systemImage: "exclamationmark.triangle")
                        .superFont(12.5, weight: .medium).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ask-failed")
                    Button { Haptics.tap(); retry() } label: {
                        Text("Try again").superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                            .frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Sends the same answer again")
                    .accessibilityIdentifier("ask-retry")
                }
            }
            if done == nil, let dismiss {
                Button { Haptics.tap(); dismiss() } label: {
                    Text("Not now").superFont(14, weight: .medium).foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Hides this question. Nothing is sent; the agent keeps waiting and you can answer it later from the agent.")
                .accessibilityIdentifier("ask-dismiss")
            }
            if shown.failure == nil, let done {
                Label(shown.note ?? (done.isEmpty ? "Answered" : "Sent"), systemImage: onItsWay ? "clock" : "checkmark")
                    .superFont(11.5, weight: .medium).foregroundStyle(Theme.textTertiary)
                    .accessibilityIdentifier("ask-answered")
            }
        }
        .padding(.leading, 4)
        .modifier(RequestGlow(on: highlight && done == nil))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask-block")
    }

    /// The options under their pictures, as many beside each other as can still be judged.
    private func withPictures(columns: Int) -> some View {
        let all = Array(choices.options.enumerated()), least: CGFloat = columns == 1 ? 0 : tallMedia ? 140 : 220
        return Grid(alignment: .top, horizontalSpacing: 10, verticalSpacing: 12) {
            ForEach(Array(stride(from: 0, to: all.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(all[start..<min(start + columns, all.count)], id: \.element.label) { i, opt in
                        VStack(spacing: 6) {
                            media?(i)
                            option(opt)
                        }
                        .frame(minWidth: least, idealWidth: least, maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func send(_ labels: [String]) {
        guard done == nil, !labels.isEmpty else { return }
        choose(labels)
    }
    private var onItsWay: Bool { shown.onItsWay }

    private func option(_ opt: AskChoices.Option) -> some View {
        let isDone = done != nil
        let chosen = done?.contains(opt.label) == true
        let ticked = picked.contains(opt.label)
        let icon = chosen ? "checkmark.circle.fill"
            : choices.multiple ? (ticked ? "checkmark.square.fill" : "square") : "arrow.right"
        return Button {
            guard !isDone else { return }
            Haptics.tap()
            if choices.multiple {
                if ticked { picked.remove(opt.label) } else { picked.insert(opt.label) }
            } else {
                send([opt.label])
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(opt.label).superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let h = opt.hint, !h.isEmpty {
                        Text(h).superFont(12).foregroundStyle(Theme.textSecondary)
                            .lineLimit(compact ? 1 : nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if !isDone || chosen {
                    Image(systemName: icon)
                        .foregroundStyle(chosen || ticked ? Theme.accent : Theme.textTertiary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, compact ? 7 : 10)
            .frame(minHeight: compact ? 40 : 44)
            .background(chosen ? Theme.accent.opacity(0.10) : Theme.card,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(chosen ? Theme.accent.opacity(0.6) : Theme.borderStrong))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(isDone && !chosen ? 0.45 : 1)
        .allowsHitTesting(!isDone)
        .accessibilityLabel(opt.hint.map { "\(opt.label), \($0)" } ?? opt.label)
        .accessibilityAddTraits(chosen || ticked ? .isSelected : [])
        .accessibilityHint(isDone ? (chosen ? "Your answer" : "Not chosen")
                           : choices.multiple ? "Ticks this option" : "Sends this answer")
        .accessibilityIdentifier("ask-option")
    }
}

struct ApprovalCard: View {
    let id: String
    let toolName: String
    let preview: String
    /// "handoff": the agent is stuck on something only a person can do (a
    /// captcha, a login) and waits for Done — not a yes/no on an action.
    var kind: String = "guardrail"
    /// The Mac's plain sentence ("Wants to run: git status") and why it needs care ("force push").
    var line: String? = nil
    var risk: String? = nil
    /// The Mac's own reason to ask here; it takes such a yes for this one alone.
    var why: String? = nil
    var expiresAt: Double = 0
    /// Not answered yet, as far as the conversation says.
    let pending: Bool
    var end: ApprovalStates.End? = nil
    /// Its place in the chat. A stable Mac gives an id again after each start (ApprovalStates): the half second that
    /// a new card takes no tap is this request's, and an older card's place is its own.
    var seq = 0
    var newest = true
    /// Id, yes or no, and whether the yes is for the rest of the turn.
    let answer: (String, Bool, Bool) -> Void
    var again: () async throws -> Void = {}
    /// Face ID before a yes that needs it (`isMacOnly`); true when it passed.
    var verify: () async -> Bool = { true }

    @Environment(\.highlightRequest) private var highlight
    @Environment(\.answerRest) private var rest

    /// Not while the card only just came, or moved, under the finger.
    private func decide(_ approve: Bool, turn: Bool = false) {
        if rest?.takesAnswer(id) != false { answer(id, approve, turn) }
    }

    var body: some View {
        Group { if kind == "handoff" { handoff } else { approval } }
            .modifier(AnswerPlace(rest: rest, key: newest ? id : "\(id)@\(seq)", request: waiting ? "\(id)@\(seq)" : nil))
            #if DEBUG
            .background { if TapWatch.arrive != nil { TapWatch.Mark(id: id) } }
            #endif
            .modifier(RequestGlow(on: highlight && waiting))
            .modifier(RequestClock(until: expiresAt > 0 ? Date(timeIntervalSince1970: expiresAt / 1000) : .distantFuture, over: $over))
    }

    @State private var over = false
    private var waiting: Bool { pending && !over }
    private var expired: Bool { end?.outcome == .expired || (pending && over) }

    /// "Allow for this turn" answers the check on what a page may have planted, and only that: the one
    /// place where the Mac's agent cards have it, and never for the Mac itself, a key or a login.
    nonisolated static func offersTurn(kind: String, toolName: String, why: String? = nil) -> Bool {
        kind == "guardrail" && why == nil && !isMacOnly(toolName)
            && !["run_with_key", "sign_in", "ask_for_key"].contains { toolName.hasSuffix("__\($0)") }
    }

    private var overLine: some View {
        ExpiredLine(again: end?.again == true ? again : nil, withdrawn: end?.withdrawn == true)
    }

    private var handoff: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("The agent needs you", systemImage: "hand.raised")
                .superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
            Text(preview).superFont(14).foregroundStyle(Theme.textPrimary)
            if waiting {
                AnswerRow {
                    Button { decide(false) } label: { Text("Skip").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                } yes: {
                    Button { decide(true) } label: { Text("Done").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg)
                }
            } else if expired {
                overLine
            }
        }
        .padding(12)
        .background(Theme.needsYou.opacity(waiting ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.needsYou.opacity(waiting ? 0.5 : 0.15)))
    }

    private var allowButton: some View {
        Button {
            guard rest?.takesAnswer(id) != false else { return }
            Task {
                if Self.isMacOnly(toolName) { guard await verify() else { return } }
                answer(id, true, false)
            }
        } label: {
            Label("Allow", systemImage: Self.isMacOnly(toolName) ? "faceid" : "checkmark")
                .labelStyle(.titleOnly).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg)
    }

    private var denyButton: some View {
        Button { decide(false) } label: { Text("Deny").frame(maxWidth: .infinity) }
            .buttonStyle(.bordered).tint(Theme.danger)
    }

    private var turnButton: some View {
        Button { decide(true, turn: true) } label: {
            Text("Allow for this turn").superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                .lineLimit(1).padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Allows this and anything else the check would stop until the agent's turn ends")
        .accessibilityIdentifier("approval-turn")
    }

    private var approval: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "hand.raised")
                .superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("approval-line")
            if let risk, !risk.isEmpty {
                CarefulTag(risk: risk)
            }
            if let why, !why.isEmpty {
                Text(why).superFont(13).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("approval-why")
            }
            CommandBox(text: preview)
            if waiting {
                // Allow on the right, here as on the Mac.
                if Self.offersTurn(kind: kind, toolName: toolName, why: why) {
                    AnswerRow { denyButton } wider: { turnButton } yes: { allowButton }
                } else {
                    AnswerRow { denyButton } yes: { allowButton }
                }
                // Control of the Mac's mouse and keyboard: this phone's Face ID
                // comes first, and ⌥Esc at the Mac stops it at any time.
                if Self.isMacOnly(toolName) {
                    Text("Face ID first. ⌥Esc on your Mac stops it at any time.")
                        .superFont(12).foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("approval-mac-only")
                }
            } else if expired {
                overLine
            }
        }
        .padding(12)
        .background(Theme.needsYou.opacity(waiting ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.needsYou.opacity(waiting ? 0.5 : 0.15)))
    }

    /// Requests the Mac will only take a yes for at the Mac itself: letting an
    /// agent work its mouse and keyboard.
    nonisolated static func isMacOnly(_ toolName: String) -> Bool {
        toolName == "mcp__cove-browser__computer_use"
    }

    private var title: String {
        guard let line, !line.isEmpty else { return waiting ? "Claude wants to \(verb)" : "Asked to \(verb)" }
        return waiting ? "Claude \(line.replacingOccurrences(of: "Wants to", with: "wants to", options: .anchored))"
            : line.replacingOccurrences(of: "Wants to", with: "Asked to", options: .anchored)
    }

    private var verb: String {
        switch toolName {
        case "mcp__cove-browser__computer_use": "use your Mac"
        case "Bash": "run a command"
        case "Write": "write a file"
        case "Edit", "MultiEdit", "NotebookEdit": "edit a file"
        default: "use \(toolName.replacingOccurrences(of: "mcp__cove-browser__", with: ""))"
        }
    }
}

/// A message we've sent that the Mac hasn't echoed yet: same bubble, with a
/// quiet status line under it instead of the origin.
struct OutgoingRow: View {
    let message: Outgoing
    let retry: () -> Void
    let discard: () -> Void
    /// An edit the Mac would not make: the same words as a message of their own.
    var asNew: () -> Void = {}

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 6) {
                // The quote too, so a reply looks the same in flight as it will
                // once the Mac echoes it back.
                if let replyTo = message.replyTo { ReplyQuoteChip(quote: replyTo) }
                // In flight, the pictures are still in hand — no need to go to
                // disk for them, and no wait before they appear.
                if !message.images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(message.images.enumerated()), id: \.offset) { _, im in
                            if let ui = UIImage(data: im.data) {
                                Image(uiImage: ui)
                                    .resizable().scaledToFill()
                                    .frame(width: 132, height: 132)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Theme.border, lineWidth: 1)
                                    }
                                    .opacity(failed ? 0.55 : 1)
                                    .accessibilityLabel("Sent photo")
                            }
                        }
                    }
                }
                if !message.text.isEmpty {
                    let (mainText, loopNote) = splitLoopNote(message.text)
                    if let loopNote {
                        LoopRoundBubble(text: mainText, note: loopNote)
                            .opacity(failed ? 0.55 : 1)
                    } else if !mainText.isEmpty {
                        Text(mainText)
                            .superFont(15.5)
                            .foregroundStyle(Theme.accentFg)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
                            .opacity(failed ? 0.55 : 1)
                    }
                }
                HStack(spacing: 8) {
                    switch message.status {
                    case .queued:
                        Label("Waiting for the Mac", systemImage: "clock")
                    case .sending:
                        Label("Sending", systemImage: "arrow.up.circle")
                    case .sent:
                        // The Mac has it; the bubble gives way to the conversation's own copy as it arrives.
                        Label("Delivered", systemImage: "checkmark")
                    case .failed(let why):
                        Text((message.unconfirmed ? "Not confirmed · " : "Not delivered · ") + why)
                            .lineLimit(3).multilineTextAlignment(.trailing)
                        Button("Retry", action: retry).foregroundStyle(Theme.textPrimary)
                        if message.edits != nil {
                            Button("Send as new", action: asNew).foregroundStyle(Theme.textPrimary)
                                .accessibilityIdentifier("edit-as-new")
                        }
                        Button("Discard", action: discard).foregroundStyle(Theme.textPrimary)
                    }
                }
                .superFont(11)
                .foregroundStyle(failed ? Theme.danger : Theme.textTertiary)
            }
        }
    }

    private var failed: Bool { if case .failed = message.status { return true }; return false }
}


/// A file the agent handed over, kept in the conversation so you can come back
/// to it. Tapping opens the same viewer the Files tab uses; a file outside any
/// project has nowhere to fetch from, so it says where it is instead.
///
/// Written plainly on purpose. The first version used a switch expression with
/// an optional pattern and a `where` clause, which builds here and does not on
/// Xcode Cloud's older toolchain — where it failed as two invented errors on
/// unrelated lines further up this file. Nothing here needs to be clever.
/// The connection, floating over the end of the conversation.
///
/// It used to be a band across the top of the chat: the same words, in the one
/// place you are always looking. A status belongs where you can see it and not
/// where you are reading — so it sits above the composer, over the last
/// message, small enough to ignore and close enough to act on.
/// What you are about to answer, above the composer.
///
/// The same quote the sent message will carry, shown before it goes so you can
/// see what you picked and change your mind. Dismissing it here is the only way
/// out other than sending.
struct ReplyBar: View {
    let quote: ReplyQuote
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .superFont(12).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.role == .user ? "Replying to you" : "Replying to the agent")
                    .superFont(11, weight: .semibold)
                    .foregroundStyle(Theme.accent)
                Text(quote.text.collapsingWhitespace)
                    .superFont(12.5)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: cancel) {
                Image(systemName: "xmark")
                    .superFont(12, weight: .semibold)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .accessibilityLabel("Cancel reply")
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
    }
}

/// The message a reply answers, drawn above it.
///
/// One line, clipped: it is a pointer back to something already on screen, not
/// a second copy of it. The bar down the leading edge is what makes it read as
/// a quote rather than as another message.
struct ReplyQuoteChip: View {
    let quote: ReplyQuote

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Theme.accent)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.role == .user ? "You" : "Agent")
                    .superFont(11, weight: .semibold)
                    .foregroundStyle(Theme.accent)
                Text(quote.text.collapsingWhitespace)
                    .superFont(12.5)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8).padding(.trailing, 10).padding(.vertical, 6)
        .frame(maxWidth: 280, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ConnectionFloat: View {
    let connection: Connection
    /// Shown only once a drop lasts: a reconnect that takes a second (the app
    /// coming back to the front, the Mac's link coming back) is not news, and
    /// a pill flashing up and away for it read as something being wrong.
    @State private var shown = false
    /// Connecting for longer than a reconnect takes: offer Retry beside the spinner.
    @State private var stuck = false

    var body: some View {
        HStack(spacing: 8) {
            if connection.state == .connecting {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(Theme.needsYou).frame(width: 7, height: 7)
            }
            Text(ConnectionPill.label(for: connection.state, everConnected: connection.everConnected))
                .superFont(12.5, weight: .medium)
                .foregroundStyle(Theme.textSecondary)
            if connection.state != .connecting || stuck {
                Button { connection.retryNow() } label: {
                    // A 44 pt target around the word, without making the pill itself any taller.
                    Text("Retry").padding(.vertical, 14).padding(.horizontal, 10).contentShape(Rectangle())
                }
                .superFont(12.5, weight: .semibold)
                .tint(Theme.textPrimary)
                .padding(.vertical, -14).padding(.horizontal, -10)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: Capsule())
        .overlay { Capsule().stroke(Theme.border, lineWidth: 1) }
        .shadow(color: .black.opacity(0.10), radius: 10, y: 3)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .animation(AppMotion.animation(.change), value: shown)
        .task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { shown = true }
        }
        .task(id: connection.state) {
            stuck = false
            guard connection.state == .connecting else { return }
            try? await Task.sleep(for: ConnectionPill.retryAfter)
            if !Task.isCancelled { stuck = true }
        }
    }
}

/// Pictures attached to something in the transcript — a message sent with
/// them, or a tool result that produced one (a screenshot, a Read on an
/// image file). Keyed generically by whatever id the wire event carries
/// (a message id or a toolId), since both are looked up the same way.
///
/// A sent message's own thumbnails are this phone's (see SentImages) — the
/// transcript event carries only how many there were, because the bytes went
/// to the agent rather than into the log. A tool result never has a local
/// copy at all. Either way, when there is no thumbnail to show, the Mac
/// keeps one beside the log for exactly this — ask for it rather than
/// showing "1 image" as grey text forever.
struct SentImagesRow: View {
    let connection: Connection
    let messageId: String
    let count: Int
    @State private var shots: [UIImage] = []
    /// Nothing could be found, here or on the Mac: only then is it the grey line of text.
    @State private var missing = false
    @Environment(\.chatGallery) private var gallery

    var body: some View {
        Group {
            if count > 0 {
                if missing {
                    Text("\(count) image\(count == 1 ? "" : "s")")
                        .superFont(11).foregroundStyle(Theme.textTertiary)
                } else {
                    // The grid has its final shape from the first frame: a square tile per picture
                    // (a plain tile until the picture is read and decoded). The row used to be one
                    // line of text and grew to 130-270 pt when the thumbnail arrived, which slid
                    // everything below it, and, above the reader, the reader's own page.
                    // A horizontal row of four 132pt thumbnails is wider than
                    // every phone. SwiftUI then widened the whole transcript
                    // to fit it, taking the composer and controls off-screen.
                    // One image keeps the generous preview; several become a
                    // two-column square grid capped by the proposed chat width.
                    let tiles = shots.isEmpty ? count : shots.count
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                       count: tiles == 1 ? 1 : 2),
                        spacing: 6
                    ) {
                        ForEach(0..<tiles, id: \.self) { i in
                            if i < shots.count {
                                Image(uiImage: shots[i])
                                    .resizable().scaledToFill()
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Theme.border, lineWidth: 1)
                                    }
                                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .accessibilityLabel("Sent photo")
                                    .onTapGesture {
                                        ImageViewer.present(shots, at: i, gallery: gallery,
                                                            sources: shots.indices.map { .sent(messageId: messageId, index: $0) })
                                    }
                                    .draggable(Image(uiImage: shots[i]))
                            } else {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.hover)
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Theme.border, lineWidth: 1)
                                    }
                            }
                        }
                    }
                    .frame(maxWidth: tiles == 1 ? 132 : 270)
                    .accessibilityLabel("\(count) image\(count == 1 ? "" : "s")")
                }
            }
        }
        .task(id: messageId) {
            guard count > 0, shots.isEmpty else { return }
            // Read and decoded off the main thread: a decode on it, in the frame the row scrolled
            // into, was a 400-600 ms stall with a few pictures in view.
            let id = messageId, n = count
            let found = await Task.detached(priority: .userInitiated) {
                SentImages.load(messageId: id, count: n).map { $0.preparingForDisplay() ?? $0 }
            }.value
            if !found.isEmpty { shots = found; return }
            // Nothing local: this message came from the Mac, or the cache was
            // reclaimed. The Mac keeps a thumbnail beside the log for exactly
            // this — ask for it rather than showing "1 image" as grey text.
            var fetched: [UIImage] = []
            for i in 0..<count {
                guard let data = await connection.cachedChatImage(messageId: messageId, index: i),
                      let image = UIImage(data: data) else { continue }
                fetched.append(await image.byPreparingForDisplay() ?? image)
            }
            if fetched.isEmpty { missing = true } else { shots = fetched }
        }
    }
}

struct FileHandoffCard: View {
    let connection: Connection
    let path: String
    let name: String
    let workspaceId: String?
    let chatId: String
    let size: Int?
    let mediaType: String?

    private var subtitle: String {
        guard let size else { return path }
        return FileHandoffCard.humanSize(size) + " · " + path
    }

    /// Plain arithmetic rather than ByteCountFormatter: this file imports
    /// SwiftUI, and leaning on Foundation through it is exactly the kind of
    /// thing that resolves on one toolchain and not another. Build 32 and 33
    /// failed on Xcode Cloud with invented errors elsewhere in this file, which
    /// is what the compiler does when it cannot resolve something here.
    static func humanSize(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) bytes" }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        // -1 because the first division is what gets us to KB: starting at 0
        // called 1,700 bytes "1.7 MB".
        var unit = -1
        while value >= 1000, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let rounded = (value * 10).rounded() / 10
        let whole = rounded == rounded.rounded()
        let number = whole ? "\(Int(rounded))" : "\(rounded)"
        return number + " " + units[unit]
    }

    private var icon: String {
        let type = mediaType ?? ""
        if type.hasPrefix("image/") { return "photo" }
        if type == "application/pdf" { return "doc.richtext" }
        if type == "application/zip" { return "shippingbox" }
        if type == "text/csv" { return "tablecells" }
        return "doc"
    }

    private var card: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .superFont(16)
                .foregroundStyle(Theme.accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .superFont(13.5, weight: .medium)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .superFont(11.5)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if workspaceId != nil {
                Image(systemName: "chevron.right")
                    .superFont(11, weight: .semibold)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    /// A picture is worth showing rather than naming. Older events carry no
    /// media type, so fall back on the extension.
    private var isImage: Bool {
        if let mediaType { return mediaType.hasPrefix("image/") }
        let ext = (path as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp"].contains(ext)
    }

    private var isPDF: Bool {
        mediaType == "application/pdf" || (path as NSString).pathExtension.lowercased() == "pdf"
    }

    @ViewBuilder
    var body: some View {
        if isPDF, workspaceId != nil {
            PDFCard(connection: connection, chatId: chatId, path: path, title: name)
        } else if isImage, let workspaceId {
            FileImagePreview(connection: connection, workspaceId: workspaceId, path: path,
                             chatId: chatId, name: name) { card }
        } else if let workspaceId {
            NavigationLink(value: FileRef(workspaceId: workspaceId, path: path, chatId: chatId)) {
                card
            }
            .buttonStyle(.hoverPlain)
        } else {
            card
        }
    }
}

/// The transcript is lazy: scrolling a picture off and back on would pull it
/// from the Mac again without this. Lives outside FileImagePreview because a
/// generic type cannot hold a static stored property.
@MainActor enum FileImageCache {
    static var images: [String: UIImage] = [:]
}

/// An image the agent handed over, shown in the transcript itself instead of
/// behind a card you have to tap. The Mac's files.read already shrinks it to a
/// phone-sized JPEG, so this is the same bytes the file viewer would pull.
/// Until it arrives — or if it never does — the plain card stands in.
private struct FileImagePreview<Fallback: View>: View {
    let connection: Connection
    let workspaceId: String
    let path: String
    let chatId: String
    let name: String
    @ViewBuilder let fallback: () -> Fallback
    @State private var image: UIImage?
    @Environment(\.chatGallery) private var gallery

    private var key: String { "\(workspaceId)|\(chatId)|\(path)" }

    var body: some View {
        Group {
            if let image {
                VStack(alignment: .leading, spacing: 4) {
                    // Its own shape, so the border is round the picture and not
                    // round an empty box beside it (see MarkdownImage.fitted).
                    let size = MarkdownImage.fitted(image.size, within: CGSize(width: 280, height: 360))
                    Image(uiImage: image)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Theme.border, lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onTapGesture {
                            ImageViewer.present([image], gallery: gallery,
                                                sources: [.file(workspaceId: workspaceId, path: path, chatId: chatId)])
                        }
                        .draggable(Image(uiImage: image))
                        .contextMenu {
                            NavigationLink(value: FileRef(workspaceId: workspaceId, path: path, chatId: chatId)) {
                                Label("Open file", systemImage: "doc")
                            }
                            Button { UIPasteboard.general.string = path } label: {
                                Label("Copy path", systemImage: "doc.on.doc")
                            }
                        }
                        .accessibilityLabel(name)
                    Text(name)
                        .superFont(11).foregroundStyle(Theme.textTertiary)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                NavigationLink(value: FileRef(workspaceId: workspaceId, path: path, chatId: chatId)) {
                    fallback()
                }
                .buttonStyle(.hoverPlain)
            }
        }
        .task(id: key) {
            if let hit = FileImageCache.images[key] { image = hit; return }
            guard let data = await connection.cachedFileImage(workspaceId: workspaceId, chatId: chatId, path: path),
                  let raw = UIImage(data: data) else { return }
            let ui = await raw.byPreparingForDisplay() ?? raw
            FileImageCache.images[key] = ui
            image = ui
        }
    }
}

// MARK: Swipe to reply

extension View {
    /// Drag a message to the right to answer it, the way Messages and WhatsApp
    /// do. The hold menu's Reply was the only way in, and nothing on screen
    /// said it was there.
    func swipeToReply(_ reply: @escaping () -> Void) -> some View {
        modifier(SwipeToReply(reply: reply))
    }
}

/// The message follows the finger a little way to the right; an arrow comes
/// in behind it, and letting go past the mark answers it.
struct SwipeToReply: ViewModifier {
    let reply: () -> Void
    @State private var offset: CGFloat = 0
    @State private var armed = false
    /// How far it has to go before letting go replies.
    static let trigger: CGFloat = 56

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .leading) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .superFont(13)
                    .foregroundStyle(armed ? Theme.accentFg : Theme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(armed ? Theme.accent : Theme.card, in: Circle())
                    .scaleEffect(armed ? 1 : 0.8)
                    .opacity(Double(min(1, offset / Self.trigger)))
                    .offset(x: offset - 38)
                    .accessibilityHidden(true)
            }
            .gesture(ReplyPan(
                changed: { x in
                    // Past the mark it slows, as if on a spring.
                    let t = Self.trigger
                    offset = x <= t ? x : t + (x - t) * 0.25
                    let now = x >= t
                    if now != armed {
                        armed = now
                        if now { Haptics.tap() }
                    }
                },
                ended: { x in
                    if x >= Self.trigger { reply() }
                    armed = false
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = 0 }
                }
            ))
            .accessibilityAction(named: "Reply", reply)
    }
}

/// A pan that only starts for a drag to the right that is mostly sideways, so
/// scrolling the conversation, the hold menu and Back's edge swipe are left
/// alone.
struct ReplyPan: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    var ended: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let x = max(0, g.translation(in: g.view).x)
        switch g.state {
        case .began, .changed: changed(x)
        case .ended: ended(x)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            guard v.x > 0, abs(v.x) > abs(v.y) * 1.5 else { return false }
            // Not from the left of the screen: that is Back. Judged by where the finger
            // LANDED (the pan only begins a little way into the drag, so its current spot was
            // already past the old 24 pt strip), with a strip wide enough for a thumb that
            // aims for the edge and lands a little inside it.
            if let window = pan.view?.window {
                let now = pan.location(in: window)
                let moved = pan.translation(in: window)
                if now.x - moved.x < 56 { return false }
            }
            return true
        }
    }
}


/// A routing receipt in Main, the Mac's way: ↳ Sent to [tile] Fix the header [#101], the message under it.
/// Tapping the agent opens the Agents list with its row pulsed.
struct ReceiptCard: View {
    let look: ConductorReceipt.Look
    let head: String
    let target: ConductorReceipt.Target?
    let preview: String
    let fallback: String
    @Environment(\.openAgent) private var openAgent
    @State private var openText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(look.mark).superFont(13, weight: .bold).foregroundStyle(look.green ? Color(red: 0.184, green: 0.706, blue: 0.478) : Theme.textSecondary)
                Text(head).superFont(13, weight: .semibold).foregroundStyle(look.green ? Color(red: 0.184, green: 0.706, blue: 0.478) : Theme.textPrimary)
                if let target {
                    Button {
                        Haptics.tap()
                        if let id = target.chatId { openAgent(id) }
                    } label: {
                        HStack(spacing: 6) {
                            AgentTile(topic: AgentTopic.of(title: target.title ?? "", icon: nil), size: 18)
                            if let title = target.title { Text(title).superFont(13, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1) }
                            if let n = target.number { Text("#\(n)").superFont(11, weight: .medium).foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 6).background(Theme.hover, in: Capsule()) }
                        }
                        .padding(.vertical, 2).padding(.horizontal, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this agent in the Agents list")
                } else if !fallback.isEmpty {
                    Text(fallback).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
            if !preview.isEmpty {
                Text(preview).superFont(12).foregroundStyle(Theme.textTertiary)
                    .lineLimit(openText ? nil : 1).padding(.leading, 20)
                    .onTapGesture { openText.toggle() }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conductor-receipt")
    }
}


/// What the Conductor sent an agent: the assistant's calm fill with a hairline, and a
/// small "◆ From the Conductor" over the words, so it never reads as something you typed.
struct ConductorSentBubble: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("◆").font(.system(size: 8)).accessibilityHidden(true)
                Text("FROM THE CONDUCTOR").superFont(10.5, weight: .semibold).tracking(0.4)
            }
            .foregroundStyle(Theme.textTertiary)
            Group {
                if AgentChips.hasRefs(text) {
                    Text(AgentChips.attributed(text, chipBackground: Theme.border))
                } else {
                    Text(text)
                }
            }
            .superFont(15.5)
            .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Theme.assistantBubble, in: RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("From the Conductor: \(text)")
        .accessibilityIdentifier("from-conductor-bubble")
    }
}
