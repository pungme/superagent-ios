# M1: existing notification actions — decision brief

No notification action, authentication setting, or push behavior was changed for this finding.

## What Apple documents

- The system normally sends a notification to an unlocked, active iPhone; otherwise to an unlocked Watch on the wrist; otherwise back to iPhone. [Notification forwarding](https://developer.apple.com/documentation/watchos-apps/taking-advantage-of-notification-forwarding).
- Watch notification buttons use actionable notification types registered by the companion iPhone app. A supported Watch's double-tap gesture selects the first nondestructive action. [Notification HIG](https://developer.apple.com/design/human-interface-guidelines/notifications).
- `authenticationRequired` requires an unlocked device and prompts for unlock. The documentation does not establish that an unlocked Watch action necessarily requires the paired iPhone itself to be unlocked. Do not equate this with the app's Face ID guard. [Authentication requirement](https://developer.apple.com/documentation/usernotifications/unnotificationactionoptions/authenticationrequired).
- `foreground` opens the app for further interaction, requesting unlock as needed. This is not a substitute for validating the request and using the app's existing authentication/card guard. [Foreground action](https://developer.apple.com/documentation/usernotifications/unnotificationactionoptions/foreground).

The current forwarding page no longer describes the execution location of forwarded action callbacks. Therefore the exact locked-iPhone/unlocked-Watch combination, callback destination, and double-tap behavior still need a real pair check. Documentation alone cannot certify that existing Allow/Deny and choice buttons are iPhone-only.

## Options and iPhone costs

| Option | Watch consequence | Cost on iPhone |
| --- | --- | --- |
| Remove approval/answer actions; tapping a notification opens the request in the app (recommended) | No approval or choice buttons supplied for forwarding | Loses notification-only Allow/Deny and quick answers; person opens the request and uses its normal guard |
| Replace direct actions with a foreground review flow | Action navigates for review; callback must not execute the answer | Requires opening the app and a second deliberate confirmation; needs real-pair verification |
| Retain current buttons as an explicit exception | Existing risk remains; physical testing required | Keeps current quick answers; contradicts the stated no-Watch-approval rule unless the person explicitly changes it |

A Watch-only custom notification UI should not be assumed to suppress every mirrored iPhone action, particularly without the Watch app installed. No portal change is needed for either proposed iPhone-code option. This brief is not permission to implement one; the person decides separately.
