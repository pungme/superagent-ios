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
| Agent inserted | Existing fresh-ID detection, short fade in place; initial history is not fresh. |
| Agent status/section/close | Finite status wash; list reloads and approval-containing rows do not animate layout. |
| Message sent | Finite wash on the send mark, after submission. Existing success haptic remains the acknowledgement. |
| Message received, thinking to answer | Stable transcript, no row entrance or streamed text layout animation. Streaming indicator is static. |
| Tool steps / diffs | Chevron rotates; expanding content lays out immediately so scrolling is not animated. |
| Ask / approval answer | Existing answer and Face ID logic unchanged. Request highlight no longer adds/removes padding or animates button positions. |
| Queue / Save for later | Native menus; stable composer insertion and removal. |
| Attachments, growing composer | Stable viewport changes; removed broad composer/attachment layout transactions. |
| Connection state | Brief opacity change using shared timing for the floating connection notice. |
| Pull to refresh | Native refresh control; unchanged polling does not replay entrances. |
| Empty states | Stable content; no first-load entrance. |
| Counts / percentages | Native numericText in section counts, agent task counts and percentage pills. Progress fill uses change timing. |
| Duo fold / iPad turn | Existing adaptive layout and chat identity preserved; no added layout animation. |

## Guardrails

Reduce Motion, Low Power Mode and VoiceOver suppress custom motion; changing Low Power Mode while open updates the policy. System navigation is left whole (no `disablesAnimations`: that blanked the page while a chat opened at launch). Outside `AppMotion` on purpose: animations that follow a finger or the keyboard (photo and page zoom, swipe to reply, keyboard inset) and scrolling to a place. No haptics are added to polling or streaming. Decorative agent/streaming pulses and continuous flow lights are removed. Acknowledgement overlays cannot receive touches or accessibility focus. No changes to `PrependKeeper`, `Turns`, content offset logic, Face ID or approval dispatch.

Checked on iPhone Duo, folded and open: streaming scroll tests on old and new builds behave alike, and Reduce Motion was recorded.
