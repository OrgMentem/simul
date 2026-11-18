# Layout on each screen size

(CSS `@media` for the window; 0.101.2): the widths below are
the window's. A roster beside another pane also takes the 1100 px and 900
px layouts when its pane is that narrow, so in a 1728 px window split with
a shell (835 px each) it shows the two stacks: the roster puts its pane's
width classes on its roots (`pw-1100`, `pw-900`; `lib/contracts.luau`
`pane_class`), and a generated copy of each 1100 and 900 px `@media` block
follows it under those classes (`tools/pane_css.py`). The classes follow
the Mac's pane (0.170.1): Tern gives the pane the size of the client that
holds it, and one view serves the Mac and the iPhone, so while the iPhone
holds the pane the roster keeps the last size that is not a phone's (under
65 columns or 25 rows, the Return key's guess). The phone's layouts
(640 px, 520 px, 500 px high) follow the window alone, at once:
- Above 1100 px: three columns, needs you, working and idle.
  Needs you is 1.5 times wider (3 : 2 : 2), except when all clear.
  While a card stays open, desktop columns retain lanes that become empty.
  Moving between cards keeps this hold. Dismissing or snoozing a card and
  closing an agent release it, even when another card opens.
  Folding the open card, leaving agents, resizing or applying a filter also
  releases it. Counts and arrivals still update.
  A card that arrives in an all-clear needs you lane widens it.
  The hold has no inactivity timer.
  At 160 terminal columns or more (about 1300 px at the default font),
  the empty working lane stays even with no card open.
  Narrow and short layouts keep their existing empty-lane behavior.
- 641 to 1100 px: two stacks, needs you above working, beside idle.
  Each lane scrolls on its own. An empty lane gives its room to the others.
  A stack that holds only the all-clear panel stays 220 px wide.
  With only two lanes shown, each is a column of equal width.
- 640 px or less: one lane at a time, chosen with the one row's lane toggle
  at the roster's foot, which takes the header's place (see [Phone](phone.md)).
- 520 px or less (the phone): see [Phone](phone.md). The project cards go
  from three columns (each card in the shortest) to two at 1100 px and to
  one at 640 px, back in their own order.
- 500 px high or less (a phone on its side, or any short window) and wider
  than 520 px: one lane at a time, chosen with the one row's lane toggle,
  in two columns. The open card fills the lane and scrolls inside itself.
  Its reply stays at the card's bottom while its header and shortcuts scroll.
  At 520 px or less the phone layout stays, as with its keyboard up.

The page never scrolls; each lane body is its lane's vertical scroller, and
an open card's text box scrolls inside it. Tern shows a scrollbar only
while the pointer is over its box, so a lane whose cards go on below fades
them out at its bottom edge, and the thumb is drawn in a text colour that
reads on a lane and on a card. In the agents view the open card always
sits 67 px below the lane's top (38 px in the idle lane), under the header
of the card before it, or at the very top for the lane's first card (the
carousel, see **Motion** above); the cursor and `⇥` scroll their target
into view.
