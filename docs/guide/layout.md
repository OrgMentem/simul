# Layout on each screen size

(CSS `@media` for the window; 0.101.2): the widths below are
the window's. A roster beside another pane also takes the 1100 px and 900
px layouts when its pane is that narrow, so in a 1728 px window split with
a shell (835 px each) it shows the two stacks: the roster puts its pane's
width classes on its roots (`pw-1100`, `pw-900`; `lib/contracts.luau`
`pane_class`), and a generated copy of each 1100 and 900 px `@media` block
follows it under those classes (`tools/pane_css.py`). The phone's layouts
(640 px, 520 px, 500 px high) follow the window alone, at once:
- 1280 px and up: a column per lane; the needs you lane is 1.5 times wider
  (3 : 2 : 2 : 2), except when all clear. The *stack idle above fleet* setting
  (0.38.0, on by default since 0.39.2; user, 2026-11-04: "the option to
  double-stack idle and fleet in a single column") puts idle above fleet in
  one column as wide as working. Wherever idle sits above fleet, fleet is
  as tall as its content, at most half the column, and idle takes the rest.
- 1101 to 1279 px: with all four lanes shown, idle sits above fleet in one
  column, as with the setting; four columns there left each narrow lane
  under 270 px (titles in three lines, the context card one word a line).
  With a lane gone, the other three keep a column each.
  While a card stays open, desktop columns retain lanes that become empty.
  Moving between cards keeps this hold. Dismissing or snoozing a card and
  closing an agent release it, even when another card opens. Folding the
  open card, leaving agents, changing the stack setting, resizing, or
  applying a filter also releases it.
  Counts and arrivals still update, and a card that arrives in an all-clear
  needs you lane widens it; the hold has no inactivity timer.
  At 160 terminal columns or more (about 1300 px at the default font),
  the empty working lane stays even with no card open. Narrow and short
  layouts retain their existing empty-lane behavior.
- 641 to 1100 px: two stacks, needs you above working and idle above fleet,
  each lane scrolling on its own. A gone lane leaves its stack to the other
  lane, and a stack with both gone leaves the window to the other one. A
  stack that holds only the all-clear panel stays 220 px wide. With only
  two lanes shown, each is a column of equal width.
- 640 px or less: one lane at a time, chosen with the one row's lane toggle
  at the roster's foot, which takes the header's place (see [Phone](phone.md)).
- 520 px or less (the phone): see [Phone](phone.md). The project cards go
  from three columns (each card in the shortest) to two at 1100 px and to
  one at 640 px, back in their own order.
- 500 px high or less (a phone on its side, or any short window) and wider
  than 520 px: one lane at a time, chosen with the one row's lane toggle,
  in two columns; see [Phone](phone.md). At 520 px or less the phone layout
  stays, as for a portrait iPhone with its keyboard up.

The page never scrolls; each lane body is its lane's vertical scroller, and
an open card's text box scrolls inside it. Tern shows a scrollbar only
while the pointer is over its box, so a lane whose cards go on below fades
them out at its bottom edge, and the thumb is drawn in a text colour that
reads on a lane and on a card. In the agents view the open card always
sits 67 px below the lane's top (38 px in the idle lane), under the header
of the card before it, or at the very top for the lane's first card (the
carousel, see **Motion** above); the cursor and `⇥` scroll their target
into view.
