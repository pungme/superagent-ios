# Watch integration and release gates

This is a branch build, not a release. It has two halves that belong together: this app, and the Mac part on superagent-desktop's branch of the same name (`make-change-own-branch-mya32fhj`). No relay change is needed.

**Order: the Mac goes first.** The iPhone asks the Mac `watch.status` before it offers Send and sends with `watch.message`. A Mac without them answers with an error, and the Watch then shows "Open on iPhone" instead of sending: it fails closed, but nothing can be sent until the Mac is updated. Never let the iPhone fall back to `chat.send`: there a Watch message would count as the person's own words.

## Shared widget dependency

Joined #795's 4b4f163, taking its shared contract unchanged. WatchCompanion uses CompanionSummaryStore.load() to consume the phone-produced `group.dev.pungme.superagent.ios/companion-summary-v1.json`. The Watch never opens that filesystem; the iPhone filters out unpaired machines, applies notification-preview privacy, and transports the value with WatchConnectivity. This branch deliberately does not maintain a second collector. The publisher's 45-second foreground cadence bounds our polling; neither promises background or push refresh. No new contract fields were added.

The contract intentionally excludes transcripts. Detail shows the agent title/state and observed update time. A wrist-sized last-report excerpt would require an explicitly privacy-reviewed shared-contract field; it is not guessed from transcript data. All questions/approvals open on iPhone because v1 has no authoritative Watch-safe classification, request expiry or immutable answer token.

## Sending

Watch native text entry provides dictation/keyboard. Review and Send are separate taps. The iPhone rechecks pairing and protected-data availability, asks the Mac `watch.status`, and sends through the Mac's `watch.message` over the existing encrypted channel, never `chat.send`. The `$conductor` token resolves to the current project's Conductor on the phone; opaque agent IDs are scoped by Mac/project. No permission/approval/control RPC is exposed.

The Mac decides again at the moment of sending (`watchMessageAllowed`). It refuses while anything in the project waits for the person: a permission card, an ask block, a needs-you status, or a last reply in this chat (for a Conductor: also in one of its agents' chats) that leaves a plain question open or says it waits for the person ("I need your go", "say the word"). A message for a Codex agent is refused while its turn runs. Refused means "Open on iPhone".

## A Watch message is never a go (the Mac's part)

The message carries fixed words that say so, and is stored as Superagent's, not the person's. On top of the words, until the person writes in that chat themself (Mac or iPhone):

- **A command it recognises as a release, deploy, merge, push to a main branch or deletion** stops and asks on the guard card, on the Mac and the iPhone, each time. No "Allow for this turn". So does starting another agent from the shell (`claude -p`, `codex exec`, ...) and setting up work for later (`at`, `crontab`, `launchctl load`).
- **A command it cannot read asks too**: a shell function, an array, `case`, a command, subcommand, script or make target only known when it runs, a script that is missing or longer than 400,000 characters, a download piped into a shell, more than 12 levels of scripts. It reads `sh -c`, `eval`, here-docs, `$(...)`, pipes into a shell, `ssh`, npm / pnpm / yarn scripts with their pre and post steps, make targets with what they need, and scripts it can open. It also reads what these run: `bundle exec`, `poetry` / `uv` / `pipenv run`, `direnv` / `mise exec`, `dotenv`, `flock`, `tmux`, `screen`, `yarn workspace`, `git submodule foreach`, `git rebase --exec`, `git bisect run`.
- A tool of another MCP server asks when its name says merge, deploy, release, publish, promote, rollback, push, delete, remove, drop, truncate or destroy. Superagent's own routine tools ask before they create, change, run, turn on or delete one.
- The Conductor passes the check on: an agent or a reviewer it starts or briefs in such a turn is under it, also when the brief is held for later. So is a reviewer of an agent that is under it. A brief whose words name a release, deploy, merge and so on is refused, whatever the person wrote before.
- Merging asks on a card when the Conductor's turn came from the Watch, and also when only the agent being merged is under the check. Throwing an agent's work away asks in a turn from the Watch. Handing the message to another project is refused.
- The check on web content stays as it was for that turn, as with "Until done".

**When it ends:** only when the person writes in that very chat while its agent is not working, or answers its question. A message of the Conductor, a notice, a loop round, a resume, a restart or the person's `/compact` does not end it. A second Watch message does not start it anew: scripts written since the first one still ask before they delete. Known rare case: the Mac window's own "continue" after an offline error the app did not catch itself would end it; nobody has seen that happen. An agent the Conductor started from the Watch therefore stays under the check until the person writes to that agent.
- **Pushing the current branch by its name** (`git push origin "$(git branch --show-current)"`) asks nothing on a feature branch, but does when anything earlier in the same command could have switched the branch.
- **Superagent's own cards** (a routine, a merge) say that the Watch started them, as the command card does.

Reading, editing, tests, commits, pushing a feature branch and "carry on" ask nothing extra, unless the command has one of the forms it cannot read. A few harmless ones ask because of their name (`npm run build:release`, a branch called `release-notes`).

### What this check cannot catch

It reads honest commands. It is not a wall against a command written to get past it, and in what follows only the fixed words in the message are left.

Commands:
- A task of `turbo`, `nx`, `lerna`, `rake`, `rails`, `mise`, `gulp` or `grunt` is judged by its name alone (`turbo run deploy` asks, `turbo run build` does not, whatever it does).
- Commands run by other programs than those above (`nix-shell --run`, `pwsh -c`, `expect`, `awk`'s `system()`), or started by opening a file (`open x.command`).
- `gh repo archive`, `gh repo sync --force`, `rclone`, `psql -f`, `pm2`, `systemd-run`, `brew uninstall`.
- `git push` goes by the branch's name. When Git is set up so that a branch with another name pushes to main (`push.default=upstream` or `remote.<name>.push` in the settings, with a branch that follows `origin/main`), a plain push is not asked about. Setting that in the same command, before a push of the current branch by its name, is.
- Writing into Git's own files or giving it settings as variables, in the same command as a push, is asked about, but not in every spelling: `dd of=.git/HEAD`, `.GIT/HEAD`, a path only known when it runs (`$G/HEAD`, `$(git rev-parse --git-dir)/HEAD`), replacing the `.git` file itself, and `env GIT_CONFIG_GLOBAL=... git push` pass.
- A program it does not know by name (a company's own deploy tool, `docker compose up`, `ansible`), or a compiled one, is not asked about.
- Python, Node and other languages are searched for known words only. A name put together while it runs, or a script such a program starts, is not seen.
- A script that was already there before the turn may delete: builds and tests clean up after themselves. Its releases, deploys, merges and pushes are seen.
- Losing work without a delete command: emptying or overwriting a file (`: > file`, `dd`, an edit).
- A push of a tag whose name does not look like a version (`beta-3`), a pull request merged by a comment or a label, a request to a web address that does not say what it does.
- What a remote server's own programs do after `ssh`, and what a git hook or CI does after an ordinary push.
- A file or variable changed between the check and the run, also by a program in the same command. Shell aliases and set-up files (`.zshrc`, `nvm.sh`, `bin/activate`) are not read.

Tools:
- **The browser.** A click in Superagent's browser or the person's own can press "Merge" or "Deploy" on a website. It does not ask.
- MCP tools whose name does not say what they do. Mail, payments and tickets made by a shell command (Superagent's own mail tool always asks).
- A routine or loop that already ran before the Watch message. A routine's own work is outside the chat and not under the check.

The Conductor and Codex:
- A brief in other words ("do what the person asked") is sent; the agent is then under the check. The Conductor's own turn after an agent's report is an ordinary one, so a merge it runs in the shell there does not ask; its merge tool does.
- Codex: a full-access chat is told to ask when a turn starts. A turn that already runs is not changed, so a Conductor's brief that joins one is not checked. In "accept edits", a deletion inside its own folder does not ask.
- That Codex keeps to the per-turn setting, and names the files of a change before it asks, is **not proven with a real Codex**.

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
