import PencilKit
import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The desktop composer, sized for a thumb: attachments above, the field with
/// a mic and a send button, and the Model / Mode pills underneath. Typing "/"
/// opens the commands the agent reported for this session.
struct Composer: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// In a split window the composer is the mini one (see `mini`): the
    /// pills fold into the agent's logo, as the Mac's composer does there.
    @Environment(\.compactComposer) private var compact
    /// The round icon buttons hold a glyph that grows with the text size;
    /// the well has to grow with it or the glyph spills over the circle. It
    /// stops growing at 46 pt, and the glyphs stop at .accessibility1, because
    /// past that the three wells eat the whole row and there is nowhere left to
    /// type — the message field and the transcript keep scaling without them.
    @ScaledMetric(relativeTo: .subheadline) private var wellMetric: CGFloat = 34
    private var well: CGFloat { min(wellMetric, 46) }

    /// The draft lives HERE, not in ChatView, and that is the whole point.
    /// When it lived on ChatView every keystroke re-evaluated the entire
    /// conversation — a non-lazy transcript of hundreds of turns re-diffed per
    /// character — so typing crawled in long chats. Owned by the composer, a
    /// keystroke invalidates only this small view; the transcript never sees it.
    @State private var draft: String = ""
    /// Where the cursor is, so Shift+Return can put its line break there.
    @State private var selection: TextSelection?
    /// Which conversation's draft this is, for load/save and to reload when the
    /// composer is reused across a chat switch.
    let chatID: String
    @Binding var attachments: [Attachment]
    @Binding var pickerItems: [PhotosPickerItem]
    /// Photos still being read from the library; each shows a spinner chip.
    var photosLoading = 0
    /// Files on their way to the agent — anything, not just pictures.
    @Binding var files: [PickedFile]
    /// Agents dropped on the Conductor's chat (AgentChips.Chip): chips above the field, sent as one
    /// `agent #N "title"` line each at the top of the message, as the Mac sends them.
    var agents: Binding<[AgentChips.Chip]> = .constant([])
    /// "Uploading … 42%" while a file is on its way to the Mac.
    var uploadStatus: String? = nil
    /// What the Mac's composer holds for this chat, and how to tell the Mac
    /// what this one does. See `DraftSync`.
    var remoteDraft: Connection.RemoteDraft? = nil
    var pushDraft: (String) async -> Bool = { _ in false }
    @State private var draftPush: Task<Void, Never>?
    let dictation: Dictation
    let connected: Bool
    let working: Bool
    let commands: [String]
    /// Live context and the window it lives in, when a turn has reported one.
    let context: (used: Int, window: Int)?
    @Binding var model: String
    @Binding var mode: String
    /// Codex reports the models available to this account when its session
    /// starts. Claude uses the curated list below.
    let sessionModels: [WireModelOption]
    /// The exact model the session is running ("claude-opus-5-5[1m]"), as the
    /// Mac reported it — so the picker can say "Opus 5.5", not just "Opus".
    var runningModel: String? = nil
    /// Which agent this conversation runs on, and how to move it. Codex exposes
    /// its account default here; permission modes are shared by both agents.
    let provider: String
    let onProvider: (String) -> Void
    /// The Mac's browsers and the one this conversation uses; nil (or a
    /// single entry) when there is nothing to choose between.
    /// This agent's accounts and the one the chat is on, with their usage.
    var accounts: [WireAccount] = []
    var currentAccount: String? = nil
    var onAccount: (String) -> Void = { _ in }
    var browserChoices: BrowserChoices? = nil
    var onBrowser: (String) -> Void = { _ in }
    /// The Conductor's Main only: its Answers (false Off, true Obvious), the Mac's pill beside Routing.
    /// nil everywhere else, and from a Mac too old to know it.
    var answers: Bool? = nil
    var onAnswers: (Bool) -> Void = { _ in }
    /// "Until done" for this chat, as the Mac last said; nil from a Mac that cannot be asked.
    var untilDone: WireUntilDone? = nil
    var onUntilDone: (Bool) -> Void = { _ in }
    /// The Mac's files for what follows an @; nil from a Mac that cannot be asked.
    var findFiles: ((String) async -> [String])? = nil
    /// The sent message being changed: its words are in the box, the draft waits beside it.
    var editing: EditTarget? = nil
    var onEditText: (String) -> Void = { _ in }
    /// The composer clears itself and hands the text up; ChatView does the rest
    /// (attachments, reply quote, delivery) and never touches the draft.
    let onSend: (String) -> Void
    /// A message that waited for its picture (`WaitingSends`): it brings its own attachments, and the box is not its.
    var onSendWaiting: (WaitingSends.Message) -> Void = { _ in }
    /// The quote above the box, which goes with the message it was there for.
    var reply: Binding<ReplyQuote?> = .constant(nil)
    let onStop: () -> Void
    /// "Send when it's done": held on the Mac, not here — see `Connection.queueSend`.
    /// ChatView owns the RPC call and the resulting list; this view only shows it.
    let heldSends: [HeldSend]
    let onQueue: (String) -> Void
    let onRetryQueue: (String) -> Void
    let onCancelQueue: (String) -> Void
    /// Save for later: this chat's prompts set aside, the same list as the
    /// Mac's composer. ChatView owns the RPCs; this view shows and asks.
    var saved: [WireSavedPrompt] = []
    /// Why a prompt set aside is not on the Mac yet; it stays in the list here meanwhile.
    var savedTrouble: String? = nil
    var onRetrySaved: () -> Void = {}
    var onSaveForLater: (String) -> Void = { _ in }
    var onRemoveSaved: (String) -> Void = { _ in }

    /// The Mac's prompt library; nil from a Mac without one, and then nothing of it shows.
    var library: PromptLibrary? = nil

    /// Owned by ChatView. The chat needs to know when the keyboard is up: it
    /// gives the docked page's room back to the transcript, pauses the mirror,
    /// and lets a tap on the transcript put the keyboard away. A private
    /// @FocusState here left all three dead, since nothing outside could see it.
    var focused: FocusState<Bool>.Binding

    /// Fallback only: the Mac sends Claude's real line-up (from its CLI) on the
    /// session event. Families, not versions, so this never goes stale.
    static let models: [WireModelOption] = [
        .init(id: "", label: "Default", hint: "Recommended · best for everyday, complex tasks"),
        .init(id: "opus[1m]", label: "Opus", hint: "1M context · everyday, complex tasks"),
        .init(id: "fable", label: "Fable", hint: "Most capable, for the hardest, longest tasks"),
        .init(id: "sonnet", label: "Sonnet", hint: "Efficient for routine tasks"),
        .init(id: "haiku", label: "Haiku", hint: "Fastest for quick answers")
    ]
    static let modes: [(id: String, label: String, hint: String)] = [
        ("bypassPermissions", "Full", "Runs commands and edits, like your terminal"),
        ("ask", "Ask", "Asks before commands and edits — you approve here"),
        ("acceptEdits", "Edits", "Applies file edits; some commands may be refused"),
        ("plan", "Plan", "Read-only — plans without changing anything")
    ]

    /// The pills (agent, account, model, mode…) are folded into the agent's
    /// logo at the start of the field, as on the Mac's narrow composer: one
    /// clean line until they are wanted. Remembered, so it stays as left.
    @AppStorage("composer.settingsOpen") private var settingsOpen = false

    /// The composer's own width, to fold into the mini layout when a column
    /// is too narrow for the pills, as the Mac's does (its container query).
    /// Whether the column is narrower than `miniWidth`. A yes/no, not the width:
    /// keeping the width itself rebuilt the composer on every point of every
    /// layout pass, and on a phone (build 182) that ran into an 8 s hang that
    /// iOS killed the app for.
    @State private var narrow = false
    /// A column narrower than `tightWidth` on any device (a folded iPhone Duo's outer screen beside its
    /// rail, an iPhone mini, a slim split): the box gets the row. Margins tighten, the pills fold into the
    /// logo's menu, the logo steps aside while there is text, and one round button is Stop or Send.
    /// A yes/no, as `narrow`: it flips only when the column crosses the line.
    @State private var tight = false
    static let tightWidth: CGFloat = 390
    /// A phone's column a little wider than that (an iPhone 17, an open Duo). While the agent works both Stop and
    /// Send stand beside the box, and with the bookmark in it the words had 137 pt: the row closes up as a tight one.
    @State private var snug = false
    static let snugWidth: CGFloat = 430
    private var closeRow: Bool { tight || (snug && showsStop && showsSend) }
    /// Narrower than this on an iPad (a Stage Manager window, a column beside
    /// a page) and the pills would wrap onto two lines. Below an 11-inch
    /// iPad's portrait chat column with the sidebar out (about 514 pt) and an
    /// iPad mini's (about 424 pt), so a full single chat keeps its layout.
    static let miniWidth: CGFloat = 400
    /// The mini composer: one row (+, the box with the agent's logo, send),
    /// every setting in the logo's menu. In a split window always; elsewhere
    /// on an iPad when the column is narrow. A phone keeps its own layout.
    private var mini: Bool {
        compact || (sizeClass == .regular && narrow) || tight
    }
    /// Six of the largest lines pushed Send under the keyboard on a folded iPhone Duo.
    private var mostLines: Int { typeSize.isAccessibilitySize ? 3 : 6 }
    /// What the box measures its height on: the draft, or the placeholder; a last empty line counts.
    private var measuredDraft: String {
        draft.isEmpty ? "Message" : (draft.hasSuffix("\n") ? draft + " " : draft)
    }
    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Tight: the logo (and its usage ring) gives its room to the words once there are some, and comes
    /// back when the box is empty again. Never while a setting menu could be mid-use: only on text.
    private var showsLogo: Bool { !(tight && hasText) }
    /// Tight: Stop while the agent works and there is nothing to send; Send otherwise. Elsewhere both.
    private var showsStop: Bool { working && !(tight && canSend) }
    private var showsSend: Bool { !(tight && showsStop) }

    /// The agent's logo in the box, with the usage limit as a ring round it.
    private func logoMark(highlighted: Bool) -> some View {
        ZStack {
            // How much of the account's usage limit is used, as a
            // ring round the logo; it reddens as it fills.
            if let ring = limitFraction {
                Circle().stroke(Theme.textTertiary.opacity(0.25), lineWidth: 2)
                Circle().trim(from: 0, to: max(0.02, ring))
                    .stroke(memoryColour(ring), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            ProviderMark(provider: provider, size: 17)
        }
        .frame(width: well - 6, height: well - 6)
        .frame(width: well, height: well)
        .background(highlighted ? Theme.accentSoft : .clear, in: Circle())
        .contentShape(Circle())
    }

    /// Whether the clipboard holds a picture, for the Paste Image item. Read
    /// from `UIPasteboard.general` it is a round trip to the pasteboard daemon
    /// (and with Universal Clipboard, to the Mac): it was made on every
    /// evaluation of this body, eleven times in one app-switcher snapshot.
    /// Asked when the composer appears, when the clipboard changes and when the
    /// app comes back, not while drawing.
    @State private var pasteboardHasImages = false
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var showSketch = false
    /// Nothing the recogniser says after a send belongs in the emptied composer;
    /// a recogniser revises its final result after you stop it, and that
    /// revision used to type the sent message straight back in.
    @State private var dictationSpent = false
    /// What was in the box when dictation started: the words go after it, not over it.
    @State private var dictationBase = ""

    /// The inline "send now / send when it finishes" menu, opened by a long-press.
    @State private var sendMenu = false
    /// Set by the long-press so the tap SwiftUI fires afterwards is swallowed.
    @State private var didLongPress = false

    /// What was in the box when an edit began: back in it when that is sent or dropped.
    @State private var beforeEdit = ""
    /// The @ being written, and the files found for it.
    @State private var asked: MentionRules.Asked?
    @State private var found: [String] = []

    /// An edit carries words only.
    private var editBlocked: Bool { editing != nil && (!attachments.isEmpty || !files.isEmpty || !agents.wrappedValue.isEmpty || photosLoading + waiting.inBox.count > 0) }

    private func noteMention() {
        let next = findFiles == nil || !focused.wrappedValue ? nil
            : MentionRules.asked(in: draft, caret: ReturnKey.offsets(of: selection, in: draft)?.upperBound)
        if next != asked { asked = next }
        if next == nil, !found.isEmpty { found = [] }
    }

    private func putMention(_ path: String) {
        guard let asked else { return }
        let put = MentionRules.put(path, for: asked, in: draft)
        draft = put.text
        selection = TextSelection(insertionPoint: put.text.index(put.text.startIndex, offsetBy: put.caret))
        found = []
        self.asked = nil
        Haptics.tap()
    }

    /// The words of a sent message into the box, and the draft back when that is over.
    private func editChanged(_ now: Bool) {
        dictationSpent = true
        if now, let editing {
            beforeEdit = draft
            draft = editing.text
            selection = TextSelection(insertionPoint: draft.endIndex)
        } else if !now {
            draft = beforeEdit
            beforeEdit = ""
        }
    }

    private var untilDoneLabel: String {
        guard let u = untilDone, u.on else { return "Off" }
        return u.count > 0 ? "\(u.count) of \(u.max)" : "On"
    }

    /// The Mac's "Until done", with its words on what it does and why it waits.
    @ViewBuilder
    private var untilDoneChoices: some View {
        if let u = untilDone {
            Section(u.note ?? "") {
                Button { onUntilDone(true) } label: {
                    Label { Text("On"); Text(u.hint) } icon: { if u.on { Image(systemName: "checkmark") } }
                }
                Button { onUntilDone(false) } label: {
                    Label { Text("Off"); Text("Stops when it stops") } icon: { if !u.on { Image(systemName: "checkmark") } }
                }
            }
        }
    }

    private static func draftKey(_ chatID: String) -> String { "draft:" + chatID }

    /// How much of the account's usage limit is used, 0…1: the fullest of its
    /// windows. nil until the Mac has read the account's usage.
    private var limitFraction: Double? {
        let current = accounts.first(where: { $0.id == currentAccount }) ?? accounts.first
        guard let pct = current?.fullest() else { return nil }
        return min(1, max(0, Double(pct) / 100))
    }

    /// How full the conversation's memory is, 0…1, once a turn has reported it.
    private var memoryFraction: Double? {
        guard let context, context.window > 0 else { return nil }
        return min(1, Double(context.used) / Double(context.window))
    }

    private func memoryColour(_ f: Double) -> Color {
        f >= 0.9 ? Theme.danger : f >= 0.75 ? .orange : Theme.textTertiary
    }

    /// What a pointer's hover says over the logo (an iPad with a mouse).
    private var agentDetails: String {
        var lines = [provider == "codex" ? "Codex" : provider == "antigravity" ? "Antigravity" : "Claude Code"]
        if let f = limitFraction {
            lines.append("Usage limit \(Int(f * 100))%")
        }
        if let f = memoryFraction, let context {
            lines.append("Memory \(Int(f * 100))% · \(context.used / 1000)K of \(context.window / 1000)K")
        }
        lines.append(mini ? "Tap for agent, model, mode and account"
                     : settingsOpen ? "Tap to hide the settings" : "Tap for model, mode and account")
        return lines.joined(separator: "\n")
    }

    /// Every pill in one row. On a phone it scrolls sideways, to keep the
    /// composer one line tall; with an iPad's room it wraps onto a second line
    /// as the Mac's does, instead of running off the edge with Mode cut in
    /// half and Browser and Memory out of sight.
    @ViewBuilder
    private var pillRow: some View {
        // One line, always: with the words ("Account admin@ 75%") when they fit, without them
        // ("admin@ 75%") when they do not, and sideways-scrolling past that, with a fade at the
        // edge so a pill is never sliced mid-word at the column's edge.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pills() }
            HStack(spacing: 8) { pills(labels: false) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { pills(labels: false) }.padding(.trailing, 20)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .mask(HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 20)
            })
        }
        .padding(.horizontal, 12)
    }

    private var agentName: String {
        provider == "codex" ? "Codex" : provider == "antigravity" ? "Antigravity" : "Claude Code"
    }
    private var currentAccountEntry: WireAccount? {
        return accounts.first(where: { $0.id == currentAccount }) ?? accounts.first
    }
    private var modeLabel: String { Composer.modes.first { $0.id == mode }?.label ?? "Full" }
    private var memoryPercent: Int? {
        guard let context else { return nil }
        return min(100, Int((Double(context.used) / Double(max(1, context.window)) * 100).rounded()))
    }

    // MARK: The choices, shared by the pills and the mini composer's menu

    @ViewBuilder
    private var agentChoices: some View {
        Button { onProvider("claude") } label: {
            Label {
                Text(provider != "codex" && provider != "antigravity" ? "✓ Claude Code" : "Claude Code")
            } icon: { Image("ClaudeMark").renderingMode(.original) }
        }
        Button { onProvider("codex") } label: {
            Label {
                Text(provider == "codex" ? "✓ Codex" : "Codex")
            } icon: { Image("CodexMark").renderingMode(.template) }
        }
        // Google's agent (Gemini), the Mac's third. It was shown
        // when the Mac had put a conversation on it, and could
        // not be picked from here.
        Button { onProvider("antigravity") } label: {
            Label {
                Text(provider == "antigravity" ? "✓ Antigravity" : "Antigravity")
            } icon: { Image("AntigravityMark").renderingMode(.template) }
        }
    }

    @ViewBuilder
    private func accountChoices(_ current: WireAccount) -> some View {
        ForEach(accounts) { a in
            // Title and subtitle straight in the label: inside a
            // Label with a conditional icon, iOS showed the name
            // and dropped the usage line under it.
            Button { onAccount(a.id) } label: {
                Text(a.id == current.id ? "✓ \(a.name)" : a.name)
                Text(a.needsAuth != nil ? "Needs sign-in on the Mac"
                     : a.liveWindows().isEmpty ? "Usage not read yet"
                     : a.liveWindows().map { "\($0.label) \($0.percent)%" }.joined(separator: " · "))
            }
            .disabled(a.needsAuth != nil)
        }
    }

    @ViewBuilder
    private var modelChoices: some View {
        // What this conversation is actually on right now — the
        // family names below ("Opus") don't say which version.
        if let running = runningModel.flatMap(ModelName.pretty) {
            Section {
                Button {} label: { Label("Now running: \(running)", systemImage: "cpu") }
                    .disabled(true)
            }
        }
        ForEach(ModelRow.group(availableModels.filter { $0.older != true })) { row in
            switch row {
            case .one(let m): modelButton(m)
            case .efforts(let label, let options):
                // One model, its efforts one level down.
                Menu {
                    ForEach(options) { m in
                        Button { model = m.id } label: {
                            Label { Text(m.hint) } icon: { if model == m.id { Image(systemName: "checkmark") } }
                        }
                    }
                } label: {
                    let picked = options.first { $0.id == model }
                    Label { Text(label); Text(picked.map { "\($0.hint) effort" } ?? options.map(\.hint).joined(separator: " · ")) }
                        icon: { if picked != nil { Image(systemName: "checkmark") } }
                }
            }
        }
        // The Mac lists every version still available; the earlier
        // ones sit one level down so the current five stay in view.
        let older = availableModels.filter { $0.older == true }
        if !older.isEmpty {
            Menu("Older models") {
                ForEach(older) { m in modelButton(m) }
            }
        }
    }

    @ViewBuilder
    private var modeChoices: some View {
        ForEach(Composer.modes, id: \.id) { m in
            Button { mode = m.id } label: {
                Label { Text(m.label); Text(m.hint) } icon: { if mode == m.id { Image(systemName: "checkmark") } }
            }
        }
    }

    @ViewBuilder
    private func browserChoicesMenu(_ b: BrowserChoices) -> some View {
        ForEach(b.browsers) { option in
            Button { onBrowser(option.id) } label: {
                Label {
                    Text(option.name)
                    Text(option.id == "builtin" ? "The browser inside Superagent" : "On your Mac, with its sign-ins")
                } icon: { if b.current == option.id { Image(systemName: "checkmark") } }
            }
        }
    }

    private var answersLabel: String { answers == true ? "Obvious" : "Off" }

    /// Whether the Conductor answers agents' questions for the person (the Mac's AnswersPill).
    @ViewBuilder
    private var answersChoices: some View {
        Section {
            ForEach([(false, "Off", "Every question an agent asks comes to you"),
                     (true, "Obvious", "Answers obvious, low-risk ones and tells you")], id: \.1) { v, label, hint in
                Button { onAnswers(v) } label: {
                    Label { Text(label); Text(hint) } icon: { if answers == v { Image(systemName: "checkmark") } }
                }
            }
        } footer: {
            Text("Never releases, merges, deleting, mail, tickets, payments or permissions.")
        }
    }

    /// The mini composer's one control: everything the pills hold, as the
    /// Mac's folded list is — one setting to a row, its name and its value,
    /// each opening its choices. Then the figures (usage, memory) last.
    @ViewBuilder
    private var settingsMenu: some View {
        Menu {
            agentChoices
        } label: {
            Text("Agent"); Text(agentName)
        }
        if let current = currentAccountEntry {
            Menu {
                accountChoices(current)
            } label: {
                Text("Account")
                Text(current.fullest().map { "\(current.shortName) · \($0)%" } ?? current.shortName)
            }
        }
        Menu {
            modelChoices
        } label: {
            Text("Model"); Text(modelPillLabel)
        }
        Menu {
            modeChoices
        } label: {
            Text("Mode"); Text(modeLabel)
        }
        if answers != nil {
            Menu {
                answersChoices
            } label: {
                Text("Answers"); Text(answersLabel)
            }
        }
        if untilDone != nil {
            Menu {
                untilDoneChoices
            } label: {
                Text("Until done"); Text(untilDoneLabel)
            }
        }
        if let b = browserChoices, b.browsers.count > 1 {
            Menu {
                browserChoicesMenu(b)
            } label: {
                Text("Browser"); Text(b.currentName)
            }
        }
        if limitFraction != nil || memoryPercent != nil {
            Section {
                if let f = limitFraction {
                    Button {} label: { Text("Usage limit \(Int(f * 100))%") }.disabled(true)
                }
                if let pct = memoryPercent, let context {
                    Button {} label: {
                        Text("Memory \(pct)%")
                        Text("\(context.used / 1000)K of \(context.window / 1000)K tokens")
                    }
                    .disabled(true)
                }
            }
        }
    }

    @ViewBuilder
    private func pills(labels: Bool = true) -> some View {
                Menu {
                    agentChoices
                } label: {
                    ControlPill {
                        HStack(spacing: 4) {
                            ProviderMark(provider: provider, size: 13)
                            // A conversation the Mac put on Antigravity says
                            // so, rather than passing for Claude Code.
                            Text(agentName)
                            Image(systemName: "chevron.down").superFont(9, weight: .bold)
                        }
                    }
                }
                // Show usage even when this agent has only one account.
                if let current = currentAccountEntry {
                    Menu {
                        accountChoices(current)
                    } label: {
                        ControlPill {
                            HStack(spacing: 4) {
                                if labels && !compact { Text("Account").foregroundStyle(Theme.textTertiary) }
                                Text(current.shortName)
                                if let pct = current.fullest() {
                                    Text("\(pct)%").foregroundStyle(usageColour(pct)).monospacedDigit()
                                } else {
                                    Text("Usage unavailable").foregroundStyle(Theme.textTertiary)
                                }
                                Image(systemName: "chevron.down").superFont(9, weight: .bold)
                            }
                        }
                    }
                    .accessibilityIdentifier("account-pill")
                }
                Menu {
                    modelChoices
                } label: {
                    ControlPill { HStack(spacing: 4) { if labels && !compact { Text("Model").foregroundStyle(Theme.textTertiary) }; Text(modelPillLabel); Image(systemName: "chevron.down").superFont(9, weight: .bold) } }
                }
                Menu {
                    modeChoices
                } label: {
                    ControlPill { HStack(spacing: 4) { if labels && !compact { Text("Mode").foregroundStyle(Theme.textTertiary) }; Text(modeLabel); Image(systemName: "chevron.down").superFont(9, weight: .bold) } }
                }
                if answers != nil {
                    Menu {
                        answersChoices
                    } label: {
                        // "Off" alone says nothing, so this pill keeps its name in every width.
                        ControlPill { HStack(spacing: 4) { Text("Answers").foregroundStyle(Theme.textTertiary); Text(answersLabel); Image(systemName: "chevron.down").superFont(9, weight: .bold) } }
                    }
                    .accessibilityIdentifier("answers-pill")
                }
                if untilDone != nil {
                    Menu {
                        untilDoneChoices
                    } label: {
                        ControlPill { HStack(spacing: 4) { Text("Until done").foregroundStyle(Theme.textTertiary); Text(untilDoneLabel).monospacedDigit(); Image(systemName: "chevron.down").superFont(9, weight: .bold) } }
                    }
                    .accessibilityIdentifier("until-done-pill")
                }
                if let b = browserChoices, b.browsers.count > 1 {
                    Menu {
                        browserChoicesMenu(b)
                    } label: {
                        ControlPill { HStack(spacing: 4) { if labels && !compact { Text("Browser").foregroundStyle(Theme.textTertiary) }; Text(b.currentName); Image(systemName: "chevron.down").superFont(9, weight: .bold) } }
                    }
                    .accessibilityIdentifier("browser-pill")
                }
                if let context, let pct = memoryPercent {
                    // The desktop's Memory gauge, at pill size: how much of the
                    // context window the conversation is carrying.
                    HStack(spacing: 5) {
                        if labels && !compact { Text("Memory").foregroundStyle(Theme.textTertiary) }
                        Capsule().fill(Theme.accentSoft)
                            .frame(width: 36, height: 4)
                            .overlay(alignment: .leading) {
                                GeometryReader { geo in
                                    Capsule()
                                        .fill(pct >= 75 ? Theme.needsYou : Theme.textSecondary)
                                        .frame(width: geo.size.width * Double(pct) / 100)
                                }
                            }
                        Text("\(pct)%").foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                    .superFont(12, weight: .medium)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Memory \(pct) percent — \(context.used) of \(context.window) tokens")
                }
    }

    private func loadDraft() {
        // With a message waiting, what is stored holds its words too.
        guard draft.isEmpty, waiting.messages.isEmpty else { return }
        draft = UserDefaults.standard.string(forKey: Self.draftKey(chatID)) ?? ""
        if editing != nil { editChanged(true) }
    }

    private func saveDraft() {
        // An edit is kept on its own (Connection.keepEdit); the draft is as it was.
        guard editing == nil else { return }
        storeWords()
    }

    /// Send the Mac what is typed, a moment after the typing pauses — at once
    /// when the field was emptied, so a message that has been sent is not
    /// still sitting in the Mac's composer.
    private func scheduleDraftPush() {
        draftPush?.cancel()
        let chat = chatID
        guard DraftSync.normalized(draft) != DraftSync.synced(chat) else { return }
        draftPush = Task { @MainActor in
            if !DraftSync.normalized(draft).isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled, chat == chatID else { return }
            let text = DraftSync.normalized(draft)
            if await pushDraft(text) { DraftSync.setSynced(text, chatID: chat) }
        }
    }

    /// The Mac said what its composer holds.
    private func applyRemoteDraft(_ remote: Connection.RemoteDraft?) {
        guard let remote else { return }
        if editing != nil {
            if case .take(let text) = DraftSync.incoming(remote.text, local: beforeEdit, synced: DraftSync.synced(chatID)) {
                DraftSync.setSynced(text, chatID: chatID)
                beforeEdit = text
            }
            return
        }
        switch DraftSync.incoming(remote.text, local: draft, synced: DraftSync.synced(chatID)) {
        case .agree:
            DraftSync.setSynced(remote.text, chatID: chatID)
        case .take(let text):
            // Marked as agreed first: assigning the field runs its own change
            // handler, which would otherwise send these words straight back.
            DraftSync.setSynced(text, chatID: chatID)
            draft = text
        case .keepAndPush:
            scheduleDraftPush()
        }
    }

    /// Add the image currently on the iOS pasteboard through the same
    /// downscaling/encoding path as Photo Library attachments.
    private func addSketch(_ data: Data) {
        guard let a = Attachment(imageData: data) else { return }
        attachments.append(a)
        Haptics.tap()
    }

    private func pasteImage() {
        // Never `UIPasteboard.general.image`: it holds the main thread until the picture is here (see PastedPicture).
        #if DEBUG
        let slow = UserDefaults.standard.double(forKey: "slowPaste")
        let providers = slow > 0 ? [PastedPicture.slowForTesting(seconds: slow)] : UIPasteboard.general.itemProviders
        #else
        let providers = UIPasteboard.general.itemProviders
        #endif
        let id = UUID()
        waiting.started(id)
        Task { @MainActor in
            let picture = await PastedPicture.load(providers)
            // Its message's, the box's, or (the chat was changed meanwhile) nobody's.
            switch waiting.arrived(id, picture) {
            case .box: if let picture { attachments.append(picture) }
            case .message: break
            case .unknown: return
            }
            if picture == nil { Haptics.warning() } else { Haptics.tap() }
        }
    }

    /// A message's last picture is in, or will not come. From the view as it is, not as it was when the paste began.
    private func sendDue() {
        // Never to another conversation than the one it was sent in: the change of chat keeps the words there.
        guard waiting.messages.allSatisfy({ $0.chatID == chatID }) else { return }
        let due = waiting.takeDue()
        for message in due.go {
            onSendWaiting(message)
            sentFeedback += 1
        }
        if !due.back.isEmpty { putBack(due.back) } else if !due.go.isEmpty { storeWords() }
    }

    /// Into the box again, before what has been typed since.
    private func putBack(_ messages: [WaitingSends.Message]) {
        guard !messages.isEmpty else { return }
        attachments = messages.flatMap(\.attachments) + attachments
        files = messages.flatMap(\.files) + files
        agents.wrappedValue = messages.flatMap(\.agents) + agents.wrappedValue
        if reply.wrappedValue == nil { reply.wrappedValue = messages.lazy.compactMap(\.quote).first }
        // While a sent message is being changed the box is not the draft's.
        let words = WaitingSends.words(messages, before: editing == nil ? draft : beforeEdit)
        if editing == nil {
            draft = words
            selection = TextSelection(insertionPoint: words.endIndex)
        } else {
            beforeEdit = words
        }
        storeWords(words)
    }

    /// The draft on disk, with the words of what still waits: the app can be closed before they go.
    private func storeWords(_ words: String? = nil) {
        store(WaitingSends.words(waiting.messages, before: words ?? (editing == nil ? draft : beforeEdit)), in: chatID)
    }

    private func store(_ words: String, in chat: String) {
        let key = Self.draftKey(chat)
        if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(words, forKey: key)
        }
    }

    /// What was sent and waits for its picture, above the box; × puts it back in the box.
    private var waitingRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(waiting.messages) { message in
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.textSecondary)
                    Text(message.text.isEmpty ? "Waiting for the picture" : message.text.collapsingWhitespace)
                        .superFont(12, weight: .medium).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        .accessibilityLabel("Goes when the picture is here: \(message.text)")
                        .accessibilityIdentifier("waiting-send")
                    Spacer(minLength: 8)
                    Button { putBack(waiting.takeBack()) } label: {
                        Image(systemName: "xmark").superFont(11, weight: .semibold).foregroundStyle(Theme.textTertiary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Put back in the message box")
                }
            }
        }
        .padding(.leading, 14)
    }

    /// Pictures on their way from the clipboard, and the messages sent meanwhile that wait for theirs.
    @State private var waiting = WaitingSends()

    /// Counts what was sent, for the send mark's acknowledgement.
    @State private var sentFeedback = 0

    /// Send from the composer: clear here, hand the text up. The second clear a
    /// run-loop turn later is for an uncommitted autocorrect suggestion — UIKit
    /// still owns marked text at send and puts its buffer back over the first
    /// assignment, so the words stayed while the message went. Guarded so it can
    /// never eat something typed in between.
    /// `typed`: the words in the field when that is known to be ahead of `draft`, as with Return.
    private func submit(typed: String? = nil) {
        if let typed, typed != draft { draft = typed }
        if editing != nil {
            // The box changes hands when the chat has taken it (`editChanged`); not taken, the words stay.
            if canSend { dictationSpent = true; onSend(typed ?? draft) }
            return
        }
        let words = typed ?? draft
        // With a hardware keyboard the cursor comes back whichever way the
        // message went — Return, or Send pressed with the trackpad, which took
        // focus off the box on its way and left the next message a tap away.
        let wasTyping = focused.wrappedValue || KeyboardRoom.hardwareAttached
        dictationSpent = true
        if waiting.mustWait {
            guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || canSend else { return }
            waiting.hold(.init(chatID: chatID, text: words, attachments: attachments, files: files,
                               agents: agents.wrappedValue, quote: reply.wrappedValue))
            (attachments, files) = ([], [])
            agents.wrappedValue = []
            reply.wrappedValue = nil
            if dictation.listening { dictation.stop() }
            draft = ""
            saveDraft()
        } else {
            draft = ""
            saveDraft()
            onSend(takeAgents(words))
            sentFeedback += 1
        }
        // A hardware Return key resigns first responder as its own default
        // UIKit behavior on iPad, a run-loop turn after this closure returns —
        // after `.onKeyPress` already marked the key `.handled`, so it's not
        // something that guard prevents. Re-assert focus once that's had its
        // turn, or every hardware-keyboard send left the field needing a tap.
        //
        // More than once, and only when it has actually been lost: UIKit can
        // let go a beat later than one turn, and setting focus while it still
        // reads as held does nothing — which is how the cursor still went
        // missing after Return. Never for a send made without the keyboard up.
        Task { @MainActor in
            // After Return the field was emptied with the draft: what is there now is the next message.
            if typed == nil, !draft.isEmpty {
                draft = ""
                saveDraft()
            }
            guard wasTyping else { return }
            for wait in [0, 60, 200, 450] {
                if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
                if !focused.wrappedValue { focused.wrappedValue = true }
            }
        }
    }

    /// Hold Send while the agent is working to send AFTER it finishes, instead
    /// of interjecting mid-task. Captures the text, clears the composer, and
    /// hands it to the Mac to hold — the pill above shows what's waiting, but
    /// it's the Mac's turn-end, not this phone, that actually sends it.
    /// Text only — an attachment mid-run is rare and the composer's images live
    /// on ChatView, which send() reads at flush time anyway.
    /// "Cleaned up what you said · Undo · Keep": the words as heard are one tap away.
    private func cleanedLine(_ u: Dictation.Undo) -> some View {
        HStack(spacing: 14) {
            Text("Cleaned up what you said").superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo") { undoCleanup(u) }.superFont(12, weight: .semibold).accessibilityIdentifier("dictation-undo")
            Button("Keep") { dictation.clearUndo() }.superFont(12, weight: .semibold).accessibilityIdentifier("dictation-keep")
        }
        .buttonStyle(.hoverPlain)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Theme.hover, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dictation-cleaned")
    }

    /// Put back the words as heard, if the box still holds exactly what dictation wrote.
    private func undoCleanup(_ u: Dictation.Undo) {
        if draft == DictationWords.joined(base: dictationBase, dictated: u.text) {
            draft = DictationWords.joined(base: dictationBase, dictated: u.raw)
            Haptics.tap()
        }
        dictation.clearUndo()
    }

    /// Save for later: what is being written goes aside for this chat and the
    /// box is cleared for another prompt (⌘S on a keyboard, or the send menu).
    private func setAside() {
        let text = takeAgents(draft.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return }
        onSaveForLater(text)
        dictationSpent = true
        draft = ""
        saveDraft()
        Haptics.tap()
    }

    /// The box is tall enough for the bookmark to stand on the mic: a longer message then keeps its full
    /// width (beside the mic it left the words 137 pt on an iPhone with Stop and Send showing).
    @State private var saveStacked = false

    /// The Mac's bookmark in the message box: there once something is typed. It takes no height, so the
    /// box stays the size it was; the tap area is a full 44 pt, reaching over the words' empty trailing
    /// margin and up, never over the mic.
    private var saveForLaterButton: some View {
        let tap = max(44, well)
        return Button(action: setAside) {
            Image(systemName: "bookmark").superFont(14, weight: .medium)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: well, height: well)
                .frame(width: tap, height: tap, alignment: saveStacked ? .bottomTrailing : .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, well - tap)
        .padding(.top, saveStacked ? well - tap : (well - tap) / 2)
        .padding(.bottom, saveStacked ? 0 : (well - tap) / 2)
        .hoverEffect(.highlight)
        .help("Save for later")
        .accessibilityLabel("Save for later")
        .accessibilityIdentifier("composer-save-for-later")
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: The prompt library

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showLibrary = false
    /// The library on screen. The Mac may come back on a version without one: what is open stays open, and says so.
    @State private var opened: PromptLibrary?
    /// Where the cursor was when the library opened, and in which words.
    @State private var libraryCaret: (offset: Int, in: String)?
    /// The blanks of the prompts put in the box and not all filled in yet.
    @State private var blanks: [String] = []

    /// In the bookmark's place while the box is empty: one slot, never both. Not in a narrow box, nor with the
    /// largest text sizes, where the words would get no room; the + menu always has it.
    private var showsBooks: Bool { library != nil && !hasText && !mini && !typeSize.isAccessibilitySize }

    private var booksButton: some View {
        let tap = max(44, well)
        return Button(action: openLibrary) {
            Image(systemName: "books.vertical").superFont(14, weight: .medium)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: well, height: well)
                .frame(width: tap, height: tap, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, well - tap)
        .padding(.vertical, (well - tap) / 2)
        .hoverEffect(.highlight)
        .help("Prompt library")
        .accessibilityLabel("Prompt library")
        .accessibilityIdentifier("composer-prompt-library")
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func openLibrary() {
        guard let library, !showLibrary else { return }
        // What is being said is finished first: its last words must not come over the prompt.
        if dictation.listening { dictation.stop() }
        libraryCaret = ReturnKey.offsets(of: selection, in: draft).map { ($0.upperBound, draft) }
        opened = library
        showLibrary = true
    }

    /// Into the box at the cursor, as its own paragraph; nothing is sent and nothing typed is replaced.
    private func insertPrompt(_ p: WireLibraryPrompt) {
        if dictation.polishing { dictation.skipPolish() }
        dictationSpent = true
        let caret = libraryCaret.flatMap { $0.in == draft ? $0.offset : nil }
        let put = PromptRules.place(p.text, in: draft, at: caret)
        draft = put.text
        blanks = PromptRules.standing(blanks, in: draft).isEmpty ? p.blanks ?? [] : blanks + (p.blanks ?? [])
        let first = PromptRules.next(p.blanks ?? [], in: draft, from: put.start..<put.start)
        select(first ?? draft.range(at: put.end))
    }

    /// The keyboard comes up with this selected. The library's sheet takes the focus with it as it goes, a
    /// moment after this, so ask until it holds; not again once the person has typed.
    private func select(_ range: Range<String.Index>) {
        let words = draft
        Task { @MainActor in
            for wait in [0, 350, 300, 400] {
                if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
                guard draft == words else { return }
                if focused.wrappedValue, wait > 0, selection?.indices == .selection(range) {
                    FirstResponder.revealSelection()
                    try? await Task.sleep(for: .milliseconds(250))
                    if draft == words { FirstResponder.revealSelection() }
                    return
                }
                focused.wrappedValue = true
                selection = TextSelection(range: range)
            }
        }
    }

    private func nextBlank(back: Bool = false) {
        guard let r = PromptRules.next(blanks, in: draft, from: ReturnKey.offsets(of: selection, in: draft), back: back)
        else { blanks = []; return }
        select(r)
    }

    /// "Next blank · 2 left" above the box, for a keyboard without a Tab key.
    private func blankBar(_ left: Int) -> some View {
        HStack(spacing: 0) {
            Button { nextBlank() } label: {
                HStack(spacing: 5) {
                    Text("Next blank").superFont(12.5, weight: .medium)
                    Text("\(left) left").superFont(12.5).foregroundStyle(Theme.textTertiary)
                    Image(systemName: "arrow.right.to.line").superFont(11, weight: .semibold)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Theme.panel, in: Capsule())
                .overlay(Capsule().stroke(Theme.border))
                .foregroundStyle(Theme.textSecondary)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next blank, \(left) left")
            .accessibilityIdentifier("next-blank")
            Button { blanks = [] } label: {
                Image(systemName: "xmark").superFont(11, weight: .semibold).foregroundStyle(Theme.textTertiary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop going through the blanks")
            Spacer()
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 12).padding(.vertical, -8)
    }

    /// Back in the box; whatever was there is set aside in its place.
    private func useSaved(_ p: WireSavedPrompt) {
        let current = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty, current != p.text { onSaveForLater(current) }
        onRemoveSaved(p.id)
        dictationSpent = true
        draft = p.text
        saveDraft()
        Haptics.tap()
    }

    private func sendSaved(_ p: WireSavedPrompt) {
        onRemoveSaved(p.id)
        onSend(p.text)
        Haptics.tap()
    }

    /// "2 saved" above the box: each prompt set aside, to put back, send or drop.
    private var savedChip: some View {
        HStack {
            Menu {
                ForEach(saved) { p in
                    Menu {
                        Button { useSaved(p) } label: { Label("Put in the message box", systemImage: "square.and.pencil") }
                        Button { sendSaved(p) } label: { Label("Send", systemImage: "arrow.up") }
                            .disabled(!connected)
                        Button(role: .destructive) { onRemoveSaved(p.id) } label: { Label("Remove", systemImage: "trash") }
                    } label: {
                        Text(p.text)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "bookmark").superFont(11, weight: .semibold)
                    Text("\(saved.count) saved").motionNumber(saved.count).superFont(12.5, weight: .medium)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Theme.panel, in: Capsule())
                .overlay(Capsule().stroke(Theme.border))
                .foregroundStyle(Theme.textSecondary)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("\(saved.count) saved for later")
            .accessibilityIdentifier("saved-chip")
            Spacer()
        }
        .padding(.horizontal, 12)
    }

    private func savedTroubleLine(_ why: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Saved on this phone only: \(why).").superFont(12).foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button("Try again", action: onRetrySaved).superFont(12, weight: .semibold).foregroundStyle(Theme.textPrimary)
                .buttonStyle(.hoverPlain).accessibilityIdentifier("saved-retry")
        }
        .padding(.horizontal, 14)
    }

    /// A message for the end of the turn. Until the Mac holds it this row is the only copy: a failed one
    /// says why and stays, to try again, to put back in the box or to drop.
    private func heldRow(_ m: HeldSend) -> some View {
        var why: String?, unsure = false
        if case let .failed(w, u) = m.phase { why = w; unsure = u }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: why == nil ? "clock" : "exclamationmark.circle").superFont(12)
                    .foregroundStyle(why == nil ? Theme.accent : Theme.danger)
                Text(m.text).superFont(13).foregroundStyle(Theme.textPrimary).lineLimit(why == nil ? 1 : 3)
                Spacer(minLength: 6)
                if why == nil {
                    Text(m.phase == .sending ? "queuing…" : "sends when done").superFont(11).foregroundStyle(Theme.textTertiary)
                }
                if m.phase != .sending {
                    Button { onCancelQueue(m.id) } label: {
                        Image(systemName: "xmark.circle.fill").superFont(13).foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.hoverPlain)
                    .accessibilityLabel(why == nil ? "Cancel" : "Discard")
                }
            }
            if let why {
                Text(unsure ? "Not confirmed: \(why). It may still go out, so look at the chat before you send it again."
                            : "Not queued: \(why).")
                    .superFont(12).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    // Never offered when the Mac may have it: it could not tell the second one from the first.
                    if !unsure { Button("Try again") { onRetryQueue(m.id) }.accessibilityIdentifier("queue-retry") }
                    Button("Put back in the box") { putBack(m) }.accessibilityIdentifier("queue-put-back")
                }
                .superFont(12, weight: .semibold).foregroundStyle(Theme.textPrimary).buttonStyle(.hoverPlain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
    }

    /// The words back where they were typed, before anything written since.
    private func putBack(_ m: HeldSend) {
        let now = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        dictationSpent = true
        draft = now.isEmpty ? m.text : m.text + "\n\n" + draft
        saveDraft()
        onCancelQueue(m.id)
        Haptics.tap()
    }

    private func holdForLater() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !agents.wrappedValue.isEmpty else { return }
        // Nothing running to wait for → just send it now. (The Mac applies the
        // same rule if this phone's `working` is a moment stale.)
        guard working else { submit(); return }
        onQueue(takeAgents(draft.trimmingCharacters(in: .whitespacesAndNewlines)))
        dictationSpent = true
        draft = ""
        saveDraft()
        Haptics.tap()
    }

    /// The message as it goes: the attached agents' lines first, then the words. Empties the chips.
    private func takeAgents(_ text: String) -> String {
        let list = agents.wrappedValue
        guard !list.isEmpty else { return text }
        agents.wrappedValue = []
        return AgentChips.withAgents(text, list)
    }

    private var agentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(agents.wrappedValue) { a in
                    AgentAttachmentChip(chip: a) {
                        withAnimation(AppMotion.animation(.change)) { agents.wrappedValue.removeAll { $0.id == a.id } }
                    }
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var canSend: Bool {
        if editing != nil { return hasText && !editBlocked }
        return (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || !files.isEmpty
            || !agents.wrappedValue.isEmpty)
    }
    private var slashQuery: String? {
        guard draft.hasPrefix("/"), !draft.contains(" "), !commands.isEmpty else { return nil }
        return String(draft.dropFirst())
    }
    private var matchingCommands: [String] {
        guard let q = slashQuery else { return [] }
        return commands.filter { q.isEmpty || $0.localizedCaseInsensitiveContains(q) }.prefix(6).map { $0 }
    }
    /// "Opus 5.5" when the session says which it's on and it's the family picked
    /// (or Default); otherwise the picked entry's own label.
    private var modelPillLabel: String {
        let picked = ModelRow.pillLabel(availableModels, id: model) ?? "Default"
        guard let running = runningModel, let short = ModelName.pretty(running, context: false) else { return picked }
        if model.isEmpty || short.lowercased().hasPrefix(picked.lowercased()) { return short }
        return picked
    }

    private var availableModels: [WireModelOption] {
        // Claude's models are only Claude's: Codex and Antigravity list their
        // own once a session has reported them, and offer Default until then.
        if provider != "codex" && provider != "antigravity" && sessionModels.isEmpty { return Self.models }
        // Claude's list carries its own Default entry; Codex's doesn't.
        if sessionModels.contains(where: { $0.id.isEmpty }) { return sessionModels }
        return [.init(id: "", label: "Default", hint: "Whatever your account uses")] + sessionModels
    }
    private var providerName: String { provider == "codex" ? "Codex" : provider == "antigravity" ? "Antigravity" : "Claude" }

    private func modelButton(_ m: WireModelOption) -> some View {
        Button { model = m.id } label: {
            Label { Text(m.label); Text(m.hint) } icon: { if model == m.id { Image(systemName: "checkmark") } }
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            if !heldSends.isEmpty {
                VStack(spacing: 4) {
                    ForEach(heldSends) { m in
                        heldRow(m)
                    }
                }
                .padding(.horizontal, 12)
            }
            if !saved.isEmpty { savedChip }
            if let savedTrouble { savedTroubleLine(savedTrouble) }
            if !blanks.isEmpty, case let left = PromptRules.standing(blanks, in: draft).count, left > 0 { blankBar(left) }
            if !found.isEmpty { MentionList(files: found, pick: putMention) }
            if !matchingCommands.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(matchingCommands, id: \.self) { c in
                            Button { draft = "/\(c) "; Haptics.tap() } label: {
                                Text("/" + c).superFont(12.5, weight: .medium, design: .monospaced)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Theme.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.hoverPlain).foregroundStyle(Theme.textPrimary)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            if !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(files) { f in
                            HStack(spacing: 6) {
                                if let t = f.thumbnail {
                                    ZStack(alignment: .bottomTrailing) {
                                        Image(uiImage: t).resizable().scaledToFill()
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        if let d = f.duration {
                                            Text(PickedFile.clock(d)).font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(.white).padding(.horizontal, 3)
                                                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                                                .padding(2)
                                        }
                                    }
                                } else {
                                    Image(systemName: "doc").superFont(12)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.name).superFont(12, weight: .medium).lineLimit(1)
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(f.data.count), countStyle: .file))
                                        .superFont(10.5).foregroundStyle(Theme.textTertiary)
                                }
                                Button { files.removeAll { $0.id == f.id } } label: {
                                    Image(systemName: "xmark.circle.fill").superFont(13)
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                .buttonStyle(.hoverPlain)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            if let uploadStatus {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).tint(Theme.textSecondary)
                    Text(uploadStatus).superFont(12, weight: .medium, monospacedDigit: true).foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !agents.wrappedValue.isEmpty { agentRow }
            if !waiting.messages.isEmpty { waitingRows }
            if !attachments.isEmpty || photosLoading + waiting.inBox.count > 0 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<(photosLoading + waiting.inBox.count), id: \.self) { _ in
                            ProgressView().frame(width: 64, height: 64)
                                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .accessibilityLabel("Loading photo")
                        }
                        ForEach(attachments) { a in
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: a.thumbnail).resizable().scaledToFill()
                                    .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Button { withAnimation(AppMotion.animation(.change)) { attachments.removeAll { $0.id == a.id } } } label: {
                                    // The badge on the tile's corner as before, in a 44 pt target that reaches into
                                    // the picture (it was the 16 pt glyph alone).
                                    Image(systemName: "xmark.circle.fill").superFont(16)
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                        .frame(width: 44, height: 44, alignment: .topTrailing)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove photo")
                                .offset(x: 5, y: -5)
                            }
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                            .motionArrival()
                        }
                    }
                    .padding(.horizontal, 12)
                    // Room above the tiles for the badges that sit over their corners: the scroll view clips to
                    // its bounds, and cut their tops off flat.
                    .padding(.top, 6)
                }
            }
            HStack(alignment: .bottom, spacing: closeRow ? 6 : 8) {
                Menu {
                    // Nearest the finger where the box has no button for it and the menu is too tall to show whole.
                    if library != nil, typeSize.isAccessibilitySize {
                        Button(action: openLibrary) { Label("Prompt Library", systemImage: "books.vertical") }
                    }
                    Button(action: pasteImage) {
                        Label("Paste Image", systemImage: "doc.on.clipboard")
                    }
                    .disabled(!pasteboardHasImages)
                    Button { showPhotoPicker = true } label: { Label("Photos & Videos", systemImage: "photo.on.rectangle") }
                    Button { showFilePicker = true } label: { Label("Choose a File", systemImage: "doc") }
                    Button { showSketch = true } label: { Label("Draw", systemImage: "pencil.and.scribble") }
                    if library != nil, !typeSize.isAccessibilitySize {
                        Divider()
                        Button(action: openLibrary) { Label("Prompt Library", systemImage: "books.vertical") }
                    }
                } label: {
                    Image(systemName: "plus").superFont(15, weight: .semibold)
                        .frame(width: well, height: well)
                        .background(Theme.accentSoft, in: Circle())
                }
                .buttonStyle(.hoverPlain).foregroundStyle(Theme.textSecondary)
                .accessibilityLabel("Attach")
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems,
                              maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
                .fullScreenCover(isPresented: $showSketch) { SketchSheet(onDone: addSketch) }
                .fileImporter(isPresented: $showFilePicker,
                              allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                    guard case let .success(urls) = result else { return }
                    for url in urls.prefix(4) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        guard let data = try? Data(contentsOf: url), data.count <= 25 * 1024 * 1024 else { continue }
                        files.append(PickedFile(name: url.lastPathComponent, data: data))
                    }
                }

                HStack(alignment: .bottom, spacing: 0) {
                    if !showsLogo {
                        // The logo stepped aside (tight, with text): only the field's own inset.
                        Color.clear.frame(width: 8, height: well)
                    } else if mini {
                        // Mini (a split window, a narrow column): the logo is
                        // the only control, and it opens every setting as a
                        // menu instead of laying pills out under the box.
                        Menu {
                            settingsMenu
                        } label: {
                            logoMark(highlighted: false)
                        }
                        .menuOrder(.fixed)
                        .buttonStyle(.hoverPlain)
                        .help(agentDetails)
                        .accessibilityValue(limitFraction.map { "Usage limit \(Int($0 * 100)) percent" } ?? "")
                        .padding(.leading, 3)
                        .accessibilityLabel("Agent, model and mode")
                        .accessibilityIdentifier("composer-settings")
                    } else {
                        Button {
                            settingsOpen.toggle()
                            Haptics.tap()
                        } label: {
                            logoMark(highlighted: settingsOpen)
                        }
                        .buttonStyle(.hoverPlain)
                        .help(agentDetails)
                        .accessibilityValue(limitFraction.map { "Usage limit \(Int($0 * 100)) percent" } ?? "")
                        .padding(.leading, 3)
                        .accessibilityLabel(settingsOpen ? "Hide agent, model and mode" : "Show agent, model and mode")
                        .accessibilityIdentifier("composer-settings")
                    }
                    // The box takes its height from the words themselves, set in the same font and
                    // width, and the field lies over that. A vertical-axis field can keep an old
                    // height when its text changes fast (typing on a narrow screen, dictation, a
                    // restored draft), and its words then ran out over the box's edges (a folded
                    // iPhone Duo, 2026-12-02); asking it for its ideal height was not enough.
                    Text(measuredDraft).superFont(15.5).lineLimit(1...mostLines)
                        // Its whole height, up to six lines: a Text gives way under a squeeze, and
                        // the box then stopped at three lines with the words scrolled inside.
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .hidden()
                        .accessibilityHidden(true)
                        // The words' height at the width they have without the bookmark beside them, whichever
                        // way it is now: so the answer cannot flip itself back and forth.
                        .background(alignment: .topLeading) {
                            Text(measuredDraft).superFont(15.5).lineLimit(1...4)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, hasText && !saveStacked ? -well : 0)
                                .hidden()
                                .accessibilityHidden(true)
                                // The size, not a yes or no made from it: a draft restored as the chat opens measures
                                // tall, short, tall within one frame, and the last yes never arrived.
                                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                                    guard size.width > 0 else { return }
                                    let stacked = size.height + 14 >= 2 * well
                                    if saveStacked != stacked { saveStacked = stacked }
                                }
                        }
                        .overlay(alignment: .topLeading) {
                        TextField(dictation.preparing ? "Preparing speech…" : dictation.listening ? "Listening…" : "Message \(providerName)…", text: $draft, selection: $selection, axis: .vertical)
                            .lineLimit(1...mostLines)
                            .superFont(15.5)
                            .textFieldStyle(.plain)
                            // A stable handle for UI tests: iOS 27 no longer exposes
                            // the placeholder as the field's identifier.
                            .accessibilityIdentifier("composer-field")
                            // Off, not just spellcheck: on iPadOS with a hardware
                            // keyboard attached, autocorrection is what draws the
                            // QuickType suggestion strip above the keys. A coding
                            // agent's prompts are not prose it should be guessing
                            // at, so leaving it on made the strip is pure clutter.
                            .autocorrectionDisabled()
                            .focused(focused)
                            // A hardware keyboard's Return sends, as it does on the
                            // Mac; Shift+Return starts a new line (see HardwareReturn).
                            // A vertical-axis TextField treats Return as a newline
                            // and never fires onSubmit, so without this an iPad with
                            // a keyboard had no way to send by key at all.
                            .hardwareReturn(text: $draft, selection: $selection, focused: focused) { words in
                                submit(typed: words)
                            }
                            // ⌘V with an image on the clipboard (a hardware
                            // keyboard on iPad): attach it, as on the Mac. Text
                            // still pastes the normal way.
                            .onKeyPress(characters: ["v"], phases: .down) { press in
                                guard press.modifiers.contains(.command),
                                      UIPasteboard.general.hasImages,
                                      !UIPasteboard.general.hasStrings
                                else { return .ignored }
                                pasteImage()
                                return .handled
                            }
                            // ⌘S sets what is written aside, as on the Mac.
                            .onKeyPress(characters: ["s"], phases: .down) { press in
                                guard press.modifiers.contains(.command), editing == nil,
                                      !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                else { return .ignored }
                                setAside()
                                return .handled
                            }
                            // ⌘P opens the prompt library, as on the Mac.
                            .onKeyPress(characters: ["p"], phases: .down) { press in
                                guard press.modifiers == .command, library != nil else { return .ignored }
                                openLibrary()
                                return .handled
                            }
                            // Tab and Shift+Tab go through an inserted prompt's blanks.
                            .onKeyPress(keys: [.tab], phases: [.down, .repeat]) { press in
                                guard !PromptRules.standing(blanks, in: draft).isEmpty else { return .ignored }
                                nextBlank(back: press.modifiers.contains(.shift))
                                return .handled
                            }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        // One line is exactly as tall as the logo and mic wells (it was 4 pt
                        // taller, so the bottom-aligned logo sat low against the text);
                        // more lines grow from there.
                        // The words end where the bookmark's tap area begins (it reaches 10 pt past its well): a tap
                        // at the end of the text, to carry on typing, must never set it aside.
                        .padding(.leading, 4).padding(.trailing, hasText ? max(6, 44 - well) : 6).padding(.vertical, 7)
                        .frame(minHeight: well, alignment: .center)
                        // A frame with only a least height gives way down to that, whatever is in it: short of room (an
                        // open iPhone Duo with its keyboard up) the words ran out over the box. The messages give way.
                        .fixedSize(horizontal: false, vertical: true)
                    if hasText && !saveStacked && editing == nil { saveForLaterButton }
                    if showsBooks { booksButton }
                    Button {
                        // Tapping while the Mac tidies the words takes them as heard, now.
                        if dictation.polishing { dictation.skipPolish(); return }
                        Task { if dictation.listening { dictation.stop() } else { await dictation.start() } }
                    } label: {
                        ZStack {
                            if dictation.polishing || dictation.preparing {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: dictation.listening ? "waveform.circle.fill" : "mic")
                                    .superFont(15, weight: .medium)
                                    .foregroundStyle(dictation.listening ? Theme.danger : Theme.textTertiary)
                            }
                            // One soft ring at the instant of each cue, so a silent phone sees it too.
                            if let c = dictation.cue {
                                DictationRing(cue: c).id(dictation.cueLog.count)
                            }
                        }
                        .frame(width: well, height: well)
                    }
                    .buttonStyle(.hoverPlain)
                    .accessibilityLabel(dictation.listening ? "Stop dictation" : dictation.polishing ? "Use the words as heard" : "Dictate")
                    .accessibilityValue(dictation.preparing ? "preparing" : dictation.polishing ? "polishing" : dictation.listening ? "listening" : "idle")
                    .accessibilityIdentifier("dictation-mic")
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    // After the mic's own label and name, or they would be the bookmark's too.
                    .overlay { if hasText && saveStacked && editing == nil { saveForLaterButton.offset(y: -well) } }
                }
                .modifier(ComposerBox())
                .animation(AppMotion.animation(.press), value: showsLogo)

                if showsStop {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill").superFont(13, weight: .bold)
                            .frame(width: well, height: well)
                            .background(Theme.accentSoft, in: Circle())
                    }
                    .buttonStyle(.hoverPlain).foregroundStyle(Theme.textPrimary)
                    .accessibilityLabel("Stop")
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                if showsSend {
                Button {
                    // A long-press opened the menu; swallow the tap that follows.
                    if didLongPress { didLongPress = false; return }
                    submit()
                } label: {
                    ComposerSendMark(ready: canSend, well: well)
                        .motionAcknowledgement(sentFeedback, radius: well / 2)
                }
                .buttonStyle(.hoverPlain)
                .disabled(!canSend)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityLabel("Send")
                // A tap sends now. A long-press opens a small inline menu to
                // choose "send now" vs "send when it finishes" — inline, not a
                // system context menu, so the keyboard stays up. Both options
                // always show; "when it finishes" just sends now if nothing is
                // running (see holdForLater).
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                        guard canSend, editing == nil else { return }
                        didLongPress = true
                        sendMenu = true
                        Haptics.tap()
                    }
                )
                .overlay(alignment: .bottomTrailing) {
                    if sendMenu {
                        SendMenu(
                            onSave: { sendMenu = false; setAside() },
                            onLater: { sendMenu = false; holdForLater() },
                            onNow: { sendMenu = false; submit() },
                            // Tight and working, Send stands where Stop was: Stop is in its menu.
                            onStop: tight && working ? { sendMenu = false; onStop() } : nil,
                            onDismiss: { sendMenu = false }
                        )
                        .offset(y: -(well + 8))
                    }
                }
                }
            }
            .padding(.horizontal, closeRow ? 8 : 12)

            // Every pill belongs to the same strip. Memory used to sit outside
            // this ScrollView and stay pinned over Model/Mode on narrow phones.
            // Mini: never a row of pills under the box; they are in the logo's menu.
            if settingsOpen && !mini { pillRow.transition(.opacity) }
            if let e = dictation.error { Text(e).superFont(11).foregroundStyle(Theme.danger).lineLimit(1) }
            if let u = dictation.undo, !dictationSpent, !dictation.listening { cleanedLine(u) }
            // UI tests read what cues fired from here (a launch with a test recording or scripted words only).
            if Dictation.testFile != nil || Dictation.testWords != nil {
                Text(dictation.cueLog.map(\.rawValue).joined(separator: ","))
                    .font(.system(size: 1)).foregroundStyle(.clear)
                    .accessibilityIdentifier("dictation-cues")
            }
        }
        // The settings row fades in and out. On the stored value: @AppStorage drops `withAnimation`. As one group: the box
        // takes its new place in one piece (the logo used to come after it alone), and the chat above is not animated.
        .animation(AppMotion.animation(.change), value: settingsOpen)
        .geometryGroup()
        .padding(.top, 8).padding(.bottom, 8)
        .background(Theme.content)
        // Only an iPad folds to mini by width.
        .onGeometryChange(for: Bool.self) { proxy in
            sizeClass == .regular && proxy.size.width > 0 && proxy.size.width < Self.miniWidth
        } action: { if narrow != $0 { narrow = $0 } }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > 0 && proxy.size.width < Self.tightWidth
        } action: { if tight != $0 { tight = $0 } }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > 0 && proxy.size.width < Self.snugWidth
        } action: { if snug != $0 { snug = $0 } }
        .onAppear { loadDraft(); pasteboardHasImages = UIPasteboard.general.hasImages }
        .onDisappear { putBack(waiting.takeBack()); saveDraft() }
        .onChange(of: waiting.isDue) { _, due in if due { sendDue() } }
        .sheet(isPresented: $showLibrary) {
            if let shown = library ?? opened {
                PromptLibrarySheet(library: shown, connected: connected, macHasIt: library != nil, boxText: draft, insert: insertPrompt)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            let has = UIPasteboard.general.hasImages
            if pasteboardHasImages != has { pasteboardHasImages = has }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            let has = UIPasteboard.general.hasImages
            if pasteboardHasImages != has { pasteboardHasImages = has }
        }
        // Reused across a chat switch: keep the old chat's words, load the new
        // chat's. (id is set on ChatView today, so this is belt-and-braces.)
        .onChange(of: remoteDraft) { _, r in applyRemoteDraft(r) }
        .onChange(of: chatID) { old, _ in
            draftPush?.cancel()
            blanks = []
            // What waited for a picture stays with the chat it was sent in, as words in its box.
            store(WaitingSends.words(waiting.messages, before: draft), in: old)
            waiting = WaitingSends()
            draft = UserDefaults.standard.string(forKey: Self.draftKey(chatID)) ?? ""
        }
        .onChange(of: editing?.seq) { was, now in if (was == nil) != (now == nil) { editChanged(now != nil) } }
        .modifier(MentionWatch(draft: draft, selection: selection, focused: focused.wrappedValue, asked: asked, note: noteMention) { q in
            let files = await findFiles?(q) ?? []
            if !Task.isCancelled { found = files }
        })
        .onChange(of: draft) { _, _ in
            if editing != nil { onEditText(draft); return }
            saveDraft()
            scheduleDraftPush()
            // Sent, set aside or cleared: its blanks went with it.
            if !blanks.isEmpty, draft.isEmpty { blanks = [] }
        }
        .onChange(of: dictation.transcript) { _, t in
            guard !dictationSpent else { return }
            if !t.isEmpty { draft = DictationWords.joined(base: dictationBase, dictated: t) }
        }
        .onChange(of: dictation.listening) { _, on in
            if on { dictationSpent = false; dictationBase = draft }
        }
    }
}

/// The composer's box: what you write and the mic in one rounded field. On the chat's page it has the panel's colour;
/// on the panel itself, a card's.
struct ComposerBox: ViewModifier {
    var fill: Color = Theme.panel
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content.background(fill, in: shape).overlay(shape.stroke(Theme.border))
    }
}

/// The composer's round send button.
struct ComposerSendMark: View {
    let ready: Bool
    let well: CGFloat
    var body: some View {
        Image(systemName: "arrow.up").superFont(15, weight: .bold)
            .frame(width: well, height: well)
            .background(ready ? Theme.accent : Theme.accentSoft, in: Circle())
            .foregroundStyle(ready ? Theme.accentFg : Theme.textTertiary)
    }
}

/// The composer for a place that asks one thing and has no chat yet (Today): the same box, mic and send button, without
/// the chat's attachments and agent settings. Return sends.
struct AskComposer: View {
    let connection: Connection
    let prompt: String
    @Binding var text: String
    let canSend: Bool
    let identifier: String
    let send: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var wellMetric: CGFloat = 34
    private var well: CGFloat { min(wellMetric, 46) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            HStack(spacing: 0) {
                TextField(prompt, text: $text)
                    .superFont(15.5).textFieldStyle(.plain).submitLabel(.send).onSubmit(send)
                    .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 7)
                    .frame(minHeight: well)
                    .accessibilityIdentifier(identifier)
                FieldMic(connection: connection, text: $text, size: well, inComposer: true)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .modifier(ComposerBox(fill: Theme.card))
            Button(action: send) { ComposerSendMark(ready: canSend, well: well) }
                .buttonStyle(.hoverPlain)
                .disabled(!canSend)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.panel)
        .modifier(FootFade())
    }
}

/// One soft ring round the mic when a dictation cue fires: red for start and a miss, grey for stop.
private struct DictationRing: View {
    let cue: DictationCue
    @State private var grown = false
    var body: some View {
        Circle()
            .stroke(cue == .stop ? Theme.textTertiary : Theme.danger, lineWidth: 2)
            .scaleEffect(grown ? 1.45 : 0.7)
            .opacity(grown ? 0 : 0.7)
            .onAppear { withAnimation(AppMotion.animation(.acknowledge)) { grown = true } }
            .accessibilityHidden(true)
    }
}

/// A video from the photo library, on its way to the Mac as a file. Kept as it
/// is when it fits the 25 MB the upload carries; otherwise made smaller first
/// (720p), so a minute-long clip still gets there instead of being refused.
enum PickedVideo {
    static let limit = 25 * 1024 * 1024

    struct Movie: Transferable {
        let url: URL
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
                let copy = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)
                try FileManager.default.copyItem(at: received.file, to: copy)
                return Movie(url: copy)
            }
        }
    }

    struct TooBig: LocalizedError {
        var errorDescription: String? { "That video is too long to send from the phone, even made smaller. Trim it in Photos and try again." }
    }

    static func load(_ item: PhotosPickerItem) async throws -> PickedFile {
        guard let movie = try await item.loadTransferable(type: Movie.self) else { throw TooBig() }
        defer { try? FileManager.default.removeItem(at: movie.url) }
        let size = (try? movie.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        let (thumb, secs) = await poster(movie.url)
        if size > 0, size <= limit {
            return PickedFile(name: "video-\(stamp).\(movie.url.pathExtension)", data: try Data(contentsOf: movie.url),
                              thumbnail: thumb, duration: secs)
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: movie.url), presetName: AVAssetExportPreset1280x720)
        else { throw TooBig() }
        try await export.export(to: out, as: .mp4)
        let data = try Data(contentsOf: out)
        guard data.count <= limit else { throw TooBig() }
        return PickedFile(name: "video-\(stamp).mp4", data: data, thumbnail: thumb, duration: secs)
    }

    /// The first frame, small, and the length in seconds.
    static func poster(_ url: URL) async -> (UIImage?, Double?) {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 240, height: 240)
        let image = try? await gen.image(at: .zero).image
        let secs = (try? await asset.load(.duration))?.seconds
        return (image.map { UIImage(cgImage: $0) }, secs.flatMap { $0.isFinite ? $0 : nil })
    }
}

/// A file picked for the agent: kept whole until send, then uploaded to the
/// Mac in slices and handed over as a path.
struct PickedFile: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let data: Data
    /// A video's first frame and length, for the composer's chip; nil for other files.
    var thumbnail: UIImage? = nil
    var duration: Double? = nil

    static func clock(_ s: Double) -> String {
        let t = Int(s.rounded()); return String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// The agent's brand mark — Claude's spark (its own orange) for Claude, Codex's
/// own mark (OpenAI's blossom as a cloud with a >_ prompt, tinted) for Codex,
/// Antigravity's arch (tinted) for Antigravity — so which backend a chat runs
/// on is legible at a glance, in the Agent pill and its menu. Assets are the
/// real vector paths (Simple Icons / LobeHub) in the catalog (ClaudeMark /
/// CodexMark / AntigravityMark), not redrawn.
struct ProviderMark: View {
    let provider: String
    var size: CGFloat = 14
    var body: some View {
        if provider == "codex" {
            Image("CodexMark").renderingMode(.template).resizable().scaledToFit()
                .frame(width: size, height: size).foregroundStyle(Theme.textSecondary)
        } else if provider == "antigravity" {
            Image("AntigravityMark").renderingMode(.template).resizable().scaledToFit()
                .frame(width: size, height: size).foregroundStyle(Theme.textSecondary)
        } else {
            Image("ClaudeMark").renderingMode(.original).resizable().scaledToFit()
                .frame(width: size, height: size)
        }
    }
}

/// The little "send now / send when it finishes" menu shown on a long-press of
/// Send. Inline (an overlay), not a system context menu, so the keyboard is not
/// dismissed while you decide.
private struct SendMenu: View {
    let onSave: () -> Void
    let onLater: () -> Void
    let onNow: () -> Void
    var onStop: (() -> Void)? = nil
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onSave) {
                Label("Save for later", systemImage: "bookmark")
                    .superFont(14).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .accessibilityIdentifier("save-for-later")
            Divider()
            Button(action: onLater) {
                Label("Send when it finishes", systemImage: "clock")
                    .superFont(14).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
            }
            Divider()
            Button(action: onNow) {
                Label("Send now", systemImage: "arrow.up")
                    .superFont(14).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
            }
            if let onStop {
                Divider()
                Button(action: onStop) {
                    Label("Stop the agent", systemImage: "stop.fill")
                        .superFont(14).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                }
                .accessibilityIdentifier("send-menu-stop")
            }
        }
        .buttonStyle(.hoverPlain)
        .foregroundStyle(Theme.textPrimary)
        .frame(width: 230)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        // Tap anywhere else to dismiss, without stealing the keyboard.
        .background(
            Color.clear
                .frame(width: 3000, height: 3000)
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
        )
        .fixedSize()
    }
}


/// Lays its children out left to right, starting a new line when one does not
/// fit — the Mac's pill row, which wraps rather than scrolls.
struct PillFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { y += line + lineSpacing; x = 0; line = 0 }
            x += s.width + spacing
            line = max(line, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { y += line + lineSpacing; x = bounds.minX; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            line = max(line, s.height)
        }
    }
}

// MARK: - Sketch

/// Draw something and attach it: a sketch of a layout, an arrow on a screen, a
/// diagram. A white page with Apple's pen tools (finger or Pencil); Attach turns
/// it into a picture in the composer, exactly as a photo would be.
struct SketchSheet: View {
    let onDone: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var canvas = PKCanvasView()
    @State private var empty = true

    var body: some View {
        NavigationStack {
            SketchCanvas(canvas: canvas, empty: $empty)
                .background(Color.white)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Sketch")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 18) {
                            Button { canvas.undoManager?.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                                .accessibilityLabel("Undo")
                            Button { canvas.undoManager?.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                                .accessibilityLabel("Redo")
                            Button { canvas.drawing = PKDrawing(); empty = true } label: { Image(systemName: "trash") }
                                .accessibilityLabel("Clear")
                                .disabled(empty)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Attach") {
                            if let data = Self.render(canvas) { onDone(data) }
                            dismiss()
                        }
                        .bold()
                        .disabled(empty)
                    }
                }
        }
        .interactiveDismissDisabled(!empty)
    }

    /// The drawing on white, cropped to what was drawn with a margin, as a JPEG.
    static func render(_ canvas: PKCanvasView) -> Data? {
        let drawing = canvas.drawing
        guard !drawing.strokes.isEmpty else { return nil }
        let pad: CGFloat = 24
        var rect = drawing.bounds.insetBy(dx: -pad, dy: -pad)
        // Never smaller than a third of the page, so a single dot still has room.
        let page = canvas.bounds
        rect = rect.union(CGRect(x: rect.midX - page.width / 6, y: rect.midY - page.height / 6,
                                 width: page.width / 3, height: page.height / 3))
        let scale = UIScreen.main.scale
        // Drawn in light mode: a white page with black ink whatever the phone's appearance.
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: rect, scale: scale)
        }
        guard let ink else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: rect.size))
            ink.draw(at: .zero)
        }
        return image.jpegData(compressionQuality: 0.9)
    }
}

private struct SketchCanvas: UIViewRepresentable {
    let canvas: PKCanvasView
    @Binding var empty: Bool

    func makeCoordinator() -> Coordinator { Coordinator(empty: $empty) }

    func makeUIView(context: Context) -> PKCanvasView {
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .white
        canvas.isOpaque = true
        canvas.overrideUserInterfaceStyle = .light
        canvas.tool = PKInkingTool(.pen, color: .black, width: 4)
        canvas.delegate = context.coordinator
        let picker = context.coordinator.picker
        picker.overrideUserInterfaceStyle = .light
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ v: PKCanvasView, context: Context) {}

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let picker = PKToolPicker()
        var empty: Binding<Bool>
        init(empty: Binding<Bool>) { self.empty = empty }
        func canvasViewDrawingDidChange(_ v: PKCanvasView) {
            let now = v.drawing.strokes.isEmpty
            if empty.wrappedValue != now { empty.wrappedValue = now }
        }
    }
}

/// An agent attached to the Conductor's box (the Mac's `AgentAttachment`): its tile, id, title and state dot,
/// with an × to take it off.
struct AgentAttachmentChip: View {
    let chip: AgentChips.Chip
    var onRemove: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let topic = chip.topic.flatMap(AgentTopic.init(rawValue:)) ?? .default
        let tint = chip.key != nil ? topic.tint : nil
        HStack(spacing: 6) {
            AgentTile(topic: topic, size: 20)
            Text(chip.ref)
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .foregroundStyle(tint ?? Theme.textSecondary)
                .brightness(tint == nil ? 0 : (scheme == .dark ? 0.12 : -0.16))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill((tint ?? Color.gray).opacity(tint == nil ? 0.14 : (scheme == .dark ? 0.18 : 0.13))))
                .fixedSize()
            Text(chip.title.isEmpty ? "Untitled" : chip.title)
                .superFont(12.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: 220, alignment: .leading)
            if let g = chip.group.flatMap(AgentGroup.init(rawValue:)) {
                Circle().fill(CD.color(g)).frame(width: 7, height: 7)
            }
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill").superFont(14)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .accessibilityLabel("Remove agent \(chip.ref)")
            .accessibilityIdentifier("agent-attachment-remove")
        }
        .padding(.leading, 6).padding(.trailing, 2).padding(.vertical, 3)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent \(chip.ref) \(chip.title)")
        .accessibilityIdentifier("agent-attachment")
    }
}

/// Follows the cursor for an @, and asks for its files once the typing pauses. Its own modifier: one more in the
/// composer's body and the type checker gave up.
private struct MentionWatch: ViewModifier {
    let draft: String
    let selection: TextSelection?
    let focused: Bool
    let asked: MentionRules.Asked?
    let note: () -> Void
    let find: (String) async -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: draft) { _, _ in note() }
            .onChange(of: selection) { _, _ in note() }
            .onChange(of: focused) { _, _ in note() }
            .task(id: asked?.query) {
                guard let q = asked?.query else { return }
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                await find(q)
            }
    }
}
