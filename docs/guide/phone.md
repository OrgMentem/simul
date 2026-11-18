# Phone

At 640 px or less, or 500 px high or less, the roster has no header: one row
at its foot holds every control, so one thumb reaches all of them (0.84.0;
user, 2026-11-10: "a Zen type mode or a one-handed phone mode for Agent
Simul. It would have the carousel and under that a single row in which all
the options need to be"). From the left, for a right thumb:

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

**Hide Tern's top bar on the phone** (settings › General; 0.168.0, on by
default since 0.169.0; user, 2026-11-18: "deploy the top-bar hide
(configurable)", then "works! make it default"):
Tern's phone app keeps a 52 px bar over every tab, with ☰, the tab's title
(a tap switches tabs), Inbox, ⋯ and ＋. With the setting on, Simul's tab has
no bar and the roster takes its room; every other tab keeps it. A swipe
from the screen's left edge still opens Tern's menu (its tabs, New session,
Files and Settings). The Mac never draws this bar, so the setting changes
nothing there.

![The roster on the phone without Tern's bar](../assets/screenshots/bar-hidden-phone-dark.png)

The bar is Tern's, not Simul's: `base.css` hides Tern's `#tn-ph-top` and
moves its `#panel` up (Tern's phone shell does the same for its own hello
screen) while a tab that is shown (a `.tn-pane` without `off`) holds the
roster with `is-barless`; see [Limits](../reference/limits.md). Checked in a
Tern 0.9.27 sandbox, phone client at 390 × 874 and 390 × 844 with the
fixture roster: the switch took the bar out of the tree and put it back,
`#panel` went from y 52 to 0 and the roster from y 62 to 10; a new tab
showed the bar and the roster's tab hid it again; a swipe from the left
edge opened the menu; the Mac shell kept its tab bar. The user's iPhone showed
Simul's tab without the bar on 2026-11-18 ("works!"). Not checked: the phone
on its side (the sandbox draws the phone shell only at 600 px wide or less).

The closed find pill has its field transparent over it, so a tap lands on the
field itself and raises the keyboard (Rumen's iPhone keyboard pattern); ‹
closes the keyboard and keeps the filter. ＋ works the same way: its field is
the new-agent form's search at step 1, so the tap raises the keyboard and
the row becomes the search. The row goes the moment a card's reply field or
answer takes the keys (Tern 0.9.14 `:has()`, on the phone before the Mac
hears of it) and at the new-agent form's step 2, and it comes back when you
leave the field. An open search moves to the field the window shows when the
window gets narrow or wide, and so does the form's.

The open find field has a closed-session chip before × (0.134.0).
On a narrow or short screen it shows only a history icon and the count;
it adds no row. A tap toggles closed results and keeps the keyboard up.
It searches all indexed closed omp sessions by title, folder and first
prompt, in the areas in view. It turns on automatically when closed
sessions match but no agent or existing project history line does.
Turning it off keeps it off until you clear the query; turning it on
yourself keeps it on for later searches.
In the agents view, **History N** sits under the lane shown, with up to
50 rows. A tap resumes a session on the Mac. In the projects view, matches
join their card's history or **Other folders**.
See [Find closed sessions](agents-view.md#find-closed-sessions).

The 0.134.0 baseline fixture check at 402 × 874 on 2026-11-16 kept the
chip's icon and count on the query's row and kept the keyboard up through
a chip tap. The physical iPhone remains unchecked for this change.

Checked in a Tern 0.9.14 sandbox with the `busy6` fixture at 402 × 874 and
402 × 464 (phone client, simulated touch), 874 × 402, 760 × 900 and
1280 × 860, dark and light: every tap and hold above, the left thumb, the
projects view, the new-agent form, and a header search moving to the row and
back. Sandbox touch checks do not prove the software keyboard on a real
iPhone.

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

**Keyboard rule (2026-11-03):** a user-opened field must receive the tap
itself. Timer focus operations keep keyboard shortcuts working but cannot
open the iPhone keyboard alone. Project plus and option-note pencils use
transparent editors; settings, own answers and the general launcher use visible fields.
Closing or submitting returns focus to `main.app`; deleting the last
character does not close a field. The pattern is proven on the user's iPhone
with Rumen 0.5.2. Simul's own phone check for these changes is pending.

## On its side

(500 px high or less, wider than 520 px: an iPhone in landscape
is about 874 × 402) the roster keeps the phone's touch sizes but uses the width:

- **The one row** at the foot, as in portrait; the find pill takes the
  extra width.
- **One lane at a time** with the whole height and no lane header.
  Needs-you and idle items sit in two columns; the open card spans both.
  The working lane keeps one column.
- **The quick replies** in one row; the reply field and the buttons as in
  portrait, and the open card's text box sized to the window's height.

On iOS, `window.luau` registers only the command that opens the roster and the
jump route (`lib/jump.luau`), then returns; it runs only when Simul is in
the phone's Plugins folder (Files app). It does not poll agents, start timers,
export files or run processes. A desktop Tern window serves the roster through
the shared host; without a stored roster the phone shows `loading agents…`. A
desktop window also handles every reply, interrupt, close and jump
the phone asks for.

The three-lane change (0.133.0) has sandbox checks on 2026-11-16:
402 × 874 with the idle lane, lane toggle hold and view switch hold
(closed-window row and **Restart older omp**); 760 × 900; and 874 × 402.
The physical iPhone and a real closed window's turn ending remain unchecked.

## Earlier checks

The versioned notes below record checks at the time of each release.
They do not prove the current build. The current lanes and controls are
the three-lane behavior above; CHANGELOG.md keeps the former layouts.

On 2026-10-30 the user's iPhone showed the 0.14.0 roster, and on 2026-10-31 the
keyboard opened for the reply field. Not proven: touch on every control, the
landscape layout on the iPhone itself, and the 0.16.3 keyboard layout on the
iPhone (the window getting shorter as the keyboard opens). The phone layouts were checked as
the desktop renderer at 390 × 844, with the keyboard as 390 × 464, and on its
side at 874 × 402, 667 × 375 and 956 × 440 (and at 1101, 1100, 641, 640, 521
and 520 px in wave 0), with fixture clicks. In 0.16 a tap, a double tap and a
drag in a card's text box were played as touch events in the sandbox (`tern
ctl touch`), not on the iPhone; in 0.24.2 so were a tap on an open card's
header (it closes), a double tap there (it jumps, and the card stays open) and
a tap on its text (it jumps).

0.31.0, the carousel (Tern 0.9.10 sandbox, `SIMUL_FIXTURE=1`, desktop
renderer at 390 × 844, taps as `tern ctl touch` events, positions read from
`ctl tree`): in the needs-you lane (busy6, six cards) every step forward and
back, one tap at a time, quick taps 0.12 to 0.25 s apart (three and five at a
time) and taps past either end kept the open card at 67 px from the lane's top
and 491 px high (the lane's 625 px less 2 × 67), the card before it as a 59 px
header from 0 to 59 and the next card's header from 566 to 625; a tap past an
end changed nothing and sent nothing. The same held in the idle lane (38 px,
12 rows), the working lane (a loop pair's head joins its open tail as a 67 px
header) and on a dialog card (its options and context line inside the card);
the projects view's open card keeps its own height. The card
stayed in place for four minutes while the fixture re-sorted the lane (Tern
keeps the scroll anchored), after a dismissal of the card before it or of
the open card itself (the next one took its place), after three plugin
reloads (a reload draws the lanes anew, scrolled to the top), after a switch
to the projects view and back, and after a lane tab. A quick second tap on
the next card's header stepped to it; one on a quick reply that slid under
the finger sent nothing and jumped. In those sandboxes Tern did not always
call the block's `resize` hook when the window was resized (a window behind
others); when it did, the open card came back to its place after the
keyboard (390 × 464), on its side (874 × 402) and at Mac sizes, and leaving
the reply field (esc, or a tap on its card) places the card too. Not yet checked
on the iPhone. The CSS uses plain lengths. Before 0.31.0 an open card had only
a cap, so a short card sat at
the top with whole cards under it and a card near the end of the lane
could not reach its place; a quick tap on the next header counted as the
second tap of a double tap and jumped; and each tap sent two reveals (the
card, then its lane's tab), of which Tern applies only the later one when
both arrive together.

0.32.0 (the same sandbox, four test agents with a scripted harness): the
lane's first open card starts at the lane's top edge with the next card's
header above the fade, in the needs-you (busy6: top 0, 507 px of a 574 px
lane), working and idle lanes (idle: top 0, 536 px), and in a lane of one
card; stepping through every card and back, one tap at a time and in quick
taps, kept that place with no message sent. The open dialog card holds the
message, the question and the options in one scroller (`.ar-card-scroll`,
the only scroller inside the card): a wheel or a finger drag of 400 to
600 px inside it scrolled the options into view while the card stayed at
67 px; an option answered (`question 2 of 2` followed), and the own-answer
field and an option's note field took the focus. On the Mac the scroller is
at most 440 px; at 874 × 402 and 390 × 464 it is the window's height less
300 px (102 and 164 px). The search: a simulated tap on the icon focused the
field (also after a close), typing filtered the lanes and projects and the
pill counts (`ledger`: 1, 0, 1, 1 in baseline), backspace to empty kept the
field open, esc and × cleared it, ⏎ kept the filter with the icon lit, `/`
opened it, a reply draft survived a switch to search and back, and the icon
sat where C1 puts it at 390 × 844, 1280 × 860, 760 × 900, 874 × 402 and
390 × 464. Not proven: the iPhone's own keyboard and scrolling. That release
cleared the query on reload; 0.70.2 keeps it.

0.35.0, `not drawn` (Tern 0.9.10 sandbox, 2026-11-04): with a real omp
18.16.0 whose surface the test closed (see [Limits](../reference/limits.md)), the roster
marked it `not drawn` in the needs-you lane 34 s after the close, its card's
restart sheet named it, and the restart ran omp again in the same pane on
the same session, drawn (its composer and transcript back) and out of the
queue; quitting omp and closing its pane marked nothing. Three test agents
then ran the `undrawn` fixture: on the Mac (1280 × 860, light, 760 × 900) the
cards read `◌ not drawn`, the open card's note and 85 × 28 px **restart** sat
inside the card with no reply field or quick replies, the dock said `r restart
it`, `r` and the button opened the sheet (`it is working: its turn stops` for
TOUCH only), and a confirmed restart moved TOUCH to idle and kept SHIP's
finished turn (`done`, its reply field back); on the phone (390 × 844) the
button was 40 px high and clear of the fade, finger taps restarted TOUCH, and
the carousel kept every open card at 220 px, 440 px high; in the projects
view the lines read `not drawn` and a line opened in place had the restart;
a dismissed TOUCH went to working with `restart it (Tern stopped drawing it)`
in its menu; `r` on another card opened the older omp review; the baseline
and busy6 scenarios showed no `not drawn`. On a phone on its side an open
card is taller than the 200 px lane, as other open cards are, and the lane
scrolls to its button. Not proven: the user's Tern and the iPhone.

0.36.0, closed-window agents (Tern 0.9.10 sandbox, 2026-11-04):
a real omp 18.16.0 kept running after its window closed.
**Bring here** closed its pane there and resumed the same session in a new
tab here; **Close** ended another such omp and its pane.
Relaunching Tern reopened both windows with their agents.
Fixture checks covered the confirmation sheets, row taps and search at
Mac, narrow, phone and landscape sizes. The lane placement and counts from
that release no longer apply.
0.133.0 puts these rows in their activity lanes with `all_windows` on or
while a search finds them; otherwise a needs-you note offers that search.
Not proven in the earlier run: the user's Tern and the physical iPhone.

0.37.0, pasted images, the taller reply card and one accented card (Tern
0.9.11 sandbox, `SIMUL_FIXTURE=1`, 2026-11-04): `⌘V` with a PNG on
the sandbox's clipboard (`ctl clipboard flavor public.png`) put
`@/tmp/simul/…png` in an idle card's reply field, the file held the
PNG, and a 64 px thumbnail with its × showed under the field; the same
worked in the new-agent prompt (1280 × 860) and the former project input
(replaced by the common composer in 0.61.0). A copied file (`ctl clipboard file`) became a mention of its own path,
a text paste stayed text, a paste with no image said `the clipboard holds no
image`, and the × took only its own mention out and kept the field active.
At 390 × 844 a tap on the reply field put the card's header at the lane's
top edge, the card ended where the next card's header showed alone (idle:
the next row), and the start-an-agent field went; at 390 × 464 the card kept
that height, its text box went down to one line, and the field and send
stayed in view (the card's header scrolled out of it there).
On the Mac (1280 × 860) the tap moved nothing when the card fitted. Two
accented cards: with LEDGER open, folding its project card in the projects
view and going back left SHIP selected and LEDGER open in the needs-you lane
(0.36.0); now the open card takes its lane's cursor, and only LEDGER is
accented. Not proven: the iPhone (a paste there, Universal Clipboard, the
keyboard's own height), and the other way to the same state (a card opened
in the projects view whose lane's cursor moves on), read from the code.

0.40.0, several windows (Tern 0.9.10 sandbox, 2026-11-04). With the real
plugin and two real windows (the second window is the app binary on the same
sandbox daemon, `--control control2.sock`; window 2 ran a real haiku omp, the
roster block was in window 1): the setting off showed no agent in window 1's
roster and left the note for window 2; on, window 2's omp showed within
8 s in window 1's idle lane with `w2`. From window 1's roster: a reply
(`Reply with the word GAMMA only.`) reached the omp (it answered `GAMMA`), the
card moved to needs-you with the answer in full and `sent`; the check
dismissed it (the ack came under `roster_ack_v2:7:2`); a long essay prompt put
it to work, and the stop icon with its sheet ended the turn (`working` false 6 s
later); Enter jumped (window 2 had a second tab open, and its active tab moved
from the shell to the omp's); `X` with its sheet closed the omp's pane in
window 2. A local omp in window 1 listed beside a remote one, tagged only the
remote. The setting off again removed both `roster_winlist_v2` keys and
brought the note back. Closing window 2 left its omp running.
The old lane placement and counts from this check no longer apply:
0.133.0 keeps closed-window agents in their activity lanes with the setting
on, or offers a search in the closed-window note with it off.
A sandbox run found that a send or answer made by `Reply.action` carried
no window; the fix adds the window when the record joins the outbox.
The `windows` fixture covers the merged queue and counts.
The fixture has no second window, so a reply to a fixture agent of window 2
failed 15.9 s after the send with `not sent: window 2 does not answer`, a
dismiss showed `not done: window 2 does not answer` in the dock at 16.2 s, and
a jump toasted `Stub agent`. The status line kept this window's own counts
(`2 needs you · 3 working · 12 idle` while the roster counted 4, 4 and 13).
Not proven: the user's Tern and the iPhone, a roster in a window
other than the first, two rosters at once, an agent listed by two windows, and
more than two windows. Once, a plugin sync made window 2's window half fail
its load budget (`load exceeded 500 ms`), which paused it for five seconds
and left it unloaded until the next sync; the second sync loaded both.

0.37.4, the other-window note (Tern 0.9.10 sandbox, `SIMUL_FIXTURE=1`,
2026-11-04): in `otherwindow` (window 2 with one agent that needs you and the
bar, window 3 with one idle agent) the note at 1280 × 860 read `window 2: 1
needs you · open the roster there` and `the bar follows window 2`, and had no
line for window 3; in `baseline` there was no note. The user's own daemon
(2026-11-04): windows 2 and 3 each held one idle omp, each window half wrote
a summary with `needs 0` every few seconds (`roster_win_v2:<key>` in
`kv.json`), and only the main window had a roster block, so before 0.37.4 the
note said `nothing needs you` for both for as long as they were open.

The earlier layout checks (0.38.0 and 0.39.2, Tern 0.9.11 sandbox,
2026-11-04) cover layouts that 0.133.0 replaces.
The current layout has three columns above 1100 px, needs you above working
beside idle at 641–1100 px, and one lane at a time at 640 px or less.
On 2026-11-16 the sandbox checks cover 1280 × 860, 760 × 900,
402 × 874 and 874 × 402. They do not prove the physical iPhone.

0.39.0, project layer chips (sandbox, 2026-11-04): git facts in the header
and a rumen line below it follow the layout the user picked from four
prototypes. The default branch and empty rumen line stay out, P0 comes
first, changes warn when no agent works in the project, and narrow headers
cut the branch with an ellipsis first. The repos card shows recent repos
without a card, with older repos behind `N more`. The plus now opens the
common composer (0.61.0). The reader never fetches and shows no behind count.
On the user's Mac, reading 22 repos plus rumen took about 5.5 s; git for two
folders took 0.13 s. Not proven: touch and text entry on a real iPhone.

0.41.0, the forge chip (sandbox, 2026-11-04): with the fixture's sources
(`SIMUL_FIXTURE_HAVE`, default `rumen,forge`) the bar showed git,
rumen, forge and repos, and each card's line read `P0 1 P1 4 23 open` then
`2 PRs 3 issues`; kiln-tools, with no rumen project, showed `1 PR 2 issues`
alone. With `SIMUL_FIXTURE_HAVE=forge` the rumen chip was gone and the
lines held PRs and issues only, at 1280 × 860 light and at 390 × 844.
`SIMUL_LAYERS=real` took the chips from `layers.sh have` on the user's
Mac. `tools/layers.sh 0 0 1 0` on real folders read GitHub through `gh`,
forge-app and a private site through the Forgejo token, and orbit-maps (no origin)
through rumen; with the token file moved away, forge-app fell back to rumen with
the same counts. Not proven: the counts on a real card in the user's Tern.

0.43.0, the git block (Tern 0.9.11 sandbox, `SIMUL_FIXTURE=1`,
`SIMUL_LAYERS=real`, 2026-11-04): a tap on the raycast-tabmux line of
the repos card opened Tern's git block for it as a new tab, focused; with the
roster's tab shown again, the same tap brought that block forward and opened
no second tab. A tap on the first repo line's git facts opened rumen's. The
open working card's corner held the branch icon, stop and ×; `g` on it
recorded the fixture's git call beside its pane (9003). A throwaway plugin
(same day) proved `cx.git:open(path, { how = "beside" })` returns the new
pane. Not proven: a real agent's block beside its real pane, and the phone.

0.49.0, glide (Tern 0.9.12 fixture sandbox, 2026-11-05): frame captures
showed the open card leaving needs you for working and returning from
working to needs you. A quick reply also started the fixture agent working
and triggered glide through the normal send path.
Checked at 1280 × 860 in dark and light, 760 × 900,
390 × 844 and 874 × 402. The last needs-you card kept its lane wide until
its exit ended, then the all-clear panel took its place. Dismiss used only
its existing exit; a closed card and the projects view added no glide.
The reduced-motion rules also ran with their media condition forced on in
the sandbox copy: the outgoing card stayed still and the successor appeared
without a transform. This checks the rules, not the OS preference signal.
Not checked on an iPhone or against a real agent. The prototype controls,
variant setting, linger and follow do not ship.

0.170.0, the lane move on Tern's layout transitions (Tern 0.9.27 fixture
sandboxes, 2026-11-18): the user judged three designs in one window with the
prototype bar (0: no glide, A: 400 ms, B: 220 ms) at its device presets
and saw no regressions ("although I may have missed some"); he chose B.
Sampled every 0.15 s around a quick reply, `ctl tree` showed the lanes
container without `sf-transition` while the card folded out, and with it
in the render that moved its agent to working. During a `j` step,
`ctl stats` (the same gate on the 400 ms build) listed only the roll's
cards (`cs-roll` classes) and their meters as animating.
`tools/layout-diff.sh` against 0.167.0 (the branch's base then): no node moved or changed size on
its 70 screens. Not checked on an iPhone or against a real agent; a shot
cannot show motion.

0.48.1, subagents of every kind (Tern 0.9.11 sandbox, 2026-11-05): a real
omp 18.16 (haiku) ran `/tan run bash \`sleep 45\` then reply ok`; its idle
card listed `tan bcac` tagged `background`, running with `sleep 45`, and
dropped it once the tan agent's turn ended. The user's session folders showed
the same `<name>.jsonl`/`<name>.md` pair for agents an eval cell started
(22 of 400 recent subagent files had no `task` call naming them) and
`<parent>/<parent>.<child>.jsonl` for nested ones; those two kinds were
checked with tests on the folder listing, not live.

0.48.0, working cards (Tern 0.9.11 sandbox, 2026-11-05): with a real omp
18.16 (haiku) told to say a sentence, run `ls /no/such/dir`, write a
two-phase to-do list and `sleep 40`, the open card showed its sentence under
`now`, the phase at work with its two to-dos and the later phase as one
line, and the tool calls newest first with `ls /no/such/dir` red and
`failed`; the `status?` chip put the steer in omp's queue (its row pinned
over the field, `next step`). Told to run a `task` subagent `Napper`, the
card listed it running with its last tool (`sleep 60`). With the fixture
at 390 x 844 and 1280 x 860 the chips and the field sat at the card's
bottom, a tap on a failed line showed the whole command, and a steer chip
edited in the settings sheet was stored as `steers`. The cause of the empty
body on the user's iPhone (to-dos and tool calls missing on an open working
card) was read from tern.log: the first read of a long transcript took more
than a hook's 50 ms ("await exceeded 50 ms"), Tern killed the callback and
the memory stayed empty; the host now folds a read in slices of 20 ms. Not
checked: the iPhone, and a subagent's done row (the test turn ended as its
subagent did, and a finished turn shows no subagents).

0.47.2, the line before a tapped card (Tern 0.9.11 sandbox,
`SIMUL_FIXTURE=1`, 2026-11-05): at 390 x 844 a tap on atlas-docs'
second line put the header at the view's top, its first line under it and
the open card after that. Not checked: the iPhone.

0.47.1, the sticky project header (Tern 0.9.11 sandbox,
`SIMUL_FIXTURE=1`, 2026-11-05): at 390 x 844 a tap on the second line
of a project scrolled its open card to 44 px under the view's top with the
header stuck above it; a tap on a project's plus focused the field (the
closed editor, not the header's plus, is under the finger) and put it right
under the header; at 874 x 402 the card landed under its header, and the
next column's header stuck too; the band was opaque in the dark and the
light theme. Not checked: the iPhone, and a plus tapped on a header stuck
low in a long card (it opens the line without the keyboard).

0.47.0, motion (Tern 0.9.11 sandbox, 2026-11-04). Frames 0.1-0.25 s apart,
with `ctl tree` rects: at 390 x 844 with the fixture, a quick reply's chip
pulsed for 1.75 s and flashed at `sent` with no line and no arrow; a
dismissed card moved 26 -> 52 px right and faded, took no room at 0.27 s
and the card below moved up once (2 px more as the list moved it on), and
the idle count popped 12 -> 13 in the accent colour; a pasted path's tile
grew from 113 x 61 to 122 x 66. With a real haiku omp at 1280 x 860, a
steer's pinned row and a `/btw` box came in 7-8 px low and settled,
`answering…` carried its breathing class, and the finished story's card
came into the needs-you lane marked arrived; a probe that marked a card
arrived on a view switch showed its accent border and tint for the run and
gone after it. Probes on the way: height, max-height and box-shadow do not
animate in Tern's engine (they step or do not draw). Not proven: the
iPhone.

0.45.2, the git block hidden on the phone (Tern 0.9.11 sandbox,
`SIMUL_FIXTURE=1`, `SIMUL_LAYERS=real`, 2026-11-04): at 390 × 844
an open needs-you card's corner held only its check, and `ctl touch` taps on a
repo line's name and on its git facts opened no tab, while a tap on its plus
opened the former project input (replaced in 0.61.0). At 1280 × 860 the same touch on a repo line
opened its git block as a tab, and an open working card showed the branch
icon, stop and ×.

0.27.0 (Tern 0.9.9 sandbox, `SIMUL_FIXTURE=1`, desktop renderer): a
right-click (`ctl click SEL right`) opens each menu, and the menu's entries
are `.pop button.mi` in the DOM. Proven by clicking an entry: copy the last
message put the whole message on the clipboard and the dock said `message
copied`; copy the resume command on a past line put
`cd -- /work/ledger-app && omp --resume <file>` on it; dismiss all that need
you on a project card (fixture patched for the run so two needs-you agents
shared a project) moved both agents out of the needs-you lane; open a terminal
here, with the window half's fixture verb pointed at a real folder for the run
(the fixture's folders do not exist), opened a new active tab whose focused
pane had that folder as its cwd, so the focus moves to it. Not proven: the
real (not fixture) `terminal` verb with the fixture's own folders, `message
copied (shortened)` (read from the code, not run), a right-click or a switch
tap on the iPhone (it follows the Mac's Tern, which runs the block; touch was
not played), the menu in Tern's light theme, and a refused settings write
(when `make_action` refuses, the switch Tern flipped stays flipped until the
next change of the setting: no case was seen). A right-click on the unknown
project's header opened only Tern's own pane menu.

0.28.0 (Tern 0.9.9 sandbox, real haiku omps, not the fixture):
an omp parked by window "" and shown as a row in a second window's roster
(`--control control2.sock`) got the same three refusals as the user's live panes
(`move`, `unpark`, `arrange`) on `b`, and the notice `not done: out of reach ·
X closes it` fit the dock at 1280 px. `X`, then the sheet's close agent,
closed it there (the first `tern close` try failed in window 2's sessions,
the `--window ""` try worked): `tern ls` lost the pane, omp's process ended,
kv `parked` became empty and the row left the lane. A second omp parked in
window "" closed from its own roster through the row's right-click menu, on
the first try. Not run: a `tern close` that fails (its toast), and the phone.
`tools/shots.sh` never confirms a real restart or send.

0.29.0 (Tern 0.9.9, omp 18.15.0): notes on a dialog's options. In a sandbox
roster with a real haiku omp in a background tab, the pencil on Coffee, the
note typed in the card and a tap on Coffee gave omp's result `selectedOptions:
["Coffee"], note: "with oat milk", noteOption: "Coffee"`; on a multi-select
question, Cheese checked, the pencil on Olives (which checked it on the card)
and **submit** gave `["Cheese", "Olives"]` with the note on Olives. A tap that
landed on another option dropped the note, as omp does. The fixture's dock
follows the same steps for the shots (`dialog-note`). Not run: the phone.
