import SwiftUI

/// What the Mac last said of one Conductor, shared by the two columns that show it side by side: the agents list asks,
/// the chat's decision card reads along (one poll for both). Only views that read it are drawn again.
@MainActor @Observable
final class ConductorFeed {
    private(set) var workspaceId: String?
    private(set) var state: WireConductorState?
    /// When the Mac last answered, also with nothing new.
    @ObservationIgnored private(set) var heard = Date.distantPast
    /// The list beside is covered by another page and asks nothing: then the card asks instead.
    static let quiet: TimeInterval = 7

    func note(_ next: WireConductorState?, for workspace: String, at now: Date = .now) {
        heard = now
        if workspaceId != workspace { workspaceId = workspace }
        if state != next { state = next }
    }
    func state(for workspace: String) -> WireConductorState? { workspaceId == workspace ? state : nil }
    func isQuiet(for workspace: String, now: Date = .now) -> Bool {
        workspaceId != workspace || now.timeIntervalSince(heard) > Self.quiet
    }
}

extension EnvironmentValues {
    /// Set where the agents list stands beside the Conductor's chat.
    @Entry var conductorFeed: ConductorFeed? = nil
}

/// What waits for the person, right above the message box of the Conductor's chat, as on the Mac (DecisionCard.tsx):
/// how many, which agent, what it asks. Also with the agents list beside it (2027-01-01: "why i dont see the decision in
/// the main conductor here?"). It only leads to the sheet where it is answered (RequestSheet).
struct DecisionBar: View, Equatable {
    struct Line: Equatable {
        let count: Int
        let chatId: String
        let ref: String?
        let title: String
        let words: String
        let risk: String?

        /// nil: nothing waits, an older Mac (its own line stays on top of the chat), or only the Conductor's own
        /// question, which stands in this chat already.
        init?(_ state: WireConductorState?) {
            guard let state, state.oneByOne else { return nil }
            let open = Decision.open(state)
            guard let first = open.first(where: { !$0.main }) else { return nil }
            let s = first.session, question = s.ask?.choices?.question ?? ""
            count = open.count
            chatId = s.chatId
            ref = s.ref
            title = s.titleWithoutKey.isEmpty ? "Untitled" : s.titleWithoutKey
            words = s.approval?.words ?? (question.isEmpty ? "Needs your answer" : question)
            risk = s.approval?.risk.flatMap { $0.isEmpty ? nil : $0 }
        }

        var heading: String { count == 1 ? "Needs your decision" : "\(count) need your decision" }
        /// On one line there is no heading: how many wait goes before the words. nil for one.
        var slimCount: String? { count == 1 ? nil : "\(count) ·" }
        var button: String { count == 1 ? "Decide" : "One by one" }
        var spoken: String {
            [heading, [ref, title].compactMap { $0 }.joined(separator: " "), words, risk.map { "careful, \($0)" }].compactMap { $0 }.joined(separator: ". ")
        }
    }

    let connection: Connection
    let workspace: WireWorkspace
    let feed: ConductorFeed
    /// The agents list beside asks the Mac; this only steps in when it has gone quiet.
    let listBeside: Bool
    /// Little height (the keyboard up on a short screen): one line.
    let slim: Bool
    /// The message box stands alone under a page in full screen.
    let hidden: Bool
    @State private var answering: RequestToAnswer?
    @Environment(\.dynamicTypeSize) private var type

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.connection === b.connection && a.workspace == b.workspace && a.feed === b.feed
            && a.listBeside == b.listBeside && a.slim == b.slim && a.hidden == b.hidden
    }

    var body: some View {
        // The stack stays when the card goes: the sheet over it may still say "That's all".
        VStack(spacing: 0) {
            if !hidden, let line = Line(feed.state(for: workspace.id)) { card(line) }
        }
        .answersRequest($answering, on: connection) { Task { await ask() } }
        .task(id: "\(workspace.id)|\(listBeside)") {
            guard listBeside else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled, feed.isQuiet(for: workspace.id) { await ask() }
            }
        }
    }

    private func ask() async {
        let id = workspace.id
        guard let next = try? await connection.conductorState(workspaceId: id), !Task.isCancelled else { return }
        feed.note(next, for: id)
    }

    private func open(_ line: Line) {
        guard let state = feed.state(for: workspace.id) else { return }
        Haptics.tap()
        answering = RequestToAnswer(in: workspace, open: Decision.open(state), at: line.chatId)
    }

    private func card(_ line: Line) -> some View {
        // The largest text in a narrow column: heading and button side by side made the whole chat wider than its column,
        // cut off on both sides (2027-01-01, iPad upright). The button goes under the words, and the heading wraps.
        let tall = type.isAccessibilitySize && !slim
        return Button { open(line) } label: {
            (tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))) {
                if slim {
                    Circle().fill(CD.needsYou).frame(width: 7, height: 7)
                    // The words give way, the count never ("12" cut to "1…" would lie): it has its own text, and with larger
                    // text both stop growing where the message box does, or the button leaves them no room.
                    HStack(spacing: 4) {
                        if let n = line.slimCount { Text(n).superFont(13, weight: .semibold).fixedSize() }
                        Text(line.words).superFont(13, weight: .medium).lineLimit(1)
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .dynamicTypeSize(...(line.slimCount == nil ? DynamicTypeSize.accessibility5 : .accessibility1))
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(CD.needsYou).frame(width: 7, height: 7)
                            Text(line.heading).superFont(12, weight: .semibold).foregroundStyle(CD.needsYou)
                                .lineLimit(tall ? 2 : 1).fixedSize(horizontal: !tall, vertical: true)
                            if !tall { Text([line.ref, line.title].compactMap { $0 }.joined(separator: " "))
                                .superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1) }
                        }
                        Text(line.words).superFont(13.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        if let risk = line.risk { CarefulTag(risk: risk) }
                    }
                }
                if !tall { Spacer(minLength: 0) }
                Text(line.button).superFont(13, weight: .semibold).foregroundStyle(Theme.content).lineLimit(1).fixedSize()
                    .padding(.horizontal, 12).frame(minHeight: slim ? 28 : 32)
                    .background(Theme.textPrimary, in: Capsule())
            }
            .padding(.leading, 14).padding(.trailing, slim ? 8 : 10).padding(.vertical, slim ? 4 : 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            // Solid under the tint: the messages run on beneath the floating message box.
            .background(CD.needsYou.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .background(Theme.content, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(CD.needsYou.opacity(0.45)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, slim ? 2 : 4)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(line.spoken)
        .accessibilityHint("Shows what waits for you, one after another. Nothing is answered yet.")
        .accessibilityIdentifier("conductor-needs-line")
    }
}
