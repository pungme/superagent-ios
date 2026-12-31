# Watch integration and release gates

This is a branch build, not a release. It has two halves that belong together: this app, and the Mac part on superagent-desktop's branch of the same name (`make-change-own-branch-mya32fhj`). No relay change is needed.

**Order: the Mac goes first.** The iPhone asks the Mac `watch.status` before it offers Send and sends with `watch.message`. A Mac without them answers with an error, and the Watch then shows "Open on iPhone" instead of sending: it fails closed, but nothing can be sent until the Mac is updated. Never let the iPhone fall back to `chat.send`: there a Watch message would count as the person's own words.

## Shared widget dependency

Joined #795's 4b4f163, taking its shared contract unchanged. WatchCompanion uses CompanionSummaryStore.load() to consume the phone-produced `group.dev.pungme.superagent.ios/companion-summary-v1.json`. The Watch never opens that filesystem; the iPhone filters out unpaired machines, applies notification-preview privacy, and transports the value with WatchConnectivity. This branch deliberately does not maintain a second collector. The publisher's 45-second foreground cadence bounds our polling; neither promises background or push refresh. No new contract fields were added.

The contract intentionally excludes transcripts. Detail shows the agent title/state and observed update time. A wrist-sized last-report excerpt would require an explicitly privacy-reviewed shared-contract field; it is not guessed from transcript data. All questions/approvals open on iPhone because v1 has no authoritative Watch-safe classification, request expiry or immutable answer token.

## Sending

Watch native text entry provides dictation/keyboard. Review and Send are separate taps. The iPhone rechecks pairing and protected-data availability, asks the Mac `watch.status`, and sends through the Mac's `watch.message` over the existing encrypted channel, never `chat.send`. The `$conductor` token resolves to the current project's Conductor on the phone; opaque agent IDs are scoped by Mac/project. No permission/approval/control RPC is exposed.

The Mac decides again at the moment of sending (`watchMessageAllowed`). It refuses while anything in the project waits for the person: a permission card, an ask block, a needs-you status, or a last reply in this chat (for a Conductor: also in one of its agents' chats) that leaves a plain question open. A message for a Codex agent is refused while its turn runs. Refused means "Open on iPhone".

## A Watch message is never a go (the Mac's part)

The message carries fixed words that say so, and is stored as Superagent's, not the person's. On top of the words, until the person writes in that chat themself (Mac or iPhone):

- A command that releases, deploys, merges, pushes to a main branch or deletes stops and asks on the guard card, on the Mac and the iPhone, each time. No "Allow for this turn". This also reads `sh -c`, `eval`, here-docs, `$(...)`, pipes into a shell, `ssh`, npm / make targets and scripts it can open, including one the agent wrote in that turn.
- A tool of another MCP server whose name says merge, deploy, release, publish, delete or remove asks too.
- The Conductor passes it on: an agent it briefs in such a turn is under the same check, also when the brief is held for later. A brief for a release, deploy, merge and so on is refused, whatever the person wrote before. Merging or throwing away an agent's work asks on a card, and handing the message to another project is refused.
- The check on web content stays as it was for that turn, as with "Until done".

Reading, editing, tests, commits, pushing a feature branch and "carry on" ask nothing extra.

### What this check cannot catch

It reads honest commands. It is not a wall against a command written to get past it, and there only the fixed words are left:

- Scripts in Python, Node and other languages are searched for known words only; a name put together while it runs, a compiled program, or a script such a program starts is not seen.
- A script that was already there before the turn may delete (builds and tests clean up after themselves). Its releases, deploys, merges and pushes are seen.
- What a remote server's own script does, what `curl | sh` downloads, and what a git hook or CI does after an ordinary push.
- Work set up to run later: cron, launchd, a Superagent routine or loop. A loop's or routine's own message in that chat can also count as the person's and end the check.
- Commits and cherry-picks onto a main branch that are not pushed.
- A file changed between the check and the run; a script over 400,000 characters is read only that far.
- Codex: a full-access chat is told to ask when the turn starts. A turn that already runs is not changed, so a Conductor's brief that joins a running full-access turn is not checked. In "accept edits", a deletion inside its own folder does not ask. That Codex keeps to the per-turn setting is **not proven with a real Codex**.
- MCP tools whose name does not say what they do. Mail, payments and tickets made by a shell command (Superagent's own mail tool always asks).

Before dispatch, an atomic fully protected iPhone receipt records the UUID and a fingerprint, never message text. A lost acknowledgement/phone restart cannot trigger a second dispatch: checking an attempted receipt returns uncertain; a sent receipt returns Sent. The Mac localId is fixed as an additional dedup guard. Requests expire after five minutes. Receipts last one day and are removed for a removed pairing. Uncertain delivery must be checked on iPhone, not retried as a fresh message on Watch.

Private titles exist only in the foreground reply and Watch memory. Background context and disk use generic Project/Agent titles with counts, no question or request IDs. Watch cache uses complete file protection. On inactive scenes titles are cleared; privacy-sensitive views, scene/luminance checks and system always-on blurring hide text. Complications are generic counts only and turn stale at the two-minute boundary. Unpair/removal replaces the context with an empty value; an unreachable Watch receives that replacement when it reconnects. A physical Watch is required to validate lock/off-wrist behavior.

## Signing and Xcode Cloud

All target definitions are in one marked project.yml block. App dependency and one sources entry are the only existing-target YAML changes. The main scheme embeds `SuperAgentWatch.app`, which embeds its WidgetKit extension. Both use the parent marketing/build version and watchOS 26 minimum.

Before a signed archive, team TNNFV3EQZN must provision:
- `dev.pungme.superagent.ios.watch`, paired with `dev.pungme.superagent.ios`;
- `dev.pungme.superagent.ios.watch.widgets`;
- App Group `group.dev.pungme.superagent.watch`, enabled for both new identifiers;
- distribution/development profiles for both targets with that group.

No portal change, profile update, signing-key access or Xcode Cloud edit was performed. Unsigned simulator and Release builds cannot prove provisioning. Adding embedded targets to main before provisioning can break the existing TestFlight archive. Keep this branch off main until an authorized integrator provisions those identifiers and verifies the signed Cloud archive. There is no alternate App Review behavior: Explore demo is available in production for review without pairing. The native dictation UI relies on the Watch's configured languages and system permissions.

## Join resolution

The shared-contract add/add conflict takes #795 unchanged. project.yml keeps both widget and Watch target blocks and embeddings. AppState retains publisher start/stop/removal and Watch invalidation. SuperAgentApp retains Watch start/polling and the publisher branch’s touch guard. The join includes #795’s request routing and phone guard changes unchanged; no additional edits to its files.

WatchJoinTests drives the real publisher with 17 fake agents through its existing fake-Mac harness, loads the saved summary through the phone handler, exports the serialized reply, and asserts stale timestamps, removed-Mac filtering, and refusal before anything is sent for an open plain question. The Debug-only -watchJoinedSnapshot switch replays that reply from Documents/watch-joined.json through the same WatchStore.accept path used by foreground WC replies. Replay disables all outgoing messages. It substitutes only the WC radio; it cannot establish paired hardware delivery.

## Physical checks still needed

Paired Watch/iPhone WCSession delivery and wake; actual dictation; locked/off-wrist privacy; removal while Watch is unreachable; real notification/push behavior; signed installation and complication selection. No real pairing or agent session is used by tests. Apple recommends WatchConnectivity validation on actual paired hardware.
