# Prototype: project marks on crew tabs

Question (user, 2026-12-11): "if members of a crew card run from different
projects we should probably show the project icon on their tabs."

Run: `prototype/crew-tabs/run` (sandbox `crewtabs`, fixture scenario
`crew-projects`, mac size, LEAD's crew open). `[` `]` switch designs, `{` `}`
devices. Stop: `prototype/crew-tabs/run stop`.

The scenario: LEAD and W2 run in `release` (initial), W1 in `ledger-app` (a
logo), W3 in `atlas-docs` (initial). "Fixture scenario: baseline" in the
palette gives a crew of one project: every design then draws today's tabs.

Round 2 (the user: "shouldnt we match card headers?"): the round-1 designs
(a mark beside the dot, a mark as the lamp, tabs grouped by project) were new
layouts. Each design now reuses the card header's own mark (Card.head_parts:
the project tile with its reason or spinner badge), scaled to the 24 px tab.

| Design | What the tab row draws |
| --- | --- |
| 0 today | the lane dot and the name |
| A every | the header's mark in place of the lane dot, on every tab |
| B others | the header's mark on members outside the lead's project; the dot on the rest |

Every design names the member's project in the tab's title (hover).

Code: `lib/v_crew.luau` (`proto_crew_tabs`), `prototype/crew-tabs/crew-tabs.css`,
hooks marked `PROTOTYPE (crew tabs)` in `roster.luau` and
`prototype/fixture.luau`.

Seen in the sandbox (2026-12-11): mac dark and light, phone dark, all three
designs; baseline (one project) on round 1's design B drew no marks.

Not proven:

- The phone presets are a Mac window in the phone shell: not the iPhone's
  touch or CSS cache.
- A crew wide enough to scroll its tab row (`crew-many`) with mixed projects.
- The badge's ring is the card's colour (`--_a`), not the tab's.

Verdict: _(pending)_
