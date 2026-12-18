# PROTOTYPE: kit loadout (2026-12-18)

Question: on the phone, should Kit lead with what a session in the sphere gets,
by kind, instead of each bundle's inventory? From the design critique of
0.434.3 (concept A, "Loadout"; `/tmp/kit-design/png/INDEX.md`).

Run: `spheres/prototype/kit-loadout/run` (sandbox `kit-loadout`, fixture CLI
`read-cli.ts` + `fixture.json`). `[` `]` designs, `{` `}` devices.

- **0 today**: 0.435.0. Bundles, a heading per kind, chips; Not loaded last.
- **A loadout**: on a phone (`kit-ch-ph` nodes; the Mac keeps its table):
  1. **Needs you**: one line per fault of the sphere in view (its notice's
     verb, else Open), "N more faults" for other spheres, "N new learned
     skills". It replaces the review badges in the sphere row (an open review
     keeps its badge, so you can leave it).
  2. One quiet line names the bundles: "From @orgmentem · @dev · …".
  3. Each kind's chips across bundles: faults first, then what loads, then
     what a list or a file closes. Only plain chips fold (12 shown). A chip
     names its bundle when another bundle has the same name.
  4. **Not loaded in** *sphere* at the end, the Shelf included.
  The foot is 0.435.0's: a tap shows one item, Pick picks several.

Lost in A (not drawn on the phone): bundle notices (stack suggestions, Use
in), unused-skill suggestions, source (git) lines of a bundle, Other files.
A fault shows twice (Needs you line and chip mark).

Not proven: the real iPhone (touch, CSS cache), light theme.

Verdict: _(the user)_
