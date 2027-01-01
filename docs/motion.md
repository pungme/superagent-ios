# iPhone and iPad motion

`AppMotion.swift` owns four non-bouncy timings (150/220/280/320 ms), the accessibility/power policy, numeric text, finite acknowledgement overlays and the existing haptic vocabulary. Native navigation remains native. Effects never delay an action or disable a button. No network or approval behavior changes.

## Transition inventory

| Journey | Treatment |
| --- | --- |
| Project/chat open and Back | Native NavigationStack and interactive back; custom split-pane transitions use navigation timing. |
| Tabs | Native TabView selection; each stack retains its place. |
| Sidebar open/close, project/workspace groups | Shared navigation/change timing; interactive swipe remains finger-driven. What is folded is stored with @AppStorage, which drops `withAnimation`: the list animates on the stored value instead. |
| Workspace switch | Instant data replacement; never animate an old workspace into a new one. |
| Sheets, menus, attachments picker, share/file viewer | Native presentations and dismissals, with system accessibility behavior. |
| Agent inserted | Fades in and settles 6 pt into place; initial history is not fresh. |
| Agent status/section/close | The dot turns to its new colour with one beat. A card that changes section waits a second, dimmed, then glides there and its edge lights up. None of this moves while a card in the list waits for an answer (see Guardrails). |
| Tapped receipt | The list scrolls to the agent, then its card stays lit for two seconds. |
| Agent at work | A turning ring or a breathing dot (`WorkingSign`), 20 frames a second, run by Core Animation: no work per frame in the app, and only while it is on screen. Quiet policy: a full, still dot. Not in the transcript. |
| Message sent | The bubble rises 14 pt and fades in, in drawing only; a finite wash on the send mark. |
| Message received, thinking to answer | A new reply's bubble fades in once. Streamed words and the streaming dot are never animated. |
| Tool steps / diffs / to-dos | Open and close with the shared change timing, content fading. |
| Ask / approval answer | Existing answer and Face ID logic unchanged. The request highlight fades in and out and does not move the buttons. |
| Queue / Save for later | Native menus; stable composer insertion and removal. |
| Attachments, agent chips | Shared change timing, as each goes in or out. |
| Settings row under the message box | The row fades in and out; the box and the chat take their new place at once. |
| Connection state | Brief opacity change using shared timing for the floating connection notice. |
| Rows in Today, chats, the sidebar and agents | `motionRows`: arrivals, departures and moves glide. Never on first load, on another workspace, while the list is being scrolled, or within 0.8 s of its last change (a list that changes several times a second). |
| New data in the agents list | Animated only when a card comes, leaves or changes section. Texts and percents change on nearly every poll and are put in place without animation; while the list is moving they wait until it stops (`Scrolling.held`), because the update measures dozens of rows again in one frame. |
| Pull to refresh | Native refresh control; unchanged polling does not replay entrances. |
| Empty states | Stable content; no first-load entrance. |
| Counts / percentages | Native numericText in agent task counts and the number of saved drafts. Not in lists (section counts, percentages on the agents' cards): the rolling text takes memory even when it stands still, and forty of them cost drawing on every poll. Progress fill uses change timing. |
| Duo fold / iPad turn | Existing adaptive layout and chat identity preserved; no added layout animation. |

## Cost

No motion may cost speed (the owner, 2026-12-30). Before a change here lands, compare it with main: same simulator and data, optimised build, alternating runs of chat and agents-list scrolling, a streaming reply, opening a chat, tabs, and idle screens. What is measurably worse is made cheaper or taken out.

## Guardrails

Reduce Motion, Low Power Mode and VoiceOver suppress custom motion; changing Low Power Mode while open updates the policy. System navigation is left whole (no `disablesAnimations`: that blanked the page while a chat opened at launch). Outside `AppMotion` on purpose: animations that follow a finger or the keyboard (photo and page zoom, swipe to reply, keyboard inset) and scrolling to a place. No haptics are added to polling or streaming. The only thing that repeats is `WorkingSign`. Acknowledgement overlays cannot receive touches or accessibility focus. No changes to `PrependKeeper`, `Turns`, content offset logic, Face ID or approval dispatch.

**A tap answers the card drawn under the finger, or none.** A list gives its rows their final place at once and only draws them gliding there, so a tap during a glide lands on a card that is not the one you see. So a list with an open approval or question in it does not move by animation at all, before, during or after the change (`StandsWhileAsking`), and a request that came or moved less than 0.5 s before the finger came down, or while it is down, takes no answer (`AnswerRest`, `FingerDown`; counted from when the screen shows it, not from its layout), in the agents list, the opened agent, the Conductor's card a chat (approvals, questions, keys and logins) and the Mac's own questions (`MacAskSheet`: close, delete, clean-up); scrolling by finger does not count as a move. A chat can also be scrolled for SwiftUI and not on screen, so each card's own place on screen is asked (`DrawnMark`): when the two disagree nothing is answered and the page is put right. An ignored tap gives no sign. Tests: `AnswerUnderTheFingerUITests` (real cards, real list), `MotionTests`.

Chat scrolling: the transcript can jump when its oldest rows are trimmed as the finger comes down. That fault was there before this work and still is; the old and new builds did not differ measurably in the forced tests. Reduce Motion was recorded on iPhone Duo.
