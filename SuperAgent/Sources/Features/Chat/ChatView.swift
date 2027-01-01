import GameController
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One conversation, rendered the way the desktop renders it: user bubbles in
/// the accent colour, assistant replies as Markdown, consecutive tool steps
/// collapsed into one row, approvals as cards, a footer per turn.
struct ChatView: View {
    /// How this chat pushes a screen of its own. RootView owns the path; the
    /// agent's `open_file` is the only thing that needs it so far.
    var push: ((FileRef) -> Void)?
    /// How this chat opens Files or Todo on its own stack (from the ⋯ menu).
    var openPanel: ((WorkspacePanel) -> Void)?
    @Environment(\.inSplitTile) private var inSplitTile
    @Environment(\.conductorPaneBack) private var paneBack
    @Environment(\.sidebarBeside) private var sidebarBeside
    @Environment(\.agentsBeside) private var agentsBeside
    @Environment(\.conductorFeed) private var sharedFeed
    /// Without the agents list beside: what ConductorSummary last heard, for the decision card (DecisionBar).
    @State private var ownFeed = ConductorFeed()
    @Environment(\.openAgentOnTop) private var openAgentOnTop
    /// Pushed on a stack (a phone, a folded Duo): there is somewhere to go Back to.
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss
    /// The chat's own width: wide enough, the Conductor's agents sit in a slim column beside it, else a strip above.
    @State private var chatWidth: CGFloat = 0
    /// The round icon buttons hold a glyph that grows with the text size;
    /// the well has to grow with it or the glyph spills over the circle.
    @ScaledMetric(relativeTo: .subheadline) private var well: CGFloat = 34

    let connection: Connection
    let chat: WireChat
    let workspace: WireWorkspace
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    // The draft lives in the Composer now, so a keystroke never re-renders this
    // view (and with it the whole transcript). See Composer.draft.
    @State private var error: String?
    /// The conversation column's height, so the Conductor card can take most of it, not of the screen.
    @State private var columnHeight: CGFloat = 0
    /// The Conductor's agents, as ConductorSummary last fetched them, for the navigation bar's summary.
    @State private var conductorState: WireConductorState?
    @State private var attachments: [Attachment] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    /// A picture dragged over the conversation (from Photos, Files or Safari beside it on an iPad).
    @State private var dropTargeted = false
    /// Agents dropped on the Conductor's chat from the list beside it (AgentChips.Chip), waiting in the box.
    @State private var droppedAgents: [AgentChips.Chip] = []
    @State private var agentDropTargeted = false
    @State private var photosLoading = 0
    @State private var files: [PickedFile] = []
    @State private var uploadStatus: String?
    @State private var backgroundTasks: [WireBackgroundTask] = []
    @State private var dictation = Dictation()
    /// A hardware keyboard connected (an iPad's Magic Keyboard, a Bluetooth
    /// one) means there is no real on-screen keyboard about to cover the
    /// composer — only the system's own thin shortcuts strip floating above
    /// it. SwiftUI's automatic keyboard-avoidance does not know that: it
    /// still reserves room as though the full software keyboard were coming,
    /// so focusing the composer shoved the whole conversation upward for
    /// nothing. Tracked here so `conversation` can turn that avoidance off
    /// exactly when it would otherwise lie.
    @State private var hardwareKeyboardAttached = KeyboardRoom.hardwareAttached
    /// A real keyboard is on screen, whatever GameController says is attached
    /// — see KeyboardRoom. The conversation always makes room for that one.
    @State private var keyboardOnScreen = false
    /// The keyboard's frame, when it last moved, covered only a strip: the
    /// shortcuts bar a Magic Keyboard leaves. That is a hardware keyboard,
    /// whatever GameController says — and GameController is not always ready
    /// to say when the chat appears, which left a strip's worth of empty room
    /// under the composer on an iPad with a Magic Keyboard.
    @State private var keyboardStrip = false
    /// The dictated text that has already been dealt with. Speech results are
    /// asynchronous, and the last one — often the final, tidied-up version —
    /// lands AFTER you have tapped send. That put the message you just sent
    /// straight back into the composer, under its own bubble.
    /// True once a send has consumed what dictation produced. Cleared when a
    /// new dictation starts; see the transcript observer.
    /// The board beside the conversation, iPad only. On a phone Todo pushes.
    @State private var boardShown = false
    /// The message the next send answers, WhatsApp-style. Nil for a plain send.
    @State private var replyTarget: ReplyQuote?
    /// Whether the transcript is showing its end, read from the scroll
    /// geometry rather than from a sentinel view appearing and disappearing.
    @State private var atBottom = true
    /// Whether arriving rows should keep the view at the end. Deliberately not
    /// `atBottom`: that one goes false for a frame every time a batch lands,
    /// because the content grows before the anchor has moved the offset, and
    /// following it would strand a cold open halfway up the transcript — the
    /// bug this exists to stop. Only the reader's own scrolling changes it.
    @State private var following = true
    /// The transcript has been laid out at its end once: until then it is not drawn. When the rows
    /// first land (the transcript is built off the main thread, after the view appears) the bottom
    /// anchor put them one top inset (258 pt on an iPhone Duo) above the end for a frame and then
    /// corrected itself: a flash of older messages on every open of the Conductor. Flips once per
    /// open; a short fallback in `events` shows it whatever happens.
    @State private var landed = false
    /// Which view the probe's samples come from (a foldable can hold two of one chat).
    @State private var probeView = String(UUID().uuidString.prefix(4))
    /// A reference, not a value: flipping it must not itself redraw the view.
    @State private var rebuildGate = RebuildGate()
    /// Scroll measurements that actions read but `body` never does. Keeping them
    /// in `@State` re-evaluated `ChatView.body` (and its `.toolbar`) on every
    /// point of scroll or content-height change, feeding a synchronous layout
    /// loop in `CA::Transaction::commit` (0x8BADF00D, build 211).
    @State private var scrollMetrics = ScrollMetrics()
    @State private var position = ScrollPosition()
    /// Keeps the reader's place when older rows are added above it (see PrependKeeper).
    @State private var prependKeeper = PrependKeeper()
    /// Set once the divider has been dragged. The cap that keeps the
    /// conversation readable is a default, not a rule: if you deliberately
    /// pull the page bigger, it goes bigger.
    @State private var pageResized = false
    @State private var showBrowserSheet = false
    @State private var showRemote = false
    /// Full screen, like a stream: the page or simulator fills the phone, the
    /// conversation floats over it (FloatingChat) and the composer stays.
    @State private var theater = false
    /// The proportions of the page and of the simulator's screen, as their
    /// last frames had them: the small pictures are cut to the same shape.
    @State private var pageAspect: CGFloat?
    @State private var simAspect: CGFloat?
    @State private var showTasks = false
    @State private var renaming = false
    @State private var newTitle = ""
    /// The docked page above the chat. Defaults to shown when the Mac has one
    /// open; hidden again is remembered per conversation.
    /// Hidden by hand, remembered per conversation. It used to be plain view
    /// state, so it came back the moment the Mac pushed the next browser frame
    /// — and with it the polling, and a pane parked back in the Mac's window.
    /// Hiding a page should stay hidden and cost nothing until you ask for it.
    @State private var pageHidden = false
    /// Hidden by hand for this conversation, like the page above it.
    @State private var simHidden = false
    @State private var pageFraction: CGFloat = 0.46
    @State private var dragStart: CGFloat?
    /// How far the divider has been dragged, while it is being dragged.
    ///
    /// The split itself is only written on release. Writing it on every frame
    /// re-laid out the transcript each time — and the transcript is a non-lazy
    /// stack of every message in the conversation, because that is what stopped
    /// it blanking. Re-measuring and re-wrapping all of it sixty times a second
    /// is the jank. The divider follows your finger; the panes settle when you
    /// let go.
    @State private var dragBy: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    /// The transcript's width once it has stopped changing; see SettledWidth.
    @State private var settledWidth = SettledWidth()
    @Environment(\.horizontalSizeClass) private var width
    @State private var showBranches = false
    @State private var creating = false
    @FocusState private var composerFocused: Bool
    /// A request sheet took the cursor, or it was up when the chat wanted it: back once the sheet has gone.
    @State private var cursorOwed = false
    /// Seen once already: coming back to it (Back from an agent) is not
    /// opening it, and does not call the keyboard up again.
    @State private var openedOnce = false
    /// Conversations left at least once this run: a new ChatView is built each time one is
    /// pushed again, so the memory has to outlive the view.
    @MainActor private static var visited = Set<String>()
    /// On screen, not under another screen in the stack.
    @State private var onScreen = false

    private var transcript: Transcript { connection.transcripts[chat.id] ?? Transcript() }
    /// Rebuilt when the transcript actually changes — not on every layout pass.
    /// SwiftUI evaluates `body` constantly (a keystroke, a streamed word, a
    /// scroll); regrouping every event each time froze long conversations.
    @State private var turns: [Turn] = []
    /// A reply that has just finished streaming, shown in the tail until the
    /// rebuilt transcript has its own row for it (see `tail`).
    @State private var finished: String?
    /// Sent while the agent was still answering; see ConversationOrder.
    @State private var queuedTurns: [Turn] = []
    /// Set while someone reads further up: where the list of rows begins (ReadBack). Nil: the newest few hundred.
    @State private var reading: ReadBack?
    /// The last row laid out while reading further up; nil when that is the newest (TurnWindow.between).
    @State private var windowEnd: String?
    @State private var actions = MessageActions()
    /// A pin was tapped and the pages up to it are on their way.
    @State private var finding = false
    @State private var foundRow: String?
    /// A pinned message that is only in the Mac's own copy of the chat.
    @State private var pinText: SelectedText?
    /// Something asked for here that cannot be, and why.
    @State private var notice: String?
    /// A conversation that froze the app lately (HangGuard) lays out far less,
    /// until asked for more: a cap on how much is on screen is a cap on how long
    /// the main thread can be held.
    @State private var safeMode = false
    /// How tall the keyboard is while it is up, to know how much room is left above it.
    @State private var keyboardHeight: CGFloat = 0
    /// How much of the screen a hardware keyboard's strip covers (0: none). The window keeps its full height under
    /// it (KeyboardStripRoom), so on an iPad the composer steps up by this much to sit just above it.
    @State private var stripCover: CGFloat = 0
    /// Little room above the keyboard (a Duo's short screen, a phone on its side):
    /// the title bar and the strips above the composer give way to the messages.
    private var squeezed: Bool {
        #if DEBUG
        // `-squeeze`: as if the screen were short, to look at it on a tall one.
        if ProcessInfo.processInfo.arguments.contains("-squeeze") { return keyboardOnScreen }
        #endif
        return keyboardOnScreen && keyboardHeight > 0 && UIScreen.main.bounds.height - keyboardHeight < 480
    }
    private var initialTurns: Int { safeMode ? 6 : 14 }
    /// The newest turns are laid out by how much they SAY, not only how many:
    /// forty turns of long replies took the main thread past the ten seconds
    /// iOS allows (the app was killed, 0x8BADF00D, 2026-10-24 and 26) while
    /// forty short ones are nothing. The cut falls between rows, not turns (see
    /// TurnWindow). 8 000, not 16 000: on a simulator with a real conversation
    /// (two turns, 110 000 characters) the app-switcher snapshot cost 1.26 s of
    /// main thread at 16 000 before rows were cut, 0.47 s with them, and 0.31 s,
    /// the cost of an empty chat, at 8 000.
    private var textBudget: Int { safeMode ? 3_000 : 5_000 }
    private var readingCap: Int { safeMode ? 12_000 : TurnWindow.readingCap }
    /// Rows, not turns: a turn is everything the agent did for one message and
    /// can be most of the conversation, so the cut falls inside it if it must.
    private var leastItems: Int { safeMode ? 4 : 8 }
    /// Events older than this are not even grouped: the phone keeps the newest few hundred.
    private static let eventCap = 600
    /// The rows that are laid out; see TurnWindow.
    private var window: TurnWindow.Result {
        if let windowFloor, !turns.isEmpty { return TurnWindow.between(turns, floor: windowFloor, end: windowEnd) }
        return TurnWindow.visible(turns, maxTurns: initialTurns, budget: textBudget, leastItems: leastItems)
    }
    /// The oldest row laid out when the reader began to scroll, or when they last asked for more.
    /// Until they are back at the end, a new row arriving must not drop the oldest ones (the page
    /// jumped 2 142 pt under a flick, 2026-12-28); at the end it can.
    @State private var windowFloor: String?
    /// Every picture in the conversation, for the viewer's swipe.
    @State private var gallerySources: [ChatImageSource] = []
    private var chatGallery: ChatGallery {
        let c = connection
        let id = chat.id
        return ChatGallery(connection: c, sources: gallerySources,
                           markdownLoader: { path in await ChatGallery.fetchMarkdownFile(c, chatId: id, path: path) })
    }
    @State private var tasks: [TaskItem] = []
    /// WireEvent.id of every message that should show its own timestamp —
    /// see MessageTimeGroups.
    @State private var timeIds: Set<String> = []
    /// Opened from a Needs you card: the open request glows for a moment.
    @State private var highlightRequest = false
    /// Came here for a request: until then its card is looked for as the chat's events arrive (showBuriedRequest).
    @State private var requestWanted: (id: String?, until: Date)?
    @State private var answering: RequestToAnswer?
    /// Which of the agent's questions have been answered, and with what.
    @State private var askAnswers: AskAnswers.Map = [:]
    /// The Mac's word on questions settled elsewhere (its card, Main's relayed copy, the agent's own
    /// chat): laid over `askAnswers` (AskLink, `conductor: 6`).
    @State private var macAsks: (answers: AskAnswers.Map, notes: AskLink.Notes) = ([:], [:])
    /// The conversation's own reading with the Mac's laid over it.
    private var shownAskAnswers: AskAnswers.Map {
        askAnswers.merging(macAsks.answers) { mine, mac in mine.merging(mac) { a, _ in a } }
    }
    /// The agent's last finished message, so a stream it replaced is not shown twice.
    @State private var lastReply: String?
    @State private var approvals = ApprovalStates()
    @State private var answerRest = AnswerRest()
    /// Working while the Mac says this chat's agent process is alive (`live`,
    /// pushed on start/exit), or while text is streaming / a send is in flight.
    /// The last event alone was wrong: a turn that ended without a turn_end
    /// (interrupted, crashed) kept the spinner on for good.
    private var isWorking: Bool {
        if connection.stream(chat.id).active { return true }
        if transcript.outbox.contains(where: { $0.status == .sending }) { return true }
        return connection.chats.first { $0.id == chat.id }?.live ?? false
    }

    private var isConductorMain: Bool { connection.chats.first(where: { $0.id == chat.id })?.isConductorMain == true }

    /// The chat lit up while an agent card hovers over it, naming the agent that will be attached.
    private var agentDropHighlight: some View {
        let name = AgentChips.dragging.map(\.ref)
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                Label(name.map { "Drop to attach \($0)" } ?? "Drop to attach the agent", systemImage: "paperclip")
                    .superFont(15, weight: .semibold).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("agent-drop-target")
            }
            .padding(8)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    private func chatDrop(agents: Bool) -> ChatDrop {
        ChatDrop(picture: $dropTargeted, agent: $agentDropTargeted, takesAgents: agents, onImages: addDroppedImages, onAgents: addDroppedAgents)
    }

    /// The Conductor's messages and message box: an agent card let go here goes in the box as a chip (the Mac's
    /// drop). Not the agents' column or strip on the same page, so a card put back down there attaches nothing.
    /// It takes pictures too: the innermost drop target gets everything, the one around it never sees it.
    @ViewBuilder
    private func agentDropZone(_ content: some View) -> some View {
        if isConductorMain {
            content
                .onDrop(of: [AgentChips.dragType, .image], delegate: chatDrop(agents: true))
                .overlay { if agentDropTargeted { agentDropHighlight } }
                .animation(AppMotion.animation(.press), value: agentDropTargeted)
        } else {
            content
        }
    }

    private func addDroppedImages(_ images: [NSItemProvider]) {
        Task { @MainActor in
            for p in images {
                let data: Data? = await withCheckedContinuation { done in
                    _ = p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in done.resume(returning: d) }
                }
                if let data, let a = Attachment(imageData: data) { attachments.append(a) }
            }
            Haptics.tap()
        }
    }

    private func addDroppedAgents(_ providers: [NSItemProvider]) {
        Task { @MainActor in
            let chips = await AgentChips.load(providers)
            AgentChips.dragging = nil
            guard !chips.isEmpty else { return }
            withAnimation(AppMotion.animation(.navigation)) {
                for c in chips { droppedAgents = AgentChips.attach(droppedAgents, c) }
            }
            Haptics.tap()
        }
    }

    var body: some View {
        events(sheets(OwnStack { chrome }))
            // Drop a picture anywhere on the conversation: it joins the message being written, as on the Mac.
            // Agent cards land on the chat itself (`agentDropZone`).
            .onDrop(of: [.image], delegate: chatDrop(agents: false))
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            Label("Drop to attach", systemImage: "photo.badge.plus")
                                .superFont(15, weight: .semibold).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(AppMotion.animation(.press), value: dropTargeted)
            .overlay(alignment: .topTrailing) {
                if inSplitTile { cornerMore.padding(2) }
            }
    }

    /// `body` split into stages on purpose. As one chained expression, with the
    /// composer's focus binding threaded through it, the type checker gave up.
    private var chrome: some View {
        VStack(spacing: 0) {
            if let paneBack { paneHeader(back: paneBack) }
            if paneMore { paneMoreRow }
            // With the room, the page goes BESIDE the conversation, which is
            // what the Mac does. On a phone there is no room, so it docks above
            // and the keyboard takes it back.
            if regular, !wide, boardShown {
                boardSide.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if wide, boardShown {
                // The thing being built sits between the sidebar and the
                // conversation, as it does on the Mac: what you are looking at
                // in the middle, what you say about it down the right.
                //
                // While the divider is being dragged, only the mirror follows
                // the finger. Re-wrapping every line of a long transcript at a
                // new width on every frame of a drag is what made this janky —
                // so the conversation keeps its width until the finger lifts,
                // and pays for one re-wrap instead of a hundred and twenty a
                // second. Shrinking the mirror briefly bares a strip of panel
                // where the conversation will land; it is gone on release.
                let livePane = dragStart == nil
                    ? paneWidth
                    : max(320, min(paneWidth + dragBy, containerWidth - 380))
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: paneWidth + 18)
                        OwnStack { conversation }
                    }
                    mirror.frame(width: livePane).frame(maxHeight: .infinity)
                    sideDivider.frame(maxHeight: .infinity).offset(x: livePane)
                }
            } else {
                // Typing with a page up: the page takes the room and the messages
                // step aside (see typingOverMirror), so you see what you're
                // talking about while you write.
                // The page or simulator is picture in picture over the
                // conversation (pip, in `conversation`), on an iPad as on a
                // phone, and takes the screen only when asked to: full screen,
                // with the conversation floating over it instead. It used to
                // take a column of its own on an iPad, which left the
                // conversation a strip beside a page you were mostly not
                // looking at.
                if theater, pageShown, !(theaterSim && simShown) {
                    mirrorPage
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .bottomTrailing) { floatingChat }
                } else if theater, simShown {
                    mirrorSim
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .bottomTrailing) { floatingChat }
                }
                OwnStack { conversation }
            }
        }
            .background(Theme.content)
            // Only the rounded width is needed (iPad two-column threshold and
            // PiP scale). Reading height or unrounded subpixel changes via a
            // background GeometryReader re-ran ChatView.body and its toolbar on
            // every navigation-bar / safe-area adjustment.
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { _, w in
                if abs(w - containerWidth) >= 2 { containerWidth = w }
            }
            // The Conductor's strip is the header: the bar over it carries the native Back and ⋯ and names the project
            // (the strip shows only its icon). A folded Duo's side column has no room for a title.
            .navigationTitle(stripIsHeader ? (sideColumn ? "" : workspace.name) : chat.title ?? "Conversation")
            .navigationBarTitleDisplayMode(.inline)
            // An agent in the Conductor's right pane has its own header: its pin and ⋯ in the shared bar sat
            // beside the Conductor chat's own, two of each with no way to tell them apart.
            .toolbar {
                // The Conductor's chat with its strip as the header: the system bar carries the native Back (leading,
                // with the edge swipe) and ⋯ (which holds Pin and Tasks there); on a folded Duo that bar sits in the
                // side status column. The strip keeps the project icon and the cards (2026-12-21: "native back button").
                if stripIsHeader { ToolbarItem(placement: .topBarTrailing) { moreMenu } }
                else if paneBack == nil { chatToolbar }
            }
            // Here, not on the title itself: an alert hung on a toolbar item does not
            // reliably run its buttons.
            .alert("Rename conversation", isPresented: $renaming) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let wanted = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !wanted.isEmpty else { return }
                    Task {
                        do { try await connection.renameChat(chatId: chat.id, title: wanted) }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            // Full screen owns the phone: no navigation or status bar over it.
            // Not hidden when short of room: on a folded Duo this bar is also
            // what puts Back, Pin and ⋯ in the side rail, and hiding it left no
            // way out of the conversation. The strips above the composer give
            // way instead.
            // Kept for the Conductor's chat too: its Back is the system's own, in every posture (2026-12-21).
            .toolbar(theater ? .hidden : .automatic, for: .navigationBar)
            // The clock stays in full screen: its place at the top is kept free either way.
            // The simulator asked for from here is there: on screen, whatever was put away before.
            .onChange(of: simAttached) { _, there in
                guard there, connection.panelsState.simWanted == chat.id else { return }
                connection.panelsState.simWanted = nil
                setSimHidden(false)
                if !regular { setPageHidden(true) }
            }
            // Nothing left to watch (closed on the Mac, put away here, or the
            // phone turned wide): back to the conversation.
            .onChange(of: pageShown || simShown) { _, watching in
                if !watching, theater { theater = false }
            }
    }

    private func sheets(_ view: some View) -> some View {
        view
            .environment(\.openAgent, { id in openPanel?(WorkspacePanel(kind: .conductor, workspace: workspace, cue: id)) })
            .sheet(isPresented: $showBranches) { BranchSheet(connection: connection, workspace: workspace) }
            .sheet(isPresented: $showBrowserSheet) {
                BrowserSheet(connection: connection, chat: chat) { data in
                    if let a = Attachment(imageData: data) { attachments.append(a) }
                }
            }
            .fullScreenCover(isPresented: $showRemote) {
                RemoteControlView(connection: connection) { showRemote = false }
            }
            .sheet(isPresented: $showTasks) {
                TasksView(tasks: tasks, onWorkOn: { send(text: $0, fromComposer: false) })
            }
    }

    /// Its own function: one more modifier in `events` and the type checker gave up.
    private func askPolling(_ view: some View) -> some View {
        view
            // A question answered on the Mac (an agent's card, its chat) adds nothing to THIS chat:
            // ask the Mac again every 8 s while one here is still open, only on screen and foreground.
            .task(id: [chat.id, "asks", scenePhase == .active ? "active" : "bg"].joined(separator: "#")) {
                guard scenePhase == .active, connection.conductorLevel >= 6 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(8))
                    let asks = AskLink.asks(in: transcript.events)
                    // A copy the Mac settled without a pick ("No longer open") is asked about too: it
                    // can open again (AskLink.stillAsking).
                    let open = AskLink.stillAsking(asks, local: askAnswers, mac: macAsks.answers)
                    if open, connection.state == .connected { refreshMacAsks() }
                }
            }
    }

    private func events(_ view: some View) -> some View {
        askPolling(view)
            .onAppear {
                // Each appearance: a view made earlier (a foldable's column) may have shown long ago,
                // with nothing in it. Already laid out at its end: drawn at once.
                let m = scrollMetrics
                if m.contentHeight > 40 && ScrollFollowPolicy.alreadyAtEnd(gap: m.gapToEnd) { landed = true }
                else { hideUntilLanded() }
                ScrollProbe.open(chat.id, view: probeView)
                // What shows on appearing, before any layout changes (coming back: often none does).
                if m.contentHeight > 0 {
                    ScrollProbe.note(chat.id, view: probeView, m.gapToEnd ?? 0, m.contentHeight, m.top, drawn: landed)
                }
                connection.subscribe(chatId: chat.id)
                safeMode = HangGuard.recentHangs(in: chat.id) > 0
                HangGuard.shared.setOpen(chat.id)
                setUpHistory()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-composerStudyAttachment"), attachments.isEmpty,
                   let data = UIImage(systemName: "photo")?.pngData(),
                   let attachment = Attachment(imageData: data) {
                    attachments = [attachment]
                    files = [PickedFile(name: "layout-notes.txt", data: Data("Sample attachment".utf8))]
                }
                #endif
                rebuild()
                loadHidden()
                markRead()
                showRequestIfAsked()
            }
            .onChange(of: app.focusRequestChatId) { _, _ in showRequestIfAsked() }
            .answersRequest($answering, on: connection)
            // Off screen is off the wire: see Connection.watching. Coming back
            // resubscribes from lastSeq and catches up on whatever it missed.
            .onDisappear {
                connection.unsubscribe(chatId: chat.id)
                HangGuard.shared.setOpen(nil)
            }
            // Poll the running-jobs pills ONLY while the app is foreground and
            // this chat is on screen. Keyed on scenePhase so backgrounding
            // cancels it — a poll every 2s is small, but "ask for nothing when
            // you can see nothing" is the rule, and this was asking in the
            // background until iOS suspended it.
            .task(id: [chat.id, scenePhase == .active ? "active" : "bg"].joined(separator: "#")) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    if connection.state == .connected {
                        let next = (try? await connection.backgroundTasks(chatId: chat.id)) ?? backgroundTasks
                        // Only assign when it actually changed. A @State write
                        // always re-renders, and re-rendering this view re-lays-out
                        // the whole non-lazy transcript — every 2s, for nothing,
                        // which on an iPad's big screen is a visible hitch that
                        // makes typing and tapping feel slow.
                        if next != backgroundTasks { backgroundTasks = next }
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            // Being in a conversation is reading it, so the mark keeps pace
            // with what arrives rather than stopping where you came in.
            .onChange(of: connection.chats.first(where: { $0.id == chat.id })?.updatedAt) { _, _ in markRead() }
            // Both move on every appended event, so this ran rebuild — a full
            // pass over every event in the conversation — twice per event.
            .onChange(of: [transcript.lastSeq, transcript.events.count]) { _, _ in scheduleRebuild() }
            .modifier(ChatHistoryWatch(connected: connection.state == .connected && connection.historyLevel >= 1, working: isWorking,
                                       changes: connection.historyState.changes[chat.id] ?? 0, pinText: $pinText, notice: $notice,
                                       refresh: { await connection.refreshHistory(chatId: chat.id) }, back: linkBack))
            // The stream ends in the same update as the message that replaces
            // it lands; hold the words on screen until that message has a row.
            .onChange(of: connection.stream(chat.id).active) { was, now in
                if was, !now {
                    let text = rebuildGate.streamed
                    rebuildGate.streamed = ""
                    finished = text.isEmpty ? nil : text
                    scheduleRebuild()
                } else if now {
                    finished = nil
                }
            }
            // Another agent has other accounts.
            .onChange(of: connection.chats.first(where: { $0.id == chat.id })?.provider) { _, _ in
                if connection.state == .connected { Task { await connection.loadAccounts(chatId: chat.id) } }
            }
            // A turn spends allowance: read the accounts again when it ends.
            .onChange(of: isWorking) { _, working in
                if !working, connection.state == .connected {
                    Task { await connection.loadAccounts(chatId: chat.id) }
                }
            }
            .onChange(of: connection.state) { _, s in if s == .connected { connection.catchUp(chatId: chat.id) } }
            // Which browser this conversation uses can change on the Mac while
            // the phone is away, so it is asked for each time the chat opens.
            .task(id: connection.state == .connected) {
                if connection.state == .connected {
                    // Side by side: either can take a while on a slow relay.
                    async let browsers: Void = connection.loadBrowserChoices(chatId: chat.id)
                    async let accounts: Void = connection.loadAccounts(chatId: chat.id)
                    async let saved: Void = connection.loadSaved(chatId: chat.id)
                    _ = await (browsers, accounts, saved)
                    // Opening a chat is looking at it: a finished Conductor agent may close once seen.
                    await connection.conductorSeen(chatId: chat.id)
                }
            }
            .onChange(of: pickerItems) { _, items in loadPicked(items) }
            // Dictation now writes into the composer's own draft; see Composer.
            // The agent called `open_file`. Show it, as the Mac just did — but
            // only while this chat is the one on screen, so a file asked for by
            // a conversation you have left does not open over the one you moved
            // to. The transcript still says it was opened either way.
            .onChange(of: connection.openFileRequest) { _, req in openIfOurs(req) }
            .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
    }

    /// The agent called `open_file`. Show it, as the Mac just did — but only
    /// while this chat is the one on screen, so a file asked for by a
    /// conversation you have left does not open over the one you moved to. The
    /// transcript keeps its card either way.
    private func openIfOurs(_ req: OpenFileRequest?) {
        guard let req, req.chatId == nil || req.chatId == chat.id else { return }
        connection.openFileRequest = nil
        push?(FileRef(workspaceId: req.workspaceId, path: req.path, chatId: chat.id))
    }

    /// Extracted from `body`: with the composer's focus binding threaded
    /// through, the whole view was one expression too large for the type
    /// checker to finish.
    @ViewBuilder
    private func transcript(proxyless _: Bool = true) -> some View {
        ScrollView {
            // Not lazy, deliberately. A LazyVStack only measures rows as it
            // realises them, so its height is an estimate, and every way of
            // asking for the end lands against that estimate: with a
            // tool-heavy transcript, where a collapsed step group is one line
            // and the reply under it is forty, the estimate is wrong by
            // thousands of points and the view settles on a stretch with
            // nothing realised in it. That is the blank chat. The Mac caps
            // what it sends at 400 events, so measuring them all is affordable.
            VStack(alignment: .leading, spacing: 12) {
                if transcript.events.isEmpty, !connection.stream(chat.id).active {
                    emptyState
                }
                // Only the newest turns are laid out to begin with — every row
                // in this stack is measured up front (see above), and a long
                // conversation was paying for hundreds of rows to show its
                // last few. The rest are one tap away.
                if safeMode {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.textSecondary)
                        Text("This conversation froze the app last time, so only the latest messages are shown.")
                            .superFont(12).foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 4)
                        Button("Show all") {
                            HangGuard.forget(chat.id)
                            safeMode = false
                        }
                        .superFont(12, weight: .semibold)
                    }
                    .padding(10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityIdentifier("safe-mode-banner")
                }
                let window = self.window
                let _ = (prependKeeper.shown, prependKeeper.away) = (landed, !following)
                let askHolds = connection.askHolds(chatId: chat.id)
                if !pins.isEmpty { Color.clear.frame(height: PinStrip.room - 10) }
                EarlierRow(hidden: window.hidden, more: connection.canReadBack(chat.id),
                           loading: connection.historyState.loading.contains(chat.id),
                           trouble: connection.historyState.trouble[chat.id],
                           atStart: reading != nil && connection.historyLevel >= 1,
                           show: showEarlier)
                ForEach(window.turns) { turn in
                    TurnView(connection: connection, turn: turn, approvals: approvals,
                             timeIds: timeIds, askAnswers: shownAskAnswers, askNotes: macAsks.notes,
                             askSaid: askAnswers, askHolds: askHolds, answer: answer,
                             choose: { pick($0) },
                             reply: beginReply)
                        .equatable()
                }
                // Reading far up: the newest rows are not laid out (TurnWindow.between), nor what comes after them.
                if window.below > 0 {
                    Button(action: showLater) {
                        Text("Show \(window.below) newer \(window.below == 1 ? "message" : "messages")")
                            .font(.footnote.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("show-later")
                } else {
                // The reply still being written is the end of the turn before: what you send
                // meanwhile goes under it, sent or still on its way (ConversationOrder).
                streamingTail
                ForEach(queuedTurns) { turn in
                    TurnView(connection: connection, turn: turn, approvals: approvals,
                             timeIds: timeIds, askHolds: askHolds, answer: answer,
                             choose: { pick($0) },
                             reply: beginReply)
                        .equatable()
                }
                ForEach(transcript.outbox) { msg in
                    OutgoingRow(message: msg,
                                retry: { connection.retry(chatId: chat.id, id: msg.id) },
                                discard: { connection.discard(chatId: chat.id, id: msg.id) },
                                asNew: { connection.sendEditAsNew(chatId: chat.id, id: msg.id) })
                        // It rises into its place, in drawing only. When the Mac's own copy takes over, it is
                        // simply that one: no fade out over the same words.
                        .motionArrival(rise: 14)
                        .transition(.identity)
                }
                workingTail
                }
                Color.clear.frame(height: 8)
            }
            .environment(\.answerRest, answerRest)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .wrapped(at: settledWidth)
            .environment(\.chatGallery, chatGallery)
            .environment(\.rowAnchors, prependKeeper)
            .environment(\.highlightRequest, highlightRequest)
            .environment(\.messageActions, actions)
            .environment(\.foundRow, foundRow)
            .background(PrependKeeperProbe(keeper: prependKeeper))
        }
        .task {
            prependKeeper.mayHold = { [scrollMetrics] in scrollMetrics.fingerScrolling }
            guard ScrollProbe.autoScroll else { return }
            try? await Task.sleep(for: .seconds(3))
            ScrollProbe.drive(prependKeeper, hidden: { window.hidden }, more: { showEarlier() })
        }
        // Single scroll-geometry observer. Previously six stacked modifiers wrote
        // @State (scrollTop, contentHeight, chromeHeight, atBottom, windowFloor,
        // position) synchronously inside CA::Transaction::commit, re-evaluating
        // ChatView.body and its navigation toolbar on every geometry change until
        // the watchdog killed the app (0x8BADF00D, build 211).
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        .opacity(landed ? 1 : 0)
        .onScrollGeometryChange(for: ScrollSnapshot.self) { geo in
            ScrollSnapshot(
                height: geo.containerSize.height.rounded(),
                offsetY: geo.contentOffset.y.rounded(),
                contentHeight: geo.contentSize.height.rounded(),
                endOffset: max(geo.contentSize.height + geo.contentInsets.bottom - geo.containerSize.height,
                               -geo.contentInsets.top).rounded(),
                // All of it on screen is the end too, wherever the bottom anchor put it (a chat cleared while read
                // far up: a few lines, resting 117 pt above where a long chat's end would).
                atEnd: geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 40
                    || geo.contentSize.height <= geo.containerSize.height
            )
        } action: { old, new in
            if ScrollProbe.on {
                // Drawn: before `landed` the transcript is invisible, unless this very layout lands it.
                ScrollProbe.note(chat.id, view: probeView, new.endOffset - new.offsetY, new.contentHeight, new.offsetY,
                                 drawn: landed || (new.contentHeight > 40 && abs(new.endOffset - new.offsetY) <= 1))
            }
            let metrics = scrollMetrics
            metrics.top = new.offsetY
            metrics.contentHeight = new.contentHeight
            // The end of what is laid out is not the end of the chat while newer rows are left out.
            let atEnd = new.atEnd && windowEnd == nil
            metrics.atBottom = new.atEnd
            metrics.gapToEnd = new.endOffset - new.offsetY
            if !landed, new.contentHeight > 40, abs(new.endOffset - new.offsetY) <= 1 { landed = true }
            // Not landed yet and the column still changing under it (a sidebar stepping aside, the rows re-wrapping
            // at the settled width): the bottom anchor does not follow a re-wrap, and a scroll to the end asked for
            // mid-change stops short, so it sat 82 pt short of the end, invisible, until the 1.5 s fallback showed
            // it (the unfolded iPhone Duo's Conductor, 2026-12-19). Go to the end again; the next layout lands it.
            // Once there, nothing changes, so this asks no more.
            else if !landed, new.contentHeight > 40, new != old {
                // To the end's own offset (the position already says "bottom edge": asking for it again is no
                // change). When that cannot move it, it is as far down as it goes: the end, whatever the measure
                // says. The Conductor's chat beside its agents measured its end 82 pt past where it could scroll.
                let end = new.endOffset, at = new.offsetY
                Task { @MainActor in
                    guard !landed else { return }
                    position.scrollTo(y: end)
                    try? await Task.sleep(for: .milliseconds(60))
                    if !landed, scrollMetrics.top == at { landed = true }
                }
            }
            // Emptied (the Mac told the phone to drop its copy and is sending it again): the refill
            // lands like a first open, so it is hidden until it is at its end, as then.
            if landed, new.contentHeight <= 40, old.contentHeight > 40 { hideUntilLanded() }
            // The transcript's own height changing (tab bar hiding, keyboard,
            // banner) moves where the end is. Defer off this layout commit so
            // mutating ScrollPosition cannot re-enter the same AttributeGraph pass.
            if following, new.height != old.height, !chatFloats { scheduleScrollToEnd() }
            if new.offsetY < max(240, new.height) { loadEarlierIfAtTop() }
            // While `following` is true, `atEnd` flickers false for a frame whenever
            // arriving rows grow contentSize before the offset catches up. Updating
            // @State `atBottom` only while NOT following avoids redrawing the whole
            // chat on every arriving batch, while still hiding the scroll-to-latest
            // button as soon as the reader scrolls back to the bottom.
            if !following, !chatFloats, atBottom != atEnd { atBottom = atEnd }
            if windowEnd != nil, new.offsetY > old.offsetY, metrics.gapToEnd ?? 0 < 1.5 * new.height { loadLaterIfAtEnd() }
        }
        .background(Theme.content)
        .contentShape(Rectangle())
        .scrollDismissesKeyboard(.interactively)
        // Tap the transcript to put the keyboard away, the way Messages
        // does. Simultaneous, so a tap that lands on an approval button or
        // a choice still reaches it.
        .simultaneousGesture(
            // A hardware keyboard can coexist with the on-screen keyboard.
            // Keep the cursor only when there is no software keyboard to hide.
            TapGesture().onEnded {
                if composerFocused,
                   !KeyboardRoom.ignoresKeyboard(hardwareAttached: hardwareKeyboardAttached || keyboardStrip || KeyboardRoom.isPad,
                                                 onScreen: keyboardOnScreen) {
                    composerFocused = false
                }
            }
        )
        .overlay(alignment: .bottomTrailing) {
            // Only once the reader has scrolled away (`following` is their own
            // scrolling's doing). `atBottom` alone goes false for a frame as a
            // batch lands and while a reply grows, and the button then sat over
            // the end of the last option and took the tap meant for it.
            if !atBottom && !following {
                Button {
                    windowFloor = nil
                    windowEnd = nil
                    atBottom = true
                    following = true
                    scrollToEnd()
                } label: {
                    Image(systemName: "arrow.down").superFont(13, weight: .semibold)
                        .frame(width: well, height: well)
                        .background(Theme.card, in: Circle())
                        .overlay(Circle().stroke(Theme.border))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                }
                .accessibilityLabel("Scroll to the latest")
                .accessibilityIdentifier("scroll-to-latest")
                .padding(14)
                .transition(.scale.combined(with: .opacity))
            }
        }
        // Back at the end: what was loaded on the way up is let go again, so a long chat read to its
        // beginning does not stay laid out whole.
        .onChange(of: following) { _, now in if now { stopReading() } }
        // Your own message always brings you back to the end, wherever you
        // were reading.
        .onChange(of: transcript.outbox.count) { _, _ in
            windowFloor = nil
            windowEnd = nil
            atBottom = true
            following = true
            scrollToEnd()
        }
        // Only the reader's own scrolling decides whether we keep following:
        // a scroll phase is a gesture, where `atBottom` is just geometry and
        // says false whenever a batch of rows outruns the anchor. Requiring
        // the phase to have passed through an actual touch first keeps a cold
        // open following the messages it just loaded.
        .onAppear { answerRest.settle = { [prependKeeper] in prependKeeper.scrollView?.contentOffset.y += $0 } }
        .onChange(of: transcript.events.count) { _, _ in answerRest.changed() }
        .onScrollPhaseChange { oldPhase, newPhase in
            scrollMetrics.fingerScrolling = newPhase == .interacting || newPhase == .decelerating
            answerRest.scrolling = scrollMetrics.fingerScrolling
            // From the first touch, not from where the gesture rests: rows arrive during it too.
            if newPhase == .interacting, windowFloor == nil { windowFloor = window.firstItemId }
            guard newPhase == .idle, oldPhase == .interacting || oldPhase == .decelerating else {
                return
            }
            // Asked now: `windowEnd` can go (the chat was cleared under the finger) with nothing moving after it.
            let end = scrollMetrics.atBottom && windowEnd == nil
            let next = ScrollFollowPolicy.onFingerRest(
                atEnd: end, currentFloor: windowFloor, firstVisibleId: window.firstItemId
            )
            scrollMetrics.heldByTouch = false
            if windowFloor != next.floor { windowFloor = next.floor }
            if atBottom != end { atBottom = end }
            if following != next.following { following = next.following }
            if windowEnd != nil, scrollMetrics.gapToEnd ?? 0 < 200 { showLater() }
        }
    }

    @ToolbarContentBuilder
    private var chatToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Equatable subview so routine ChatView.body updates (scrolling,
            // arriving events, tasks) do not rebuild the UINavigationBar title
            // view and trigger UINavigationBar layout passes.
            let liveChat = connection.chats.first { $0.id == chat.id }
            if liveChat?.isConductorMain == true && !agentsBeside {
                // The project and its agents in the bar: the page keeps its height for the chat.
                ConductorNavTitle(projectName: workspace.name, state: conductorState) {
                    openPanel?(WorkspacePanel(kind: .conductor, workspace: workspace))
                }
                .equatable()
            } else {
            let title = liveChat?.isConductorMain == true ? "Conductor" : (liveChat?.title ?? chat.title ?? "Conversation")
            // The Conductor's chat reads "Conductor" with its project under it, as every chat does (2026-12-02).
            let subtitle = workspace.isBrowser ? (workspace.host ?? workspace.name) : workspace.name
            ChatTitleButton(
                connection: connection,
                workspace: workspace,
                title: title,
                subtitle: subtitle
            ) {
                newTitle = title
                renaming = true
            }
            .equatable()
            }
        }
        // An unfolded iPhone Duo: the system draws this bar's trailing items in the side status column at the
        // window's right edge (outside the Conductor's pane, too), where a tap on ⋯ did nothing (2026-12-21: "3 dot
        // menu on ios does nothing on duo when unfold"). There ⋯ floats in the chat's own corner instead
        // (`paneMore`), with Pin and Tasks inside it.
        if !paneMore { ToolbarItemGroup(placement: .topBarTrailing) {
            // No Agents button here: on a phone the title opens them, and on an iPad they are already beside the chat
            // (a button that only pulsed a list on screen was one more icon in an already full bar).
            // Pin from inside the conversation, not only by holding its row.
            let pinned = connection.chats.first { $0.id == chat.id }?.isPinned ?? false
            Button {
                Task {
                    do { try await connection.pinChat(chatId: chat.id, pinned: !pinned); Haptics.tap() }
                    catch { self.error = error.localizedDescription }
                }
            } label: {
                Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.fill" : "pin")
            }
            .accessibilityLabel(pinned ? "Unpin" : "Pin")
            .accessibilityIdentifier("pin-chat")
            // Not on a Duo: these items share one glass, and the system draws pin and ⋯ in its side column but Tasks
            // elsewhere. On a real one the glass spanned all three, an empty sheet over the chat (2026-12-22: "What is
            // going on"; read from the picture's geometry, never reproduced in the simulator). There Tasks is in ⋯, so
            // an arriving list no longer rebuilds the bar either, which threw an open menu away.
            if !tasks.isEmpty, !tasksInMore {
                ChatTasksButton(openCount: tasks.filter { !$0.isDone }.count) { showTasks = true }
                    .equatable()
            }
            moreMenu
        } }
    }

    /// A phone at a regular width (an unfolded iPhone Duo): ⋯ in the chat's own corner, not in the bar.
    private var paneMore: Bool {
        regular && UIDevice.current.userInterfaceIdiom == .phone && paneBack == nil && !inSplitTile
    }

    /// Tasks is an entry of ⋯ instead of a button of its own in the bar.
    private var tasksInMore: Bool { stripIsHeader || paneMore || MiniAgentsStrip.phoneHasSideColumn() }

    /// The header of an agent opened in the Conductor's right pane: back to the agents, its title (tap to rename),
    /// and its own pin and ⋯, in the pane they act on.
    private func paneHeader(back: @escaping () -> Void) -> some View {
        let live = connection.chats.first { $0.id == chat.id }
        let pinned = live?.isPinned ?? false
        let title = live?.title ?? chat.title ?? "Agent"
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("All agents")
                .accessibilityIdentifier("pane-back")
                .keyboardShortcut("[", modifiers: .command)
                .hoverEffect(.highlight)
                Button { newTitle = title; renaming = true } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).superFont(16, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        if let n = live?.ticket { Text("#\(n)").superFont(11).foregroundStyle(Theme.textSecondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Rename")
                Button {
                    Task {
                        do { try await connection.pinChat(chatId: chat.id, pinned: !pinned); Haptics.tap() }
                        catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 16)).frame(width: 40, height: 44)
                }
                .accessibilityLabel(pinned ? "Unpin" : "Pin")
                .accessibilityIdentifier("pane-pin-chat")
                .hoverEffect(.highlight)
                moreMenu(glyph: AnyView(Image(systemName: "ellipsis.circle").font(.system(size: 17))
                    .frame(width: 40, height: 44).contentShape(Rectangle())))
                    .buttonStyle(.plain).hoverEffect(.highlight)
            }
            .padding(.leading, 6).padding(.trailing, 10)
            .modifier(ClearOfClock())
            Divider()
        }
        .background(Theme.panel)
    }

    /// Files, Todo, the page, the branch and New chat, in one ⋯ instead of a
    /// row of chips over the conversation. In a split window (no navigation
    /// bar) it sits in the window's top corner instead.
    private var moreMenu: some View { moreMenu(glyph: AnyView(Image(systemName: "ellipsis.circle"))) }

    /// ⋯ outside a system bar: a finger-sized target. The size belongs in the menu's label; a frame, circle or padding
    /// put around the menu is only drawn, and a finger there opens nothing (2026-12-25: "3 dot menu still not working").
    private var cornerMore: some View {
        moreMenu(glyph: AnyView(
            Image(systemName: "ellipsis").superFont(14, weight: .semibold).foregroundStyle(Theme.textSecondary)
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())))
            .menuStyle(.button).buttonStyle(.plain)
            .hoverEffect(.highlight)
    }

    /// An unfolded iPhone Duo: ⋯ on a slim row of its own over the messages, level with the agents' own header row
    /// beside it. Floating in the corner it covered the text under it.
    private var paneMoreRow: some View {
        HStack(spacing: 0) {
            if agentsBeside {
                Text("CHAT").superFont(11, weight: .semibold).tracking(0.8).foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            cornerMore
        }
        .padding(.leading, 16).padding(.trailing, 6)
        .frame(height: 44)
        .modifier(ClearOfClock())
        .background(Theme.content)
    }

    private func moreMenu(glyph: AnyView) -> some View {
        Menu {
            if !workspace.isBrowser, !workspace.isComputer {
                if let openPanel {
                    Button { openPanel(WorkspacePanel(kind: .files, workspace: workspace)) } label: {
                        Label("Files", systemImage: "doc.text")
                    }
                }
                if regular {
                    Button { withAnimation(AppMotion.animation(.change)) { boardShown.toggle() } } label: {
                        Label(boardShown ? "Hide Todo" : "Todo", systemImage: "square.grid.2x2")
                    }
                } else if let openPanel {
                    Button { openPanel(WorkspacePanel(kind: .board, workspace: workspace)) } label: {
                        Label("Todo", systemImage: "square.grid.2x2")
                    }
                }
            }
            Button(action: togglePage) {
                Label(pageShown ? "Hide the page" : "Show the page", systemImage: "safari")
            }
            .disabled(connection.state != .connected)
            // Only when the Mac has Remote control switched on (it says so itself).
            if connection.remoteAvailable {
                Button { showRemote = true } label: {
                    Label("Control this Mac", systemImage: "display")
                }
            }
            if let b = workspace.branch, !b.isEmpty {
                Button { showBranches = true } label: {
                    Label("Branch: \(b)", systemImage: "arrow.triangle.branch")
                }
            }
            if let openPanel { PanelsProjectEntries(connection: connection, workspace: workspace, open: openPanel) }
            PanelsChatEntries(connection: connection, chat: chat)
            if let openPanel { RoutinesEntry(connection: connection, workspace: workspace, open: openPanel) }
            ListsChatEntries(connection: connection, chat: chat)
            if inSplitTile || stripIsHeader || paneMore {
                let pinned = connection.chats.first { $0.id == chat.id }?.isPinned ?? false
                Button {
                    Task {
                        do { try await connection.pinChat(chatId: chat.id, pinned: !pinned); Haptics.tap() }
                        catch { self.error = error.localizedDescription }
                    }
                } label: { Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") }
            }
            if tasksInMore, !tasks.isEmpty {
                Button { showTasks = true } label: {
                    Label("Tasks (\(tasks.filter { !$0.isDone }.count) open)", systemImage: "checklist")
                }
            }
            Divider()
            Button(action: newChat) { Label("New chat", systemImage: "square.and.pencil") }
                .disabled(creating || connection.state != .connected)
        } label: { glyph }
        .accessibilityLabel("More")
        .accessibilityIdentifier("chat-more")
    }

    private var modelBinding: Binding<String> {
        Binding(get: { app.preferredModel }, set: { app.preferredModel = $0 })
    }

    private var modeBinding: Binding<String> {
        Binding(get: { app.preferredMode }, set: { app.preferredMode = $0 })
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if let replyTarget {
                ReplyBar(quote: replyTarget) {
                    withAnimation(AppMotion.animation(.change)) { self.replyTarget = nil }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let editing {
                EditBar(edit: editing, late: editIsLate, blocked: !attachments.isEmpty || !files.isEmpty || !droppedAgents.isEmpty) {
                    withAnimation(.easeOut(duration: 0.18)) { connection.keepEdit(chat.id, nil) }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            OwnStack { composerBar }
        }
    }

    /// What the Mac's dictation cleanup is told: names to spell right and the last lines of this chat.
    private func dictationCleanup(_ raw: String) async -> String? {
        let projects = connection.tree.flatMap(\.workspaces).map(\.name)
        let chats = connection.chats.filter { $0.workspaceId == chat.workspaceId }.map { (title: $0.title, ticket: $0.ticket) }
        let messages: [(fromPerson: Bool, text: String)] = turns.flatMap(\.items).compactMap { item in
            guard case let .event(e) = item else { return nil }
            switch e.data {
            case let .user(_, text, _, _, _): return (true, text)
            case let .assistant(_, text): return (false, text)
            default: return nil
            }
        }
        return await connection.dictationCleanup(
            raw: raw,
            words: DictationWords.vocabulary(projects: projects, chats: chats),
            before: "",
            context: DictationWords.context(messages))
    }

    private var composerBar: some View {
        Composer(
            chatID: chat.id, attachments: $attachments, pickerItems: $pickerItems, photosLoading: photosLoading, files: $files, agents: $droppedAgents, uploadStatus: uploadStatus,
            remoteDraft: connection.remoteDrafts[chat.id],
            pushDraft: { [connection, id = chat.id] text in await connection.pushDraft(chatId: id, text: text) },
            dictation: dictation, connected: connection.state == .connected,
            working: isWorking, commands: connection.commands[chat.id] ?? [],
            context: contextReading,
            model: modelBinding, mode: modeBinding,
            sessionModels: connection.transcripts[chat.id]?.models ?? [],
            runningModel: connection.transcripts[chat.id]?.model,
            provider: connection.chats.first(where: { $0.id == chat.id })?.provider ?? "claude",
            onProvider: { p in
                Task {
                    do {
                        app.preferredModel = ""
                        try await connection.setAgent(chatId: chat.id, provider: p)
                        Haptics.tap()
                    }
                    catch { self.error = error.localizedDescription }
                }
            },
            accounts: connection.accounts[chat.id]?.accounts(
                for: connection.chats.first(where: { $0.id == chat.id })?.provider ?? "claude") ?? [],
            currentAccount: connection.accounts[chat.id]?.current,
            onAccount: { id in
                Task {
                    do {
                        try await connection.pickAccount(chatId: chat.id, accountId: id)
                        Haptics.tap()
                    }
                    catch { self.error = error.localizedDescription }
                }
            },
            browserChoices: connection.browserChoices[chat.id],
            onBrowser: { id in
                Task {
                    do {
                        try await connection.setBrowser(chatId: chat.id, id: id)
                        Haptics.tap()
                    }
                    catch { self.error = error.localizedDescription }
                }
            },
            answers: isConductorMainChat && connection.conductorAnswersSupported ? (connection.conductorAnswers[workspace.id] ?? false) : nil,
            onAnswers: { on in
                Haptics.tap()
                Task { await connection.conductorSetSelfAnswer(workspaceId: workspace.id, on: on) }
            },
            untilDone: connection.historyLevel >= 1 ? connection.historyState.untilDone[chat.id] : nil,
            onUntilDone: { on in
                Haptics.tap()
                Task {
                    do { try await connection.setUntilDone(chatId: chat.id, on: on) }
                    catch { notice = error.localizedDescription }
                }
            },
            findFiles: connection.historyLevel >= 1 && !workspace.isBrowser && !workspace.isComputer
                ? { [connection, id = chat.id] q in await connection.mentionFiles(chatId: id, query: q) } : nil,
            editing: editing,
            onEditText: { text in
                guard var e = editing, e.text != text else { return }
                e.text = text
                connection.keepEdit(chat.id, e)
            },
            onSend: { text in send(text: text) },
            onStop: { Task { try? await connection.interrupt(chatId: chat.id) } },
            heldSends: connection.transcripts[chat.id]?.heldSends ?? [],
            onQueue: { text in Task { try? await connection.queueSend(chatId: chat.id, text: text) } },
            onRetryQueue: { id in connection.retryQueued(chatId: chat.id, id: id) },
            onCancelQueue: { id in Task { try? await connection.cancelQueuedSend(chatId: chat.id, id: id) } },
            saved: connection.savedPrompts[chat.id] ?? [],
            savedTrouble: connection.savedTrouble(chat.id),
            onRetrySaved: { connection.flushSaved(chatId: chat.id) },
            onSaveForLater: { text in Task { try? await connection.addSaved(chatId: chat.id, text: text) } },
            onRemoveSaved: { id in Task { try? await connection.removeSaved(chatId: chat.id, id: id) } },
            library: connection.promptLibraryOn ? connection.library : nil,
            focused: $composerFocused)
        // The Answers pill's first value; after that every Conductor state the page polls (its summary,
        // or the agents column beside it) keeps it current, a flip on the Mac included.
        .task(id: isConductorMainChat ? workspace.id : "") {
            if isConductorMainChat { await connection.conductorSelfAnswer(workspaceId: workspace.id) }
        }
    }

    private var isConductorMainChat: Bool {
        connection.chats.first(where: { $0.id == chat.id })?.isConductorMain == true
    }

    private var emptyState: some View {
        let provider = connection.chats.first(where: { $0.id == chat.id })?.provider
        let providerName = provider == "codex" ? "Codex" : provider == "antigravity" ? "Antigravity" : "Claude"
        return VStack(spacing: 8) {
            Image(systemName: "sparkles").superFont(28).foregroundStyle(Theme.textTertiary)
            Text("Message \(providerName) about \(workspace.name)")
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.textSecondary)
            Text("It runs on your Mac; you'll see every step here.")
                .font(.footnote).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity).padding(.top, 80)
    }

    private var lastUserAt: Date {
        if let m = transcript.outbox.last { return Date(timeIntervalSince1970: m.ts / 1000) }
        for e in transcript.events.reversed() { if case .user = e.data { return Date(timeIntervalSince1970: e.ts / 1000) } }
        return .now
    }

    /// What sits under the last turn: the text streaming in...
    @ViewBuilder
    private var streamingTail: some View {
        let live = connection.stream(chat.id)
        if live.active {
            // A reply streams in without adding an event, so it grows the tail
            // without going through rebuild(). Follow it too — from inside the
            // bubble, so a word redraws the bubble and not this whole view.
            StreamingReply(stream: live, onText: { [gate = rebuildGate] in gate.streamed = $0 },
                           finished: lastReply, holds: { connection.askHolds(chatId: chat.id) },
                           retry: { connection.retryAsk(chatId: chat.id, choices: $0) }, choose: { pick($0) }) {
                if following { scheduleScrollToEnd() }
            }
                .accessibilityIdentifier("streaming-reply")
                .id("streaming")
        } else if let finished {
            // Finished, and its row is not built yet (rebuild is off the main
            // thread). The reply stays where it was, whole and still, rather
            // than vanishing for a few frames, flashing "Working" in its place
            // and coming back as the row: that jump is what read as indicators
            // moving about the moment a reply ended. A question in it is already
            // its buttons, never the raw block.
            let parts = AskBlock.split(finished)
            let body = AskBlock.prose(parts)
            VStack(alignment: .leading, spacing: 8) {
                if !body.isEmpty || parts.count == 1 { AssistantBubble(text: body, streaming: false) }
                AskParts(parts: parts, holds: connection.askHolds(chatId: chat.id),
                         retry: { connection.retryAsk(chatId: chat.id, choices: $0) }) { c, picked in
                    pick(ChoicePick(picked: picked, messageId: "", question: c.question.isEmpty ? body : c.question, choices: c))
                }
            }
                .accessibilityIdentifier("finished-reply")
                .id("streaming")
        }
    }

    /// ...or, under your latest message, the working row.
    @ViewBuilder
    private var workingTail: some View {
        if !connection.stream(chat.id).active, finished == nil, isWorking {
            WorkingRow(since: lastUserAt).id("working")
        }
    }

    /// One pass over the events for everything derived from them.
    /// Catching up on a conversation delivers its events one frame at a
    /// time, and each used to trigger its own full rebuild — quadratic in the
    /// length of the chat. Wait a beat and rebuild once for the whole burst.
    private func scheduleRebuild() {
        guard !rebuildGate.pending else { return }
        rebuildGate.pending = true
        Task { @MainActor in
            // Reading far up, what arrives at the end is out of sight and the list is long: seldom is enough.
            try? await Task.sleep(for: .milliseconds(windowEnd == nil ? 50 : 1_000))
            rebuildGate.pending = false
            rebuild()
        }
    }

    @discardableResult
    private func rebuild() -> Task<Void, Never> {
        // Grouping, task lists and time marks are pure functions of the events:
        // done off the main thread, and the newest result wins. A long
        // conversation used to hold the screen thread for the whole pass.
        // Emptied under the reader (cleared on the Mac, or sent anew): from the end again.
        if reading != nil, transcript.older == nil { reading = nil; windowFloor = nil; windowEnd = nil; following = true; atBottom = true }
        let events = reading?.events(transcript) ?? Array(transcript.events.suffix(Self.eventCap))
        let breaks = reading?.breaks ?? []
        let gate = rebuildGate
        gate.generation += 1
        let generation = gate.generation
        return Task.detached(priority: .userInitiated) {
            let derived = ChatDerived(events, breaks: breaks)
            await MainActor.run { apply(derived, generation: generation, gate: gate) }
        }
    }

    @MainActor
    private func apply(_ d: ChatDerived, generation: Int, gate: RebuildGate) {
        guard gate.generation == generation else { return }
        for (k, v) in d.stats { HangGuard.shared.note(k, v) }
        HangGuard.shared.mark("rebuilt: \(d.turns.count) turns")
        // Nothing is let go of at the top from the moment a finger touches the chat: the drag is only known some frames
        // later, and in between the rows went from under it (2135 pt for a frame, one touch in six, 2026-12-29).
        if prependKeeper.scrollView?.isTracking == true {
            if windowFloor == nil { windowFloor = window.firstItemId; scrollMetrics.heldByTouch = true }
        } else if scrollMetrics.heldByTouch, !scrollMetrics.fingerScrolling {
            // It was a tap, or the drag came to rest and has decided itself.
            scrollMetrics.heldByTouch = false
            let next = ScrollFollowPolicy.onTouchRelease(following: following, floor: windowFloor, end: windowEnd)
            windowFloor = next.floor
            windowEnd = next.end
        }
        turns = d.turns
        if actions.lastOwn != d.lastOwn { actions.lastOwn = d.lastOwn }
        // What arrives while someone reads further up is left out once the whole weighs too much.
        if let windowFloor, windowEnd == nil { windowEnd = TurnWindow.end(turns, from: windowFloor, keep: prependKeeper.onScreen.last, cap: readingCap) }
        // Its own row is in these turns now (or the turn ended without one).
        if finished != nil { finished = nil }
        queuedTurns = d.queued
        gallerySources = d.gallery
        tasks = d.tasks
        timeIds = d.timeIds
        if askAnswers != d.askAnswers { askAnswers = d.askAnswers }
        refreshMacAsks()
        if lastReply != d.lastReply { lastReply = d.lastReply }
        approvals = d.approvals
        showBuriedRequest()
        // What is laid out right now, so a freeze report says what was on screen:
        // the two that froze builds 201 and 202 differed in size (54 turns, 5 turns)
        // and the report could not say which rows were being measured.
        let shown = window.turns
        let rows = shown.reduce(0) { $0 + $1.items.count }
        var biggest = 0
        var groups = 0
        for turn in shown {
            for item in turn.items {
                if case .steps(let g) = item { groups += 1; biggest = max(biggest, g.events.count) }
            }
        }
        HangGuard.shared.note("shownRows", "\(rows)")
        HangGuard.shared.note("shownStepGroups", "\(groups)")
        HangGuard.shared.note("biggestStepGroup", "\(biggest)")
        HangGuard.shared.note("following", "\(following)")
        HangGuard.shared.note("atBottom", "\(scrollMetrics.atBottom)")
        // The transcript arrives after this view does and lands in batches, and
        // the rows are wildly uneven — a collapsed step group is one line, the
        // reply under it is forty. Say where to go on every batch, coalesced
        // off the current layout commit.
        if following { scheduleScrollToEnd() }
        if scrollMetrics.wantsEarlier { earlierArrived() }
    }

    /// The Conductor's own chat, with its agents beside or above it on this page.
    private var showsMiniAgents: Bool {
        !agentsBeside && !inSplitTile && paneBack == nil && connection.chats.first(where: { $0.id == chat.id })?.isConductorMain == true
    }
    /// The strip on top (not the column) and pushed: the strip carries Back and ⋯, so the bar goes. Never at a
    /// stack's root (an iPad's detail column keeps its bar for the sidebar button). Before the chat has measured
    /// itself, a compact width stands in for it: deciding late slid the bar away under the first tap.
    private var stripIsHeader: Bool {
        // Compact only: an unfolded Duo or an iPad keeps its navigation bar (and its sidebar button) whatever the column.
        guard showsMiniAgents && isPresented && width == .compact else { return false }
        return chatWidth > 0 ? chatWidth < MiniAgents.columnMinWidth : true
    }

    /// The conversation itself: what is attached but put away, the connection
    /// banner, the transcript and the composer. The same column in both
    /// shapes — only what sits next to it changes.
    @ViewBuilder
    private var conversation: some View {
        let isMain = showsMiniAgents
        let wide = chatWidth >= MiniAgents.columnMinWidth
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if isMain && !wide {
                    MiniAgentsStrip(state: conductorState, open: openMiniAgent,
                                    showAll: { openPanel?(WorkspacePanel(kind: .conductor, workspace: workspace)) },
                                    header: stripHeader)
                        .equatable()
                }
                agentDropZone(OwnStack { conversationColumn })
            }
            // Under a page or simulator in full screen only the message box is left of it: it takes no more room than that.
            .frame(maxWidth: .infinity, maxHeight: chatFloats ? nil : .infinity, alignment: .top)
            if isMain && wide {
                Rectangle().fill(Theme.border).frame(width: 0.5)
                MiniAgentsColumn(state: conductorState, open: openMiniAgent,
                                 showAll: { openPanel?(WorkspacePanel(kind: .conductor, workspace: workspace)) })
                    .equatable()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { chatWidth = $1 }
        .onGeometryChange(for: Bool.self) { _ in MiniAgentsStrip.hasSideStatusColumn() } action: { if sideColumn != $1 { sideColumn = $1 } }
    }

    /// The screen keeps its status column at the side (a folded Duo): the navigation bar sits in that column.
    @State private var sideColumn = false
    private var stripHeader: MiniAgentsStrip.Header? {
        stripIsHeader ? .init(projectName: workspace.name, icon: AnyView(ProjectGlyph(connection: connection, workspace: workspace, size: MiniAgentsStrip.iconBox))) : nil
    }

    private func openMiniAgent(_ id: String) {
        // Not in the chat list yet: the app's own way to a chat by id.
        guard let agent = connection.chats.first(where: { $0.id == id }) else { app.openChatId = id; return }
        if let openAgentOnTop { openAgentOnTop(agent) } else { openPanel?(WorkspacePanel(kind: .conductor, workspace: workspace, cue: id)) }
    }

    @ViewBuilder
    private var conversationColumn: some View {
        VStack(spacing: 0) {
            // The Conductor's Main: its sessions on this same page, above the conversation. Only where it is the
            // way in to them: with the agents column already beside the chat it would say the same thing twice.
            if !agentsBeside, connection.chats.first(where: { $0.id == chat.id })?.isConductorMain == true {
                ConductorSummary(connection: connection, workspace: workspace,
                                 maxHeight: columnHeight > 0 ? columnHeight * 0.4 : nil,
                                 condensed: columnHeight > 0 && columnHeight < 380,
                                 // The navigation bar carries the card; a split tile has none, so there it stays.
                                 showsCard: inSplitTile,
                                 onState: { conductorState = $0; ownFeed.note($0, for: workspace.id) },
                                 showAgents: { openPanel?(WorkspacePanel(kind: .conductor, workspace: workspace, cue: $0)) })
            }
            // Attached but not on screen: say so, and offer it back. Without
            // this the page simply vanishes when you hide it or start typing,
            // and nothing says the conversation still has one.
            if !squeezed, simAttached, !simShown, !pageShown || regular {
                showBar(icon: "iphone", label: simLabel) { setSimHidden(false); composerFocused = false }
            }
            if !squeezed, pageAttached, !pageShown {
                showBar(icon: "globe", label: pageLabel) { setPageHidden(false); composerFocused = false }
            }
            // The connection lives at the BOTTOM now, floating over the last
            // message rather than taking a band across the top of the
            // conversation. It is a status, not an obstruction: you need to know
            // the Mac is gone, and you need it least where you are reading. With
            // the sidebar on screen it already says so a few inches to the left,
            // so it is not repeated there.
            // Collapsed rather than removed while typing over a page, so the
            // scroll position is still there when the keyboard goes away.
            OwnStack { transcript(proxyless: true) }
                // The dock reserves scroll space, but messages must still draw
                // under its material. Clip the whole conversation below instead
                // of clipping the scroll view at the dock's top edge.
                .scrollClipDisabled()
                // At its top edge it does end: drawn after the Conductor's amber line and the page's and simulator's bars,
                // messages ran over them (2027-01-01).
                .clipShape(BelowTopEdge())
                .frame(maxHeight: chatFloats ? 0 : .infinity)
                .opacity(chatFloats ? 0 : 1)
                .allowsHitTesting(!chatFloats)
                // Folded away, it isn't there for VoiceOver either — the
                // floating chat reads out instead.
                .accessibilityHidden(chatFloats)
                .overlay(alignment: .top) {
                    if !pins.isEmpty, !chatFloats, !squeezed {
                        PinStrip(pins: pins, finding: finding, go: goTo, unpin: { pin(seq: $0.seq, id: $0.id, on: false) })
                    }
                }
                .overlay { pip }
                .overlay(alignment: .bottom) {
                    ZStack {
                        if connection.state != .connected, !wide, !sidebarBeside, !chatFloats {
                            ConnectionFloat(connection: connection)
                                .padding(.bottom, 10)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(AppMotion.animation(.change), value: connection.state == .connected)
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let loop = liveLoop, !chatFloats, !squeezed { loopBar(loop) }
                if !backgroundTasks.isEmpty, !chatFloats, !squeezed { backgroundStrip }
                // Right above the message box in every layout, also with the agents beside: there it is the only word of it.
                if paneBack == nil, connection.chats.first(where: { $0.id == chat.id })?.isConductorMain == true {
                    DecisionBar(connection: connection, workspace: workspace,
                                feed: agentsBeside ? sharedFeed ?? ownFeed : ownFeed, listBeside: agentsBeside,
                                slim: squeezed || (columnHeight > 0 && columnHeight < 380), hidden: chatFloats)
                        .equatable()
                }
                OwnStack { composer }.padding(.bottom, regular ? 6 + stripCover : 0)
            }
        }
        .mask(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Rectangle()
            }
        }
        .overlayPreferenceValue(ComposerSendMenuKey.self) { placement in
            if let placement {
                GeometryReader { proxy in
                    let button = proxy[placement.anchor]
                    placement.menu.fixedSize(horizontal: false, vertical: true)
                        .frame(width: 230, height: 0, alignment: .bottom)
                        .position(x: button.maxX - 115, y: button.minY - 8)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { columnHeight = $1 }
        .ignoresSafeArea(.container, edges: regular ? .bottom : [])
        // See hardwareKeyboardAttached: with one connected, ignoring the
        // keyboard's safe area stops SwiftUI reserving room for a software
        // keyboard that was never going to appear. Empty edges is a no-op,
        // so a real on-screen keyboard still gets its usual room — and one
        // that comes up despite an attached keyboard gets it too.
        .ignoresSafeArea(.keyboard,
                         edges: KeyboardRoom.ignoresKeyboard(hardwareAttached: hardwareKeyboardAttached || keyboardStrip || KeyboardRoom.isPad,
                                                             onScreen: keyboardOnScreen) ? .bottom : [])
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screen = (note.object as? UIScreen)?.bounds.height ?? UIScreen.main.bounds.height
            let up = KeyboardRoom.onScreen(frame: frame, screenHeight: screen)
            if up != keyboardOnScreen { keyboardOnScreen = up }
            let kh = up ? frame.height : 0
            if kh != keyboardHeight { keyboardHeight = kh }
            let strip = KeyboardRoom.isStrip(frame: frame, screenHeight: screen)
            if strip != keyboardStrip { keyboardStrip = strip }
            let cover = strip ? KeyboardRoom.covered(frame: frame, screenHeight: screen) : 0
            if cover != stripCover { stripCover = cover }
            // Asked again now: by the time a keyboard moves, GameController knows.
            let attached = KeyboardRoom.hardwareAttached
            if attached != hardwareKeyboardAttached { hardwareKeyboardAttached = attached }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            // The strip or the keyboard went away: the composer goes back down to the edge.
            if stripCover != 0 { stripCover = 0 }
            if keyboardStrip { keyboardStrip = false }
        }
        .onAppear {
            // The Mac tidies what is dictated here (see Dictation).
            dictation.cleaner = { raw in await dictationCleanup(raw) }
            hardwareKeyboardAttached = KeyboardRoom.hardwareAttached
            onScreen = true
            // Opening a conversation, not coming back to it: back from an
            // agent, the keyboard is yours to call up again with a tap.
            if !openedOnce, !Self.visited.contains(chat.id) { openedOnce = true; focusForKeyboard() }
            #if DEBUG
            // `-withAttachments`: three pictures waiting in the composer (wide, tall, square), to check its row.
            if ProcessInfo.processInfo.arguments.contains("-withAttachments"), attachments.isEmpty {
                let square = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).jpegData(withCompressionQuality: 0.9) { ctx in
                    UIColor.systemTeal.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
                }
                attachments = [Connection.harnessPicture(tall: false), Connection.harnessPicture(tall: true), square]
                    .compactMap { Attachment(imageData: $0) }
            }
            #endif
        }
        .modifier(TakesCursor(chatId: chat.id, onScreen: onScreen, focused: $composerFocused))
        // Leaving takes the cursor out of the box (the draft stays). A swipe
        // back let go of halfway never disappears, so it keeps the keyboard.
        .onDisappear {
            onScreen = false
            openedOnce = true
            Self.visited.insert(chat.id)
            if composerFocused { composerFocused = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            hardwareKeyboardAttached = true
            // A conversation under another one in the stack hears this too. The system
            // often says so at the first keypress: typing into a note or a search field
            // then, the cursor stays where it is (it was taking an alert's note mid-word).
            if onScreen, !FirstResponder.isTyping { focusForKeyboard() }
        }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardRoom.cameOver)) { _ in if composerFocused { cursorOwed = true } }
        // Gone, not going: nothing else is after the cursor now. Only with a hardware keyboard, as when a chat opens.
        .onReceive(NotificationCenter.default.publisher(for: KeyboardRoom.leftIt)) { _ in
            guard cursorOwed else { return }
            cursorOwed = false
            if onScreen, !FirstResponder.isTyping { focusForKeyboard() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            hardwareKeyboardAttached = KeyboardRoom.hardwareAttached
        }
    }

    /// The /loop the Mac is running in this conversation, as the chat list last said.
    private var liveLoop: WireLoop? {
        connection.chats.first { $0.id == chat.id }?.loop
    }

    /// The Mac's loop bar, here too: what repeats, how often, and a Stop.
    private func loopBar(_ loop: WireLoop) -> some View {
        HStack(spacing: 10) {
            Image(systemName: loop.isPaused ? "pause.fill" : "repeat")
                .superFont(12, weight: .semibold)
                .foregroundStyle(loop.isPaused ? Theme.textTertiary : Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    Text(loopStatus(loop, now: context.date))
                        .superFont(11.5, weight: .semibold)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }
                Text("“\(loop.prompt)”")
                    .superFont(11)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            // A Mac too old to pause says nothing about it: no button then.
            if loop.paused != nil {
                Button {
                    Haptics.tap()
                    let command = loop.isPaused ? "/loop resume" : "/loop pause"
                    Task {
                        do { try await connection.loopCommand(chatId: chat.id, text: command) }
                        catch let e as RpcError { error = e.message }
                        catch let e { error = e.localizedDescription }
                    }
                } label: {
                    Text(loop.isPaused ? "Resume" : "Pause").superFont(12, weight: .semibold)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Theme.panel, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border))
                }
                .buttonStyle(.hoverPlain)
                .accessibilityLabel(loop.isPaused ? "Resume the loop" : "Pause the loop")
            }
            Button {
                Haptics.tap()
                Task {
                    do { try await connection.loopCommand(chatId: chat.id, text: "/loop stop") }
                    catch let e as RpcError { error = e.message }
                    catch let e { error = e.localizedDescription }
                }
            } label: {
                Text("Stop").superFont(12, weight: .semibold)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border))
            }
            .buttonStyle(.hoverPlain)
            .accessibilityLabel("Stop the loop")
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Theme.content)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("loopBar")
    }

    /// "Looping every 5m · run 3 · next in 4m" — the Mac's words, plus the wait.
    private func loopStatus(_ loop: WireLoop, now: Date) -> String {
        let verb = loop.isPaused ? "Paused" : "Looping"
        var parts = [loop.every.map { "\(verb) every \($0)" } ?? verb, "run \(loop.count)"]
        if !loop.isPaused, let next = loop.nextAt {
            let mins = Int(((next - now.timeIntervalSince1970 * 1000) / 60_000).rounded(.up))
            parts.append(mins <= 1 ? "next in under a minute" : "next in \(mins)m")
        }
        return parts.joined(separator: " · ")
    }

    /// "just started", "12m", "3h 20m", "2d 4h": a job left running for a day
    /// read "1,082m".
    static func taskAge(ms: Double) -> String {
        let mins = Int(max(0, ms) / 60_000)
        if mins < 1 { return "just started" }
        if mins < 60 { return "\(mins)m" }
        let hours = mins / 60
        if hours < 24 { return mins % 60 == 0 ? "\(hours)h" : "\(hours)h \(mins % 60)m" }
        return hours % 24 == 0 ? "\(hours / 24)d" : "\(hours / 24)d \(hours % 24)h"
    }

    private var backgroundStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("Running", systemImage: "circle.fill")
                    .superFont(11, weight: .semibold).foregroundStyle(Theme.textSecondary)
                ForEach(backgroundTasks) { task in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(task.description ?? task.command).superFont(11.5, weight: .medium).lineLimit(1)
                                // A long command must not push its pill off the screen.
                                .frame(maxWidth: 230, alignment: .leading)
                            TimelineView(.periodic(from: .now, by: 10)) { context in
                                Text(Self.taskAge(ms: context.date.timeIntervalSince1970 * 1000 - task.startedAt))
                                    .superFont(10).foregroundStyle(Theme.textTertiary)
                            }
                        }
                        Button {
                            backgroundTasks.removeAll { $0.id == task.id }
                            Task { try? await connection.stopBackgroundTask(chatId: chat.id, toolUseId: task.toolUseId) }
                        } label: { Image(systemName: "stop.fill").superFont(10) }
                        .accessibilityLabel("Stop \(task.description ?? task.command)")
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(Theme.content)
    }

    /// Whichever mirror this conversation has. The page wins the slot: two
    /// mirrors over one conversation leaves room for neither.
    @ViewBuilder
    private var mirror: some View {
        // The board wins the side slot while it is open — like the Mac, where
        // opening Todo covers the preview rather than fighting it for width.
        if boardShown { boardSide } else if pageShown { mirrorPage } else if simShown { mirrorSim }
    }

    @ViewBuilder
    private var mirrorPage: some View {
        // Compact chrome in both shapes: the side column is no wider than the
        // docked strip, and the roomy version's "Send to agent" button is sized
        // for the full-screen sheet — in a column it takes the row to itself.
        BrowserMirror(connection: connection, chat: chat, compact: true,
                      onAttach: { data in if let a = Attachment(imageData: data) { attachments.append(a) } },
                      onHide: { withAnimation(AppMotion.animation(.change)) { setPageHidden(true) } },
                      onExpand: { toggleTheater() },
                      expanded: theater,
                      paused: false)
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder
    private var mirrorSim: some View {
        SimulatorMirror(connection: connection, chat: chat,
                        onAttach: { data in if let a = Attachment(imageData: data) { attachments.append(a) } },
                        onHide: { withAnimation(AppMotion.animation(.change)) { setSimHidden(true) } },
                        onExpand: { toggleTheater() },
                        expanded: theater,
                        paused: false)
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// The page or simulator as picture in picture. The page wins
    /// when a conversation has both: one small picture, not two.
    @ViewBuilder
    private var pip: some View {
        if !theater, pageShown {
            pagePiP
        }
        if !theater, simShown {
            simPiP
        }
    }

    @ViewBuilder
    private var pagePiP: some View {
        if pageShown {
            MirrorPiP(size: MirrorPiP<EmptyView>.cardSize(aspect: pageAspect, fallback: CGSize(width: 200 * pipScale, height: 130 * pipScale),
                                                          long: pipLong),
                      glyph: "globe", label: pageLabel,
                      closeLabel: "Close the page", keyboardUp: composerFocused,
                      onOpen: { composerFocused = false; theaterSim = false; enterTheater() },
                      onClose: { withAnimation(AppMotion.animation(.change)) { setPageHidden(true) } }) {
                BrowserMirror(connection: connection, chat: chat, compact: true, paused: false, pip: true,
                              onAspect: { a in if abs((pageAspect ?? 0) - a) > 0.02 { pageAspect = a } })
            }
        }
    }

    @ViewBuilder
    private var simPiP: some View {
        if simShown {
            MirrorPiP(size: MirrorPiP<EmptyView>.cardSize(aspect: simAspect, fallback: CGSize(width: 108 * pipScale, height: 230 * pipScale),
                                                          long: pipLong),
                      glyph: "iphone", label: simLabel,
                      closeLabel: "Close the simulator", keyboardUp: composerFocused,
                      // Its own corner, so it never lands on the page's card.
                      place: ".sim", start: pageShown ? .topLeading : .topTrailing,
                      onOpen: { composerFocused = false; theaterSim = true; enterTheater() },
                      onClose: { withAnimation(AppMotion.animation(.change)) { setSimHidden(true) } }) {
                SimulatorMirror(connection: connection, chat: chat, paused: false, pip: true,
                                onAspect: { a in if abs((simAspect ?? 0) - a) > 0.02 { simAspect = a } })
            }
        }
    }

    /// How long the floating picture's long side is: a phone's 200pt is a
    /// thumbnail on an iPad, where there is the room to actually read it.
    private var pipLong: CGFloat {
        guard regular else { return 200 }
        return containerWidth >= 900 ? 340 : 280
    }
    /// The same growth for the size a picture has before its first frame says its shape.
    private var pipScale: CGFloat { pipLong / 200 }

    /// One bar per thing this conversation has open and you have put away.
    @ViewBuilder
    private func showBar(icon: String, label: String, show: @escaping () -> Void) -> some View {
        Button(action: show) {
            HStack(spacing: 8) {
                Image(systemName: icon).superFont(12)
                Text(label).superFont(13).lineLimit(1)
                Spacer(minLength: 8)
                Text("Show").superFont(13, weight: .medium)
                Image(systemName: "chevron.down").superFont(11, weight: .semibold)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .tint(Theme.textSecondary)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// Drag it to give the mirror more or less of the screen — down the middle
    /// when it is beside the conversation, across when it is above it.
    private var sideDivider: some View {
        Rectangle().fill(Theme.border).frame(width: 1)
            .overlay { Capsule().fill(Theme.textTertiary.opacity(0.5)).frame(width: 4, height: 36) }
            .frame(width: 18).contentShape(Rectangle())
            .background(Theme.panel)
            .gesture(
                DragGesture()
                    .onChanged { v in
                        if dragStart == nil { dragStart = pageFraction }
                        dragBy = v.translation.width
                    }
                    .onEnded { v in
                        let start = dragStart ?? pageFraction
                        pageResized = true
                        // The mirror is on the left, so dragging right makes it
                        // bigger.
                        pageFraction = min(0.72, max(0.2, start + v.translation.width / max(1, containerWidth)))
                        dragStart = nil
                        dragBy = 0
                    }
            )
    }

    /// Read up to whatever has landed. The chat this view was handed is a
    /// snapshot from the list; the live row carries the newer timestamp.
    private func markRead() {
        if let c = connection.chats.first(where: { $0.id == chat.id }) { connection.unread.markSeen(c) }
    }

    /// Send something.
    ///
    /// `fromComposer` is what separates your message from a button: tapping one
    /// of the agent's choices sends that choice, and used to empty the composer
    /// on its way out — so a half-written message was thrown away by answering a
    /// question. A choice takes nothing with it: not your draft, not the
    /// pictures you had attached.
    /// Hold a message, tap Reply: the quote sits above the composer until the
    /// next message goes, or until you dismiss it.
    private func beginReply(_ quote: ReplyQuote) {
        withAnimation(AppMotion.animation(.change)) { replyTarget = quote }
        composerFocused = true
        Haptics.tap()
    }

    /// An option picked from one of the agent's questions. It goes with the
    /// question quoted unless that question is the last thing said and the
    /// agent is waiting on it: sent bare after anything else, it read as an
    /// answer to whatever came last.
    /// Ask the Mac what each question in this chat shows (answered on a card, in the agent's chat…).
    private func refreshMacAsks() {
        let asks = AskLink.asks(in: transcript.events)
        guard connection.conductorLevel >= 6, !asks.isEmpty else { return }
        let c = connection
        let id = chat.id
        Task {
            guard let views = await c.askViews(chatId: id, asks: asks) else { return }
            let merged = AskLink.merge(asks, views)
            await MainActor.run {
                if merged.answers != macAsks.answers || merged.notes != macAsks.notes { macAsks = merged }
            }
        }
    }

    private func pick(_ p: ChoicePick) {
        // Claimed on the Mac first (AskLink): a relayed copy goes straight to its agent, and a copy
        // answered anywhere else sends nothing. Until it is through, the connection holds it.
        let took = connection.answerAsk(
            chatId: chat.id, choices: p.choices, picked: p.picked, askedAt: p.at,
            route: .chat(messageId: p.messageId, quote: p.question,
                         model: app.preferredModel.isEmpty ? nil : app.preferredModel, mode: app.preferredMode)
        ) { _ in refreshMacAsks() }
        if took { Haptics.tap() }
    }

    private func send(text: String, fromComposer: Bool = true, filesHandled: Bool = false,
                      quoting: ReplyQuote? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || (fromComposer && (!attachments.isEmpty || !files.isEmpty)) else { return }
        if fromComposer, let editing { sendEdit(editing, text); return }
        // `/loop …` is Superagent's, not the agent's: the Mac runs the loop and
        // answers in the conversation, the same as when it is typed there.
        if text.lowercased().hasPrefix("/loop"), text.dropFirst(5).first.map(\.isWhitespace) ?? true {
            if fromComposer, dictation.listening { dictation.stop() }
            Task {
                do { try await connection.loopCommand(chatId: chat.id, text: text) }
                catch let e as RpcError { error = e.message }
                catch let e { error = e.localizedDescription }
            }
            Haptics.tap()
            return
        }
        // Files go to the Mac first, in slices, and the message carries their
        // paths as text — the same way the desktop hands the agent its own
        // attachments: the path travels as text, which nothing drops.
        if fromComposer, !filesHandled, !files.isEmpty {
            let picked = files
            files = []
            Task {
                do {
                    var lines: [String] = []
                    defer { uploadStatus = nil }
                    for f in picked {
                        let r = try await connection.uploadFile(name: f.name, data: f.data) { frac in
                            uploadStatus = "Uploading \(f.name) \(Int(frac * 100))%"
                        }
                        if f.duration != nil || f.thumbnail != nil {
                            // Claude cannot watch video: name the file, its length and size,
                            // and the frames the Mac pulled out when it has ffmpeg.
                            var facts = [ByteCountFormatter.string(fromByteCount: Int64(f.data.count), countStyle: .file)]
                            if let d = f.duration { facts.insert("\(PickedFile.clock(d)) long", at: 0) }
                            var line = "Attached video: \(r.path) (\(facts.joined(separator: ", ")))"
                            if r.frames.isEmpty {
                                line += "\nClaude cannot watch video; to look inside it use ffmpeg, e.g. ffmpeg -i <path> -vf fps=1/5 frame-%02d.jpg."
                            } else {
                                line += "\nFrames from it: " + r.frames.joined(separator: ", ")
                            }
                            lines.append(line)
                        } else {
                            lines.append("Attached file: " + r.path)
                        }
                    }
                    let joined = (text.isEmpty ? "" : text + "\n\n") + lines.joined(separator: "\n")
                    send(text: joined, fromComposer: fromComposer, filesHandled: true)
                } catch let e as RpcError {
                    files = picked
                    error = e.message
                } catch let e {
                    files = picked
                    error = e.localizedDescription
                }
            }
            return
        }
        let sending = fromComposer ? attachments : []
        let perImage = Attachment.messageBudget / max(1, sending.count)
        let images = sending.map { (mediaType: "image/jpeg", data: $0.jpeg(maxBytes: perImage)) }
        // Sending ends the dictation that wrote it. Left running, the recogniser
        // goes on delivering results — including the final one, after the send —
        // and each of those was written straight back into the composer. (The
        // composer also marks dictation spent; stopping it here is the source.)
        if fromComposer, dictation.listening { dictation.stop() }
        withAnimation(AppMotion.animation(.change)) {
            // The draft is the composer's now and it clears itself; here we only
            // clear what this view still owns.
            if fromComposer { attachments = [] }
            // The quote belongs to the message it went with, not to the next one.
            let quote = fromComposer ? replyTarget : quoting
            if fromComposer { replyTarget = nil }
            connection.sendMessage(chatId: chat.id, text: text, images: images,
                                   model: app.preferredModel.isEmpty ? nil : app.preferredModel,
                                   mode: app.preferredMode,
                                   replyTo: quote)
        }
        Haptics.tap()
    }

    /// The Mac has a page open here, and you haven't put it away.
    /// The docked page's height, capped so the conversation keeps a usable
    /// amount of room. At 42% of a 724pt chat area the page took 304pt and the
    /// transcript was left with 219: less than one bubble, which reads as an
    /// empty chat you have to scroll up to find. The page can still be dragged
    /// bigger deliberately; it just will not start that way.
    /// Todo beside the conversation. The same BoardView the push shows; only
    /// the chrome differs, because there is no navigation bar to carry a title
    /// or a Back — a header and an × do those jobs.
    private var boardSide: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Todo").superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                Text(workspace.name).superFont(12).foregroundStyle(Theme.textTertiary)
                Spacer()
                Button {
                    withAnimation(AppMotion.animation(.change)) { boardShown = false }
                } label: {
                    Image(systemName: "xmark")
                        .superFont(12, weight: .semibold)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.hoverPlain)
                .accessibilityLabel("Close Todo")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Divider().overlay(Theme.border)
            BoardView(connection: connection, workspace: workspace)
        }
        .background(Theme.panel)
    }

    private var pageAttached: Bool { connection.browsers[chat.id]?.open == true }

    private var simAttached: Bool { connection.simulators[chat.id]?.open == true }

    /// Typing on a phone with a page (or the simulator) up. The page stays and
    /// takes the room; the messages step aside until the keyboard goes. It used
    /// to be the other way round, which hid the very thing you were writing
    /// about.
    private var typingOverMirror: Bool { composerFocused && !wide && (pageShown || simShown) }
    /// The transcript steps aside and the conversation floats over the mirror:
    /// typing over it, or full screen.
    private var chatFloats: Bool { (pageShown || simShown) && theater }

    /// Tapping the floating messages is the way back to the conversation. It
    /// replaced a "Show chat" button on the keyboard's toolbar, which removed
    /// itself mid-tap as the keyboard went — and that crashed on devices.
    private var floatingChat: some View {
        let stream = connection.stream(chat.id)
        return FloatingChat(lines: FloatingChat.lines(events: QuietTurns.fold(ConversationOrder.arrange(transcript.events).all), outbox: transcript.outbox),
                            live: stream.active && !QuietTurns.mayBeQuiet(stream.text) ? stream.text : nil,
                            // Clear of the mirror's own button row.
                            bottomInset: 58) {
            withAnimation(AppMotion.animation(.change)) {
                theater = false
                composerFocused = false
            }
        }
    }

    /// With a hardware keyboard the cursor waits in the message box, as on the
    /// Mac: opening a conversation is so you can type in it. Without one this
    /// would throw the on-screen keyboard over a conversation you came to read.
    private func focusForKeyboard() {
        #if DEBUG
        // `-noKeyboard`: a conversation to look at (the store screenshots), not to type in.
        if ProcessInfo.processInfo.arguments.contains("-noKeyboard") || ProcessInfo.processInfo.arguments.contains("-composerStudy") { return }
        #endif
        guard KeyboardRoom.hardwareAttached || hardwareKeyboardAttached || keyboardStrip else { return }
        // ⌘K is giving the cursor to a conversation: this one (TakesCursor) or the one beside it. Opened after it
        // got there, this one is where the person went next.
        let hand = CursorHandOver.shared
        if hand.active {
            guard hand.arrived, hand.target != chat.id else { return }
            hand.stop()
        }
        Task { @MainActor in
            // The composer may still be mounting as the conversation appears.
            for wait in [0, 120, 400] {
                if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
                // Gone already (Back straight away): not from off screen.
                if !onScreen { return }
                // A request stands over it, or is about to: the two took the cursor from each other, and iPadOS
                // ended the app over it (2026-12-31).
                if KeyboardRoom.away > 0 || app.summaryRequest != nil { cursorOwed = true; return }
                // Never out of a field the person is typing in.
                if !composerFocused, !FirstResponder.isTyping { composerFocused = true }
            }
        }
    }

    private func toggleTheater() {
        if theater {
            withAnimation(AppMotion.animation(.change)) { theater = false }
        } else {
            enterTheater()
        }
    }

    /// Full screen, on a phone and an iPad alike: the picture in picture is
    /// small on both, and tapping it is how you get the page to work in.
    private func enterTheater() {
        withAnimation(AppMotion.animation(.change)) { theater = true }
    }
    /// The simulator gets the docked slot only when there is no page in it: two
    /// mirrors over one conversation on a phone leaves room for neither.
    /// On an iPad both float at once, each in its own corner: there is room
    /// for a page and a phone beside the conversation.
    private var simShown: Bool { simAttached && (regular || !pageShown) && !simHidden }
    /// Which one full screen shows when both are up: the one that was tapped.
    @State private var theaterSim = false
    private var simLabel: String { connection.simulators[chat.id]?.device ?? "Simulator" }

    /// The page's host, or its title when there is no useful host.
    private var pageLabel: String {
        guard let b = connection.browsers[chat.id] else { return "Page" }
        if let host = URL(string: b.url)?.host?.replacingOccurrences(of: "www.", with: ""), !host.isEmpty {
            return host
        }
        return b.title.isEmpty ? "Page" : b.title
    }

    /// There is room for two columns. The mirror goes beside the conversation
    /// rather than on top of it, and it stays put while you type — the reason
    /// it gets out of the way on a phone is the keyboard, and here there is
    /// room for both.
    ///
    /// Room, not just a regular size class: an iPad held upright with the
    /// sidebar showing reports regular too, and leaves the conversation about
    /// 500pt. Two columns there overflowed it — the page and the chat were
    /// both clipped at the edges and the composer shrank to its mic. Below
    /// what the two need (see paneWidth) the page goes on top, as on a phone.
    private var wide: Bool { regular && (containerWidth == 0 || containerWidth >= 700) }
    /// An iPad's kind of window, whatever room this column has in it. Todo
    /// keeps its panel here (it must not be a pushed screen on an iPad: that
    /// push-then-Back was a crash); without room for two columns the panel
    /// takes the whole column until it is closed.
    private var regular: Bool { width == .regular }

    /// The mirror's share of the width, held between a fifth and two thirds so
    /// neither column becomes a stripe.
    private var paneWidth: CGFloat {
        // Never so wide that the conversation becomes a column of one-word
        // lines, and never so narrow that the page is a strip.
        max(320, min(containerWidth * pageFraction, containerWidth - 380))
    }

    /// Putting a mirror away is a decision about this conversation, not about
    /// this visit to it — and an expensive one to forget: a mirror you did not
    /// want back is a picture a second crossing the relay. Kept per chat, so
    /// leaving and coming back finds it where you left it. (The unsent draft is
    /// kept the same way, but by the composer that owns it now.)
    private static func hiddenKey(_ chatId: String) -> String { "pageHidden:" + chatId }
    private static func simHiddenKey(_ chatId: String) -> String { "simHidden:" + chatId }

    private func loadHidden() {
        pageHidden = UserDefaults.standard.bool(forKey: Self.hiddenKey(chat.id))
        simHidden = UserDefaults.standard.bool(forKey: Self.simHiddenKey(chat.id))
    }

    private func setSimHidden(_ hidden: Bool) {
        simHidden = hidden
        UserDefaults.standard.set(hidden, forKey: Self.simHiddenKey(chat.id))
    }

    private func setPageHidden(_ hidden: Bool) {
        pageHidden = hidden
        UserDefaults.standard.set(hidden, forKey: Self.hiddenKey(chat.id))
    }

    private var pageShown: Bool {
        connection.browsers[chat.id]?.open == true && !pageHidden
    }

    /// The compass shows or hides the page; with nothing open it opens the
    /// full-screen mirror so you can type an address.
    private func togglePage() {
        if connection.browsers[chat.id]?.open == true {
            withAnimation(AppMotion.animation(.change)) { setPageHidden(!pageHidden) }
        } else {
            showBrowserSheet = true
        }
    }

    /// "New chat": a fresh conversation in this project, opened in place.
    private func newChat() {
        guard !creating else { return }
        creating = true
        Task {
            defer { creating = false }
            do {
                let id = try await connection.createChat(workspaceId: workspace.id)
                if let c = connection.chats.first(where: { $0.id == id }) { app.openChatId = c.id }
                Haptics.tap()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func answer(id: String, approve: Bool, turn: Bool) {
        Task {
            do { try await connection.answerApproval(id: id, approve: approve, trustRest: turn); Haptics.success() }
            catch { self.error = error.localizedDescription }
        }
    }

    /// Photos come off the library asynchronously (an iCloud original can take
    /// seconds to download). The composer shows a spinner chip meanwhile, and a
    /// photo that cannot be read says so, instead of silently vanishing.
    private func loadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pickerItems = []
        photosLoading += items.count
        Task {
            var failed = 0
            for item in items {
                defer { photosLoading -= 1 }
                // A video goes to the Mac as a file (the agent gets its path);
                // a picture stays an image attachment, as before.
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    do {
                        files.append(try await PickedVideo.load(item))
                    } catch {
                        self.error = error.localizedDescription
                    }
                    continue
                }
                if let a = await Self.attachment(from: item) { attachments.append(a) } else { failed += 1 }
            }
            if failed > 0 {
                error = failed == 1 ? "That photo could not be read. If it is stored in iCloud, wait for it to download and try again."
                    : "\(failed) photos could not be read. If they are stored in iCloud, wait for them to download and try again."
            }
        }
    }

    /// Raw bytes first; failing that, the system's own image decode (some
    /// HEIC/RAW items do not hand over `Data`).
    static func attachment(from item: PhotosPickerItem) async -> Attachment? {
        if let data = try? await item.loadTransferable(type: Data.self), let a = Attachment(imageData: data) { return a }
        if let img = try? await item.loadTransferable(type: PickedUIImage.self),
           let data = img.image.jpegData(compressionQuality: 0.9), let a = Attachment(imageData: data) { return a }
        return nil
    }

    /// The desktop's rule, carried over: the window is what the session
    /// reported it resolved to, else inferred from the model id — the 1M-class
    /// models by name, the 200K baseline for everything else.
    private var contextReading: (used: Int, window: Int)? {
        #if DEBUG
        // `-withContext`: a nearly full memory, so the ring round the logo can be looked at.
        if ProcessInfo.processInfo.arguments.contains("-withContext") { return (800_000, 1_000_000) }
        #endif
        guard let used = transcript.contextTokens else { return nil }
        let model = (transcript.model ?? "").lowercased()
        let window = (model.contains("[1m]") || model.contains("fable") || model.contains("opus"))
            ? 1_000_000 : 200_000
        return (used, window)
    }

    /// Show the next batch of earlier messages — the button's and the scroll-to-top's one way in.
    /// `PrependKeeper` keeps the reader's place as the rows are added above it.
    private func showEarlier() {
        if ScrollProbe.on { ScrollProbe.mark = "load@\(Int(scrollMetrics.top)) hidden=\(window.hidden)" }
        // Asking for older ones is reading, wherever the page is: in a chat just opened too.
        following = false
        beginReading()
        let now = window
        guard let first = now.firstItemId, now.hidden > 0 else {
            scrollMetrics.wantsEarlier = true
            moreFromTheMac()
            return
        }
        // From the rows on screen up, not from the newest down: with enough new ones arrived since, a
        // bigger budget from the end reached no further than what was already shown.
        let floor = TurnWindow.earlier(turns, than: first, weight: textBudget)
        windowFloor = floor
        if let floor { windowEnd = TurnWindow.end(turns, from: floor, keep: prependKeeper.onScreen.last, cap: readingCap) }
        // The next page is asked for before the reader gets to the last rows held here.
        if window.hidden < Self.earlyRows { moreFromTheMac() }
    }
    private static let earlyRows = 60

    /// The list stays put at its top from now on (ReadBack), and nothing the phone holds is let go of.
    private func beginReading() {
        guard reading == nil, let first = transcript.events.suffix(Self.eventCap).first?.seq else { return }
        let read = ReadBack(breaks: [first])
        connection.startReadingBack(chatId: chat.id, by: read.reader)
        reading = read
        if windowFloor == nil { windowFloor = window.firstItemId }
    }

    /// The list goes further up: over what is held already, else over a page from the Mac.
    private func moreFromTheMac() {
        guard let from = reading?.from else { return }
        if let first = transcript.firstSeq, first < from {
            reading?.begin(at: first)
            rebuild()
        } else if connection.canReadBack(chat.id) {
            Task {
                guard await connection.loadOlder(chatId: chat.id), let first = connection.transcripts[chat.id]?.firstSeq else { return }
                reading?.begin(at: first)
                rebuild()
            }
        } else {
            scrollMetrics.wantsEarlier = false
        }
    }

    /// Rows the reader waited for at the top are here. A page can hold none that shows (hidden wake-ups): the next one then.
    private func earlierArrived() {
        guard reading != nil else { scrollMetrics.wantsEarlier = false; return }
        if window.hidden > 0 { scrollMetrics.wantsEarlier = false; showEarlier() }
        else if !connection.historyState.loading.contains(chat.id), connection.historyState.trouble[chat.id] == nil { moreFromTheMac() }
    }

    /// One batch of newer rows at the bottom, and as much less at the top, out of sight.
    private func showLater() {
        guard let floor = windowFloor, let end = windowEnd else { return }
        let next = TurnWindow.later(turns, floor: floor, end: end, top: prependKeeper.onScreen.first, weight: 2 * textBudget, cap: readingCap)
        windowFloor = next.floor
        windowEnd = next.end
    }

    private func loadLaterIfAtEnd() {
        let metrics = scrollMetrics
        guard metrics.fingerScrolling, !metrics.laterPending else { return }
        metrics.laterPending = true
        // Off this layout commit, as every other change made from the scroll's own measurements.
        Task { @MainActor in
            showLater()
            try? await Task.sleep(for: .milliseconds(150))
            metrics.laterPending = false
        }
    }

    /// Back at the newest message: nothing old is kept or laid out any more.
    private func stopReading() {
        windowEnd = nil
        scrollMetrics.wantsEarlier = false
        guard let reader = reading?.reader else { return }
        reading = nil
        connection.stopReadingBack(chatId: chat.id, by: reader)
        rebuild()
    }

    // MARK: Pins, and changing the last message (Connection+History)

    private var pins: [WirePin] { connection.historyLevel >= 1 ? connection.historyState.pins[chat.id] ?? [] : [] }
    private var editing: EditTarget? { connection.historyLevel >= 1 ? connection.historyState.edits[chat.id] : nil }
    /// The person wrote again since (on the Mac, say): the edit is a message of its own now.
    private var editIsLate: Bool { editing.map { e in (actions.lastOwn ?? e.seq) > e.seq } ?? false }

    private func setUpHistory() {
        // A view made anew starts at the end, whatever an earlier one had read back to. Another tile may
        // be reading this chat: what it reads stays.
        if reading == nil { connection.stopReadingBack(chatId: chat.id) }
        connection.restoreEdit(chat.id)
        actions.pin = { e, on in pin(seq: e.seq, id: nil, on: on) }
        actions.edit = beginEdit
    }

    private func linkBack() {
        guard connection.historyState.trouble[chat.id] != nil else { return }
        connection.historyState.trouble[chat.id] = nil
        if scrollMetrics.wantsEarlier { moreFromTheMac() }
    }

    private func pin(seq: Int?, id: String?, on: Bool) {
        Task {
            do { try await connection.setPinned(chatId: chat.id, seq: seq, id: id, on: on); Haptics.tap() }
            catch { notice = error.localizedDescription }
        }
    }

    /// To a pinned message, however far back: the pages up to it first, then its rows at the top of the screen.
    private func goTo(_ pin: WirePin) {
        // A second tap while it is on its way: never mind.
        guard !finding else { finding = false; return }
        guard let seq = pin.seq else { pinText = SelectedText(text: pin.text); return }
        finding = true
        following = false
        atBottom = false
        beginReading()
        Task {
            defer { finding = false }
            while finding, onScreen, let first = connection.transcripts[chat.id]?.firstSeq, first > seq {
                if connection.historyState.loading.contains(chat.id) { try? await Task.sleep(for: .milliseconds(60)); continue }
                guard connection.canReadBack(chat.id), await connection.loadOlder(chatId: chat.id) else { break }
            }
            guard finding, onScreen, reading != nil else { return }
            if let first = connection.transcripts[chat.id]?.firstSeq { reading?.begin(at: first) }
            var row: String?
            // Another rebuild may overtake this one; its rows are as good.
            for _ in 0..<4 where row == nil {
                await rebuild().value
                row = TurnWindow.row(ofSeq: seq, in: turns)
            }
            guard let row else {
                if let why = connection.historyState.trouble[chat.id] { notice = "This message did not load: \(why)." }
                else { pinText = SelectedText(text: pin.text) }
                return
            }
            scrollMetrics.wantsEarlier = false
            let floor = TurnWindow.earlier(turns, than: row, weight: 1_500) ?? row
            windowFloor = floor
            windowEnd = TurnWindow.end(turns, from: floor, keep: row, cap: readingCap)
            // Until its rows are laid out, and once more when they have their real heights.
            for _ in 0..<25 {
                try? await Task.sleep(for: .milliseconds(30))
                if prependKeeper.show(row, below: PinStrip.room) { break }
            }
            foundRow = row
            try? await Task.sleep(for: .milliseconds(120))
            if !scrollMetrics.fingerScrolling { _ = prependKeeper.show(row, below: PinStrip.room) }
            try? await Task.sleep(for: .seconds(1.6))
            if foundRow == row { foundRow = nil }
        }
    }

    /// The person's last message back in the box, as the Mac's Edit does; nothing is removed until it is sent.
    private func beginEdit(_ e: WireEvent) {
        guard case let .user(_, text, images, _, replyTo) = e.data else { return }
        if isWorking { notice = "The agent is working. Stop it or wait until it is done, then edit your message."; return }
        if !transcript.outbox.isEmpty { notice = "You have a newer message on its way. Wait until it is sent."; return }
        withAnimation(.easeOut(duration: 0.18)) {
            replyTarget = nil
            connection.keepEdit(chat.id, EditTarget(seq: e.seq, text: text, bare: !images.isEmpty || replyTo != nil))
        }
        composerFocused = true
        Haptics.tap()
    }

    private func sendEdit(_ edit: EditTarget, _ text: String) {
        let late = editIsLate
        if isWorking, !late { notice = "The agent is working. Stop it or wait until it is done, then send this. Nothing was removed."; return }
        if dictation.listening { dictation.stop() }
        withAnimation(.easeOut(duration: 0.2)) {
            connection.sendMessage(chatId: chat.id, text: text,
                                   model: app.preferredModel.isEmpty ? nil : app.preferredModel, mode: app.preferredMode,
                                   edits: late ? nil : edit.seq)
            connection.keepEdit(chat.id, nil)
        }
        Haptics.tap()
    }

    /// Scrolled up to near the top by the reader (not by us): show the next batch of earlier messages,
    /// a screen before they get there, and one batch at a time (the next only once this one is laid out).
    private func loadEarlierIfAtTop() {
        #if DEBUG
        // UI tests of the button: scrolling loads nothing, so the button can be reached.
        if ProcessInfo.processInfo.arguments.contains("-earlierByTap") { return }
        #endif
        let metrics = scrollMetrics
        guard metrics.fingerScrolling, !metrics.earlierPending, metrics.contentHeight > 0 else { return }
        // Nothing held is left: the Mac's next page, once, and not again by itself after it said no.
        guard window.hidden > 0 || (!metrics.wantsEarlier && connection.canReadBack(chat.id) && connection.historyState.trouble[chat.id] == nil) else { return }
        metrics.earlierPending = true
        showEarlier()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            metrics.earlierPending = false
        }
    }

    /// Coalesced scroll-to-end off the current layout commit so geometry callbacks
    /// never mutate `ScrollPosition` synchronously inside `CA::Transaction::commit`.
    ///
    /// Never while the reader's finger is on the transcript or it is still gliding from a flick:
    /// `following` only turns off when the gesture comes to rest, so until then every streamed word,
    /// arriving batch or resize of the card above (the Conductor's chat has all three, all the time)
    /// put the transcript back at the end under the finger, and a drag up through it did nothing
    /// (2026-11-30, iPhone Duo, build 232). Where the gesture rests decides: at the end it follows
    /// again (`ScrollFollowPolicy.onFingerRest`), and the next update catches up.
    private func scheduleScrollToEnd() {
        let metrics = scrollMetrics
        guard !metrics.scrollEndPending,
              ScrollFollowPolicy.autoScrolls(following: following, fingerScrolling: metrics.fingerScrolling,
                                             chatFloats: chatFloats) else { return }
        metrics.scrollEndPending = true
        Task { @MainActor in
            metrics.scrollEndPending = false
            if ScrollFollowPolicy.autoScrolls(following: following, fingerScrolling: metrics.fingerScrolling,
                                              chatFloats: chatFloats),
               !ScrollFollowPolicy.alreadyAtEnd(gap: metrics.gapToEnd) {
                scrollToEnd(animated: false)
            }
        }
    }

    /// Came here for what the agent is waiting on: its question or permission is the last thing
    /// it said, so go to the end and make it glow until it has been seen.
    private func showRequestIfAsked() {
        guard app.focusRequestChatId == chat.id else { return }
        let named = app.focusRequestId
        app.focusRequestChatId = nil
        app.focusRequestId = nil
        windowFloor = nil
        following = true
        atBottom = true
        scrollToEnd(animated: false)
        highlightRequest = true
        Task {
            try? await Task.sleep(for: .seconds(4))
            highlightRequest = false
        }
        requestWanted = (named, Date().addingTimeInterval(10))
        showBuriedRequest()
    }

    /// A key's or a login's card stays up while the agent goes on, so it can be far above the end: then it comes to
    /// the person. Once per visit, and never when the card itself is what they see.
    private func showBuriedRequest() {
        guard let wanted = requestWanted else { return }
        guard Date() < wanted.until else { requestWanted = nil; return }
        guard connection.state == .connected else { return }
        switch OpenRequest.show(wanted.id, in: transcript.events) {
        case .wait: return
        case .here: break
        case let .sheet(ask): answering = RequestToAnswer(chatId: chat.id, ask: ask)
        }
        requestWanted = nil
    }

    /// The transcript is not drawn until a layout shows it at its end (see `landed`), and at most
    /// for a moment: whatever happens, it shows after 1.5 s.
    private func hideUntilLanded() {
        landed = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            if !landed { landed = true }
        }
    }

    private func scrollToEnd(animated: Bool = true) {
        if animated { withAnimation(.easeOut(duration: 0.2)) { position.scrollTo(edge: .bottom) } }
        else { position.scrollTo(edge: .bottom) }
    }

}

/// A photo decoded by the system, for items that will not give raw `Data`.
struct PickedUIImage: Transferable {
    let image: UIImage
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            guard let i = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            return PickedUIImage(image: i)
        }
    }
}

/// A picked photo, downscaled the way the desktop pastes them.
struct Attachment: Identifiable {
    let id = UUID()
    let thumbnail: UIImage
    private let image: UIImage

    init?(imageData: Data) {
        guard let img = UIImage(data: imageData) else { return nil }
        image = Attachment.resized(img, maxSide: 1600)
        thumbnail = Attachment.resized(img, maxSide: 320)
    }

    /// JPEG bytes no larger than `maxBytes`. One relay frame carries the whole
    /// message (base64 inside base64 inside JSON), and the relay's ceiling is
    /// 1 MiB — Cloudflare's WebSocket message limit — so photos must be trimmed
    /// here, not there. Quality first, then size.
    func jpeg(maxBytes: Int) -> Data {
        var img = image
        var quality: CGFloat = 0.82
        var data = img.jpegData(compressionQuality: quality) ?? Data()
        while data.count > maxBytes {
            if quality > 0.5 {
                quality -= 0.12
            } else {
                img = Attachment.resized(img, maxSide: max(img.size.width, img.size.height) * 0.75)
                quality = 0.7
            }
            data = img.jpegData(compressionQuality: quality) ?? Data()
            if max(img.size.width, img.size.height) < 200 { break }
        }
        return data
    }

    /// Total JPEG budget for one message, split across its images.
    static let messageBudget = 480_000

    private static func resized(_ img: UIImage, maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(img.size.width, img.size.height))
        guard scale < 1 else { return img }
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

struct WorkingRow: View {
    let since: Date
    var body: some View {
        // Ticks on its own: a timer on the whole chat re-evaluated every turn
        // in the conversation once a second.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Theme.textSecondary)
                Text("Working · \(Int(max(0, context.date.timeIntervalSince(since))))s")
                    .superFont(12.5, weight: .medium, monospacedDigit: true)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
        }
    }
}

#if DEBUG
/// Debug-only: `-scrollHarness` opens a synthetic transcript so the scrolling
/// can be exercised in the simulator without pairing a Mac.
struct ChatHarness: View {
    @State private var connection: Connection?
    var body: some View {
        Group {
            if let c = connection {
                ChatView(connection: c,
                         chat: WireChat(id: "harness", workspaceId: "w", title: "Scroll harness",
                                        updatedAt: 0, live: false, preview: nil),
                         workspace: WireWorkspace(id: "w", name: "harness", path: "/tmp/harness",
                                                  kind: "repo", status: .idle, branch: "main",
                                                  browserUrl: nil, subrepos: nil))
                .navigationDestination(for: FileRef.self) { ref in FileView(connection: c, ref: ref) }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: studyWidth)
        .environment(\.dynamicTypeSize, studyLarge ? .accessibility1 : .large)
        .task {
            if connection == nil {
                if ProcessInfo.processInfo.arguments.contains("-composerStudy") {
                    UserDefaults.standard.set(true, forKey: "composer.settingsOpen")
                    let empty = ProcessInfo.processInfo.arguments.contains("-studyEmpty")
                    UserDefaults.standard.set(empty ? "" : "Also can we make this part nicer?\nUse liquid glass maybe.\nCan you show me first\nhow it would look?", forKey: "draft:harness")
                }
                connection = Connection.scrollHarness()
            }
        }
    }

    private var studyWidth: CGFloat? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-studyWidth"), i + 1 < args.count,
              let width = Double(args[i + 1]) else { return nil }
        return width
    }
    private var studyLarge: Bool { ProcessInfo.processInfo.arguments.contains("-studyLarge") }
}
#endif

/// What the chat asks the Mac about itself (Connection+History), and what it has to say about it. Its own modifier:
/// one more in `events` and the type checker gave up.
private struct ChatHistoryWatch: ViewModifier {
    let connected: Bool
    let working: Bool
    /// Moves when the Mac says its pins or Until done are others now.
    let changes: Int
    @Binding var pinText: SelectedText?
    @Binding var notice: String?
    let refresh: () async -> Void
    let back: () -> Void

    func body(content: Content) -> some View {
        content
            .task(id: connected) {
                guard connected else { return }
                back()
                await refresh()
            }
            // A turn that ended may have used one of its goes on, or stopped it.
            .onChange(of: working) { _, now in if !now, connected { Task { await refresh() } } }
            .onChange(of: changes) { _, _ in if connected { Task { await refresh() } } }
            .sheet(item: $pinText) { SelectTextSheet(text: $0.text) }
            .alert("Not now", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") {}
            } message: { Text(notice ?? "") }
    }
}

/// See ChatView.scheduleRebuild.
private final class RebuildGate: @unchecked Sendable {
    var pending = false
    /// Bumped by every rebuild; a result that is not the newest is dropped.
    var generation = 0
    /// The whole of the reply streaming in right now, as it will read once
    /// finished. Kept here, not in state, so a word does not redraw the chat.
    var streamed = ""
}

/// Cuts off only what sticks out at the top; the sides and the bottom stay open.
private struct BelowTopEdge: Shape {
    func path(in rect: CGRect) -> Path { Path(CGRect(x: rect.minX - 2000, y: rect.minY, width: rect.width + 4000, height: rect.height + 2000)) }
}

/// Snapshot of scroll geometry reported by the single `.onScrollGeometryChange`
/// on the transcript. Rounded so subpixel layout jitter never fires callbacks.
private struct ScrollSnapshot: Equatable {
    var height: CGFloat
    var offsetY: CGFloat
    var contentHeight: CGFloat
    /// The offset that shows the end (content and its bottom inset, less the view; never above
    /// the top when everything fits).
    var endOffset: CGFloat
    var atEnd: Bool
}

/// `-scrollProbe` (UI tests only): every scroll-geometry change of an open chat, as the distance
/// from its end, written to `SCROLL_PROBE_OUT`. A geometry change is every layout that could move
/// what is on screen, so "every sample after the open is at the end" is "no frame showed anything
/// but the newest message". Off in the app: one Bool read per geometry change.
@MainActor
enum ScrollProbe {
    static let on = ProcessInfo.processInfo.arguments.contains("-scrollProbe")
    private static var opens: [[String: Any]] = []
    private static var start = Date()

    static func open(_ chatId: String, view: String) {
        guard on else { return }
        start = Date()
        opens.append(["chat": chatId, "view": view, "samples": [[String: Any]]()])
        write()
    }

    static func note(_ chatId: String, view: String, _ gap: CGFloat, _ content: CGFloat, _ offset: CGFloat, drawn: Bool) {
        guard on, var last = opens.last, last["chat"] as? String == chatId else { return }
        startMeter(); lastOffset = offset
        // Another view of the same chat (not the one that just appeared) is noted as such.
        if last["view"] as? String != view { last["others"] = (last["others"] as? Int ?? 0) + 1; opens[opens.count - 1] = last; write(); return }
        var samples = last["samples"] as? [[String: Any]] ?? []
        samples.append(["t": Int(Date().timeIntervalSince(start) * 1000), "gap": Int(gap), "content": Int(content), "offset": Int(offset), "drawn": drawn])
        last["samples"] = samples
        opens[opens.count - 1] = last
        write()
    }

    private static func write() {
        guard let out = ProcessInfo.processInfo.environment["SCROLL_PROBE_OUT"],
              let data = try? JSONSerialization.data(withJSONObject: opens) else { return }
        try? data.write(to: URL(fileURLWithPath: out))
    }

    /// Frames that took longer than two refreshes while the probe is on, with where the page was
    /// and what the transcript was doing (`mark`), written next to the samples as `<out>.frames`.
    static var lastOffset: CGFloat = 0
    static var mark = ""
    private static var meter: FrameMeter?
    static func startMeter() {
        guard on, meter == nil else { return }
        meter = FrameMeter()
    }
    fileprivate static func frame(_ dt: Double) {
        guard let out = ProcessInfo.processInfo.environment["SCROLL_PROBE_OUT"] else { return }
        frames.append(["dt": Int(dt * 1000), "offset": Int(lastOffset), "mark": mark])
        if frames.count % 1 == 0, let data = try? JSONSerialization.data(withJSONObject: frames) {
            try? data.write(to: URL(fileURLWithPath: out + ".frames"))
        }
    }
    private static var frames: [[String: Any]] = []

    static let autoScroll = on && ProcessInfo.processInfo.arguments.contains("-autoScroll")
    private static var driver: AutoDriver?
    /// `-scrollProbe -autoScroll`: scrolls the page up by itself at a steady speed, asks for earlier
    /// rows when it reaches the top (the same call the finger path makes) and records, per load,
    /// how far the row at the top of the screen moved (it must not). By the row and not by the distance from
    /// the END: far up a chat its newest rows are left out, which moves the end and nothing on screen. And the longest frame. Written to `<out>.drive`.
    @MainActor static func drive(_ keeper: PrependKeeper, hidden: @escaping () -> Int, more: @escaping () -> Void) {
        guard autoScroll, driver == nil else { return }
        driver = AutoDriver(keeper: keeper, hidden: hidden, more: more)
    }

    @MainActor private final class AutoDriver: NSObject {
        let keeper: PrependKeeper, hidden: () -> Int, more: () -> Void
        var link: CADisplayLink?
        var last: CFTimeInterval = 0
        var loading: (start: CFTimeInterval, row: String, y: CGFloat, hidden: Int, maxDev: CGFloat, devs: [Int], maxDt: Double, frames: Int)?
        var loads: [[String: Any]] = []
        var scrollFrames = 0, scrollHitches = 0
        var worstScrollDt = 0.0
        var idle: CFTimeInterval = 0
        init(keeper: PrependKeeper, hidden: @escaping () -> Int, more: @escaping () -> Void) {
            self.keeper = keeper; self.hidden = hidden; self.more = more
            super.init()
            link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }
        func write(done: Bool) {
            guard let out = ProcessInfo.processInfo.environment["SCROLL_PROBE_OUT"] else { return }
            let o: [String: Any] = ["loads": loads, "scrollFrames": scrollFrames, "scrollHitches": scrollHitches,
                                    "worstScrollDtMs": Int(worstScrollDt * 1000), "done": done]
            if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: URL(fileURLWithPath: out + ".drive")) }
        }
        @objc func tick(_ l: CADisplayLink) {
            defer { last = l.timestamp }
            guard let sv = keeper.scrollView, last > 0 else { return }
            let dt = l.timestamp - last
            if var ld = loading {
                ld.frames += 1; ld.maxDt = max(ld.maxDt, dt)
                // A row that is gone from the page did not stay in place either.
                let dev = keeper.screenY(of: ld.row).map { $0 - ld.y } ?? 9_999
                if abs(dev) > 1 { ld.devs.append(Int(dev)) }
                ld.maxDev = max(ld.maxDev, abs(dev))
                loading = ld
                // Settled: the page has not moved for 1.5 s since the first change (or nothing changed in 12 s).
                if abs(dev) > 1 { idle = l.timestamp }
                let quiet = l.timestamp - max(idle, ld.start)
                if (idle > 0 && quiet > 1.5) || l.timestamp - ld.start > 12 {
                    loads.append(["hiddenBefore": ld.hidden, "hiddenAfter": hidden(), "maxDeviation": Int(ld.maxDev),
                                  "deviatingFrames": ld.devs.count, "devs": Array(ld.devs.prefix(12)),
                                  "longestFrameMs": Int(ld.maxDt * 1000), "finalDeviation": Int(dev)])
                    loading = nil; idle = 0
                    write(done: false)
                }
                return
            }
            if hidden() == 0 || loads.count >= 5 { write(done: true); link?.invalidate(); return }
            if sv.contentOffset.y <= 120, let row = keeper.onScreen.first, let y = keeper.screenY(of: row) {
                loading = (l.timestamp, row, y, hidden(), 0, [], 0, 0)
                more()
                return
            }
            scrollFrames += 1
            if dt > 0.025 { scrollHitches += 1 }
            worstScrollDt = max(worstScrollDt, dt)
            sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: max(0, sv.contentOffset.y - 1500 * dt)), animated: false)
        }
    }

    @MainActor private final class FrameMeter: NSObject {
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        override init() {
            super.init()
            link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func tick(_ l: CADisplayLink) {
            if last > 0 { let dt = l.timestamp - last; if dt > 0.034 { ScrollProbe.frame(dt) } }
            last = l.timestamp
        }
    }
}

/// Non-observed reference storage for scroll values read only by actions, never
/// by `ChatView.body`. Avoids re-rendering the view and its navigation toolbar
/// on every point of scroll or content-height change.
private final class ScrollMetrics: @unchecked Sendable {
    var top: CGFloat = 0
    var contentHeight: CGFloat = 0
    var fingerScrolling = false
    var atBottom = true
    var scrollEndPending = false
    /// The top of what is laid out was fixed by a touch that is not a drag yet.
    var heldByTouch = false
    /// Earlier rows were just asked for by scrolling and are being laid out.
    var earlierPending = false
    /// The same for newer rows at the bottom.
    var laterPending = false
    /// The reader is at the top of all that is held and waits for more.
    var wantsEarlier = false
    /// Points between the view and the transcript's very end (negative: past it). Nil until the
    /// first layout.
    var gapToEnd: CGFloat?
}

/// Pure decision rule for locking/clearing the transcript's `windowFloor` when
/// the reader finishes a scroll gesture. Keeping `floor` keyed on `following`
/// rather than `atBottom` prevents arriving batches from oscillating the window.
enum ScrollFollowPolicy {
    struct State: Equatable {
        var following: Bool
        var floor: String?
    }

    /// Whether an update (a streamed word, an arriving batch, the column changing height) may put
    /// the transcript back at its end. Not while the reader is scrolling it: see `scheduleScrollToEnd`.
    static func autoScrolls(following: Bool, fingerScrolling: Bool, chatFloats: Bool) -> Bool {
        following && !fingerScrolling && !chatFloats
    }

    /// Already showing the end: no scroll-to-end. The bottom anchor keeps a growing transcript at
    /// its end by itself, and `ScrollPosition.scrollTo(edge: .bottom)` asked again on top of that
    /// overshot the end by the top inset and sprang back, so every open of the Conductor showed a
    /// 257 pt jump at its newest message (2026-11-30, iPhone Duo, measured with `-scrollProbe`).
    static func alreadyAtEnd(gap: CGFloat?) -> Bool {
        guard let gap else { return false }
        return abs(gap) <= 1
    }

    /// A touch that held the window was let go without a drag. Following the end, both cuts go: with the lower one
    /// left behind the chat takes itself for not at its end after the next drag.
    static func onTouchRelease(following: Bool, floor: String?, end: String?) -> (floor: String?, end: String?) {
        following ? (nil, nil) : (floor, end)
    }

    static func onFingerRest(atEnd: Bool, currentFloor: String?, firstVisibleId: String?) -> State {
        if atEnd {
            return State(following: true, floor: nil)
        }
        return State(following: false, floor: currentFloor ?? firstVisibleId)
    }
}

/// Isolated equatable title view for `ChatView.chatToolbar` so routine transcript
/// updates do not re-evaluate `ProjectGlyph` and rebuild `UINavigationBar`'s titleView.
private struct ChatTitleButton: View, Equatable {
    let connection: Connection
    let workspace: WireWorkspace
    let title: String
    let subtitle: String
    let onTap: () -> Void

    nonisolated static func == (lhs: ChatTitleButton, rhs: ChatTitleButton) -> Bool {
        lhs.title == rhs.title && lhs.subtitle == rhs.subtitle && lhs.workspace.id == rhs.workspace.id
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                ProjectGlyph(connection: connection, workspace: workspace)
                    .foregroundStyle(Theme.textSecondary)
                VStack(spacing: 1) {
                    Text(title).superFont(15, weight: .semibold).lineLimit(1)
                        .foregroundStyle(Theme.textPrimary)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .superFont(11).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .buttonStyle(.hoverPlain)
        .accessibilityIdentifier("chat-title")
        .accessibilityLabel("\(title), rename")
    }
}

/// Isolated equatable tasks button for `ChatView.chatToolbar`.
private struct ChatTasksButton: View, Equatable {
    let openCount: Int
    let onTap: () -> Void

    nonisolated static func == (lhs: ChatTasksButton, rhs: ChatTasksButton) -> Bool {
        lhs.openCount == rhs.openCount
    }

    var body: some View {
        Button(action: onTap) {
            Image(systemName: "checklist")
                .overlay(alignment: .topTrailing) {
                    if openCount > 0 {
                        Text("\(openCount)").superFont(9, weight: .bold).foregroundStyle(Theme.accentFg)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Theme.accent, in: Capsule()).offset(x: 8, y: -6)
                    }
                }
        }
        .accessibilityLabel("Tasks")
    }
}

/// Everything ChatView derives from the events, computed off the main thread.
private struct ChatDerived: Sendable {
    let turns: [Turn]
    /// Messages sent while the agent was still answering, waiting for its turn to end
    /// (ConversationOrder): shown under the reply it is writing.
    let queued: [Turn]
    let gallery: [ChatImageSource]
    let tasks: [TaskItem]
    let timeIds: Set<String>
    let askAnswers: AskAnswers.Map
    let lastReply: String?
    let approvals: ApprovalStates
    /// What the freeze log says about this conversation (HangGuard.note).
    let stats: [String: String]
    let lastOwn: Int?

    init(_ all: [WireEvent], breaks: [Int]) {
        lastOwn = MessageActions.lastOwn(in: all)
        let order = ConversationOrder.arrange(all)
        // Superagent's check-ins fold into one quiet line; "[quiet]" replies are not drawn.
        let events = QuietTurns.fold(order.events)
        turns = TurnBuilder.build(events, breaks: breaks)
        queued = TurnBuilder.build(QuietTurns.fold(order.queued))
        gallery = ChatGallery.sources(in: events + order.queued)
        tasks = TaskList.build(all)
        timeIds = MessageTimeGroups.visibleIds(events + order.queued)
        askAnswers = AskAnswers.build(all)
        lastReply = events.last { e in
            switch e.data { case .user, .assistant: true; default: false }
        }.flatMap { if case let .assistant(_, t) = $0.data { t } else { nil } }
        approvals = ApprovalStates(events)
        var longest = 0, longestKind = "", textBytes = 0, diffLines = 0, maxDiff = 0
        for e in events {
            let n: Int
            switch e.data {
            case .user(_, let t, _, _, _), .assistant(_, let t), .thinking(_, let t): n = t.utf8.count
            case .diff(_, _, let hunks):
                let lines = hunks.reduce(0) { $0 + $1.added.count + $1.removed.count }
                diffLines += lines; maxDiff = max(maxDiff, lines); n = 0
            default: n = 0
            }
            textBytes += n
            if n > longest { longest = n; longestKind = e.data.kind }
        }
        stats = [
            "events": "\(events.count)", "turns": "\(turns.count)", "textBytes": "\(textBytes)",
            "longestText": "\(longest) (\(longestKind))", "diffLines": "\(diffLines)", "biggestDiff": "\(maxDiff)"
        ]
    }
}

/// The reply being typed. The only view that reads the streamed text, so it
/// is the only one a streamed word redraws.
private struct StreamingReply: View {
    let stream: LiveStream
    /// The whole reply so far, each time it grows.
    var onText: (String) -> Void = { _ in }
    /// The agent's last finished message. A stream that is all of it already is the same reply
    /// still on screen after it landed (its clearing missed): not shown twice, and its question
    /// not answerable twice.
    let finished: String?
    let holds: () -> AskHolds
    let retry: (AskChoices) -> Void
    let choose: (ChoicePick) -> Void
    let onGrow: () -> Void
    /// How many characters of the reply are on screen. It arrives in bursts;
    /// this follows it at an even pace (StreamPace), as the Mac does.
    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // "[quiet]" being written is Main's silent answer to a check-in: never drawn.
    private var target: String { QuietTurns.mayBeQuiet(stream.text) ? "" : AgentNudge.strip(stream.text) }

    var body: some View {
        let all = target
        let said = reduceMotion || shown >= all.count ? all : String(all.prefix(shown))
        let stale = finished.map { AgentNudge.strip($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            == all.trimmingCharacters(in: .whitespacesAndNewlines)
        // A question is written into the stream too: its words in the bubble, its options under
        // it as soon as its block closes, a quiet placeholder while it is still being written.
        let parts = AskBlock.split(said)
        let body = AskBlock.prose(parts)
        VStack(alignment: .leading, spacing: 8) {
            if !stale {
                if !body.isEmpty || parts.count == 1 {
                    AssistantBubble(text: body, streaming: true, arriving: !reduceMotion)
                        // The bubble once, as it appears; never the words written into it.
                        .motionArrival()
                }
                AskParts(parts: parts, holds: holds(), retry: retry) { c, picked in
                    choose(ChoicePick(picked: picked, messageId: "",
                                      question: c.question.isEmpty ? body : c.question, choices: c))
                }
            }
        }
            .onChange(of: said) { _, _ in onGrow() }
            .onChange(of: all, initial: true) { _, now in onText(now) }
            .task {
                // From where the reply is now: one already part-written when
                // this row appears is not played again from its first word.
                shown = target.count
                var last = Date()
                var seen = target.count
                var grewAt = Date.distantPast
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(33))
                    let now = Date()
                    let all = target
                    if all.count != seen { seen = all.count; grewAt = now }
                    let next = StreamPace.next(shown: shown, target: all,
                                               dtMs: now.timeIntervalSince(last) * 1000,
                                               open: now.timeIntervalSince(grewAt) * 1000 < StreamPace.openMs)
                    last = now
                    if next != shown { shown = next }
                }
            }
    }
}

/// The pace a reply is shown at while it is written: even, quickening when it
/// has fallen behind, never far behind, and always up to the end of a word.
/// The Mac's rule (lib/stream-words.ts), in characters rather than UTF-16 units.
enum StreamPace {
    static let minRate = 70.0
    static let catchUp = 5.0
    static let maxBehind = 900

    /// How long after the last of it arrived a reply still counts as mid-burst.
    static let openMs = 300.0

    /// How much may be shown: all of it, or, while more is arriving (`open`),
    /// up to the end of the last finished word. A burst ends wherever the
    /// network cut it, and "the pro" on its way to "the problem" is a stumble.
    static func wholeWords(_ target: String, open: Bool) -> Int {
        guard open else { return target.count }
        guard let i = target.lastIndex(where: { $0.isWhitespace }) else { return 0 }
        return target.distance(from: target.startIndex, to: i) + 1
    }

    static func next(shown: Int, target: String, dtMs: Double, open: Bool = false) -> Int {
        let total = wholeWords(target, open: open)
        if shown >= total { return min(shown, target.count) }
        let from = max(shown, total - maxBehind)
        let behind = Double(total - from)
        let step = max(1, Int(((minRate + behind * catchUp) * max(0, dtMs) / 1000).rounded()))
        var n = min(total, from + step)
        // On to the end of the word it landed in, within reason.
        var i = target.index(target.startIndex, offsetBy: n)
        var look = 0
        while n < total, look < 24, !target[i].isWhitespace {
            i = target.index(after: i)
            n += 1
            look += 1
        }
        return n
    }
}

/// Whether some text field or text view has the keyboard now.
@MainActor enum FirstResponder {
    private static weak var found: UIResponder?
    static var isTyping: Bool { current is UITextInput }
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.superagentCaptureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }
    /// Scrolls the text view with the keyboard to what is selected in it. It does so by itself, but not once its
    /// own height has changed under it (a long prompt put in an empty box).
    static func revealSelection() {
        guard isTyping, let v = found as? UITextView else { return }
        v.layoutIfNeeded()
        v.scrollRangeToVisible(v.selectedRange)
    }
    fileprivate static func capture(_ r: UIResponder) { found = r }
}

extension UIResponder {
    @MainActor @objc func superagentCaptureFirstResponder() { FirstResponder.capture(self) }
}

/// The conversation's one drop target: pictures join the message, agent cards (on the Conductor) become chips.
/// Each kind lights its own highlight while it hovers.
private struct ChatDrop: DropDelegate {
    @Binding var picture: Bool
    @Binding var agent: Bool
    /// The types a drop target is registered for do not keep the others out: a nested target's reach the outer one too.
    let takesAgents: Bool
    let onImages: ([NSItemProvider]) -> Void
    let onAgents: ([NSItemProvider]) -> Void

    private func isAgent(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: [AgentChips.dragType]) }

    func validateDrop(info: DropInfo) -> Bool { isAgent(info) ? takesAgents : info.hasItemsConforming(to: [.image]) }
    func dropEntered(info: DropInfo) {
        if isAgent(info) { agent = true } else { picture = true }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
    func dropExited(info: DropInfo) { picture = false; agent = false }
    func performDrop(info: DropInfo) -> Bool {
        defer { picture = false; agent = false }
        if isAgent(info) {
            onAgents(info.itemProviders(for: [AgentChips.dragType]))
            return true
        }
        let images = info.itemProviders(for: [.image])
        guard !images.isEmpty else { return false }
        onImages(images)
        return true
    }
}
