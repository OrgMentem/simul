# Motion, the carousel and the rail

**Motion** (0.47.0; user, after a list of moments that changed with no
motion: "all of them"). Each plays once as its node appears, and only for
what changed a moment ago, so a reload plays nothing; reduced motion plays
none:

| Moment | What moves |
| --- | --- |
| a card comes into the needs-you lane (from one list to the next) | in the agents view (0.99.0, see Changes in 0.99.0 in CHANGELOG.md): its header takes a sheen and its class's badge in the tone of its reason, its pip grows and rings, and a banner on the next card's header opens it for 6 s; in the projects view it slides in, with an accent border and tint for 1.8 s |
| the open card changes lane (0.50.0, glide) | it leaves toward its new lane over 320 ms, then the next card opens in its old place; the destination card enters from the facing side |
| the open card steps to another card of its lane (0.73.0, the rail) | the lane travels in 220 ms (`cubic-bezier(0.2, 0.8, 0.2, 1)`): each card that moved starts where it was, as many places away as it moved (a jump of several cards too), and the lane's `2 of 6` ticks in over 240 ms; a step within 600 ms of the one before travels faster, 150 ms, then 100 ms (0.73.8); no travel or tick under reduced motion |
| the open card steps to another line of its project card (0.52.0) | the lines roll in 220 ms, quick steps in 150 and 100 ms as in the lane: each line whose distance changed grows, shrinks and moves from where it was |
| a lane's count goes up | the number pops in the accent colour |
| a card is dismissed (mark as done, `d`, a project's dismiss-all) | it slides right and fades, then folds; the dismiss goes once it takes no room (270 ms), so the cards below move up once |
| omp takes a steer or follow-up | its pinned row drops in over the field |
| a side question is asked | its box grows in, and Tern's spinner stands where `answering…` was |
| an image is pasted | its tile scales in |

Tern's engine animates only transform and opacity smoothly (probed
2026-11-04, 0.9.11): height and colours step, and a card draws no
box-shadow, so a fold is a step at the end and a highlight holds, then
goes.

**Glide** (0.50.0; the user chose it from the lane-move prototype). The open
card keeps its exact rendered content while it leaves, including Markdown
and its reply field. Its destination starts entering after 140 ms and keeps
an accent border for 1.1 s. The selection stays in the old lane while it
has cards. When the open card was its lane's last, the selection goes with
it (0.53.1; user, 2026-11-05: "prompting the last agent in the needs you
lane should probably follow the agent's focus to the working lane"): the
card opens in its new lane while its copy leaves the old one, and that
lane (on a phone, its tab) becomes the cursor lane. A dismissed card does
not take the selection along. On a phone,
or in a short landscape window, the card shrinks toward the destination
tab and the tab lights up. An empty source lane keeps its space until the
exit ends. Each lane clips its cards, so the motion has an exit and an
entrance rather than a card drawn across the gap between columns.

Glide applies only to the open card in the agents view. Dismiss keeps its
own exit; closed cards and the projects view keep their existing behavior.
A return to the old lane, a disappearing card, a filter that hides it or
a changed selection cancels the pending motion. Reduced motion keeps the outgoing
card still for the short handoff, then shows its successor without animation.
The state belongs to one roster and does not survive a reload.
Fixture stills: [before the reply](../assets/screenshots/glide-before.png) and
[after the move](../assets/screenshots/glide-after.png).

**The carousel** (0.52.0; the user chose it from the radar-trio prototype:
"i think F as default, and G as a toggle"). In the agents view, at every
size, the open card fills its lane between the header of the card before
it and the header of the card after it (at least 320 px, an idle card
226 px; a lane too short for that lets the next header go below the fold).
Every other card of its lane shows its header alone, shrunk by its
distance from the open card (scale 0.955, 0.91, 0.87, from one card away
to three or more) at 85 % opacity whatever the distance (0.105.0) and
nudged toward it
(idle rows less, so no scaled row reaches its neighbour). The lane header
says where the open card is, `2 of 6` (the phone's tab `needs you 2/6`).
A step with `j`/`k`, the arrows or a tap rolls the stack (above). Glide
still moves the open card when its agent changes lanes; the cards around
its place keep their distances while it leaves.
- *Two stacks* (641-1100 px wide): each lane is too short for the fill
  (at 760 × 900 the open card's text was cut), so every card keeps its own
  height and contents; only the zoom, the fade and the roll play.
- *A crew* takes one place in the carousel, regardless of its member count.
  Its tabs switch the body without moving the card.
- *An open idle card in the working lane* shows its last message.
- *A list update* that adds, drops or reorders cards above the open card
  brings the open card back under the header of the card before it: Tern
  keeps a scrolled lane anchored, but not one at its top. Every reveal of
  the open card in the agents view aligns it there ("start").
- *A wheel or a swipe* scrolls the lane, which snaps to its cards
  (`scroll-snap-type: y proximity`; off while a reply is typed): a small
  one springs back, a longer one rests on a card's header. It does not
  step the open card: Tern sends a block no scroll event.
- *The projects view:* in the project card that holds the open card, its
  other agent lines and its past session lines shrink and fade by their
  distance from it (nudged 1, 3, 6 px), and a step between its lines rolls
  them. Other project cards do not change.
- *The quiet carousel* (a setting, off by default): while a card is open,
  every card of the other lanes shows its header alone (where the fill
  holds), shrunk and faded as a card next to the open one, and the fleet
  lane's notices fade too.

Fixture stills: [the carousel](../assets/screenshots/carousel-wide.png),
[quiet](../assets/screenshots/carousel-quiet.png), and [the projects view](../assets/screenshots/projects-carousel.png).

**The rail and the palette** (0.73.0; user, of the carousel prototype's
design C: "i like rail"). The neighbours of the open card are slim, 36 px
headers (59 px before), so the open card gains 46 px; on the phone they are
50 px, an easier tap (0.85.0, see [Phone](phone.md)). The lane with the
open card has a **rail** in its gutter: one pip per card, in lane order, as
in the prototype's design C: each card has an equal slot (at most 56 px)
with a slim bar in the card's palette tone, so the slots make a segmented
line, centred; the open card's bar is wider and in the accent colour. A tap
on a pip opens that card, as many places away as it is (each pip is its
whole slot, so a tap between two bars lands on one). The rail is a map of
the lane: a pip does not
line up with its card (the carousel shows only the headers next to the open
card). When the pips do not fit, they start at the rail's top and the last
ones are cut off. The lane's own scrollbar hides while the rail shows (a
wheel still scrolls). On the phone the rail runs down the roster's right
edge, in a 10 px margin of the lane, and the cards run edge to edge, the
open one too: from the roster's left edge to the rail, or across the
roster in a lane without a rail (0.73.12: width comes before equal margins
there; Tern keeps 10 px round the roster). The keyboard does not move
those edges. On its side the rail stands in the lanes' 8 px padding at the
roster's edge, and the open card's margins are equal; a window of 521 to
640 px keeps a 22 px gutter.
On the phone and on its side a pip takes taps 22 px wide, 12 px of it over
the cards' right edge (0.73.11); the open card's close button keeps its
left 24 px. The bar stands 3 px in from the roster's edge (0.73.14): a tap
past the edge lands in Tern's margin round the roster, where the phone
raises its keyboard and the roster hears nothing.
A card you have not seen since it began to wait (needs-you lane) is drawn at
full strength, the others dimmed.
A crew is one card (its root's pip, in the tone of the member its header
shows); its members have no pips: the crew card's lamps show their lanes.
After a step the open card is placed again once the roll ends (Tern's first
reveal ended up to eight cards off in the sandbox).

The **Palette** setting picks the colours of the rail, the card's reason
pill and the projects view's icon, one function (`lib/palette.luau`). The
icons are Tern's (0.98.0), named here:

| Reason | signal (default) | multicolour | mono |
| --- | --- | --- | --- |
| failed `x-circle`, not drawn `eye-off`, blocked `slash-circle` | stuck (failure tone) | stuck | stuck |
| dialog `diamond`, waiting `hand` | your answer (needs-you tone) | now (needs-you tone) | muted |
| asks `help`, offers `arrow-right` (phrase rules) | your answer | ask (violet, `--ansi5`) | muted |
| classified: decide `flow`, tell `message`, sign in `key-round` | your answer | ask | muted |
| classified: do `play` | muted | do (blue, `--ansi4`) | muted |
| classified: wait `timer` | muted | muted | muted |
| done `check` | muted | done (green) | muted |
| awaits `clock`, unsure `help`, finished (a dot), not started `warn`, unanswered `help` | muted | muted | muted |

Every palette draws the rail as bars (0.73.2); the icons are on the card's
pill and in the projects view.
Mono tells seen from unseen by brightness alone. A classified turn's pill
says its main request's group (`decide`, `tell`, `Sign in`, `do`, `wait`)
with a quiet `+N` when it has N more requests; the need sentence is the
main request's copied quote and the open card lists the other requests under
it (group word and quote). Reasons from the phrase rules keep their labels.
A reminder (an `asks` whose quote points back to an earlier message, such as
"the decisions in my last message still need your answer") stays a request,
and its open card lists what it points to after the message: `asked earlier
· 25m ago` and the requests of the agent's turn before (0.74.0).
Fixture scenario `palette` has every tone in one roster; its MAILROOM card
has three requests of different groups; scenario `reminder` has a reminder
card and the working card it forwarded a message to.
Fixture stills: the rail in
[signal](../assets/screenshots/rail-signal-wide-dark.png) ([light](../assets/screenshots/rail-signal-wide-light.png),
[phone](../assets/screenshots/rail-signal-phone-dark.png), [side](../assets/screenshots/rail-signal-side-dark.png),
[narrow](../assets/screenshots/rail-signal-narrow-dark.png)),
[multicolour](../assets/screenshots/rail-multicolour-wide-dark.png)
([light](../assets/screenshots/rail-multicolour-wide-light.png)) and
[mono](../assets/screenshots/rail-mono-wide-dark.png) ([light](../assets/screenshots/rail-mono-wide-light.png)),
[the Palette row](../assets/screenshots/settings-palette.png) and the default roster with the
rail ([agents-rail](../assets/screenshots/agents-rail.png)); `tools/shots.sh rail` takes the
palette set (`docs/assets/screenshots/rail-<palette>-<size>-<theme>.png`) and travel frames.
