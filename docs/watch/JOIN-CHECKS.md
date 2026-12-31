# Widget/Watch join: what was checked

- This branch: `make-change-own-branch-mya32fhj`. Contains #795's widgets up to `9047f0b` and iOS main `3987b1f`; joined and pushed as `e917d0a`.
- The Mac half: superagent-desktop, branch `make-change-own-branch-mya32fhj`. Both belong together, and **the Mac goes first** (INTEGRATION.md).

## Passed

- `Shared/CompanionSummary.swift` is #795's, with no new contract fields. Both sets of targets, embeddings, lifecycle and removal hooks survive the join.
- macOS, no simulator: 34 tests (18 CompanionSummary, 12 WatchProtocol, 4 WatchReview).
- Simulator build-for-testing and an unsigned Release build; all six bundles carry the same version. No Watch test switch is in Release.
- The Watch screens on a Watch simulator, with made-up data.

## Passed on the iPhone 17 simulator (2026-12-31, app code `e917d0a`)

- WatchJoinTests (2), WatchRouteBindingTests (1), CompanionSummaryPublisherTests (3), CompanionSummaryBuilderTests (3): 9 of 9.
- Main's sets: OpenRequestTests (5), PushCompletionTests (3), SceneContentTests (1), OpenToAnswerTests (9): 18 of 18.
- The replay on a Watch simulator (SE 3, 40 mm), first screen only: a fresh reply shows "4 need you"; older than two minutes, "Last known: 4" with its time; a removed Mac leaves nothing of it.
- Looked at on the iPhone in light and dark, made-up data: the small widget, the widget settings and the request sheet.

Again on `f14c863` (2026-12-31), with the Mac at `151238b8`:

- The whole unit test target: 187 XCTest (1 skipped) and 464 Swift Testing tests, no failure. New: `aWatchCardHasItsReasonAndNoYesForTheTurn`.
- OpenToAnswerTests (9) and SecureAskTests (5): 14 of 14.
- Looked at in light and dark: the Mac's approval card for work a Watch message started, in the agent's chat (`-watchCard`, made-up data). It gives the Mac's reason, and has Allow and Deny only.
- The widget settings rows have the same grey as the other rows.

To repeat the replay: WatchJoinTests writes the phone's reply; copy `watch-joined.json` from the test host's Documents to the Watch app's Documents within two minutes and start it with `-watchJoinedSnapshot`. Repeat with `watch-joined-old.json` and `watch-joined-removed.json` under that same file name. Do not change the observation time.

## Not provable here

The replay stands in for the radio only. Delivery between paired devices, dictation, push, signed app groups and the lock / off-wrist behaviour need real devices. No real Conductor, Claude or Codex was used.
