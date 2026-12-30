# Widget/Watch join — verification in progress

Incoming branch: origin/make-change-own-branch-mya31yq5, 4b4f1638d59fc3f05b0cc985bcbfe302e7185968.
Own branch: make-change-own-branch-mya32fhj. Merge remains uncommitted pending the iPhone run and Watch replay.

Verified so far:
- Shared/CompanionSummary.swift is byte-identical to #795. No new contract fields.
- Both XcodeGen target blocks and embeddings survive; both lifecycle/removal integrations survive.
- #795's files, including its tests, are unchanged beyond the agreed merge resolution.
- 12 WatchProtocolTests + 10 unchanged CompanionSummaryTests: 22 passed, zero failures on macOS.
- Targeted Swift 6 watchOS simulator typecheck passed.
- Joined simulator build-for-testing and unsigned Release build passed. Both embed Watch/SuperAgentWatch.app/PlugIns/SuperAgentWatchWidgets.appex.

Pending simulator ownership:
- Execute the three unchanged CompanionSummaryBuilderTests and new WatchJoinTests on an unpaired iPhone simulator.
- WatchJoinTests uses only the existing fake Mac and 17 invented garden agents. It asserts the real publisher's file contains 17 agents / 4 needs-you, the phone handler preserves the item identities and count, old observedAt stays stale, removal clears the publisher and rejects a resurrected old file, and an open question refuses a Watch message before chat.send.
- Replay the exported phone reply on an existing Watch simulator using -watchJoinedSnapshot. Copy watch-joined.json from the test host's Documents to the Watch app's Documents. Repeat with watch-joined-old.json and watch-joined-removed.json under that fixed filename. Inspect screenshots. Do not adjust the payload's observation time.
- If the fresh reply expires before the Watch opens, show its honest Last known state; do not claim a current-data visual check.

This replay substitutes the WC radio only. Actual paired-device delivery, dictation, push, signed app groups and physical lock/off-wrist behavior remain unproven.

Logs: /Users/pungme/HOBBY/superagent/.superagent/watch/join/.
