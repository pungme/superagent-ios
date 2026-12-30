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
| Agent status/section/close | The dot turns to its new colour with one beat. A card that changes section waits a second, dimmed, then glides there and its edge lights up. While it glides a tap already lands on the card that belongs there (`MotionTests`). |
| Tapped receipt | The list scrolls to the agent, then its card stays lit for two seconds. |
| Agent at work | A turning ring or a breathing dot (`WorkingSign`), run by Core Animation: no work per frame in the app. Quiet policy: a full, still dot. Not in the transcript. |
| Message sent | The bubble rises 14 pt and fades in, in drawing only; a finite wash on the send mark. |
| Message received, thinking to answer | A new reply's bubble fades in once. Streamed words and the streaming dot are never animated. |
| Tool steps / diffs / to-dos | Open and close with the shared change timing, content fading. |
| Ask / approval answer | Existing answer and Face ID logic unchanged. The request highlight fades in and out and does not move the buttons. |
| Queue / Save for later | Native menus; stable composer insertion and removal. |
| Attachments, agent chips, settings row | Shared change timing, as each goes in or out. |
| Connection state | Brief opacity change using shared timing for the floating connection notice. |
| Rows in Today, chats, the sidebar and agents | `motionRows`: arrivals, departures and moves glide. Never on first load, on another workspace, while the list is being scrolled, or within 0.8 s of its last change (a list that changes several times a second). |
| Pull to refresh | Native refresh control; unchanged polling does not replay entrances. |
| Empty states | Stable content; no first-load entrance. |
| Counts / percentages | Native numericText in section counts, agent task counts and percentage pills. Progress fill uses change timing. |
| Duo fold / iPad turn | Existing adaptive layout and chat identity preserved; no added layout animation. |

## Guardrails

Reduce Motion, Low Power Mode and VoiceOver suppress custom motion; changing Low Power Mode while open updates the policy. System navigation is left whole (no `disablesAnimations`: that blanked the page while a chat opened at launch). Outside `AppMotion` on purpose: animations that follow a finger or the keyboard (photo and page zoom, swipe to reply, keyboard inset) and scrolling to a place. No haptics are added to polling or streaming. The only thing that repeats is `WorkingSign`. Acknowledgement overlays cannot receive touches or accessibility focus. No changes to `PrependKeeper`, `Turns`, content offset logic, Face ID or approval dispatch.

Checked on iPhone Duo, folded and open: streaming scroll tests on old and new builds behave alike, and Reduce Motion was recorded.
