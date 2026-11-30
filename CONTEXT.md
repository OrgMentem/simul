# Simul

Simul shows the omp agents in Tern and what each one needs from you. This
glossary names the agents' relations to each other and to you.

## Agents and their origin

**You**:
The person at Simul. An agent with no recorded parent reports to you.
_Avoid_: user, owner, operator

**Simul** (the pane):
Simul's own pane in a Tern window: the Agents view and the Projects view.
_Avoid_: roster, dashboard

**New agent**:
An agent that you open from Simul. It has no parent; an agent that another
agent opens is spawned.
_Avoid_: start (a turn starts), spawn (an agent spawns), launch

**Spawn**:
One agent opening a new pane with an omp agent in it. A spawn is the only way
an agent gets a parent.
_Avoid_: start, launch, create (a turn starts; an agent is spawned)

**Parent**:
The agent that spawned another agent. An agent has at most one parent, and it
keeps that parent while it lives.
_Avoid_: root, creator, spawner

**Child**:
An agent that another agent spawned. Every worker is a child; a child that
reports to you is not a worker.
_Avoid_: spawn (as a noun), sub-agent, member (name the role; a crew member is any agent of a crew)

**Subagent**:
An omp agent that runs within another agent's pane rather than in a pane of
its own. It has no separate Simul card.
_Avoid_: child, worker

**Job**:
One of omp's background jobs: a command or async task that an agent runs
while its turn goes on. Simul lists jobs beside the agent's subagents.
_Avoid_: run (a run is a command Simul started for you), process

## Who an agent answers to

**Reports to**:
The person or parent agent to whom an agent sends its results and requests for
help. A request that only you can answer stays yours.
_Avoid_: report line, owner, supervisor

**Lead**:
A parent with at least one child that reports to it.
_Avoid_: root, coordinator, supervisor, orchestrator

**Worker**:
A child that reports to its parent.
_Avoid_: member (name the role; a crew member is any agent of a crew), helper, subordinate

**Crew**:
A lead that reports to you, together with every agent below it through
reports-to relations. An agent belongs to at most one crew; messages and agent
waits never make or end one.
_Avoid_: group, team, cluster

**Crew member**:
Any agent of a crew: its lead or one of the workers below it. Use it only
for what holds for the lead and the workers alike, such as a crew card's
tabs; when a sentence means one role, name it (lead, worker, parent, child).
_Avoid_: participant

**Report**:
The result of a child's turn, sent to whoever the child reports to. When a
worker sends its parent no message in that turn after the parent's newest
message, its last message is the report; a turn that failed reports the
failure, so its parent decides what comes next.
_Avoid_: reply (a reply answers a message), result, summary

**Loose child**:
A live worker whose parent closed, or ended a turn with a done report, while
the worker was idle, had no open message with its parent, and was not used in
that turn.
_Avoid_: loose crew, orphan, leftover, stale crew

**Leave crew**:
A worker starting to report to you instead of its lead, because you gave it
work outside the lead's task. A prompt from you alone does not make a worker
leave its crew. The lead's open messages to the worker are cancelled; a later
reply from the worker goes to you, and joining the crew again does not reopen
them. The worker and its lead each get a notice in their stream.
_Avoid_: take over, co-opt, adopt, claim, detach

**Join crew**:
A child that reports to you starting to report to its parent, which then
becomes its lead. Any child can join: one that left a crew, or one spawned to
report to you. The child and its new lead each get a notice in their stream.
_Avoid_: give back, hand back, hand over (close to omp's `/handoff`), attach, assign

## Between agents

**Message**:
Text that one agent sends to another agent. Each message either expects a
reply or does not.
_Avoid_: ask/tell (as message kinds), handoff (omp's `/handoff` compacts an
agent's context), one-shot

**Sender**:
The agent that sends a particular message.
_Avoid_: from, origin

**Turn sender**:
The agent whose message began another agent's current turn.
_Avoid_: started by, from

**Agent wait**:
A pause in one agent's work until another agent supplies a reply or an action.
_Avoid_: dependency, link, bind, wait (Simul's request group of that name asks
you to wait)

**Cancelled message**:
A message that expected a reply from a worker that has since left the
sender's crew. The sender is told the cause in words ("W2 left the crew"),
not by a state name.
_Avoid_: not taken (Simul's label for a message whose receiver never started
on it), dropped, withdrawn

## Cleanup

**Land**:
Complete an agent's assigned work and deliver it in the agreed place. Landing
does not close the agent's pane.
_Avoid_: finish, wrap up, ship, mark as done

**Close**:
End an agent's pane.
_Avoid_: kill, dismiss, remove

**Dismiss**:
Take an agent out of needs you until it changes. Its pane stays open.
_Avoid_: mark as done, done (a turn is done), close, snooze (snooze sets a time)

**Find**:
The field (`/`) that narrows the cards in both views to what you type.
_Avoid_: search, filter

**Cleanup duty**:
The responsibility to land or close a child. It lies with whoever the child
reports to: its parent for a worker, you for any other child.
_Avoid_: ownership, responsibility (alone)

## The projects view

**Layer**:
One kind of fact about every project, with two sides: a source supplies it
(Simul's own agents with their past sessions, Git, Forge, or a layer provider that
you install), and you turn it on with its chip to see it, as a row or a
widget on each project card or as its own card. As in a map, you add layers
from sources and choose which ones show. Repos is a chip too, but it adds
folders, not facts about them.
_Avoid_: lens (Tern's command lenses), integration, source (alone), plugin

**Layer source**:
What supplies one layer: Simul itself for Agents (live agents and past
sessions: an exited agent is the same work, so it is no layer of its own),
Git, Run, Health, Context, Forge and Repos, or a layer provider. Every source
answers in one shape, facts by
folder (`lib/layer_sources.luau`).
_Avoid_: integration, plugin, provider (only for the programs you install)

**Run** (a run):
A command that Simul started for you from the Run layer: a shell in the
project's folder, parked in Tern's deck, that Simul keeps track of until
you close it. A command is what you can run; a run is one start of it.
_Avoid_: process, job (omp's background jobs), task (omp's tool), service

**Fact**:
One short thing a layer says about one folder, such as `●3`, `2 PRs` or
`P0 1`. A layer's facts about one folder are read together.
_Avoid_: bit, badge, chip (a chip turns a layer on)

**Pivot**:
What one card in Projects stands for: a project (cards by project, each
with its agents and the layers' facts about its folder) or a layer (cards
by layer, each with a line for each folder the layer has facts about). The
chips, find and the areas apply to both.
_Avoid_: mode, view (Agents and Projects are the views), layout

**Weight**:
How much a layer's facts about one folder need a look, from 0 to 3. List
and table cards start with **Heaviest first** (Lightest first turned round).
A bars card starts with the fact its bars show.
_Avoid_: priority (a tracker's own word), rank, score, needs you (the lane),
urgent, worst

**Quiet**:
A layer's own call that its facts about one folder need no look from you
now. Cards by layer put the quiet folders together on one line; the layer
decides, not Simul.
_Avoid_: hidden, muted, snoozed (you snooze agents)

**Layer view**:
How one layer shows: its place on a project card (beside the name, a widget
on the header line, a row of its own, or off) and its card in cards by layer
(a list, table or bars, one to three columns wide). The layer suggests it;
your choice in the layer's sheet replaces it.
_Avoid_: style, layout, mode

**Sheet** (of a layer):
The small panel a chip's pen opens, with the layer's view choices.
_Avoid_: settings (Simul's own sheet), config, menu
