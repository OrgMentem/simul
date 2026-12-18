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
- A namespace is not a fault in A (`st.ns_quiet`, `Model.is_fault`): the
  chip has the plain "gets it" look, the ⚠ count drops on the phone and the
  Mac, and the item sheet shows the sphere as a plain check. The foot says
  "orgmentem gets it as user:gh-review"; the sheet adds "orgmentem · Loads
  as user:gh-review · Prompts and rules call it by this name." Design 0
  keeps today's fault.
- Two items of one kind and name that the sphere in view both loads get a
  quiet info mark (grey, no edge). The foot adds "Same name in @dev"; the
  sheet adds "orgmentem · 2 items named gh-review · Also loads: <path>".
  The Mac table does not mark them.
- No change in a review (the rows keep their verbs) or on the Mac.

Proven in the sandbox (Mac renderer in the phone shell, Tern 0.9.60):

- Case 1 (before the second gh-review): nine 44 px rows (396 px) became a
  heading and four 44 px lines of chips (about 210 px).
- gh-review: in @dev and in @user; orgmentem loads @user's as
  user:gh-review. Both chips carry the info mark and no red edge. Faults:
  6 in design 0, 5 in A (phone badge and Mac "5 faults").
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
- That omp prefixes a name only when two bundles hold the same name (read
  from the scan's `loadedAs`, not omp's source). A namespace with no twin
  shows no mark; the fixture has no such item.
- Kind grouping (Bundle | Sphere | Kind) draws one paragraph per kind without
  sub-headings and was not captured.

Verdict:
