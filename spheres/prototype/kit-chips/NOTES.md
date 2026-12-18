# PROTOTYPE: Kit on a phone, kind headings and chips (2026-12-18)

Question: is a paragraph of chips under a heading per kind a better phone
Kit than a row per item? The user, with a phone screenshot of a bundle in
pick mode: "the tap an icon to multi-select is not obvious, and having a
radio and icon is too cluttered … the row-per-item is defensible on desktop
because it supports a matrix."

Run: `spheres/prototype/kit-chips/run [start|sync|stop]` (sandbox
`kit-chips`, the Spheres Kit block on the fixture CLI `read-cli.ts` with
`fixture.json`). `[` `]` designs, `{` `}` devices. `shots [OUT]` captures
both designs: case 1 the @dev bundle (nine skills, the screenshot's), case 2
the @user bundle (46 items of five kinds; denied, not attached, lost, off
in its file, namespace, a broken skill and a possible secret), folded and
open, one pick, three picks, a Turn off with its Undo; phone, phone on its
side, Mac.

| Design | Phone | Mac |
| --- | --- | --- |
| 0 today | a row per item, its kind icon the pick control | the table |
| A chips | per bundle a heading per kind (`SKILLS 9`) and a paragraph of chips; a tap picks; the foot names one pick with Open, Move to… and Turn off/on, or counts several | the table, unchanged |

What A changes (gates: `st.chips`, set by `proto.chips()` in `host.luau`):

- `kit_view.grid` draws, per group, phone-only kind headings and chip
  paragraphs (`kit-only-ph`) before the Mac's rows, which become
  `kit-only-dk`. One tree for both clients, as today.
- A chip has one tone and at most one mark: picked (check, accent fill), a
  staged change (+ or −), a move (arrow), a fault (warn, red edge; the same
  set as the Faults review), a new learned skill (flame), or how the sphere
  closes it (the list's slashed circle, lock or power mark, no fill). Not
  attached is a dashed edge with faint words, the same look as the item
  sheet's "Who gets it" chips.
- A notice under an item moves under its kind's paragraph and names the item.
- The fold is the last chip of the skills ("+ 21 more", "Show fewer").
- A tap on a chip picks it (`kit-chip`). An item that can move uses Kit's
  picks; one that cannot (a source or an external bundle) is picked for the
  foot alone (`st.chip_extra`). The foot's verb (`kit-chip-cell`) runs the
  Mac's direct cell change for the sphere in view.
- A chip's button is the 44 px target; its inner box is 36 px high.
- No change in a review (the rows keep their verbs) or on the Mac.

Proven in the sandbox (Mac renderer in the phone shell, Tern 0.9.60):

- Case 1: nine 44 px rows (396 px) became a heading and four 44 px lines of
  chips (about 210 px).
- Case 2 folded: today one screen holds 12 skill rows and the fold; A holds
  the same 12 skills, the fold, the broken skill's notice, all six rules and
  the first MCP servers. Open: 33 skills take 14 lines (616 px) instead of
  33 rows (1,452 px).
- One pick: the foot read "herdr · Skill · orgmentem gets it" with Open,
  Move to… and Turn off. Three picks: "3 picked", Move to… and Remove.
- Turn off on rumen applied at once (fixture `plan`, then `apply`); the chip
  took the slashed circle and the foot "Last change · Deny · rumen in
  orgmentem" with Undo; Undo gave the chip back its plain look.
- Open opened the item sheet over the list; the chips' foot waits under it.
- Phone on its side: the headings and paragraphs take the full width.
- Mac 1280: the same table in both designs (only the scroll offset moved).
- `tests/kit_page.test.luau` (483 checks) and `tests/kit_write_move.test.luau`
  pass; `tools/spheres-copy --check` is clean.

Not proven:

- The real iPhone app (0.9.50): touch, scroll momentum, and its CSS (no
  container queries; the chips need none).
- A picked chip hides its state mark behind the check; the foot names the
  state for one pick only.
- Notices of source bundles (clash lines) stay unnamed under the paragraph.
- The light theme; Simul's own Kit page (roster.luau) is not wired.
- Kind grouping (Bundle | Sphere | Kind) draws one paragraph per kind without
  sub-headings and was not captured.

Verdict:
