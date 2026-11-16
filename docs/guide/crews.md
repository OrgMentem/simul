# Crews

**The crew rule** (0.120.0; words in `CONTEXT.md`). A crew is a lead that
reports to you, together with every agent below it through *reports to*:
the workers it spawned with the omp `spawn` tool and `reports_to: "me"`,
their own workers, and so on. Radar reads each agent's spawn lineage from
its omp feed (`lineage`, keyed by omp session), so a lead that resumed in
another pane keeps its crew. Messages and waits never make or end a crew;
they only place agents in lanes: an awaited handoff still puts the sender
under its receiver, a silent finish still becomes `finished without
replying`, and an idle receiver still has 60 seconds to take the work.
A worker whose lead closed is in no crew. An agent that nothing spawned,
or one started before 0.119.0, reports to you and is in no crew: Radar
never guesses a parent.

A worker's menu has **Leave the crew (it reports to you)**; a spawned
agent that reports to you has **Join its parent's crew**. The choice is
kept in one kv key per omp session (`reports_v1.<session>`, so two windows
never merge one map) and counts while it is newer than the spawn. Leaving
cancels the lead's messages to the worker that are open at the tap: the
row lists them (handoff ids, or times for legacy handoffs), every
reconciliation drops them (host and windows), and the list stays after the
worker joins again. A message the lead sends after the tap stays.

The host keeps unresolved handoffs in `links_v1`, with one writer through
`lib/kv.luau`. A reply can start another turn without losing the root's
other outstanding handoffs. A taken edge resolves after its receiver's
turn ends, unless the sender still awaits a reply. Entries expire after
24 hours. The ledger also keeps prompt provenance so a closed edge cannot
return from an unchanged turn's handoff list.
Prompt origins stay unresolved until matching handoff facts arrive; the
host uses pane titles to match a named sender. Shared window merges include
the ledger and refresh when its links change.

Crew needs follow the same cache-ranked queue as individual agents.
An expiring cache comes before a cold cache, even when the cold cache has
an earlier deadline. A search matching any member keeps the whole crew
card; the projects view still filters individual agent rows.

The optional schema-1 feed field `turn.hands` carries every target in the
current turn. Transcript parsing supplies the same list when that field
is absent. Both paths retain the prompt-start time. See [the feed contract](https://github.com/OrgMentem/simul/blob/main/omp/FEED.md).
