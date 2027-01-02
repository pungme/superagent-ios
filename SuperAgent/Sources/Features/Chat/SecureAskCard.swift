import SwiftUI

/// A command on a card a person decides from: never cut without saying so, and all of it one tap away.
struct CommandBox: View {
    let text: String
    @State var open = false
    /// For a card whose yes waits for it: true once the last line was on screen (at once when all of it is).
    var seen: Binding<Bool>? = nil
    /// A phone's card until it is measured: a first guess far off made the chat scroll past the card's title.
    @State private var width: CGFloat = 340
    @State private var below = 0
    private static let lines = 6
    private static let boxed = 24

    /// Lines it takes at this width, counted rather than laid out: a script can be 20,000 characters.
    nonisolated static func lineCount(_ text: String, perLine: Int) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / max(1, perLine)) }
    }
    private var count: Int { Self.lineCount(text, perLine: max(10, Int((width - 16) / 7.4))) }

    var body: some View {
        let more = count > Self.lines
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if open, count > Self.boxed {
                    ScrollView { words }.frame(height: 360).scrollIndicators(.visible)
                        .scrollIndicatorsFlash(onAppear: true)
                        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height - $0.visibleRect.maxY } action: { _, left in
                            guard left.isFinite else { return }
                            below = left <= 2 ? 0 : max(1, Int((left / 15).rounded(.up)))
                            if below == 0 { seen?.wrappedValue = true }
                        }
                } else {
                    words.lineLimit(open || !more ? nil : Self.lines)
                }
            }
            .padding(8)
            if open, count > Self.boxed {
                Label(below > 0 ? "\(count) lines, about \(below) more below" : "\(count) lines, this is the end",
                      systemImage: below > 0 ? "arrow.down" : "checkmark")
                    .superFont(12.5, weight: .semibold).foregroundStyle(below > 0 ? Theme.needsYou : Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
                    .accessibilityIdentifier("command-below")
            }
            if more, seen == nil || count <= Self.boxed {
                Button { withAnimation(AppMotion.animation(.change)) { open.toggle() } } label: {
                    Label(open ? "Show less" : "Show all \(count) lines", systemImage: open ? "chevron.up" : "chevron.down")
                        .superFont(12.5, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
                .accessibilityIdentifier("command-show-all")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        // Short enough to stand there whole: nothing to scroll to.
        .onChange(of: count, initial: true) { if count <= Self.boxed { seen?.wrappedValue = true } }
    }

    private var words: some View {
        Text(text).superFont(12, design: .monospaced).foregroundStyle(Theme.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("command-text")
    }
}

/// How long a request still waits, and when it stopped: from the Mac's word, or this phone's clock when
/// the Mac went away without one.
struct RequestClock: ViewModifier {
    let until: Date
    @Binding var over: Bool
    func body(content: Content) -> some View {
        content.task(id: until) {
            let left = until.timeIntervalSinceNow
            // A new time (the card was shown again) starts it anew.
            if left > 0 { over = false; try? await Task.sleep(for: .seconds(left)) }
            if !Task.isCancelled { over = true }
        }
    }
}

/// "Nobody answered in time" on a card, with the way back when there is one.
struct ExpiredLine: View {
    let again: (() async throws -> Void)?
    /// It went away before its time, nobody let it run out.
    var withdrawn = false
    @State private var asking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(withdrawn ? "No longer needed. Nothing was allowed." : "Expired. Nothing was allowed.",
                  systemImage: withdrawn ? "xmark.circle" : "clock.badge.xmark")
                .superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("approval-expired")
            if let again, problem == nil {
                Button {
                    asking = true
                    Task {
                        do { try await again() } catch { problem = error.localizedDescription }
                        asking = false
                    }
                } label: { Text("Show again").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).disabled(asking)
                    .accessibilityIdentifier("approval-again")
            } else {
                Text(problem ?? (withdrawn ? "The agent stopped or moved on before anyone answered." : "Ask the agent to try again if you still want this."))
                    .superFont(12).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// Use of a kept key or a saved login: everything the Mac's own card shows, a yes after Face ID (Touch
/// ID, the passcode), for this once. There is no "always" here.
struct SecureAskCard: View {
    let ask: SecureAsk
    let states: ApprovalStates
    /// Its place in the chat, where an older card may carry the same id.
    var seq: Int? = nil
    /// Face ID, sign, send. Throws what to say.
    let answer: (Bool) async throws -> Void
    let again: () async throws -> Void

    @Environment(\.highlightRequest) private var highlight
    @Environment(\.answerRest) private var rest
    @State private var over = false
    /// The command was on screen to its last line.
    @State private var read = false
    @State private var busyHere = false
    @State private var problemHere: String?
    @Environment(\.answersUnderWay) private var underWay
    private var busy: Bool { underWay?.busy.contains(ask.id) ?? busyHere }
    private var problem: String? { underWay.map { $0.problems[ask.id] } ?? problemHere }

    private var end: ApprovalStates.End? { seq.map { states.end(ask.id, $0) } ?? states.ended[ask.id] }
    private var pending: Bool { end == nil && !over }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("\(ask.agent) \(ask.title.replacingOccurrences(of: "Wants to", with: pending ? "wants to" : "wanted to", options: .anchored))")
                    .superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: ask.what == "key" ? "key" : "person.badge.key").foregroundStyle(Theme.needsYou)
            }
            Text([ask.project, ask.chat].filter { !$0.isEmpty }.joined(separator: " · "))
                .superFont(12).foregroundStyle(Theme.textSecondary)
            if !ask.says.isEmpty {
                Text("\(ask.agent) says: “\(ask.says)”").superFont(13).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Open from the start: this is what the yes is for.
            CommandBox(text: ask.command, open: true, seen: $read)
            if pending {
                Text(ask.note).superFont(12).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AnswerRow {
                    Button { send(false) } label: { Text("Don’t allow").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).tint(Theme.danger)
                        .accessibilityIdentifier("secure-deny")
                } yes: {
                    Button { send(true) } label: {
                        Label("Allow once", systemImage: check == "Touch ID" ? "touchid" : check == "Face ID" ? "faceid" : "lock")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.accentFg)
                    .disabled(!read)
                    .accessibilityIdentifier("secure-allow")
                }
                .disabled(busy)
                if !read {
                    Text("Scroll the command to its end to allow it.")
                        .superFont(12.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                        .accessibilityIdentifier("secure-read-first")
                }
                if let problem {
                    Text(problem).superFont(12.5, weight: .medium).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("secure-problem")
                }
                Text("\(check) first. Only this once. Waits until \(ask.expires.formatted(date: .omitted, time: .shortened)).")
                    .superFont(12).foregroundStyle(Theme.textSecondary)
            } else if end == nil || end?.outcome == .expired {
                ExpiredLine(again: end?.again == true ? again : nil,
                            withdrawn: end?.withdrawn == true)
            }
        }
        .padding(12)
        .background(Theme.needsYou.opacity(pending ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.needsYou.opacity(pending ? 0.5 : 0.15)))
        .modifier(RequestGlow(on: highlight && pending))
        .modifier(AnswerPlace(rest: rest, key: seq.map { states.isNewest(ask.id, $0) } == false ? "\(ask.id)@\(seq!)" : ask.id, request: pending ? "\(ask.id)@\(ask.expiresAt)" : nil))
        #if DEBUG
        .background { if TapWatch.arrive != nil { TapWatch.Mark(id: ask.id) } }
        #endif
        .modifier(RequestClock(until: ask.expires, over: $over))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("secure-ask")
    }

    private var check: String { ApprovalKey.check }

    private func send(_ approve: Bool) {
        // Not while the card only just came, or moved, under the finger. Face ID and the rest follow as before.
        guard rest?.takesAnswer(ask.id) != false else { return }
        #if DEBUG
        if TapWatch.arrive != nil { return TapWatch.shared.answered(ask.id) }
        #endif
        guard !busy else { return }
        // Of this request, also when its card is gone by the time the answer is through.
        let id = ask.id, underWay = underWay
        func now(_ busy: Bool, _ problem: String?) {
            guard let underWay else { return (busyHere, problemHere) = (busy, problem) }
            if busy { underWay.busy.insert(id) } else { underWay.busy.remove(id) }
            underWay.problems[id] = problem
        }
        now(true, nil)
        Task {
            var problem: String?
            do { try await answer(approve); Haptics.success() }
            catch ApprovalKey.Problem.cancelled {}
            catch { problem = error.localizedDescription }
            now(false, problem)
        }
    }
}
