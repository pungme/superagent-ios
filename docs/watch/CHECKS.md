# Watch checks — 2026-12-30

Check: 0 / 1 / 17 synthetic agents on both installed 40 mm SE and 49 mm Ultra simulators = All quiet / 1 needs you / 4 need you (the 17-agent fixture has mixed states).

Passed:
- XcodeGen generation from project.yml.
- Final SuperAgent Debug build, generic iOS Simulator, CODE_SIGNING_ALLOWED=NO.
- Final SuperAgent Release build, generic iOS device, CODE_SIGNING_ALLOWED=NO.
- Both products contain Watch/SuperAgentWatch.app/PlugIns/SuperAgentWatchWidgets.appex.
- Swift 6 targeted watchOS simulator typecheck; final source also compiler-checked by both full builds.
- WatchProtocolTests: 12 tests, zero failures. Counts, privacy reduction, two-minute freshness, unknown schema, offline/unknown, fixed retry identity, expiry, routing/bounds, excluded approval operations, clearing, protected receipt fingerprint/serialization and absence of message text.
- git diff --check.
- Visual inspection on both Watch sizes: long German titles, missing icon fallback, largest requested Dynamic Type, zero/one/seventeen agents, iPhone unavailable, explicit Mac offline with old timestamp, simulated dimmed privacy state.
- Native Watch keyboard entry via on-screen taps, review as a separate step, explicit Send in demo, and “Demo only. Nothing was sent.” Generic simulator sim_type did not enter text; actual dictation is not claimed.
- Smart Stack: Superagent appears in the actual widget gallery; added Needs you widget shows Open to refresh with no phone snapshot.

watchOS rejected simctl's light appearance switch with “Runtime does not support userInterfaceStyle.” Its native dark appearance was inspected; no fake light-mode claim. Dimmed evidence exercises the same content-hiding branch, not physical wrist detection.

Evidence: /Users/pungme/HOBBY/superagent/.superagent/watch/. Final screenshots include 40mm-17-agents-dark.png, 49mm-17-agents.png, both zero / largest text / offline / dimmed variants, 40mm-smart-stack.png, 49mm-message-review.png and 49mm-demo-not-sent.png. Build/test logs are copied there with final filenames.

Not established by these checks: real paired-device WCSession or background wake, real speech recognition, real push, actual locked/off-wrist detection, signed app-group sharing, physical watch-face complication selection, or developer provisioning. Integration with #795's publisher must be joined before live summaries work. The shared type remains exactly fb2e1ba; #795's later notification constant does not alter its wire shape.

No release, main push, relay call, portal change, real pairing or real agent session occurred. This branch is ready for integration and signed-device validation, not a TestFlight release.
