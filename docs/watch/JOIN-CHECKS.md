# Widget/Watch join: what was checked

- This branch: `make-change-own-branch-mya32fhj`. Contains #795's widgets up to `9047f0b` and iOS main `3987b1f`; joined and pushed as `e917d0a`.
- The Mac half: superagent-desktop, branch `make-change-own-branch-mya32fhj`. Both belong together, and **the Mac goes first** (INTEGRATION.md).

## Passed

- `Shared/CompanionSummary.swift` is #795's, with no new contract fields. Both sets of targets, embeddings, lifecycle and removal hooks survive the join.
- macOS, no simulator: 34 tests (18 CompanionSummary, 12 WatchProtocol, 4 WatchReview).
- Simulator build-for-testing and an unsigned Release build; all six bundles carry the same version. No Watch test switch is in Release.
- The Watch screens on a Watch simulator, with made-up data.

## Not run yet: needs an iPhone simulator

- WatchJoinTests (2), WatchRouteBindingTests (1), CompanionSummaryPublisherTests (3), CompanionSummaryBuilderTests (3).
- Main's sets: OpenRequestTests, PushCompletionTests, SceneContentTests, OpenToAnswerTests.
- The replay: WatchJoinTests writes the phone's reply; copy `watch-joined.json` from the test host's Documents to the Watch app's Documents and start it with `-watchJoinedSnapshot`. Repeat with `watch-joined-old.json` and `watch-joined-removed.json` under that same file name. Do not change the observation time: when the reply is too old by then, the Watch must say so.
- Pictures of the joined app: Watch, and iPhone in light and dark.

## Not provable here

The replay stands in for the radio only. Delivery between paired devices, dictation, push, signed app groups and the lock / off-wrist behaviour need real devices. No real Conductor, Claude or Codex was used.
