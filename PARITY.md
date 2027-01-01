# Desktop ⇄ iPhone feature parity

The rule: the phone copies the desktop — same rows, same actions, same look — not a
re-interpretation. This is the checklist. Update it when either side changes.

The look is the desktop's; the *structure and sizes* are the phone's — a native list with
sticky headers, separators and swipe actions, at 40–44 pt rows — every row is a 40–44 pt target, which is
why the sidebar is roomier than the Mac's 24 pt rows.

Type is the desktop's sizes *at the default text size only*: `.superFont(13)` renders 13 pt there
and scales from it, so Larger Text moves the app the way it moves the rest of iOS. Dense chrome —
the composer's round buttons, the connection banner's glyph — stops growing early so the words keep
the room; the project bar and the Model/Mode pills scroll sideways rather than truncate.

Legend: ✅ same on the phone · 🟡 partial (says how) · ❌ not on the phone yet · ➖ makes no sense on a phone

Conductor cards pass 29 Nov 2026 (desktop origin/main `2f398c0c`: each agent its own card). Conductor section added 29 Nov 2026 (desktop 2.1.3-beta.78 + the companion additions after it).

Last full pass: 31 Aug 2026 evening (desktop 1.7.16 — the folder's conversation stays
in the folder: only a chat opened with "+ New chat" cuts a branch, and opening a project
never creates one. Also new since the pass below: the simulator mirror, file handover
cards, relay usage in Settings, and unread.)

Previous pass: 30 Aug 2026 evening (desktop `8c71283`, 1.7.13 — the branch model:
the sidebar is one row per branch, main included; a branch is cut on a chat's
first message and named from it, so an unused chat leaves nothing behind; git is
asked what exists rather than the app trusting what it recorded).

## Sidebar (`Sidebar.tsx`)

| Desktop | Phone | Notes |
|---|---|---|
| Workspaces (Spaces): switcher with icon + name, new / rename / delete | ✅ | `SpaceSwitcherRow`; `spaces.*` RPCs. The phone keeps its own selected workspace per Mac — switching never moves the Mac's window. A Mac without workspaces shows everything, as before (16 Dec 2026) |
| Projects, chats, Pinned, Favorites, agents, search scoped to the workspace | ✅ | `Connection.visibleTree` / `visibleChats`; the Computer row's chats carry their own `spaceId` |
| Move a project / chat to another workspace | ✅ | context menus; `spaces.assign`, `chat.moveSpace` (UI compiles; the hold-menu itself was not exercised on the simulator) |
| Favorites section, star / unstar | ✅ | newest first, 8 then "Show all", pinned left to Pinned; `chat.favorite` |
| Agents of your own (the Agents page): open one | ✅ | "Your agents" (`Features/YourApps/`, `apps.*` RPCs, `packages.apps`): list, open full screen, entries saved on the Mac, offline and "Not saved" said. Apps from other people, making, adding, sharing and Undo stay on the Mac. The lock (`AppLock.swift`) is not to be loosened without an independent security review (29 Dec 2026) |
| Computer row | ✅ | opens the Computer chat; the desk view itself is ❌ (see Computer) |
| Chats row (the Computer's conversations, plain) | ✅ | opens its own list — New chat, rename, delete, previews |
| Browse group, `+` new tab, "Open a tab to browse" | ✅ | `workspace.createBrowser` |
| Project groups, `+` add project (folder dialog) | ✅ | folder picker of the Mac (`fs.dirs`), home-rooted |
| Group rename / delete, `+ New group` | ✅ | context menu on the header |
| Group collapse caret | 🟡 | collapses on the phone (44 pt target); the Mac keeps its own state — no `group.update` RPC yet |
| Project row: status, icon, name, `⎇` chip | ✅ | matches desktop's own detection now, not just browser/computer glyphs: a website's favicon, a native app's Xcode icon, a symbolic glyph for a screenplay/design/music/documents folder, or a manual override — `project.icon` RPC, added 19 Sep 2026 |
| Ahead/behind on the chip | ✅ | `↑2 ↓1` after the branch, `lists.aheadBehind`, as of the Mac's last fetch (Mac at `machine.packages.lists` ≥ 1) |
| Unread dot on chats/projects | ✅ | the phone's own: a conversation that has moved since you last had it open, kept per Mac on the phone. The Mac's unread is its window's, and says nothing about what *you* have read |
| × remove project | ✅ | swipe |
| Nested repos tree, "Start session →" | ✅ | `workspace.add` |
| Project row **is** the folder's own conversation; the list below is the extras | ✅ | tapping the project opens the root chat, not whichever was touched last |
| Nested rows: one per branch, plus chats with no branch yet; none means no list | 🟡 | rows render from `worktrees.list`; needs a Mac new enough to answer it, and falls back to listing conversations otherwise |
| A branch with no conversation yet reads as one, and says so | ✅ | shown as `⎇ name · no chat yet`; tapped, it says what is on it and offers Merge or Delete (`lists.branchInfo`, `mergeBranch`, `deleteBranch`). Refused in words while a chat or a program works in its folder, when the folder is not Superagent's own, holds a repository of its own, or git can't say what would be lost; ignored files and `.superagent` go to the project first. An older Mac: not tappable |
| Nested routines | ✅ | tap opens the Routines panel |
| Drag to reorder projects / groups | ✅ | "Arrange projects" at the foot of the list and in the project and group menus: one list to drag in, as the rows themselves are held for their menus (`lists.moveProject`, `lists.moveGroup`; Mac at `machine.packages.lists` ≥ 1). ❌ browser tabs |
| Archive and unarchive chats and projects, the Archive | ✅ | archived ones leave every list (the mark is read from any Mac); the Archive is at the foot of the list, Undo for 6 s after archiving. Archiving, and bringing a project back: Mac at `machine.packages.lists` ≥ 1; bringing a chat back works on an older one too |
| Clear chat, mark as unread | ✅ | hold a chat; Clear asks first (`lists.clearChat`). Unread is the phone's own |
| Settings ⚙ | ✅ | phone's own settings (pair, remove Mac) |
| Hide sidebar ⇤ | ➖ | |
| Design (flat rows, small-caps headers, tree lines) | ✅ | values from `main.css` |

## Project view (`WorkspaceView.tsx`)

| Desktop | Phone | Notes |
|---|---|---|
| Opens on the active conversation | ✅ | most recent, or a fresh one |
| Header: Files, Todo, name, path, branch chip, New chat | ✅ | bar above the chat; path omitted |
| First message cuts a branch, named from what you asked for | 🟡 | the Mac does it for a chat started with "+ New chat" wherever the message came from, and the phone sees the branch rows; the phone still cannot choose the name |
| Deleting a chat with changes that were not kept: Keep / Throw away / Cancel | ✅ | `chat.delete` with `changes` (2026-12-26, Mac at `machine.conductor` ≥ 16). The Mac refuses without the answer, so an older phone gets the reason and loses nothing; an older Mac would delete silently, so the phone warns first and offers only Throw away or Cancel (for every chat except a browser project's, since the phone's list can be behind). When Keep clashes the phone says why; the Mac's "let the agent sort it out" is a message you type yourself |
| Keep / discard a worktree chat's changes | ✅ | "Changes…" in the chat's menus: the files and commits, Keep (one commit on the project; the chat stays and goes on from there) or Throw away (says what is lost, and takes only what was shown). A clash changes nothing and is explained, with "Ask the agent to sort it out" (`lists.changes`, `keepChanges`, `throwChanges`; Mac at `machine.packages.lists` ≥ 1) |
| Browser preview beside the chat (real, interactive) | 🟡 | docked **above** the chat when the Mac has a page open (drag to resize, compass hides it, collapses for the keyboard), URL bar, back/forward/reload, "Send to agent"; tapping, scrolling and typing into the page. A page the agent has open in Brave, Chrome or Edge shows too, view only (its address is shown, not a field to open another) and never one of your own tabs (Mac at `machine.packages.panels` ≥ 1) |
| Layout toggle (chat beside / below the page) | ➖ | |
| Files tree | ✅ | a folder per screen (push, swipe back), filter searches everything below |
| File viewer (text, Markdown rendered, images, PDF) | ✅ | PDFs come over in `files.chunk` slices and render in PDFKit, so the text stays selectable |
| File **editor** (Edit → Save) | ✅ | text files up to 400 KB; a file changed on the Mac meanwhile is never overwritten: the person's text stays, to copy into the newer version (`panels.fileOpen`, `fileWrite`; Mac at `machine.packages.panels` ≥ 1) |
| Drop files into the project | ➖ | share-sheet import later |
| Todo board: columns, add, edit, move, tags, images | ✅ | columns/add/edit/move ✅; delete (asks first), pictures (see, add, remove), tags, "Hand to an agent" ✅ (Mac at `machine.packages.panels` ≥ 1) |
| Contacts: list, search, add, change, follow-ups, own fields, delete | ✅ | in the project's hold menu and the chat's ⋯ menu; a contact changed on the Mac meanwhile is not overwritten (Mac at `machine.packages.panels` ≥ 1) |
| Builds: what is out, what waits, a running or failed release | ✅ | in the project's hold menu and the chat's ⋯ menu, only for a project that ships, as on the Mac; read-only there too (`builds.projects`, `builds.get`; Mac at `machine.packages.builds` ≥ 1) |
| Routines: list, enable, run now, change, delete, past runs | ✅ | Settings → Routines (every project) or the chat's ⋯ → Routines; `mac.routineSave`, `routineRemove`, `routineRuns` (Mac at `machine.packages.macSettings` ≥ 1) |
| Routine run view (live transcript of a run) | ❌ | `lastRunTranscript` is on the Mac; a viewer is needed |
| Create a routine | ✅ | + in Routines (Mac at `machine.packages.macSettings` ≥ 1), or ask the agent |
| Simulator pane (iOS simulator mirroring) | 🟡 | mirrored like the browser, docked above the chat, and it takes taps, swipes and Home; "Start a simulator…" in the chat's ⋯ menu (Mac at `machine.packages.panels` ≥ 1); it backs off to 6s when nothing changes |
| Background strip (long-running shells) | ❌ | `bg:tail` on the Mac; needs an RPC + a strip |
| Ports strip (dev servers) | ❌ | |

## Chat (`EasyChat.tsx`)

| Desktop | Phone | Notes |
|---|---|---|
| Streaming reply, Markdown, code blocks with Copy | ✅ | |
| Collapsed tool steps, results, diffs | ✅ | |
| A tool result's own picture (screenshot, a Read on an image) shown inline | ✅ | `images` on `tool_result`, fetched over `chat.image` like a sent message's own pictures |
| An image file the agent hands over shown inline, not as a card | ✅ | `FileImagePreview` pulls it over `files.read` (the Mac's phone-sized JPEG); tap for full screen, long-press to open the file; the plain card stands in until it loads |
| Ask-block choices | ✅ | every ```ask block of a reply, not only the last, read with the Mac's rules (`shared/ask-block.ts`: a payload closed a bracket early is repaired). Question as text, options as buttons (label bold, hint small), several options as ticks plus Send; a tap sends the label(s) as your reply, exactly as the desktop does (with the question quoted when answered late). Answered blocks keep the pick marked, dim the rest, say "Sending…" until the Mac has it and then "Sent" (or "was not sent: why" with Try again; `AskSends.swift`, the same on an agent's card), and cannot be answered twice; an identical repeated question is answered with its copy. A block still being written (or one that does not read) is a quiet placeholder, never its JSON. Also in the live "typing" bubble, which used to show the raw block |
| Conductor card: what runs in the background (`RunningMini.tsx`) | ✅ | `running` on `conductor.get` (sub-agents and background tasks by name, start time) shows as a row of small green chips under the card's summary (`RunningMiniRow`): up to three, else two and "+N", one and "+N" when the card is narrow; a spinner for a sub-agent, a dot and its age for a task. A tap opens the agent (the Mac also opens that sub-agent's pill; the phone's chat has no such strip). No row when nothing runs; absent field from an older Mac = no row |
| Conductor card: an agent's pending question | ✅ | `ask` on `conductor.get` (question, options, `fromText`) shows on the agent's card and under the Conductor page's summary: one tap answers via `conductor.send`, "Reply…" for a question the Mac made from plain text. Needs you only with something to answer (a permission or a question with options); an older Mac's bare needs-you reads as idle. Opening such an agent scrolls its chat to the request and glows it for a few seconds (`focusRequestChatId`). Waits on the Mac's #156 for `ask` on older builds: absent field = no buttons |
| Conductor card: pictures inside the question | ✅ | `askImages` on `conductor.get` (only the asking message's pictures, with alt text) shows inside the card's question above it (`AskPictures`): up to four 220-320 pt tiles side by side where the column allows (iPad), else the first full width and "+N more"; a tap opens the viewer on it, swiping through all of them. While the question is open the card's general thumbnail row is hidden; set aside, it comes back. Fetched through `conductor.image`, which serves `askImages` too. Mac: AskImages.tsx (2026-12-01). In the decision sheet each option stands under its own picture when the Mac marks one for every option (`askImages[].option`), and a tall one (`w` / `h`) is shown as wide as its tile from the top, 300 pt high, "Tap to see all of it"; an older Mac sends neither and they stand above as before (2027-01-01). One that cannot be shown (gone, unreadable, the link down) keeps its tile with "Picture not available" and is asked for again when the link is back, so no answer moves; Mac: the same in its card (2027-01-01) |
| "Working Ns" while a turn runs | ✅ | the desktop shows no per-turn tokens or cost, and neither do we |
| Context meter (used / window, model) | ❌ | the desktop's bar under the composer |
| Model / Mode pickers (restart on change) | ✅ | |
| Approvals (Ask mode), guardrail prompts | ✅ | + push with Approve/Deny; pushes are end-to-end encrypted (the Mac seals them, `SuperAgentNotify` opens them; a phone that can't shows "Superagent · An agent needs you"); the Mac's plain sentence and "careful" tag; the whole command behind "Show all N lines"; "Allow for this turn" on the injection check; an expired one says so, with Show again where the Mac keeps it |
| Use of a kept key, use of a saved login (`run_with_key`, `sign_in`) | ✅ | the Mac's whole card; Allow once is signed by this device's own key after Face ID / Touch ID / passcode (`ApprovalKey`, `SecureAnswer`), the Mac checks it. "Always for this project" stays on the Mac. An older Mac: the notice, as before. "Open to answer" and a tapped notification show the card itself over the screen, wherever it stands in its chat (`RequestSheet`; Mac `approvals` ≥ 2 gives it by its id), or one line why not |
| The key box (`ask_for_key`: pasting a key or a password) | ❌ | a notice says it is on the Mac; designed, not built |
| Interrupt (Stop) | ✅ | |
| Paste / attach images | ✅ | photos, browser capture |
| `/` commands | ✅ | |
| `@` file mentions in the composer | ✅ | the chat's own folder, a match in the file's name first, 30 at most (`history.files`; Mac at `machine.packages.history` ≥ 1). Folders, other projects and paths outside the project (`@~/…`) are the Mac's only |
| The whole conversation, from its first message | ✅ | older pages come from the Mac as you scroll up (`history.before`, ≥ 1), kept while you read and let go of at the end; while far up, the newest rows are left out and come back on the way down. An older Mac: the newest few hundred steps, as before |
| Pinned messages: pin, unpin, the strip on top that walks through them | ✅ | hold a message; the pins are the Mac's (`history.pins`, `history.pin`, ≥ 1). A tap goes to the message however far back it is |
| Edit the last message and send it again | ✅ | hold it → Edit & Resend (`history.editResend`, ≥ 1). It says first that the message and all after it go, here and on the Mac; refused in words while the agent works; once however often the link drops. Pictures and a quote are not sent again, as on the Mac. 🟡 an Edit made in the Mac's own window still leaves the old messages on the phone |
| "Until done" on any chat | ✅ | in the message box's settings, with the Mac's own words on its limits and why it waits (`history.untilDone`, ≥ 1) |
| Tasks panel (TodoWrite / TaskCreate) | ✅ | shown when the agent uses them; a pending/in-progress task taps through to send it back as a prompt, matching desktop's click-to-prompt (added 19 Sep 2026) |
| Message timestamps, iMessage-style clustering | ✅ | a burst of quick messages shows only the last one's time and sits closer together, same 5-minute threshold as desktop's message-time-groups.ts (added 19 Sep 2026) |
| Unread marking | ✅ | opening a conversation reads it, and it keeps pace while you stay in it |
| Rename / delete conversation | ✅ | |
| Search across conversations | ✅ | phone-only convenience |
| Optimistic send, offline queue | ✅ | phone-only |
| Voice dictation | ✅ | Wispr Flow-style, like the Mac's (2026-12-01): Apple's on-device SpeechTranscriber (older SFSpeechRecognizer where it has no model), live words, then the Mac's Claude Haiku tidies the text (`dictation.cleanup`, `conductor: 8`; no "um", corrections applied, punctuation, lists, project and agent names spelled right) with Undo / Keep; words go after what was typed. Text only, never audio; the Mac's "Clean up what I say" switch applies; an older Mac or no answer in 5 s keeps the words as heard. Start / stop tones and a light haptic, silent with the ring/silent switch down, "Dictation sounds" in Settings; the mic's ring shows the same moment |
| Custom agent groups | ✅ | The Mac's custom groups (2026-12-01, `conductor: 11`): headers for Needs you (always first, grouped or not), each group (its icon, name, count, ⋯ Rename… / Delete group) oldest first, then Other agents; long-press a card → Move to group (the groups, New group…, Remove from …) through `conductor.group`. Made by the Conductor's `conductor_group` or by hand on either side; an older Mac shows no groups and no menu. No drag onto a header on the phone (a long-press menu is the iOS way) |
| Save for later (⌘S, "N saved") | ✅ | the same list as the Mac's (`saved.*`, `saved` frame); a bookmark in the message box while something is typed, as on the Mac (2026-12-25); hold Send → Save for later, or ⌘S on a keyboard, do the same |
| Prompt library (⌘P, the books button) | ✅ | the Mac's own list (`prompts.*`, Mac `promptLibrary: 1`; an older Mac shows nothing of it): search, insert at the cursor, new, edit, delete with Undo, the last list kept for when the Mac is away. The books button stands where the bookmark comes once something is typed; "Prompt Library" is in the + menu always (the only way in a narrow box or at the largest text sizes). Hold a sent message → Save as Prompt. Blanks: "Next blank" above the box, Tab / ⇧Tab on a keyboard (2026-12-25) |
| Today (calendar, every project's open to-dos, agents, ask box) | ✅ | the Today tab, where Activity was; its Recent list is Activity's feed. `today.get` / `today.hand` / `today.ask`. Needs-you shows which project and opens it; Allow/Deny stays in the chat |
| Mac battery | ✅ | beside the Live pill (`battery` frame) |
| Agent's `open_file` opens the viewer | ✅ | `openFile` push frame; opens only while you are in the chat that asked |

## Conductor (`ConductorPanel.tsx`, `ConductorSection`, `ConductorEscalations.tsx`, `review-chip.css`, the `cr-*` / `cd-*` rules)

The look is the Mac's panel (status colours blue Working `#5b8def`, green Done `#3ecf8e`, grey Idle, amber Needs you
`#e0912f`; topic tiles; review chips; the baton), the structure is iOS's (a `List` with sticky headers, 44 pt+ rows,
swipe and long-press for the row actions). Colours and tile tints live in `ConductorLook.swift` (`CD`), the tree in
`ConductorAgentsView.swift`. Needs a Mac whose `machine.conductor` is ≥ 1 (≥ 2 for the overview, pictures and named
receipts, 3 for the review chip). An older Mac still works: the sidebar row is read from the chat list (agent count,
no "needs you"), and thumbnails, named receipts and review chips are simply absent. Screenshots: `.superagent/` in the
iOS repo (`agents-small-*`, `agents-many-*` (17 fixture), `conductor-chat-*`, `agents-cue-light`).

| Desktop | Phone | Notes |
|---|---|---|
| Sidebar entry is never silently absent (`ConductorGate`) | ✅ | a Mac with a Conductor: its project rows, from the overview or, failing that (older Mac, Mac away), from the chat list the phone already holds. None started and the Mac can (reports level ≥ 1, or runs ≥ 2.1.3 beta 74): "Start Conductor on a project" (picker of the real projects). A Mac too old: "Update Superagent on your Mac to use Conductor" with its version and what to do. Not heard from yet: "Waiting for your Mac" (tap retries). A Mac before beta.79 reports no level, so the phone reads it from the version (beta.74–78 level 1, older 0) |
| Settings → Conductor on this Mac | ✅ | the Mac's version, its level (reported or read from the version), the projects with a Conductor, what the sidebar shows and why, what an update would add; the phone's own version and build under it |
| Sidebar Conductor section (header badge "N needs you", fold caret, project rows with "N agents" / "N working" / "N needs you") | ✅ | own section under Pinned; `conductor.overview` every 5 s; Main and agents are not in the project's chat list (as on the Mac); the sidebar's own green for "working", as the Mac's sidebar |
| Start Conductor from a project's menu, clean or with the project's chats; connect a chat later | ✅ | the Mac's window as a sheet (`StartConductorSheet`), and ⋯ → Connect existing chats… (`agents.chats`, Mac at `machine.packages.agents` ≥ 1); an older Mac starts clean at once, as before |
| Remove Conductor (`RemoveConductor.tsx`, 2026-12-01) | ✅ | a Conductor row in the sidebar: swipe left → Remove, or long-press → Remove Conductor…; a project's long-press offers it when the project has one. The same sheet as the Mac (`ConductorRemove.words` mirrors `removeWords`): the project, Stops / Stays, the agents working now that keep going; Cancel or Remove Conductor. Then "Removed the Conductor from …" with Undo for 8 s (`conductor.restore`). Needs a Mac at `machine.conductor` ≥ 10; an older Mac shows no Remove. The Mac does the work (`conductor.remove`): Main stops, agents become ordinary chats and keep running, nothing deleted |
| Delete several agents: the confirmation (`BulkDelete.tsx`, 2026-12-26) | ✅ | the Mac's question comes up on the phone and iPad at the same moment (`bulkDelete` frame, Mac at `machine.conductor` ≥ 15): what goes, the check that saves work first, the quick yes/no questions, Details, Delete or Cancel, then Undo for 8 s. The first answer anywhere counts and closes the other copies. Swiped down it is not answered: a bar at the top keeps it. ❌ not on the phone yet: starting it from a button |
| One agent's Delete, Close for an agent that holds work, the clean-up agent's questions, "Clean up old agents?" (2026-12-27) | ✅ | the Mac's own questions (`MacAsk.swift`, Mac at `machine.conductor` ≥ 17): Close or Delete agent… (long-press, inspector) brings the question as a sheet; the clean-up ones wait in a bar over the app. The Mac writes the words, looks again before it acts, and takes each question's first answer only. Face ID / Touch ID / passcode before a merge, a discard or a clean-up that deletes. An older Mac: Close as before, and it says why it will not. ❌ the dry run behind "Clean up now…" in Settings |
| Chat header reads just "Conductor" (no subtitle, no "Main") | ✅ | the project line under the title is dropped for Main only |
| Superagent's notices read as one short human line ("Let me check on the agents…", "#212 finished, let me look"); quiet check-ins fold into "Checked on the agents at 23:56, nothing new" | ✅ | the Mac sends each notice as a `notice` with its line and a quiet reply / a check's steps as kind `hidden` (`PhoneQuiet`, shared/quiet-turns.ts); `QuietTurns.swift` reads raw `[Superagent]` text from an older Mac or the cache into the same line, folds finished quiet checks (a run of them into one), hides `[quiet]` replies and "[qu" while it streams. Same rules as the Mac's `quietPlan` |
| Open Conductor → the Conductor chat first (the Mac's chat on the left, agents on the right: phone shows the chat, the list one tap in) | ✅ | the sidebar row opens Main full screen like any conversation (pushed, Back returns to the sidebar), titled "Conductor" Switching to another project's Conductor swaps the column with it (keyed by project: counts, filter, search, open agent), and the sidebar steps aside again. |
| Agents summary at the top of the chat | 🟡 | a card under the title: "Conducting N agents", `1 needs you · 2 working · 6 done` in the status colours (idle only when it is all there is), the first three agents as tiles with status dots, an amber count badge on them when something needs you, chevron; tap pushes the Agents list, Back returns to the chat. The Mac has no such card: its list is always beside the chat Only where it is the way in: with the agents column beside the chat (iPad, unfolded foldable, wide landscape) the card and its needs-you card step aside, live on rotate / fold (`agentsBeside`). |
| Decisions one by one (`DecisionCard.tsx`, `shared/decisions.ts`: one card above the Conductor's message box) | ✅ | the amber line in the Conductor ("4 need your decision · One by one", "X needs you · Decide") and "One by one" above the agents list open a sheet that goes through them (`RequestSheet`, `DecisionWalk`): "1 of 3", Back, Later, on to the next by itself, "That's all". Same order as the Mac (keys and logins, permissions, questions, then merges and deletions). Every step takes no tap for half a second (`AnswerRest`). Keys: Allow once only, after Face ID / Touch ID / passcode. A Mac at level 18 sends the whole list (`conductor.get {decisions: 1}`): every request of an agent and the Conductor's own; the agents list, an agent's page and the split tile then only say what waits and lead there ("Decide", `AskPointer`). With an older Mac: one request for each agent, and the cards keep their own answers |
| A technical question in plain words (`PlainQuestion.tsx`, `shared/ask-plain.ts`) | ✅ | `plain` on the ask of `conductor.get`: the agent's own summary stands first ("In plain words, by the agent"), the question as written always stands under it, cut after three lines only when the Mac sends `harmless` (no verdict, as from an older Mac = whole). Bare text, cleaned here too, 400 characters at most; never on the Lock Screen, widgets or Watch. Absent (older Mac, plain question) = the question as ever |
| Routing receipts name the agent: ↳ Sent to [tile] Fix the header [#101] + the message; ✦ New agent; ⇡ Merged; ✕ Closed | ✅ | `route` on the tool event (desktop 2.1.3 betas after beta.78); tap opens the Agents list on that agent, pulses its row (baton), then goes inside it. Older Macs: "Sent to an agent" + the text. "Move ▾" is ❌ |
| Ask blocks as tappable choices, inline images, plain-text summaries | ✅ | |
| Agents as cards on a spine: one rounded card per agent (thin border, soft shadow, 14 pt radius), the wire bends from the spine into a status dot on the card's left edge; one flat order (Needs you, Working, then recency) with a filter row Active / Needs you / Closed (N) instead of group headers; Closed lives behind its filter | ✅ | `orderAgents` ported; the narrow Mac list (mini) keeps compact rows, the phone has no such mode |
| Card: topic tile + title, status pill top right (blue Working, green Done, grey Idle, amber Needs you), plain-text summary, review / branch (files, unmerged) chips (no account chip: the Conductor picks the account; only "Out of usage until 23:40" when every account is out, as the Mac), then the meta line `WD-212` · `#113` · N msgs · age (after the chips, not before the title), picture strip (3 + N) | ✅ | tile colours and topic guess as `agentTopic`. ❌ waiting: the Mac's live step (current tool, dev server / browser, sub-agents) is renderer state (`doing`), not in `conductor.get`; a working card shows the agent's last words with the pulsing dot instead. Needs a protocol field |
| Search agents | ✅ | shown only with more than 8 agents (as the Mac); title, summary, branch, #number; a search looks through every agent, Closed too |
| Needs-you block inside the card: human line, Show command toggle, Approve (accent) / Deny (outline) pills | ✅ | `humanApproval` ported; a script is never the line; also in the inspector and in the strip on Main's page |
| Review / verified chip (reviewing, verified, verified · notes, needs fixes, fixes checked, review unclear); a failed review whose findings were checked: "problems resolved" only when none is open, else how many are, with the commit and who looked (`reviewCheck`) | ✅ | `review` on the session; sidebar counts `reviewing` / `needsFixes` are decoded, not shown |
| Baton: pulse down the wire to an instructed agent, bloom, working flow, needs-you breath, status-change dot pop, new agent grows in | 🟡 | per row: the pulse runs the cued row's elbow into its dot, then the bloom; a working row sends a light down its elbow; needs-you rows breathe amber; a new row's wire draws in. Not done: one pulse from the root dot down the whole spine (rows are lazy list cells, so the spine is drawn per row), the light along the spine. Reduce Motion: no travel, no flow, no breath, no pop; the bloom shows still and is removed |
| Going inside an agent: its transcript and a box that writes to it | ✅ | tapping a row pushes the agent's own conversation (a normal chat with a composer), Back returns to the list; a closed agent is not in the chat list, so it gets the quick-look sheet (messages, write box, reopen, merge); long-press has Quick look for the others |
| Routing Confirm / Auto | ✅ | |
| Close / reopen / disconnect | ✅ | swipe, long-press, inspector; an agent that holds work asks first |
| Merge into main | ✅ | confirmation dialog, then Face ID / passcode; the Mac refuses a working agent |
| Main's memory, forget | ✅ | toolbar brain |
| Conductor rules (global + project): list, on/off, add, edit, delete | ✅ | toolbar list icon (Mac Conductor level 7); tap a rule to edit its words (2026-12-28) |
| What an agent did: its last report whole, last steps, commits not on main | ✅ | long-press a card → Report and steps, or a closed agent's sheet: Report / Messages (`agents.details`, 2026-12-28, `packages.agents` ≥ 1). A report over 400 KB is cut and says so |
| Agent filters: All, Needs you, Working, Waiting, Later, Ready to check, Done, Stopped, Closed, with counts | ✅ | one row that scrolls (2026-12-28); worked out on the phone, so with any Mac |
| Agents held on a busy Mac: a Queued section and the reason on the card | ✅ | after Needs you (2026-12-28); an older Mac sends the short reason only |
| An agent's account from its card; all agents off a used-up account at once | ✅ | long-press → Account; the bar over the list or ⋯ → Used-up account… (`agents.moveAccount`, 2026-12-28, `packages.agents` ≥ 1) |
| "main is N commits behind origin" with Pull | ✅ | a bar over the agents (`agents.pullMain`, 2026-12-28, `packages.agents` ≥ 1): fast-forward only, and the Mac's reason in words when it cannot |
| Auto-allow: which projects have it, on, off, keep after a restart | ✅ | ⋯ → All Auto-allow rules… (2026-12-28, `packages.agents` ≥ 1). Off is free; on, or keeping it after a restart, is a card signed with Face ID, Touch ID or passcode. An older Mac keeps the plain switch |
| Needs-you notification | ✅ | the chat's own push; plus a haptic when an agent starts to need you while the list is open |
| Open-agent header (icon, title, status, #number, "Agent 3 of 13 · reporting to Conductor"), fleet strip of the other agents with status dots, swipe between agents | ❌ waiting | desktop has not pushed that design yet (no openagent shots, no code on origin/main `2f398c0c`); build from `conductor.get` once it does |
| Corrected unmerged counts | ❌ waiting | the phone shows `unmerged` as the Mac sends it and computes nothing; switch when the desktop pushes the corrected field |
| Keep-going switch per agent, overlap / long-queue warnings, promises | ❌ | |

## Computer (`ComputerPanel`, `DesktopBrowser`, `DesktopWindow`, `FolderView`)

| Desktop | Phone | Notes |
|---|---|---|
| Computer chat (agent that drives the Mac), several conversations, New chat | ✅ | nested under the Computer row like a project's |
| The desk: windows, folders, desktop tabs, file windows | ❌ | a screenshot mirror (`describeDesktop` + captures) is the realistic phone form |

## Whole-window sections

| Desktop | Phone | Notes |
|---|---|---|
| Statistics (usage, trends) | ✅ | Settings → Statistics: the Mac's own figures (`mac.statistics`) (Mac at `machine.packages.macSettings` ≥ 1) |
| Calendar | ✅ | Today → All days: a month and its days; add, change and delete an event. An event changed on the Mac meanwhile is not overwritten (`mac.calendar`, `calendarSave`, `calendarRemove`) (Mac at `machine.packages.macSettings` ≥ 1) |
| Skills panel | ✅ | Settings → Skills: per agent and per project, claude.ai ones included; add from a link (shown before it is written), remove to the Mac's Trash (Mac at `machine.packages.macSettings` ≥ 1). A folder or file on the Mac is added there |
| Settings: notifications, power, limits | ✅ | Agent finished / needs you (they also decide the pushes), lid closed and its battery level, busy-Mac limits (Mac at `machine.packages.macSettings` ≥ 1). Turning the lid setting on needs the Mac's password, so the first time is at the Mac |
| Account order and default | ✅ | Settings → Usage → Order and default account (Mac at `machine.packages.macSettings` ≥ 1); adding an account stays on the Mac |
| Connections | 🟡 | status only, by design; connecting is done on the Mac |
| Settings: appearance, advanced, about | 🟡 | the phone has its own |
| Computer use, remote control, saved logins, keys, new accounts | ➖ | changed on the Mac only, on purpose |
| Settings → Phone (pair, test notification, keep-awake) | ➖ | Mac-side by nature |
| Check for and install a Mac update | ✅ | Settings → Update: the Mac's version, Check for updates, the download's progress, why it failed (Mac at `machine.packages.macSettings` ≥ 2); a waiting one is installed after asking, with the agents it restarts, and the sidebar says it is ready (≥ 1) |
| Onboarding / intro / hook consent | ➖ | |

## Phone-only

| Feature | Status |
|---|---|
| Pairing by QR / link, multiple Macs | ✅ |
| Push notifications (done, needs-you, approvals with actions) | ✅ |
| Offline cache (sidebar, chats, recent transcripts) | ✅ |
| Dynamic Type — every size scales, Larger Text moves the whole app | ✅ |
| iPad split layout | ✅ | sidebar and detail side by side, and the page or simulator beside the conversation rather than above it |
| iPad split shared with the Mac | ✅ | windows opened, closed or changed on either show on the other (`lists.saveSplit`, `removeSplit`). The iPad shows 4 windows, the Mac 8: a larger Mac split opens here as a copy and is never written back. Changed on both at once, the windows opened and closed on the Mac meanwhile are kept (`was`), also while its window is closed |
| Keyboard shortcuts and the ⌘/ list | 🟡 | one table (`Shortcut.all`), the Mac's keys where they mean the same. ❌ ⌘L, ⌘F, ⌘↓, ⌘B, ⌘W (closes the iPad's own window) and the agents-column keys |
| ⌘K actions: stop agent, start / remove Conductor, archive chat / project | ✅ | for the chat and project on screen |
| Conductor split on a wide screen (iPad, unfolded Duo) | ✅ | the Conductor chat and the agent cards side by side, the sidebar steps aside while it is open; narrower than 700 pt it stacks like the phone |
| Live Activity, widgets, share extension, Watch | ❌ (each needs a new target / capability) |

## Next, in order

1. Choosing a new chat's branch name from the phone (`worktree.create`).
2. Group collapse shared with the Mac. (Unread landed 31 Aug, phone-side.)
3. PDF in the viewer.
4. The transcript of a routine's run; simulator mirror; background/ports strips.
