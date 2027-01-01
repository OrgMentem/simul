#!/usr/bin/env python3
"""Writes carousel.css, the carousel's styles (lib/carousel.luau).

    python3 tools/carousel-css.py          # write carousel.css
    python3 tools/carousel-css.py --check  # exit 1 when carousel.css is not what this writes

Edit this file, not carousel.css. The carousel layout uses one set of rules
and changes their values at each breakpoint. Tern only supports max-width:
the wide values are the defaults, the two desktop stacks override them at
1100 px, and the phone restores the carousel at 640 px. The short layout
fills the lane at 500 px high; a portrait phone's keyboard resets the height.
The roll's keyframes use the card's previous place. Two names alternate so
rapid steps restart the animation. Each keyframe defines only `from`, so
the roll ends at the card's own static transform.
"""
# Custom properties:
# --_0    --cs-mid                middle open card height
# --_1    --cs-only               sole open card height
# --_2    --ar-body-h             card body height cap
# --_5    --ar-scroll-h           card scroll height cap
# --_6    --cs-body-max           card body height cap
# --_7    --cs-first-gap          space above first card
# --_8    --cs-idle-min           idle lane minimum height
# --_9    --cs-main-pad           card main block padding
# --_bb   --cs-band-bottom        header band bottom padding
# --_bg   --cs-band-gap           header band top margin
# --_bt   --cs-band-top           header band top padding
# --_cb   --cs-band               header band height
# --_ce   --cs-ellipsis           header text overflow style
# --_ch   --cs-head               neighbouring card height
# --_cm   --cs-min                lane minimum height
# --_co   --cs-overflow           header overflow mode
# --_cp   --cs-peek               scroll reveal inset
# --_cw   --cs-wrap               header text wrapping
# --_d    --cs-from-opacity       roll start opacity
# --_e    --cs-from-transform     roll start transform
# --_h    --ar-head               card header fill
# --_ip   --cs-idle-peek          idle scroll reveal inset
# --_n1   --cs-nudge-1            a stack's nudge at each level: 1
# --_n2   --cs-nudge-2            2
# --_n3   --cs-nudge-3            3
# --_n4   --cs-step               the nudge's step past level 3
# --_nf   --cs-from-nudge         roll start nudge
# --_ng   --cs-slot-cut           what a roll past level 3 takes off a slot
# --_no   --cs-nudge              a card's own nudge
# --_o    --ar-scroll-fade        lane bottom fade mask
# --_ps   --cs-position           header positioning mode
# --_r    --ar-tall-h             short-layout card body cap
# --_s    --cs-fade               lane fade mask
# --_sf   --cs-from-scale         roll start scale
# --_sm   --cs-scroll-max         card scroll height cap
# --_so   --cs-scale              a card's own scale
# --_t    --cs-first              first open card height
# --_tf   --cs-text-flex          card text flex
# --_tm   --cs-text-min           card text minimum height
# --_u    --cs-fixed              open card flex
# --_v    --cs-foot               lane bottom padding
# --_w    --cs-ifirst             first open idle card height
# --_x    --cs-ilast              last open idle card height
# --_y    --cs-imid               middle open idle card height
# --_z    --cs-last               last open card height
#
# Keyframes:
# ar-ba   ar-tk-n                 tool tick from below
# ar-bb   ar-tk-p                 tool tick from above
# ar-c    ar-cs-lane-a            lane roll A
# ar-d    ar-cs-lane-b            lane roll B
# ar-e    ar-cs-line-a            project line roll A
# ar-f    ar-cs-line-b            project line roll B

import sys
from itertools import groupby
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
SIDE_OPACITY = "0.85"
MAX_SLOTS = 8  # lib/carousel.luau Carousel.MAX_SLOTS
# Each kind of stack, its cards and their nudge toward the open card by level (px). Cards of
# the needs-you and working lanes sit 8 px apart and are 36 px or taller; idle
# rows (32 px, 36 on the phone) sit 2 px apart, and a 4 px nudge drew the row
# next to the open card 1.3 px over it, so no scaled row reaches a neighbour
# with 2/5/9 (n1: 2 - 0.72 < 2; n2: 5 - 1.44 < 2 + 2 + 0.72; n3: 9 - 2.08 <
# 2 + 5 + 1.44). A project card's lines are 1/3/6. The last number is the
# step past level 3: every card there has the same nudge, so a margin takes
# that many px out of the layout between two of them (see distances).
STACKS = [
    (".ar-lane", ".ar-card", [0, 4, 10, 18, 9]),
    # Idle rows (one line each, 2 px apart).
    (".ar-lane.is-idle", ".ar-card", [0, 2, 5, 9, 5]),
    (".ar-pbox", "", [0, 1, 3, 6, 3]),
]
# One class choice per :is() keeps the specificity of the expanded selectors
# without repeating the full card path for every side and each layout.
SIDE = ".ar-card:is(.cs-above,.cs-below)"
HEAD_CARD = SIDE + ":is(.is-needs,.is-working)"
SIDE_MAIN = f"{SIDE} > .ar-card-main"
SIDE_BAND = f"{SIDE_MAIN} > :is(.ar-card-head, .ar-crew-heading)"
OPEN = ".ar-lane .ar-lane-body > .ar-keep-inner > .ar-card.cs-n0"
# A parked agent's row (lib/v_card.luau `parked_card`) has no open form.
IDLE_OPEN = ".ar-lane.is-idle .ar-lane-body > .ar-keep-inner > .ar-card.cs-n0:not(.is-parked)"
# `:where` keeps a card child's rule at the specificity of the phone's own open
# card rules in cards.css (0,3,0), so a side question's (`has-btw`) and a
# reply's (`is-replying`) rules there still win.
CHILD = ":where(.ar-lane-body > .ar-keep-inner) > .ar-card.cs-n0"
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


def slots(geo):
    return {
        "peek": f"{geo['sp']}px",
        "idle-peek": "38px",
        **{key: f"calc(100% - {geo[key]}px)" for key in ("mid", "first", "last", "imid", "ifirst")},
        "head": f"{geo['head']}px",
        "band": f"{geo['band']}px",
        "band-top": f"{geo['pad']}px",
        "band-bottom": f"{geo['pad']}px",
    }


def heights(value):
    return dict.fromkeys(("mid", "first", "last", "imid", "ifirst", "ilast", "only"), value)


WIDE_LAYOUT = {
    **slots(WIDE), "ilast": "calc(100% - 38px)", "only": "100%",
    "foot": "0", "fade": "none", "first-gap": "0",
    "min": "320px", "idle-min": "226px", "fixed": "none",
    "text-flex": "1 1 auto", "text-min": "64px", "body-max": "none", "scroll-max": "none",
    "main-pad": "0", "band-gap": "0",
    "position": "relative", "wrap": "nowrap", "overflow": "hidden", "ellipsis": "ellipsis",
}
STACK_LAYOUT = {
    **heights("auto"), "peek": "0", "idle-peek": "0",
    "foot": "24px", "fade": "var(--_o)", "first-gap": "8px",
    "min": "0", "idle-min": "0", "fixed": "0 1 auto",
    "text-flex": "0 1 auto", "text-min": "0",
    "body-max": "var(--_2)", "scroll-max": "var(--_5)",
    "head": "auto", "band": "auto", "main-pad": "9px",
    "band-gap": "-9px", "band-top": "9px", "band-bottom": "8px",
    "position": "static", "wrap": "normal", "overflow": "visible", "ellipsis": "clip",
}
PHONE_LAYOUT = {**WIDE_LAYOUT, **slots(PHONE)}
SHORT_LAYOUT = {
    **heights("100%"), "foot": "0", "fade": "none", "first-gap": "8px",
    "min": "0", "idle-min": "0", "body-max": "var(--_r)", "scroll-max": "var(--_r)",
}
# The keyboard query always matches the short one above it too: only what differs.
# No foot or fade of its own: the lane fades only under the row (top.css),
# which the keyboard's field hides (user, 2026-12-05).
KEYBOARD_LAYOUT = heights("auto")


# Each property keeps its selector and specificity at every width.
RULES = [
    ("The lane keeps a header and its gap above the card a reveal brings to\n"
     "the top (a px under the slot; 38 px in the idle lane, a row and its gap):\n"
     "the header of the card before the open one.",
     ".ar-lane-body", "scroll-padding-top: {peek};"),
    (None, ".ar-lane.is-idle .ar-lane-body", "scroll-padding-top: {idle-peek};"),
    ("The needs and working lane that holds the open card (`has-rail`,\n"
     "lib/v_lanes.luau) has no bottom padding or fade: the next header ends\n"
     "at its foot, whole. The idle lane always has its rail, so it keeps both.",
     ".ar-lane.has-rail:is(.is-needs, .is-working) .ar-lane-body",
     "padding-bottom: {foot};\nscroll-padding-bottom: {foot};\nmask-image: {fade};"),
    ("The open card is as tall as the lane body's content box leaves between\n"
     "the header of the card before it and the header of the card after it,\n"
     "whatever it holds (plain lengths). The lane's first card starts at the\n"
     "lane's top edge and takes that room, and the last runs to the lane's\n"
     "bottom edge the same way (user, 2026-11-06: \"give the same treatment\n"
     "to the bottom card, so it fills to the bottom\"); a lone card takes the\n"
     "whole lane. A parked agent's row has no open form.",
     f"{OPEN}:not(.is-parked)", "height: {mid};"),
    (None, IDLE_OPEN, "height: {imid};"),
    (None, f"{OPEN}.is-first:not(.is-parked)", "height: {first};"),
    ("Only the working lane spaces its cards with a margin (lanes.css).",
     ".ar-lane.is-working .ar-lane-body > .ar-keep-inner > .ar-card.cs-n0.is-first:not(.is-parked)",
     "margin-top: {first-gap};"),
    (None, f"{IDLE_OPEN}.is-first", "height: {ifirst};"),
    (None, f"{OPEN}.is-last:not(.is-parked)", "height: {last};"),
    (None, f"{IDLE_OPEN}.is-last", "height: {ilast};"),
    (None, f"{OPEN}.is-first.is-last:not(.is-parked)", "height: {only};"),
    ("A short lane (a short window) would leave the\n"
     "open card too little room for its header, text and reply field: it\n"
     "keeps 320 px (an idle card 226 px: its row, the text box at its 64 px\n"
     "floor, the context line, two rows of quick replies and the reply field)\n"
     "and the header after it goes below the fold.",
     f"{OPEN}:not(.is-parked):not(.is-idle)", "min-height: {min};"),
    (None, IDLE_OPEN, "min-height: {idle-min};"),
    ("The text box (a dialog's scroller) takes what the header, the context\n"
     "line, the answer area and the cache line leave, and scrolls.",
     f"{CHILD} > *", "flex: {fixed};"),
    (None, f"{CHILD} > .ar-card-body",
     "flex: {text-flex};\nmin-height: {text-min};\nmax-height: {body-max};"),
    (None, f"{CHILD} > .ar-card-scroll",
     "flex: {text-flex};\nmin-height: {text-min};\nmax-height: {scroll-max};"),
]
SIDE_RULES = [
    ("The other cards of the open card's lane: the header alone (36 px, 50 on the\n"
     "phone; with its gap, the slot above), on the header's band. The header\n"
     "takes the band and centres its row; the rest of the\n"
     "card comes after it, past the card's edge, where the card (overflow\n"
     "hidden) clips it: no `display` changes, so the two stacks can undo it.\n"
     "A one-line idle or parked row is a header already.",
     HEAD_CARD, "height: {head};"),
    (None, f"{R} {SIDE_MAIN}:not(.is-row)",
     "flex: {fixed};\npadding-top: {main-pad};\npadding-bottom: {main-pad};\nbackground: var(--_h);"),
    (None, f"{R} {SIDE_BAND}",
     "flex: {fixed};\nheight: {band};\nbox-sizing: border-box;\nmargin-top: {band-gap};\n"
     "padding-top: {band-top};\npadding-bottom: {band-bottom};\nbackground: none;"),
    ("Each header around the open card stays a positioned box. It held the\n"
     "cache bar on its bottom edge until the cache line moved to the card's\n"
     "top edge for good (0.124.0); kept so nothing drawn on it moves.",
     f"{R} {SIDE}", "position: {position};"),
    (None, f"{HEAD_CARD} .ar-card-title",
     "white-space: {wrap};\noverflow: {overflow};\ntext-overflow: {ellipsis};"),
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


LAYOUT_PROPS = {
    "peek": "--_cp",
    "idle-peek": "--_ip",
    "mid": "--_0",
    "first": "--_t",
    "last": "--_z",
    "imid": "--_y",
    "ifirst": "--_w",
    "head": "--_ch",
    "band": "--_cb",
    "band-top": "--_bt",
    "band-bottom": "--_bb",
    "ilast": "--_x",
    "only": "--_1",
    "foot": "--_v",
    "fade": "--_s",
    "first-gap": "--_7",
    "min": "--_cm",
    "idle-min": "--_8",
    "fixed": "--_u",
    "text-flex": "--_tf",
    "text-min": "--_tm",
    "body-max": "--_6",
    "scroll-max": "--_sm",
    "main-pad": "--_9",
    "band-gap": "--_bg",
    "position": "--_ps",
    "wrap": "--_cw",
    "overflow": "--_co",
    "ellipsis": "--_ce",
}


def layout_scope(entry):
    _, sel, _ = entry
    for prefix in (R, ".ar-lane", CHILD):
        if sel.startswith((prefix + " ", prefix + ".")):
            return prefix
    return ""


def layout():
    # The defaults live on the shared rules. Only changed values need copies
    # in the media blocks and in the pane-width block.
    values = {key: f"var({LAYOUT_PROPS[key]}, {value})" for key, value in WIDE_LAYOUT.items()}
    out = []
    for scope, group in groupby(RULES + SIDE_RULES, layout_scope):
        rows = []
        for note, sel, decls in group:
            if note is not None:
                rows.append(comment(note))
            if scope:
                sel = "&" + sel[len(scope):]
            rows.append(rule(sel, decls.format(**values)))
        body = "\n".join(rows)
        out.append(rule(scope, body) if scope else body)
    return "\n".join(out)


def compact_lanes():
    # The desktop choice always shows headers, even in the two-stack layout.
    # Reuse the wide geometry without inheriting the open lane's media overrides.
    rules = [rule(sel.removeprefix(R + " ").replace(SIDE, "& .ar-card"), decls.format(**WIDE_LAYOUT))
             for _, sel, decls in SIDE_RULES]
    return rule(f":where(html:not(.tn-touch)) {R} .ar-lane.is-compact", "\n".join(rules))


def layout_values(values):
    return rule(".ar-app", "\n".join(f"{LAYOUT_PROPS[key]}: {value};" for key, value in values.items()), "\t")


def band_background(stacks):
    # Arrival banners override --_h on a card's main part, so resolve it
    # there, not on the roster root.
    tint = "var(--_h)"
    rules = [
        rule(f"& {SIDE_MAIN}:not(.is-row)", f"background: {'none' if stacks else tint};"),
        rule(f"& {SIDE_BAND}", f"background: {tint if stacks else 'none'};"),
    ]
    return "\n".join(rules)


def media(query, note, body):
    return f"/* {note} */\n@media ({query}) {{\n{body}\n}}"


def place(nudge, scale, above):
    y = f"var({nudge})" if above else f"calc(var({nudge}) * -1)"
    return f"translateY({y}) scale(var({scale}))"


def distances():
    """Each stack names its nudges, each level takes its own, and one rule per
    side draws them. The rules that draw keep a selector per stack: a lit card
    (arrival.css) is as strong as a lane's rule and weaker than the idle lane's."""
    out = [rule(stack, "\n".join(f"--_n{lv}: {px}px;" for lv, px in enumerate(nudge) if lv))
           for stack, _, nudge in STACKS]
    for lv in (1, 2, 3):
        out.append(rule(f".cs-n{lv}", f"--_no: var(--_n{lv});\n--_so: {SCALE[lv]};"))
    draw = []
    for side in ("above", "below"):
        sel = ",\n".join(f"& {stack} {item}.cs.cs-{side}" for stack, item, _ in STACKS)
        draw.append(rule(sel, f"opacity: var(--_p, {SIDE_OPACITY});\n"
                         f"transform: {place('--_no', '--_so', side == 'above')};"))
    # Two neighbours at level 3 are shrunk alike and nudged alike, so the
    # room that the shrink leaves stays open between them. It goes from the
    # layout, not into a longer nudge: Tern's scroll snap reads the layout
    # boxes without transforms, and a nudge that grows with the distance would
    # leave the lane's ends empty.
    pair = ",\n".join(f"& .cs-n3.cs-{side} + .cs-n3.cs.cs-{side}" for side in ("above", "below"))
    draw.append(rule(pair, "margin-top: calc(var(--_n4) * -1);"))
    out.append(rule(R, "\n".join(draw)))
    return "\n".join(out)


# The slot of a header and its gap (px): what `translate` moves a card by
# per place (`--h`, with the number of places `--j`, lib/carousel.lua
# Carousel.slots); the phone's card slot is PHONE's header and its gap.
SLOT = {"card": WIDE["head"] + 8, "idle": 34}


ROLL_FRAMES = {
    "lane": ("ar-c", "ar-d"),
    "line": ("ar-e", "ar-f"),
}


def rolls():
    # Where a roll starts: its level's nudge and scale, on its side. The
    # doubled `.cs` puts each animation over the ones a card has at rest.
    out, frames, speeds = [], [], []
    tags = ":is(.cs-roll-a,.cs-roll-b)"
    starts = [rule(".cs-from-o0", "--_d: 1;\n--_e: none;")]
    for lv in (1, 2, 3):
        starts.append(rule(f":is(.cs-from-a{lv},.cs-from-b{lv})", f"--_nf: var(--_n{lv});\n--_sf: {SCALE[lv]};"))
    for side in "ab":
        starts.append(rule(":is(" + ",".join(f".cs-from-{side}{lv}" for lv in (1, 2, 3)) + ")",
                           f"--_d: {SIDE_OPACITY};\n--_e: {place('--_nf', '--_sf', side == 'a')};"))
    # Past level 3 the slots are shorter by the step (distances).
    starts.append(rule(":is(.cs-n3.cs-above.cs-from-a3,.cs-n3.cs-below.cs-from-b3)", "--_ng: var(--_n4);"))
    for group, scope in (("lane", "& .ar-lane .ar-card.cs"), ("line", "& .ar-pbox .cs")):
        out.append(rule(scope, "\n".join(
            rule(f"&.cs.cs-roll-{tag}", f"animation: {frame} {EASE};")
            for tag, frame in zip("ab", ROLL_FRAMES[group]))))
        # Keep the speed overrides after all roll rules, at the same specificity.
        speeds.append(rule(scope, "\n".join(
            rule(f"&.cs-q{q}{tags}", f"animation-duration: {ms}ms;")
            for q, ms in enumerate(SPEEDS[1:], 1))))
    for group in ("lane", "line"):
        # A project card's lines zoom and fade but do not travel.
        move = " translate: 0 calc(var(--j) * (var(--h) - var(--_ng, 0px)));" if group == "lane" else ""
        for frame in ROLL_FRAMES[group]:
            frames.append(f"@keyframes {frame} {{\n"
                          f"\tfrom {{ opacity: var(--_d); transform: var(--_e);{move} }}\n}}")
    # While the lane travels, the open card rises from one slot below, so its
    # reply area passes over the top of the next card's header: a quick tap on
    # that header landed in the field and raised the phone's keyboard, which
    # no focus op lowers again, or on the stop button (user, 2026-11-09:
    # "the occasional tap opens the keyboard"). The reply area takes no taps
    # until the roll's classes go.
    reply = ",\n".join(f"& .ar-reply{sub}" for sub in ("", " .sf-editor", " button", " .sf-act"))
    no_taps = rule(f"& .ar-lane .ar-card.cs-n0{tags}", rule(reply, "pointer-events: none;"))
    return "\n".join([*starts, rule(R, "\n".join(out)), *frames, rule(R, "\n".join([*speeds, no_taps]))])


def travel():
    """The lane's travel: `--j` places (the `cs-j<n>` class, n = places + 8)
    times `--h` (the stack's slot), in the layout widths only; z order, so the
    open card is drawn over the cards that pass behind it."""
    # One block under the region: the same rules as `R .ar-lane …` each,
    # written once (Tern counts the styles' bytes).
    levels = [rule("&.cs", "--j: var(--jj, 0);\nposition: relative;")]
    for lv, z in ((0, 4), (1, 3), (2, 2), (3, 1)):
        levels.append(rule(f"&.cs-n{lv}", f"z-index: {z};"))
    slots = [
        rule("& .ar-lane .ar-card", f"--h: {SLOT['card']}px;"),
        rule("& .ar-lane.is-idle .ar-card", f"--h: {SLOT['idle']}px;"),
        rule("& .ar-lane .ar-card", "\n".join(levels)),
        rule("& .ar-card", "\n".join(
            rule(f"&.cs-j{n}", f"--jj: {n - MAX_SLOTS};") for n in range(2 * MAX_SLOTS + 1))),
    ]
    return rule(R, "\n".join(slots))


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
.ar-app.ar-app:not(:where(.is-replying, #panel.ph-typing .sf-region:not(.sf-unfocused) .is-ready)) .ar-lane-body {{
	scroll-snap-type: y proximity;
	& > .ar-keep-inner > .ar-card.cs {{
		scroll-snap-align: start;
	}}
}}

/* The room of an open working-lane card with nothing of its own below its
   header (lib/v_card.luau fill_box): muted and labelled. */
.ar-card-body.ar-fill {{
	--hg: 4px;
	color: var(--t2);
}}
.ar-fill-label {{
	font-size: 11px;
	color: var(--t3);
}}
.ar-fill .ar-card-text {{
	font-size: 12.5px;
	color: var(--t2);
}}

/* The other lanes on desktop. Hover restores a card without reflow. */
:where(html:not(.tn-touch)) .ar-lane:is(.is-dim,.is-compact) .ar-card:not(:hover) {{
	opacity: 0.72;
}}

/* Phone Spotlight: keep the adjacent headers at the carousel's 85%.
   Only more distant headers recede further. No open card, no distances. */
html.tn-touch .ar-lane .ar-card:is(.cs-n2,.cs-n3) {{
	--_p: 0.72;
}}

/* Distance from the open card: scale 1/0.955/0.91/0.87, opacity
   1/0.85/0.85/0.85, nudged toward it by the stack's own table (see
   tools/carousel-css.py). */
"""


TICK = """/* The lane's `2 of 6` (the lane toggle's `2/6`) ticks in from the side the open
   card came from (lib/carousel.luau Carousel.tick). */
@keyframes ar-ba {
	from { opacity: 0; transform: translateY(80%); }
}
@keyframes ar-bb {
	from { opacity: 0; transform: translateY(-80%); }
}
.cs-tk-n-a, .cs-tk-n-b {
	display: inline-block;
	animation: ar-ba 240ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
}
.cs-tk-p-a, .cs-tk-p-b {
	display: inline-block;
	animation: ar-bb 240ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
}"""


# Only desktop draws the ring and offsets the cache line under it.
RING = ":where(html:not(.tn-touch)) .ar-app"
CURSOR_CACHE = ".ar-card.cs-n0.is-open.is-needs.is-cursor > .ar-card-cache"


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
        "/* The layout. */\n" + layout(),
        compact_lanes(),
        media("max-width: 1100px", "The two stacks: each lane is too short for the layout (at 760 x 900 the\n"
              "   open card's text was cut), so every card keeps its own height and\n"
              "   contents and only the zoom and the roll play (no travel).",
              layout_values(STACK_LAYOUT)
              + "\n" + rule(R, band_background(stacks=True), "\t")
              + "\n" + rule(f"{R} .ar-lane .ar-card.cs", "--j: 0;", "\t")),
        media("max-width: 640px", "The phone: taller headers; no fade on the lane or the next card's head\n"
              "   (user, 2026-11-27: \"the bottom border of the next cards header is\n"
              "   blurred under the navbar\"); a snoozed card keeps an idle row's slot.",
              layout_values(PHONE_LAYOUT)
              + "\n" + rule(R, "\n".join([
                  band_background(stacks=False),
                  rule("& .ar-lane .ar-card.cs", "--j: var(--jj, 0);"),
                  rule("& .ar-lane .ar-card", f"--h: {PHONE['head'] + 8}px;"),
              ]), "\t")
              + "\n" + rule(".ar-lane-body", "padding-bottom: 0;\nscroll-padding-bottom: 0;\nmask-image: none;", "\t")
              + "\n" + rule(".ar-lane.is-idle .ar-card.is-needs:is(.cs-above, .cs-below)", f"height: {WIDE['head']}px;", "\t")
              + "\n" + rule(f"{R} .ar-lane.is-idle .ar-card.is-needs:is(.cs-above, .cs-below) > .ar-card-main > :is(.ar-card-head, .ar-crew-heading)",
                            f"height: {WIDE['band']}px;\npadding-top: {WIDE['pad']}px;\npadding-bottom: {WIDE['pad']}px;", "\t")),
        media("max-height: 500px", "On its side the open card fills the lane and scrolls inside itself;\n"
              "   its text box has the taller cap and its reply stays sticky (cards.css).",
              layout_values(SHORT_LAYOUT)
              + "\n" + rule(f"{OPEN}.is-open:not(.is-parked)",
                            "width: 100%;\nmax-width: 100%;\nbox-sizing: border-box;\nflex: 0 0 100%;\noverflow-y: auto;\nscrollbar-width: thin;\nscrollbar-color: var(--t3) transparent;", "\t")
              + "\n" + rule(f"{RING} .ar-card.cs-n0.is-open.is-cursor",
                            "border: 2px solid var(--accent);\n&::after { content: none; }", "\t")
              + "\n" + comment("The border is the ring and covers none of the bar: no offset, or 2px of card show between them.", "\t")
              + "\n" + rule(RING, rule(f"& {CURSOR_CACHE}, & {CURSOR_CACHE} + *", "margin-top: 0;"), "\t")),
        media("max-width: 520px) and (max-height: 500px", "The portrait phone with its keyboard keeps its existing layout.",
              layout_values(KEYBOARD_LAYOUT)
              + "\n" + rule(f"{OPEN}.is-open:not(.is-parked)", "overflow-y: hidden;\nflex: none;", "\t")
              + "\n" + rule(f"{RING} .ar-card.cs-n0.is-open.is-cursor",
                            "border: 1px solid transparent;\n&::after { content: ''; }", "\t")
              + "\n" + rule(RING, rule(f"& {CURSOR_CACHE}", "margin-top: 2px;\n& + * { margin-top: -2px; }"), "\t")),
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
