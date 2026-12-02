#!/usr/bin/env python3
"""Writes carousel.css, the carousel's styles (lib/carousel.luau).

    python3 tools/carousel-css.py          # write carousel.css
    python3 tools/carousel-css.py --check  # exit 1 when carousel.css is not what this writes

Edit this file, not carousel.css. Two parts are written more than once, and the
copies must stay the same:

- The layout (the open card fills its lane, the other cards are their headers):
  wider than 1100 px and at 640 px or narrower, not in the two stacks between.
  Tern's @media takes `max-width` alone (`min-width`, query lists, `not` and
  ranges are parse errors in its log), so LAYOUT is written at the top level,
  UNDO in @media (max-width: 1100px), LAYOUT again in @media (max-width: 640px),
  and SHORT (lane fill with a scrolling card on its side) in
  @media (max-height: 500px), reset at portrait keyboard width.
- The roll: one keyframe per place a line came from, holding only `from`, so it
  ends at the line's own static transform. A keyframe per pair of places would
  pass Tern's limit: a plugin whose styles total more than 256 KiB does not
  load at all (tests/styles.test.sh checks the total).
"""
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "styles" / "carousel.css"
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
import pane_css  # noqa: E402
# The roster prefix with the region's weight and no surface test (base.css).
R = ".sf-region.sf-region"
# The roll's animation (ms) by speed: quick steps play faster (lib/carousel.luau
# Carousel.SPEEDS, which must match; `cs-q<n>` for speed n).
SPEEDS = [220, 150, 100]
EASE = f"{SPEEDS[0]}ms cubic-bezier(0.2, 0.8, 0.2, 1) both"
SCALE = ["1", "0.955", "0.91", "0.87"]
# Every header around the open card at 85 %, whatever its distance: only the
# size steps (0.105.0; user, 2026-11-13: "the headers themselves are darkened
# on inactive cards a little too much, so a user scrolling down ... will find
# it difficult to read the headers of cards far from the active card";
# 72/50/35 % before).
OPACITY = ["1", "0.85", "0.85", "0.85"]
PLACES = ["o0", "a1", "a2", "a3", "b1", "b2", "b3"]
MAX_SLOTS = 8  # lib/carousel.luau Carousel.MAX_SLOTS
# Each kind of stack and its nudge toward the open card by level (px). Cards of
# the needs-you and working lanes sit 8 px apart and are 36 px or taller; idle
# rows (32 px, 36 on the phone) sit 2 px apart, and a 4 px nudge drew the row
# next to the open card 1.3 px over it, so no scaled row reaches a neighbour
# with 2/5/9 (n1: 2 - 0.72 < 2; n2: 5 - 1.44 < 2 + 2 + 0.72; n3: 9 - 2.08 <
# 2 + 5 + 1.44). A project card's lines are 1/3/6.
STACKS = [
    ("card", ".ar-lane", "& .ar-card", [0, 4, 10, 18]),
    # Idle rows (one line each, 2 px apart).
    ("idle", ".ar-lane.is-idle", "& .ar-card", [0, 2, 5, 9]),
    ("line", ".ar-pbox", "& ", [0, 1, 3, 6]),
]
# One class choice per :is() keeps the specificity of the expanded selectors
# without repeating the full card path for every side and each layout.
SIDE = ".ar-card:is(.cs-above,.cs-below,.cs-quiet)"
HEAD_CARD = SIDE + ":is(.is-needs,.is-working)"
OPEN = ".ar-lane .ar-lane-body > .ar-keep-inner > .ar-card.cs-n0"
# A parked agent's row (lib/v_card.luau `parked_card`) has no open form.
IDLE_OPEN = ".ar-lane.is-idle .ar-lane-body > .ar-keep-inner > .ar-card.cs-n0:not(.is-parked)"
# `:where` keeps a card child's rule at the specificity of the phone's own open
# card rules in cards.css (0,3,0), so a side question's (`has-btw`) and a
# reply's (`is-replying`) rules there still win.
CHILD = ":where(.ar-lane-body > .ar-keep-inner) > .ar-card.cs-n0 >"
# The header slots. A neighbour is its header alone (`head` px, its band
# `band` with `pad` above and below the title row), 8 px from the next card;
# the reveal keeps `sp` px above the open card (a px under the slot: with the
# exact slot the reveal and the lane's snap ended up to eight cards off,
# sandbox 2026-11-08), and the open card takes what the lane leaves (`mid`
# between two headers, `first` and `last` at an end; `imid`/`ifirst` for an
# idle row, 36 px with 2 px gaps). The phone's headers are taller (user,
# 2026-11-11: "increase the height of the card headers by about 30-50% ...
# to increase their tap area and hide the next +1 card header showing above
# the menu bar"), and its lane has no bottom fade (below), so the lane ends
# inside the next header's own box: past its drawing (nudged 4 px up and
# shrunk) and before the drawing of the card after it. A wide lane that
# holds the open card drops its bottom padding and fade too (below), and
# `mid` and `first` take the 6 px the deck leaves under the next header (the
# card after it, scaled, starts 5 px past it): the next header ends at the
# lane's foot, whole, and the card after it starts past the foot (user,
# 2026-11-27: "the next +1 card header shows"; peek fit prototype, A).
WIDE = {"head": 36, "band": 34, "pad": 6, "sp": 43, "mid": 82, "first": 38, "last": 44, "imid": 76, "ifirst": 38}
# The phone's idle card leaves 6 px more under it than the slim row needs
# (imid 80, ifirst 42; 0.105.0), and the next row has no fade (below), so the
# row reads whole above the one row (user, 2026-11-13: "the next card header
# is slightly blurred under the navbar").
PHONE = {"head": 50, "band": 48, "pad": 13, "sp": 57, "mid": 113, "first": 56, "last": 57, "imid": 80, "ifirst": 42}


# (comment, selector, LAYOUT, UNDO, SHORT); None: the block leaves it alone.
RULES = [
    ("The lane keeps a header and its gap above the card a reveal brings to\n"
     "the top (a px under the slot; 38 px in the idle lane, a row and its gap):\n"
     "the header of the card before the open one.",
     ".ar-lane-body", "scroll-padding-top: {sp}px;", "scroll-padding-top: 0;", None),
    (None, ".ar-lane.is-idle .ar-lane-body", "scroll-padding-top: 38px;", "scroll-padding-top: 0;", None),
    ("The needs and working lane that holds the open card (`has-rail`,\n"
     "lib/v_lanes.luau) has no bottom padding or fade: the next header ends\n"
     "at its foot, whole. The idle lane always has its rail, so it keeps both.",
     ".ar-lane.has-rail:is(.is-needs, .is-working) .ar-lane-body",
     "padding-bottom: 0;\nscroll-padding-bottom: 0;\n-webkit-mask-image: none;\nmask-image: none;",
     "padding-bottom: 24px;\nscroll-padding-bottom: 24px;\n-webkit-mask-image: var(--ar-scroll-fade);\nmask-image: var(--ar-scroll-fade);",
     "padding-bottom: 0;\nscroll-padding-bottom: 0;\n-webkit-mask-image: none;\nmask-image: none;"),
    ("The open card is as tall as the lane body's content box leaves between\n"
     "the header of the card before it and the header of the card after it,\n"
     "whatever it holds (plain lengths). The lane's first card starts at the\n"
     "lane's top edge and takes that room, and the last runs to the lane's\n"
     "bottom edge the same way (user, 2026-11-06: \"give the same treatment\n"
     "to the bottom card, so it fills to the bottom\"); a lone card takes the\n"
     "whole lane. A parked agent's row has no open form.",
     f"{OPEN}:not(.is-parked)", "height: calc(100% - {mid}px);", "height: auto;", "height: auto;"),
    (None, IDLE_OPEN, "height: calc(100% - {imid}px);", "height: auto;", "height: auto;"),
    (None, f"{OPEN}.is-first:not(.is-parked)", "height: calc(100% - {first}px);", "height: auto;", "height: auto;"),
    ("Only the working lane spaces its cards with a margin (lanes.css).",
     ".ar-lane.is-working .ar-lane-body > .ar-keep-inner > .ar-card.cs-n0.is-first:not(.is-parked)",
     "margin-top: 0;", "margin-top: 8px;", "margin-top: 8px;"),
    (None, f"{IDLE_OPEN}.is-first", "height: calc(100% - {ifirst}px);", "height: auto;", "height: auto;"),
    (None, f"{OPEN}.is-last:not(.is-parked)", "height: calc(100% - {last}px);", "height: auto;", "height: auto;"),
    (None, f"{IDLE_OPEN}.is-last", "height: calc(100% - 38px);", "height: auto;", "height: auto;"),
    (None, f"{OPEN}.is-first.is-last:not(.is-parked)", "height: 100%;", "height: auto;", "height: auto;"),
    (None, f"{IDLE_OPEN}.is-first.is-last", "height: 100%;", "height: auto;", "height: auto;"),
    ("A short lane (a short window) would leave the\n"
     "open card too little room for its header, text and reply field: it\n"
     "keeps 320 px (an idle card 226 px: its row, the text box at its 64 px\n"
     "floor, the context line, two rows of quick replies and the reply field)\n"
     "and the header after it goes below the fold.",
     f"{OPEN}:not(.is-parked):not(.is-idle)", "min-height: 320px;", "min-height: 0;", "min-height: 0;"),
    (None, IDLE_OPEN, "min-height: 226px;", "min-height: 0;", "min-height: 0;"),
    ("The text box (a dialog's scroller) takes what the header, the context\n"
     "line, the answer area and the cache line leave, and scrolls.",
     f"{CHILD} *", "flex: none;", "flex: 0 1 auto;", None),
    (None, f"{CHILD} .ar-card-body",
     "flex: 1 1 auto;\nmin-height: 64px;\nmax-height: none;",
     "flex: 0 1 auto;\nmin-height: 0;\nmax-height: var(--ar-body-h);",
     "max-height: var(--ar-tall-h);"),
    (None, f"{CHILD} .ar-card-scroll",
     "flex: 1 1 auto;\nmin-height: 64px;\nmax-height: none;",
     "flex: 0 1 auto;\nmin-height: 0;\nmax-height: var(--ar-scroll-h);",
     "max-height: var(--ar-tall-h);"),
    ("The other cards of the open card's lane, and under the `quiet` setting\n"
     "every card of the other lanes: the header alone (36 px, 50 on the\n"
     "phone; with its gap, the slot above), on the header's band. The header\n"
     "takes the band and centres its row; the rest of the\n"
     "card comes after it, past the card's edge, where the card (overflow\n"
     "hidden) clips it: no `display` changes, so the two stacks can undo it.\n"
     "A one-line idle or parked row is a header already.",
     HEAD_CARD, "height: {head}px;", "height: auto;", None),
    (None, f"{R} {SIDE} > .ar-card-main:not(.is-row)",
     "flex: none;\npadding-top: 0;\npadding-bottom: 0;\nbackground: var(--ar-head);",
     "flex: 0 1 auto;\npadding-top: 9px;\npadding-bottom: 9px;\nbackground: none;", None),
    # A crew card's header row (lib/v_crew.luau) takes the band too, so an
    # arrival banner on it (arrival.css: the row's full height) fills the slot
    # as on any card. In the stacks it takes the band's room, not its tint: a
    # crew header has none of its own.
    (None, f"{R} {SIDE} > .ar-card-main > :is(.ar-card-head, .ar-crew-heading)",
     "flex: none;\nheight: {band}px;\nbox-sizing: border-box;\nmargin-top: 0;\npadding-top: {pad}px;\npadding-bottom: {pad}px;\nbackground: none;",
     "flex: 0 1 auto;\nheight: auto;\nmargin-top: -9px;\npadding-top: 9px;\npadding-bottom: 8px;\nbackground: var(--ar-head);",
     None),
    (None, f"{R} {SIDE} > .ar-card-main > .ar-crew-heading", None, "background: none;", None),
    ("Each header around the open card stays a positioned box. It held the\n"
     "cache bar on its bottom edge until the cache line moved to the card's\n"
     "top edge for good (0.124.0); kept so nothing drawn on it moves.",
     f"{R} {SIDE}", "position: relative;", "position: static;", None),
    (None, f"{HEAD_CARD} .ar-card-title",
     "white-space: nowrap;\noverflow: hidden;\ntext-overflow: ellipsis;",
     "white-space: normal;\noverflow: visible;\ntext-overflow: clip;", None),
]


def rule(sel, decls, indent=""):
    lines = [indent + x for x in sel.split("\n")]
    lines[-1] += " {"
    lines += [indent + "\t" + d for d in decls.split("\n")]
    lines.append(indent + "}")
    return "\n".join(lines)


def comment(text, indent=""):
    lines = text.split("\n")
    out = [indent + "/* " + lines[0]] + [indent + "   " + x for x in lines[1:]]
    out[-1] += " */"
    return "\n".join(out)


def layout(column, indent, notes=True, geo=WIDE, short_fill=False):
    picked = []
    for note, sel, *decls in RULES:
        d = decls[column]
        if d is None:
            continue
        if short_fill and d == "height: auto;":
            d = "height: 100%;"
        # Each note once, at the top-level layout: its copy at 640 px or less
        # repeats the same rules (the bytes count against Tern's style limit).
        note = note if notes and column == 0 else None
        # The layout's lengths come from the header slots (WIDE, PHONE).
        picked.append((note, sel, d.format(**geo) if column == 0 else d))
    # A run of rules under the roster prefix nests in one block of it (`& X`):
    # the prefix once, not once a rule (tools/pane_css.py copies the children).
    out, i = [], 0
    while i < len(picked):
        j = i
        while j < len(picked) and picked[j][1].startswith(R + " "):
            j += 1
        if j - i < 2:
            note, sel, d = picked[i]
            if note is not None:
                out.append(comment(note, indent))
            out.append(rule(sel, d, indent))
            i += 1
            continue
        out.append(indent + R + " {")
        for note, sel, d in picked[i:j]:
            if note is not None:
                out.append(comment(note, indent + "\t"))
            out.append(rule("& " + sel[len(R) + 1:], d, indent + "\t"))
        out.append(indent + "}")
        i = j
    return "\n".join(out)


def media(query, note, body):
    return f"/* {note} */\n@media ({query}) {{\n{body}\n}}"


def transform(place, nudge):
    if place == "o0":
        return "1", "none"
    lv = int(place[1])
    t = nudge[lv] if place[0] == "a" else -nudge[lv]
    return OPACITY[lv], f"translateY({t}px) scale({SCALE[lv]})"


def distances():
    out = []
    for _, stack, item, nudge in STACKS:
        levels = []
        for place in PLACES[1:]:
            o, t = transform(place, nudge)
            side = "above" if place[0] == "a" else "below"
            levels.append(rule(f"{item}.cs-n{place[1]}.cs-{side}", f"transform: {t};\nopacity: {o};"))
        out.append(rule(f"{R} {stack}", "\n".join(levels)))
    return "\n".join(out)


# The slot of a header and its gap (px): what `translate` moves a card by
# per place (`--h`, with the number of places `--j`, lib/carousel.lua
# Carousel.slots); the phone's card slot is PHONE's header and its gap.
SLOT = {"card": WIDE["head"] + 8, "idle": 34}


def rolls():
    out, frames, speeds, reduced = [], [], [], []
    tags = ":is(.cs-roll-a,.cs-roll-b)"
    places = ":is(" + ",".join(".cs-from-" + p for p in PLACES) + ")"
    for kind, stack, item, nudge in STACKS:
        scope = f"{R} {stack}"
        animations = []
        for tag in "ab":
            for place in PLACES:
                name = f"ar-cs-{kind}-{tag}-{place}"
                sel = f"{item}.cs.cs-from-{place}.cs-roll-{tag}"
                o, t = transform(place, nudge)
                # The lanes' cards travel (`translate`, from `--j` places away); a
                # project card's lines only zoom and fade.
                move = "" if kind == "line" else " translate: 0 calc(var(--j) * var(--h));"
                animations.append(rule(sel, f"animation: {name} {EASE};"))
                frames.append(f"@keyframes {name} {{\n\tfrom {{ opacity: {o}; transform: {t};{move} }}\n}}")
        out.append(rule(scope, "\n".join(animations)))
        # Keep the speed overrides after all rolls, at the same specificity.
        speeds.append(rule(scope, "\n".join(
            rule(f"{item}.cs.cs-q{q}{tags}", f"animation-duration: {ms}ms;")
            for q, ms in enumerate(SPEEDS[1:], 1))))
        # Match the same places and tags without listing their Cartesian product.
        reduced.append(rule(scope, rule(f"{item}.cs{places}{tags}", "animation: none;"), "\t"))
    # While the lane travels, the open card rises from one slot below, so its
    # reply area passes over the top of the next card's header: a quick tap on
    # that header landed in the field and raised the phone's keyboard, which
    # no focus op lowers again, or on the stop button (user, 2026-11-09:
    # "the occasional tap opens the keyboard"). The reply area takes no taps
    # until the roll's classes go.
    reply = [f"& .ar-reply{sub}" for sub in ("", " .sf-editor", " button", " .sf-act")]
    no_taps = rule(f"{R} .ar-lane .ar-card.cs-n0{tags}", rule(",\n".join(reply), "pointer-events: none;"))
    return "\n".join([*out, *frames, *speeds, no_taps,
                      "@media (prefers-reduced-motion: reduce) {\n" + "\n".join(reduced) + "\n}"])


def travel():
    """The lane's travel: `--j` places (the `cs-j<n>` class, n = places + 8)
    times `--h` (the stack's slot), in the layout widths only; z order, so the
    open card is drawn over the cards that pass behind it."""
    # One block under the region: the same rules as `R .ar-lane …` each,
    # written once (Tern counts the styles' bytes).
    slots = [rule("& .ar-lane .ar-card", f"--h: {SLOT['card']}px;"),
             rule("& .ar-lane.is-idle .ar-card", f"--h: {SLOT['idle']}px;"),
             rule("& .ar-lane .ar-card.cs", "--j: var(--jj, 0);\nposition: relative;")]
    for lv, z in ((0, 4), (1, 3), (2, 2), (3, 1)):
        slots.append(rule(f"& .ar-lane .ar-card.cs-n{lv}", f"z-index: {z};"))
    out = [rule(R, "\n".join(slots)),
           rule(f"{R} .ar-card", "\n".join(
               rule(f"&.cs-j{n}", f"--jj: {n - MAX_SLOTS};") for n in range(2 * MAX_SLOTS + 1)))]
    return "\n".join(out)


HEAD = """/* The carousel (0.52.0; lib/carousel.luau). Written by tools/carousel-css.py:
   edit that, then run it. User, 2026-11-05, after the radar-trio prototype:
   "i think F as default, and G as a toggle".

   In the agents view the open card fills its lane between the header of the
   card before it and the header of the card after it, and every other card
   of its lane is its header alone, shrunk and faded by its distance from the
   open card (cs-n1..n3, cs-above / cs-below) and nudged toward it, so the
   lane reads as a wheel around the open card. A step to another card of the
   lane rolls the wheel (cs-from-*, cs-roll-a|b, 220 ms; quick steps 150 and
   100 ms, cs-q1|2): each card that moved travels from where it was, as many
   places as it moved (cs-j<n>, below).
   The neighbours are slim, 36 px (0.71.0, the rail: user, 2026-11-07: "i
   like rail"), so the open card gains 46 px. The layout holds
   wider than 1100 px and at 640 px or narrower (one lane; the phone); the two
   stacks between keep each card's own height and contents and only zoom. In
   the projects view the lines of the project card with the open card shrink,
   fade and roll the same way. Tern animates only transform and opacity
   smoothly. */"""

STATIC = f"""/* The open card's place in its lane, `2 of 6`, after the lane's name. The
   phone's lane header shows only its facts: its lane toggle says `2/6`. */
.ar-lhead-t > .ar-lhead-pos {{
	flex: none;
	font-size: 11.5px;
	font-weight: 400;
	color: var(--t3);
	font-variant-numeric: tabular-nums;
}}
@media (max-width: 640px) {{
	.ar-lhead-t > .ar-lhead-pos {{
		display: none;
	}}
}}

/* Tern sends a block no scroll event, so a wheel or a swipe cannot step the
   open card. The lane snaps to its cards instead: a small wheel or swipe
   springs back to the carousel's rest (the open card under the header before
   it, the lane's scroll-padding-top), a longer one rests with a card's header
   at the top. Only a lane with an open card has snap spheres; not while a reply
   is typed, so the reveal of the field above the phone's keyboard stays. */
.ar-app:not(.is-replying) .ar-lane-body {{
	scroll-snap-type: y proximity;
}}
.ar-app:not(.is-replying) .ar-lane-body > .ar-keep-inner > .ar-card.cs {{
	scroll-snap-align: start;
}}

/* A loop pair's two cards shrink apart (the one that is not open is a scaled
   header), so the join of lanes.css would leave the open tail with no top
   border and the head with square bottom corners: in the carousel each is a
   card of its own, with the lane's gap between them. */
.ar-lane.is-working .ar-card.is-pair-head.cs {{
	border-bottom-left-radius: var(--ar-rc);
	border-bottom-right-radius: var(--ar-rc);
}}
.ar-lane.is-working .ar-card.is-pair-tail.cs {{
	margin-top: 8px;
	border-top-width: 1px;
	border-top-left-radius: var(--ar-rc);
	border-top-right-radius: var(--ar-rc);
}}

/* The room of an open working-lane card with nothing of its own below its
   header (lib/v_card.luau fill_box): muted and labelled. */
.ar-card-body.ar-fill {{
	gap: 4px;
	color: var(--t2);
}}
.ar-fill-label {{
	font-size: 11px;
	color: var(--t3);
}}
.ar-fill-label.is-after {{
	margin-top: 6px;
}}
.ar-fill .ar-card-step,
.ar-fill .ar-card-text {{
	font-size: 12.5px;
	color: var(--t2);
}}

/* The `quiet` setting: while a card is open, every card of the other lanes
   looks as a card next to the open one does, with no nudge, at every width;
   the header alone only where the layout holds (below). */
{R} .ar-card.cs-quiet {{
	transform: scale(0.955);
	opacity: 0.85;
}}

/* Distance from the open card: scale 1/0.955/0.91/0.87, opacity
   1/0.85/0.85/0.85, nudged toward it by the stack's own table (see
   tools/carousel-css.py). */
"""


TICK = """/* The lane's `2 of 6` (the lane toggle's `2/6`) ticks in from the side the open
   card came from (lib/carousel.luau Carousel.tick). */
@keyframes ar-tk-n {
	from { opacity: 0; transform: translateY(80%); }
}
@keyframes ar-tk-p {
	from { opacity: 0; transform: translateY(-80%); }
}
.cs-tk-n-a, .cs-tk-n-b {
	display: inline-block;
	animation: ar-tk-n 240ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
}
.cs-tk-p-a, .cs-tk-p-b {
	display: inline-block;
	animation: ar-tk-p 240ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
}
@media (prefers-reduced-motion: reduce) {
	.cs-tk-n-a, .cs-tk-n-b, .cs-tk-p-a, .cs-tk-p-b {
		animation: none;
	}
}"""


# The open active card's cache line (cards.css offsets it 2px under the ::after ring),
# under the ring on this device: Spotlight is `is-spot` on the Mac, `is-spot-ph` on
# the phone (`html.tn-phone`; cards.css). One nest, so the long selector is written once.
RING = ":where(html:not(.tn-phone)) .ar-app:not(.is-spot), :where(html.tn-phone) .ar-app:not(.is-spot-ph)"
CURSOR_CACHE = "& .ar-card.cs-n0.is-open.is-needs.is-cursor > .ar-card-cache"


def build():
    parts = [
        HEAD,
        STATIC + distances(),
        "/* The roll: a line whose level or side changed plays from where it was\n"
        "   (a above, b below, o the open card) to its own place. A card of a lane\n"
        "   (not a project card's line) also starts `--j` places of `--h` px away\n"
        "   (`translate`; the cs-j<n> classes hold `--jj`, which the layout widths\n"
        "   copy to `--j`; the two stacks between keep none, as they keep no slim\n"
        "   headers), under the z order below, so the open card is over the cards\n"
        "   that pass behind it. */\n" + rolls() + "\n" + travel() + "\n" + TICK,
        "/* The layout. */\n" + layout(0, ""),
        media("max-width: 1100px", "The two stacks: each lane is too short for the layout (at 760 x 900 the\n"
              "   open card's text was cut), so every card keeps its own height and\n"
              "   contents and only the zoom and the roll play (no travel).",
              layout(1, "\t") + "\n" + rule(f"{R} .ar-lane .ar-card.cs", "--j: 0;", "\t")),
        media("max-width: 640px", "The phone: taller headers; no fade on the lane or the next card's head\n"
              "   (user, 2026-11-27: \"the bottom border of the next cards header is\n"
              "   blurred under the navbar\"); a snoozed card keeps an idle row's slot.",
              layout(0, "\t", notes=False, geo=PHONE) + "\n" + rule(f"{R} .ar-lane .ar-card.cs", "--j: var(--jj, 0);", "\t")
              + "\n" + rule(f"{R} .ar-lane .ar-card", f"--h: {PHONE['head'] + 8}px;", "\t")
              + "\n" + rule(".ar-lane-body", "padding-bottom: 0;\nscroll-padding-bottom: 0;\n-webkit-mask-image: none;\nmask-image: none;", "\t")
              + "\n" + rule(".ar-lane.is-idle .ar-card.is-needs:is(.cs-above, .cs-below)", f"height: {WIDE['head']}px;", "\t")
              + "\n" + rule(f"{R} .ar-lane.is-idle .ar-card.is-needs:is(.cs-above, .cs-below) > .ar-card-main > .ar-card-head",
                            f"height: {WIDE['band']}px;\npadding-top: {WIDE['pad']}px;\npadding-bottom: {WIDE['pad']}px;", "\t")),
        media("max-height: 500px", "On its side the open card fills the lane and scrolls inside itself;\n"
              "   its text box has the taller cap and its reply stays sticky (cards.css).",
              layout(2, "\t", short_fill=True)
              + "\n" + rule(f"{OPEN}.is-open:not(.is-parked)",
                            "width: 100%;\nmax-width: 100%;\nbox-sizing: border-box;\nflex: 0 0 100%;\noverflow-y: auto;\nscrollbar-width: thin;\nscrollbar-color: var(--t3) transparent;", "\t")
              + "\n" + rule(".ar-card.cs-n0.is-open.is-cursor", "border: 2px solid var(--accent);", "\t")
              + "\n" + rule(".ar-card.cs-n0.is-open.is-cursor::after", "content: none;", "\t")
              + "\n" + comment("The border is the ring and covers none of the bar: no offset, or 2px of card show between them.", "\t")
              + "\n" + rule(RING, f"{CURSOR_CACHE}, {CURSOR_CACHE} + * {{ margin-top: 0; }}", "\t")),
        media("max-width: 520px) and (max-height: 500px", "The portrait phone with its keyboard keeps its existing layout.",
              layout(2, "\t")
              + "\n" + rule(".ar-lane.has-rail:is(.is-needs, .is-working) .ar-lane-body",
                            "padding-bottom: 24px;\nscroll-padding-bottom: 24px;\n-webkit-mask-image: var(--ar-scroll-fade);\nmask-image: var(--ar-scroll-fade);", "\t")
              + "\n" + rule(f"{OPEN}.is-open:not(.is-parked)", "overflow-y: hidden;\nflex: none;", "\t")
              + "\n" + rule(".ar-card.cs-n0.is-open.is-cursor", "border: 1px solid transparent;", "\t")
              + "\n" + rule(".ar-card.cs-n0.is-open.is-cursor::after", "content: '';", "\t")
              + "\n" + rule(RING, f"{CURSOR_CACHE} {{ margin-top: 2px; }}\n{CURSOR_CACHE} + * {{ margin-top: -2px; }}", "\t")),
    ]
    # The 1100 px block (the stacks) also applies to a pane that narrow in a
    # wider window (tools/pane_css.py).
    text, missing = pane_css.sync("\n\n".join(parts) + "\n")
    if missing:
        sys.exit("carousel-css: rules with no pane copy:\n" + "\n".join(missing))
    return text


def main():
    text = build()
    if sys.argv[1:] == ["--check"]:
        if not OUT.exists() or OUT.read_text() != text:
            print(f"{OUT.name} is not what tools/carousel-css.py writes: run it")
            sys.exit(1)
        return
    OUT.write_text(text)
    print(f"{OUT.name}: {len(text.encode())} bytes")


if __name__ == "__main__":
    main()
