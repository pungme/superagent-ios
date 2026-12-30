# Watch integration and release gates

This is a branch build, not a release. No Mac changes or relay traffic are needed.

## Shared widget dependency

Cherry-picked #795's fb2e1ba unchanged. WatchCompanion consumes the phone-produced `group.dev.pungme.superagent.ios/companion-summary-v1.json`. The Watch never opens that filesystem; the iPhone filters out unpaired machines, applies notification-preview privacy, and transports the value with WatchConnectivity. Join #795's publisher before shipping: without it, the Watch safely shows the connection/empty state. This branch deliberately does not maintain a second collector. The publisher's 45-second foreground cadence bounds our polling; neither promises background or push refresh. No new contract fields were added.

The contract intentionally excludes transcripts. Detail shows the agent title/state and observed update time. A wrist-sized last-report excerpt would require an explicitly privacy-reviewed shared-contract field; it is not guessed from transcript data. All questions/approvals open on iPhone because v1 has no authoritative Watch-safe classification, request expiry or immutable answer token.

## Sending

Watch native text entry provides dictation/keyboard. Review and Send are separate taps. The iPhone rechecks pairing, protected-data availability and current Conductor state, rejects every project with an outstanding question/approval/needs-you session, and sends through existing encrypted chat.send. The `$conductor` token resolves to the current project's Conductor on the phone; opaque agent IDs are scoped by Mac/project. No permission/approval/control RPC is exposed.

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

## Likely join conflicts

#795: project.yml, SuperAgentApp lifecycle, AppState.remove; the shared contract is byte-identical. Watch needs only its two lifecycle hooks and removal invalidation retained alongside publisher hooks. No other feature files (#788/#773/#735/#753/#757) are changed.

## Physical checks still needed

Paired Watch/iPhone WCSession delivery and wake; actual dictation; locked/off-wrist privacy; removal while Watch is unreachable; real notification/push behavior; signed installation and complication selection. No real pairing or agent session is used by tests. Apple recommends WatchConnectivity validation on actual paired hardware.
