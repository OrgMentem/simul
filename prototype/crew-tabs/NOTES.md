# Prototype: project marks on crew tabs

Question (user, 2026-12-11): "if members of a crew card run from different
projects we should probably show the project icon on their tabs."

Run: `prototype/crew-tabs/run` (sandbox `crewtabs`, fixture scenario
`crew-projects`, mac size, LEAD's crew open). `[` `]` switch designs, `{` `}`
devices. Stop: `prototype/crew-tabs/run stop`.

The scenario: LEAD and W2 run in `release` (initial), W1 in `ledger-app` (a
logo), W3 in `atlas-docs` (initial). "Fixture scenario: baseline" in the
palette gives a crew of one project: every design then draws today's tabs.

| Design | What the tab row draws |
| --- | --- |
| 0 today | the lane dot and the name |
| A every | the project's mark between the dot and the name, on every tab |
| B others | the mark only on members outside the lead's project (the crew title names that one) |
| C lamp | the mark in place of the lane dot; the dot, or the needs-you icon, as its corner badge |
| D groups | the tabs grouped by project, one mark before each group, a hairline between groups |

Every design names the member's project in the tab's title (hover).

Code: `lib/v_crew.luau` (`proto_crew_tabs`), `prototype/crew-tabs/crew-tabs.css`,
hooks marked `PROTOTYPE (crew tabs)` in `roster.luau` and
`prototype/fixture.luau`.

Seen in the sandbox (2026-12-11): mac dark and light, phone dark, all five
designs; baseline (one project) on design B draws no marks.

Not proven:

- The phone presets are a Mac window in the phone shell: not the iPhone's
  touch or CSS cache.
- A crew wide enough to scroll its tab row (`crew-many`) with mixed projects.
- C: the needs-you icon as a badge on a 15 px mark is cramped and overlaps
  the name.
- D breaks Crew.order's rule that the members that need you come first (a
  phone's scrolled-off tab may need you).

Verdict: _(pending)_
