<p align="center">
  <img src="docs/logo.png" width="112" alt="Superagent logo" />
</p>

<h1 align="center">Superagent for iPhone</h1>

<p align="center"><b>Your Mac's agent, in your pocket.</b></p>

<p align="center">The phone half of Superagent: follow the agent running on your Mac, send it work, and answer what it asks — from anywhere. Pair once by scanning a code. No account, no sign-in, end-to-end encrypted.</p>

<p align="center">
  <a href="https://testflight.apple.com/join/hvg9RGMh"><img src="https://img.shields.io/badge/TestFlight-join-1c1d1a" alt="Join the TestFlight"></a>
  <img src="https://img.shields.io/badge/iOS-26%2B-1c1d1a" alt="iOS 26 and later">
  <img src="https://img.shields.io/badge/iPhone%20%26%20iPad-1c1d1a" alt="iPhone and iPad">
  <img src="https://img.shields.io/badge/SwiftUI-Swift%206-1c1d1a" alt="SwiftUI, Swift 6 strict concurrency">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-1c1d1a" alt="MIT licensed"></a>
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/hvg9RGMh"><b>⬇ Join the TestFlight</b></a> ·
  <a href="https://superagent.computer/">Website</a> ·
  free &amp; open source
</p>

<p align="center">
  <a href="https://github.com/pungme/superagent-desktop">desktop</a> ·
  <b>iOS</b> (this one) ·
  <a href="https://github.com/pungme/superagent-relay">relay</a>
</p>

The agent is on your Mac. You are not always at it. This app is the other end of
that conversation: the transcript as it streams, the tool steps folded up, the
diffs, the questions it needs answered — and a composer to send it somewhere new
from the sofa or the train.

Nothing runs here. The phone is a window onto the Mac, so it is the Mac's Claude
subscription, the Mac's files, the Mac's browser. Between the two there is only a
blind relay that forwards ciphertext it cannot read.

<p align="center"><img src="docs/hero.png" width="320" alt="The Conductor on the phone: an agent asking to run a command with Allow and Deny on top, the agents it started and routed work to, and its question as buttons"></p>

---

## What it does

<table>
<tr>
<td width="46%" valign="top">

**Today, on one screen.** What needs you first, then what is moving and what
landed, across every project on the Mac, with the date and your projects at the
top. Tap an agent to open it, or ask about your day in the box at the bottom.
*Projects* is still the desktop's sidebar, where you find a conversation by
knowing where it lives.

</td>
<td valign="top"><img src="docs/today.png" alt="The Today tab: four agents that need you, with the projects and what is moving above them"></td>
</tr>

<tr>
<td width="46%" valign="top">

**Every agent, and where it stands.** The Conductor starts agents and routes
work to them; its list shows each one with a live state (Needs you, Working,
Waiting, Done), its branch and its progress. Allow or deny a command, or answer
an agent's question, right on its card.

</td>
<td valign="top"><img src="docs/agents.png" alt="The Conductor's agents: Darken the footer asks to run a command with Allow and Deny, Design review for beta.83 asks a question with three answers"></td>
</tr>

<tr>
<td width="46%" valign="top">

**On iPad, the Mac's shape.** In landscape the sidebar stays on the left, with
the Conductor beside it and its agents on the right; an agent opens in that
right pane. The desktop layout on a screen with room for it, rather than a
stretched phone.

</td>
<td valign="top"><img src="docs/ipad.png" alt="The iPad in landscape: the sidebar with the Conductor section, the Conductor chat, and its agents with Needs you pills"></td>
</tr>
</table>

- **Watch what it is building.** When the Mac has a page or an iOS Simulator open,
  it floats over the conversation as picture in picture — refreshed as the agent
  works, in the page's own proportions. Drag it to any corner, pinch it bigger
  or smaller (it stays that size), tap it for full screen, or put it away when
  you just want to read. Full screen, pinch to zoom in on a page or on the
  device's screen and move about while close; a tap still lands on the right
  spot. Send the current frame back into the chat to ask about what you are
  looking at.
- **The whole conversation, live.** Streaming Markdown, code blocks you can copy,
  tool runs folded into one line you can open, diffs as cards, and the agent's
  questions as buttons you can answer — the same rows the Mac draws, at a size
  your thumb can hit.
- **The sidebar is the Mac's.** Computer at the top with its own conversations,
  then one Projects section — open browser tabs first, then your projects, with
  New tab and Add project buttons on its header. Each project shows its own icon;
  conversations and routines sit underneath, with a spinner while the agent
  works and the git branch where you expect it. A project holding several repos
  folds them under a caret on its own row, and a repo that is still cloning says
  "cloning…".
- **More than one Mac.** Switch between paired Macs from the title at the top of
  Projects. The app reopens on the Mac you picked last.
- **Pinned in the Mac's order.** Pinned chats appear in the order you dragged
  them into on the Mac, with Move up and Move down in the long-press menu to
  reorder them.
- **The Mac's model list.** The model picker shows the Mac's current Claude
  models, so a new one appears here when it appears there.
- **Approve from the lock screen.** When the agent asks permission in Ask mode,
  the notification carries **Approve** and **Deny**. Answer without opening the app.
- **Unread, where you would expect it.** A dot on any conversation that moved
  while you were away — the same dot the Mac draws, in the same place.
- **Readable with the Mac asleep.** The sidebar, your conversations and recent
  transcripts are cached on the phone, so it opens to something even when the
  other end is off.
- **Sending is optimistic.** Your message appears immediately, queues if the Mac
  is unreachable, and delivers when it comes back — with Retry or Discard if it
  is refused.
- **Files, PDFs and pictures.** Browse the project, read source, rendered
  Markdown, images and PDFs; when the agent opens a file for you, it opens here too.
  Images in the agent's replies show as previews that open full screen, with zoom.
- **Search that shows where things are.** Each conversation in the search
  results carries its project's icon.
- **Talk instead of typing.** Hold the mic and speak; transcribed on the phone.
- **Scales with your text size.** Every size follows Larger Text, all the way up
  through the accessibility sizes.

Where the phone still differs from the Mac is tracked in [PARITY.md](PARITY.md).

## Architecture

The phone is a remote for your Mac. The agent, your code and your Claude account all
stay on the Mac. The phone and the Mac meet at a relay, which forwards sealed frames
it cannot open.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture-dark.svg">
  <img src="docs/architecture-light.svg" width="100%" alt="Architecture: the iPhone keeps its pairing secret in the Keychain and a cache of recent chats; it reaches the Mac through a relay that forwards end-to-end encrypted frames. The Mac runs the agent and talks to Anthropic with your own login. Notifications go through the relay to Apple Push sealed the same way; only a neutral alert is readable.">
</picture>

On the same Wi-Fi as the Mac the phone connects straight to it instead, by itself, and
goes back to the relay when it leaves. iOS asks once whether the app may use the local
network; say no and everything keeps going through the relay.

### Why it's private

- **Nothing runs on the phone.** It sends your messages and answers to the Mac and shows
  what the Mac sends back. The agent, your files and your Claude login stay on the Mac;
  the phone never talks to Anthropic.
- **No account, no sign-in, no telemetry.** You pair by scanning a QR code on the Mac.
  The app has no analytics or crash-reporting SDK, and the only server it connects to is
  the relay ([`RelayTransport.swift`](SuperAgent/Sources/Connection/RelayTransport.swift)),
  or on the same Wi-Fi your own Mac
  ([`DirectTransport.swift`](SuperAgent/Sources/Connection/DirectTransport.swift)).
  A picture in a reply that is a web address is loaded from that address, as a browser would.
- **End-to-end encrypted.** The QR code carries a 32-byte secret for this phone, so the
  relay never sees it. It is kept in the Keychain, on this device only, never in iCloud
  ([`MachineStore.swift`](SuperAgent/Sources/Store/MachineStore.swift)). Frames are
  AES-256-GCM, with a key for each direction derived by HKDF-SHA256, and a counter that
  stops the relay from replaying or reordering them
  ([`Crypto.swift`](SuperAgent/Sources/Connection/Crypto.swift)). The direct link makes new
  keys for every connection and checks that it is your Mac before it says anything
  ([`DirectCrypto.swift`](SuperAgent/Sources/Connection/DirectCrypto.swift)).
- **What stays on the phone.** The sidebar, your conversations and recent transcripts are
  cached in the app's own storage so it opens with the Mac asleep
  ([`OfflineCache.swift`](SuperAgent/Sources/Store/OfflineCache.swift)). Dictation is
  transcribed on the phone with Apple's `SpeechTranscriber`
  ([`SpeechRun.swift`](SuperAgent/Sources/Features/Chat/SpeechRun.swift)).
- **What the relay can see.** It cannot read messages, files or screenshots, and it stores
  nothing ([superagent-relay](https://github.com/pungme/superagent-relay)). It does see
  metadata: which Mac the phone connects to, the phone's IP address, when, and how many
  bytes pass.
- **Push notifications are end-to-end encrypted too.** The Mac sends them through the
  relay to Apple sealed with a key derived from this phone's pairing secret; a
  Notification Service Extension opens them on the phone and shows the real title and
  text ([`PushCrypto.swift`](Shared/PushCrypto.swift),
  [`NotificationService.swift`](SuperAgentNotify/NotificationService.swift)). The relay and
  Apple read only "Superagent · An agent needs you", which is also what you see if the
  phone cannot open it (not yet unlocked since a restart). They still see that a push
  happened, when, its size (padded), and an opaque id that groups pushes about one chat.

## How it connects

- The Mac keeps one outbound WebSocket to a relay; the phone connects to the same room by the
  Mac's id. The relay ([superagent-relay](https://github.com/pungme/superagent-relay)) only
  forwards opaque frames — it never holds a key that could read one.
- Pairing: the Mac shows a QR (or a link); the phone shows the same 6-digit code; you accept on
  the Mac. That hands the phone a per-device secret; keys are derived from it (HKDF-SHA256),
  frames are AES-256-GCM.
- Push notifications (done / needs you / approvals with Approve & Deny) come through the relay,
  which holds the APNs key for the App Store build. A self-hosted relay works without push.
- With the Mac asleep the app still reads: sidebar, conversations and recent transcripts are
  cached on the phone.

## Build

```sh
brew install xcodegen      # once
make open                  # generates SuperAgent.xcodeproj and opens it
make test                  # Swift Testing, on the first iPhone simulator
```

The `.xcodeproj` is generated from `project.yml` and git-ignored — edit `project.yml`, not the
project. To run on a device, set your own `DEVELOPMENT_TEAM` in `project.yml` (or in Xcode →
Signing & Capabilities) and change the bundle id; the default id belongs to the App Store build.

`make build` compiles without signing, which is fine for a syntax check but produces an app that
cannot read the Keychain — install one over a signed build and it will look unpaired. Build from
Xcode, or with signing on, for anything you intend to actually use.

- iOS 26+, SwiftUI, Swift 6 strict concurrency
- Layout: `App/` (state, theme from the desktop's CSS), `Protocol/` (wire frames, shared with the
  desktop's `companion-protocol.ts`), `Connection/` (crypto, relay transport, connection),
  `Store/` (paired Macs, offline cache), `Pairing/`, `Push/`, `Features/` (sidebar, chat,
  files, board, routines, browser mirror)
- `SuperAgentTests/Fixtures` are copies of the desktop's wire fixtures (`make fixtures` refreshes
  them); both test suites decode the same files.

## Testing against a desktop

Run the desktop from source with a scratch profile and a local relay, then pair the simulator by
pasting the link the Mac's Settings → Phone offers:

```sh
# relay
cd ../relay && PORT=8790 npx tsx src/node.ts
# desktop
cd ../desktop/app && COVE_USER_DATA=/tmp/superagent-dev COVE_RELAY_URL=ws://127.0.0.1:8790 npx electron-vite dev
```

`-scrollHarness` as a launch argument opens a synthetic transcript, so the chat can be exercised
in the simulator without pairing anything.

## License

MIT — see [LICENSE](LICENSE).
