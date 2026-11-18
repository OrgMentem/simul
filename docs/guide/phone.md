# Phone

At 640 px wide or less, or 500 px high or less, the roster moves its
controls to the bottom bar. This table lists them from left to right
for the right-thumb layout:

| Control | A tap | A touch and hold |
| --- | --- | --- |
| View switch: its icon is the view it goes to (the folder for projects, people for agents), with a dot while another window has an agent that needs you | agents ⇄ projects | other open or closed windows whose agents need you; a closed window's row searches for its agents; Settings; Restart older omp · N (download icon); the other thumb; and the project layers in the projects view |
| Find: the search field, a round magnifier, or a funnel and the filter's text while one is kept; a history icon marks closed results on | raises the keyboard; typing filters, ‹ or ⏎ keeps the filter and opens the first match (in the projects view, in place), × clears it | none: a hold in a field opens the pane's menu on the iPhone |
| ＋: the new-agent form's search field, over the button | raises the keyboard; the row becomes `←` and the project search (a new project's name, with `⟶` to the message), as find's does | none: a hold on a field focuses it too |
| Lane toggle: the lane shown, lit, with the open card's place (`2/6`), then the destination lane and its count; working's mark spins while agents work, held still at none | needs you ⇄ working; from idle, needs you | the agents you opened last (up to five, each with its lane, the newest lowest), less the open card and the cards above and below it, then idle or its warm and cold tiers, each at its first card |

A hold offers only what no tap reaches as fast: the hold and a tap on its row
are two actions, as two taps are (user, 2026-11-10: "there is little point
in having a hold menu if the same action can occur in the same number of taps
without holding"). Tern 0.9.14 draws the hold sheet (`actions.hold`) only in
its phone client, where a right-click opens it too. A Mac window as narrow
shows the row without the holds; the keys reach everything there.

The closed-window row names the window and how many agents need you.
It runs `window:2` for window 2; `window:first` finds the first window.
Search shows matching closed-window agents in their activity lanes even
with **List the agents of every Tern window** off.
A closed-window row that needs you has ✓ **Mark as done (until its next turn)**,
**Bring here** and **Close**. Its row tap offers **Bring here**.
Simul checks every five minutes for a turn that ends after it first sees
the pane or after you mark it done; it cannot read that agent's requests.

The **Thumb** setting (Right or Left, also in the view switch's hold) mirrors
the row and the lane rail. The open row (‹ and the search, and step 1 of the
new-agent form) keeps its order: the back arrow stays at the left of the
field. On the left the rail's bar sits hard against the
block's edge, 3 px in, as it does on the right, and the card keeps the right
thumb's width. Tern's phone shell (0.9.14 to 0.9.18) keeps the screen's left
20 px for its back swipe (in the sandbox's phone client, taps at x 11 to 19
never reach the block), so the left rail is 10 px wider (32 px; 26 px on a
phone on its side) and takes taps from x 20 to 42, the same 22 px as before.
A tap on the bar itself goes to the back swipe.

**Hide Tern's top bar on the phone** in **Settings → General** is on by
default. It hides Tern's top bar on the Simul tab and leaves it on other
tabs. Swipe from the left edge to open Tern's menu. This setting has no
effect on the Mac.

![The roster on the phone without Tern's bar](../assets/screenshots/bar-hidden-phone-dark.png)

The closed find pill has its field transparent over it, so a tap lands on the
field itself and raises the keyboard (Rumen's iPhone keyboard pattern); ‹
closes the keyboard and keeps the filter. ＋ works the same way: its field is
the new-agent form's search at step 1, so the tap raises the keyboard and
the row becomes the search. The row goes the moment a card's reply field or
answer takes the keys (Tern 0.9.14 `:has()`, on the phone before the Mac
hears of it) and at the new-agent form's step 2, and it comes back when you
leave the field. An open search moves to the field the window shows when the
window gets narrow or wide, and so does the form's.

On a narrow or short screen, the history control next to × shows only
an icon and count. Tap it to include closed omp sessions without closing
the keyboard. See [Find closed sessions](find-sessions.md#find-closed-sessions).

- **Replies:** the reply field shows as on the Mac, and a tap on it opens the
  iPhone keyboard (checked on the user's iPhone on 2026-10-31). A tapped quick
  reply sends its prompt at once; **send** sends the typed text. The keyboard
  leaves a portrait iPhone about 390 × 460, under the 500 px of the layout on
  its side, so at 520 px wide or less the phone layout stays (one column).
  The send button is a round send glyph inside the
  field's right border and the × inside its left border, both centred on the
  field's height (0.40.1, 0.40.2), and the text keeps clear of both (0.85.0:
  from 0.83.8 the iPhone drew it under them). Quick replies are 32 px pills
  (0.40.2). The field and its send button stay in view as the keyboard opens
  and as the text grows a line at a time. While the field (or a dialog's own answer) has the keys, the
  open card is taller (0.37.0; user, 2026-11-04: "when I tap the response
  field the card should be taller (no need to show details of the subsequent
  agent, just its title, and no new agent input field"): its own header is
  the lane's top edge, it ends where the next card's header still shows, that
  card shows its header alone (as the card above an open card does), the
  lane ends right under that header with no faded band, the quick replies
  go (`⌃1`–`⌃4` still send them; 0.37.2), and the lane's facts and the one
  row go (0.84.0: the row at once, on the phone, before the Mac hears of the
  field) until you leave the field. With the
  keyboard up the card keeps that height, and its text box gives way first;
  on a very short lane the card's own top scrolls out of it. An image
  pasted on the phone is read from the Mac's clipboard (see **Pasted
  images**), so it needs Universal Clipboard to carry it there.
- **Starting an agent:** tap **＋** in the one row. The keyboard comes up in
  the form's project search, which takes the row's place; the projects show
  above it. Tap a project card (or type, then ⏎ for the first match), then
  the send button in the prompt. The project plus
  also opens the keyboard in the same tap through its transparent editor.
  A tap on the grab bar at the top of the form (or its ×) slides it away; a
  downward swipe does nothing yet (Tern does not pass swipes to blocks).
- **Projects:** one column of project cards, each with its lines; a tap on a
  card's header folds it to the header (see **Folding**).
  A tap on a line opens that agent's card in the card, and the view stays; the
  card's text box keeps the Mac's clamp, and a tap on the open card's header
  closes it back to its line. The
  plus adds a new agent's line (see **View 2**). Its closed editor covers the
  whole icon at each screen size, then grows into the input line. The send
  starts the agent on the Mac. The common start field also works when no
  project exists. A card's last line is its last closed session, 36 px
  high with a 30 px **older** button; a tap on a session's line resumes it on
  the Mac, and its agent shows as a new line in the card.
- **No dock:** the card does what the dock did. A tap opens it in the middle
  of the lane, between the header of the card before it and the header of the
  card after it (see **The open card**), and a tap on the open card's header
  closes it again (the phone has no `esc`); a tap on its text, or a double tap
  on its header, opens the agent's pane in the
  Mac's window, not on the phone (see *The jump*
  in [How it works](../contributing/how-it-works.md)); the ✓ at a needs you card's top right dismisses it,
  and the bar says where it went;
  a working card has × at its top right and, once open, stop in its empty
  reply field (the × also closes an open
  idle card); parked agents keep **Bring back** in their activity lane.
  Hold the view switch for **Restart older omp · N** and the restart review.
  A closed card marks context at 85 % or more with a red percentage (`88%`);
  open the card to hand off.
  While the reply field has the keyboard, a tap on its card only puts the
  keyboard away.
  Sheets have their own buttons, and a tap outside one closes it. A notice
  (for example `busy, try again`) shows at the bottom for a few seconds.
  Settings stay in the header.
- **The open card** is a carousel (user, 2026-11-03: "the active card shows
  fully, centred vertically, with the headers of the surrounding cards top
  and bottom. allows user quick prev/next taps like a carousel"; since 0.52.0
  at every size but the two stacks, see **Motion**): it always has the same
  place and height in its lane, whatever it holds, with the header of the
  card before it at the lane's top edge and the header of the card after it
  at its bottom edge: the phone's lane has no fade, and nothing of the card
  after that shows over the one row (0.85.0). Every other card of the lane
  shows its header alone (its cache line and the title on one line, 50 px
  high on the phone), shrunk and
  faded by its distance, and the lane's tab says the open card's place
  (`needs you 4/6`). A tap on the top
  header opens the previous card and a tap on the bottom one the next, and the
  new open card takes the same place, so a finger that stays put steps
  through the cards; quick taps step too (only a second tap on the same card
  is a double tap). In the idle lane the rows above and below are 36 px. The
  lane's first card has no card before it, so it starts at the lane's top
  edge and takes that room too (0.32.0; the user: "if the first card is active
  there's a blank space under the header"); the next card's header stays in
  its usual place. So a tap past the start lands on the first card's own
  header, which closes it as on any open card (a quick double tap there
  jumps). The last card keeps the room below it empty, so a tap past the end
  lands on the lane, not on its quick replies. The open card's text
  box (a dialog card's one scroller) takes the room that the header, the
  context line, the answer area and the cache line leave, and scrolls; a
  short message leaves room in it, and the answer area stays at the card's
  bottom. A finger that scrolls the text past its end does not move the lane
  (`overscroll-behavior: contain`), so the card keeps its place. The height comes
  from the lane's height, not the window's: on the iPhone Tern's `100vh` is
  about 105 px taller than the roster (measured on a screenshot, 2026-10-31).
  The card takes its place again when it is replaced (its agent left the lane
  and the next card opened), when any card above it comes, goes or moves, and when the
  window resizes (the keyboard going down, the phone turning back, the phone
  coming back from its lock screen): at once and again about 280 ms later
  (only for the last resize, and not after a key or a tap), so the place is
  the last reveal the phone gets after the resize (the phone can coalesce
  frames that come close together). Each render that reveals the open card's
  prompt anchor places the card after it too: the anchor's reveal scrolls the
  lane when the text box cannot scroll that far. With the
  keyboard up the card keeps its existing height and text cap.
  On its side, above 520 px wide, the open card fills the lane.
  Its body cap is `calc(100vh - 200px)`, rather than `100vh - 300px`.
  The card scrolls inside itself; its reply stays at the card's bottom.
  Its header and shortcuts can scroll out of view.
  The portrait phone with its keyboard keeps the `100vh - 300px` cap.
- **The lane runs to the bottom** of the roster: the 12 px that the lanes
  and Tern's region kept under it go (user, 2026-11-01). The band that stays
  under it is Tern's: the pane's 10 px inset and the iPhone's home bar
  clearance, which a plugin cannot draw into.
- **Dialog cards** show the message the agent asked with, then the question
  with its options as 40 px buttons, in one scroller: a tap answers (or
  checks), and the button sends the checks or the review across the card.
  The own-answer field stays visible; each option's pencil has a transparent
  editor over it. Their first tap opens the keyboard. A dialog the roster
  cannot read in the pane shows its question and options as text and says
  `answer in its pane`; a double tap on the card opens that pane in the Mac's
  window.

Some iPhone keyboard and selection features are not available in Tern
plugin fields. See [Display and alerts](../reference/limits.md#display-and-alerts).

## On its side

(500 px high or less, wider than 520 px: an iPhone in landscape
is about 874 × 402) the roster keeps the phone's touch sizes but uses the width:

- **The bottom bar** has the same controls as in portrait. The find field
  takes the extra width.
- **One lane at a time** with the whole height and no lane header.
  Needs-you and idle items sit in two columns; the open card spans both.
  The working lane keeps one column.
- **The quick replies** in one row; the reply field and the buttons as in
  portrait, and the open card's text box sized to the window's height.

![Landscape roster with the Idle lane open and the controls in the bottom bar](../assets/screenshots/phone-side-idle.png)

On iOS, `window.luau` registers only the command that opens the roster and the
jump route (`lib/jump.luau`), then returns; it runs only when Simul is in
the phone's Plugins folder (Files app). It does not poll agents, start timers,
export files or run processes. A desktop Tern window serves the roster through
the shared host; without a stored roster the phone shows `loading agents…`. A
desktop window also handles every reply, interrupt, close and jump
the phone asks for.

A check in Tern's phone shell does not verify behavior on a physical iPhone.
See [Compatibility](../reference/compatibility.md) for the test scope.

