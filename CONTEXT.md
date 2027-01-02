# Simul

Simul shows the omp agents in Tern and what each one needs from you. This
glossary names the agents' relations to each other and to you.

## Agents and their origin

**You**:
The person at Simul. An agent with no recorded parent reports to you.
_Avoid_: user, owner, operator

**Simul** (the pane):
Simul's own pane in a Tern window: the Agents view and the Arena view.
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
message, or only one that leaves the parent's request open (a question that
still waits is the exception), its last message is the report; a turn that failed reports the
failure, so its parent decides what comes next.
_Avoid_: reply (a reply answers a message), result, summary

**Released worker**:
A live, idle worker whose lead closed, or ended a turn with a done report,
with no open message between them, whether or not that turn used the worker.
Simul names no state for it. A prompt from you, sent from Simul or typed in
its omp pane (not a `/` command), makes it leave the crew. Its lead's close
does not close it.
_Avoid_: loose, loose child, loose crew, orphan, leftover, stale crew

**Unreported worker**:
A released worker whose live lead never took its report and did not use it in
its last turn: the one worker the crew's member list offers to land.
_Avoid_: unfinished, pending worker

**Leave crew**:
A worker starting to report to you instead of its lead, because you gave it
work outside the lead's task: Leave crew from its menu, or a prompt from you
to a released worker. A prompt to a worker its lead still waits on does not
make it leave its crew. The lead's open messages to the worker are cancelled; a later
reply from the worker goes to you, and joining the crew again does not reopen
them. The worker and its lead each get a notice in their stream.
_Avoid_: take over, co-opt, adopt, claim, detach

**Join crew**:
A child that reports to you starting to report to its parent, which then
becomes its lead. Any child whose parent still runs can join: one that left a crew, or one spawned to
report to you. The child and its new lead each get a notice in their stream.
_Avoid_: give back, hand back, hand over (close to omp's `/handoff`), attach, assign

## Between agents

**Message**:
Text that one agent sends to another agent. Each message either expects a
reply or does not. It is between the two sessions that had it: an agent that goes on
to another conversation (`/new`, `/resume`, `/clear`) neither owes nor waits for it.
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
sender's crew. The sender is told the cause in words ("W2 (pane 12) left your crew …"),
not by a state name.
_Avoid_: not started (Simul's label for a message whose receiver never started
on it), dropped, withdrawn

## Cleanup

**Land**:
Complete an agent's assigned work and deliver it in the agreed place. Landing
does not close the agent's pane.
_Avoid_: finish, wrap up, ship, mark as done

**Close**:
End an agent's pane.
_Avoid_: kill, dismiss, remove

**Mid-turn request**:
A request to you that a working agent makes while its turn goes on: to act
outside the chat (approve a prompt, touch a key, sign in, choose in another
pane) and let it go on. Its card is in needs you until the agent writes more,
gets a message or ends its turn. An answer in the chat is an `ask`, not this.
_Avoid_: interruption, blocker

**Interrupted by a restart**:
What a restart of Tern or the Mac does to an agent in the middle of its work,
when its pane then sleeps. Its card is in needs you until you continue it: omp
goes on where it stopped. The reason's short label is `interrupted`; the card
of a turn that you stop says Stopped.
_Avoid_: cut off, hibernated (an idle pane sleeps too)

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

**Arena**:
The view of your spheres, with two pages: Projects (one card per project)
and Kit (what each bundle holds and who can use it).
_Avoid_: projects view, kit view

## The projects view

**Layer**:
One kind of fact about projects. Turn on its chip to show the facts as a
row or widget on each project card, or as a separate card for that layer.
_Avoid_: lens (Tern's command lenses), integration, source (alone), plugin

**Layer source**:
What supplies facts by folder for one layer: Agents (live agents and past
sessions), Git, Run, Health, Context, Forge, or a layer provider you install.
_Avoid_: integration, plugin, provider (only for the programs you install)

**Run** (a run):
A command that Simul started for you from the Run layer: a shell in the
project's folder, parked in Tern's deck, that Simul keeps track of until
you close it or, after it ended, run its command there again. A command is what you can run; a run is one start of it.
_Avoid_: process, job (omp's background jobs), task (omp's tool), service

**Fact**:
One short thing a layer says about one folder, such as `●3`, `2 PRs` or
`P0 1`. A layer's facts about one folder are read together.
_Avoid_: bit, badge, chip (a chip turns a layer on)

**Pivot**:
What one card in Projects stands for: a project (cards by project, each
with its agents and the layers' facts about its folder) or a layer (cards
by layer, each with a line for each folder the layer has facts about). The
chips, find and the spheres apply to both.
_Avoid_: mode, view (Agents and Arena are the views), layout

**Weight**:
How much a layer's facts about one folder need a look, from 0 to 3. List
and table cards start with **Heaviest first** (Lightest first turned round).
A bars card starts with the fact its bars show.
_Avoid_: priority (a tracker's own word), rank, score, needs you (the lane),
urgent, worst

**Quiet**:
A layer's own call that its facts about one folder need no look from you
now. Cards by layer put the quiet folders together on one line, with the
folders that have nothing to show on a list card. The layer decides what is
quiet, not Simul.
_Avoid_: hidden, muted, snoozed (you snooze agents)

**Layer view**:
How one layer shows: which of its facts go in a project card's header, in its
own row there and on **New agent**, and the shape of its card in cards by layer
(a list, table or bars). The layer suggests it; your choice in the layer's
sheet replaces it.
_Avoid_: style, layout, mode

**Sheet** (of a layer):
The small panel a chip's pen opens, with the layer's view choices.
_Avoid_: settings (Simul's own sheet), config, menu

## Spheres

**Host**:
A computer account on which agents run: this computer, or another one whose
panes your Tern window shows. A project is on one host. Each host has a spheres
file of its own.
_Avoid_: home, server, machine, node

**Sphere**:
A named group of projects for one part of your work or life, with what
agents there get: bundles, and the lists that it denies or allows.
_Avoid_: area (the old name), group, domain, space, workspace

**Projects folder**:
A sphere's own folder: new projects go there, the folders in it join the
sphere, and its `.agents` folder is the sphere's own bundle.
_Avoid_: base, home, root

**Auto-add**:
A sphere's standing order to take every project that matches a folder, a
Git remote such as `github.com/acme/*`, or a marker file such as a kata
project, now and later.
_Avoid_: rule (an omp rule is a bundle item), filter, signal (the fact that it reads)

**Suggestion**:
An auto-add that Simul proposes from the projects in Other, drawn dashed;
you add it or dismiss it.
_Avoid_: recommendation, proposal, inbox

**Placed by hand**:
A project that you put in a sphere or in Other yourself. Auto-adds do not
move it, and Auto gives it back to them.
_Avoid_: pinned (you pin a command), locked, override, manual

**Other**:
The projects in no sphere. A project in Other by hand gets no bundle, but
it keeps its own denies and the denies of every sphere whose automatic match still holds it.
_Avoid_: no area, unplaced, uncategorized

**Project**:
A folder that Simul shows as one card in Projects, with its agents and the
layers' facts about it.
_Avoid_: repo (a project need not be one), workspace, directory

**Discovery**:
The setting for which folders Simul shows as projects besides those where
agents ran: repositories active in the last 7 or 30 days, or none.
While the setting is on, a sphere can choose its own: none, Git repositories, or each folder directly
in its projects folder at any age.
_Avoid_: repository cards (the old row's name), autodiscovery, scan

**Repository card**:
The card of a project that only Discovery shows: a repository, or a folder of
a sphere set to Folders, where no agent runs. In Other these cards fold behind "N repositories".
_Avoid_: repo card, suggestion

**Edit spheres**:
The mode of Projects in which you move projects between spheres, add or
remove auto-adds, and open a sphere's sheet. It changes settings only,
never the disk.
_Avoid_: Arrange (design E's name), edit mode, organise

**Move** (to a sphere):
Putting a project in another sphere or in Other. It changes settings only,
and Undo takes it back.
_Avoid_: place, assign, file, move folder (that is the disk)

**Folder move**:
Moving a project's folder on disk with `omp mv`, with its sessions. The
button that opens its review says "Move folder" ("Move folder to …", "Move
folder when it finishes"). The review names both folders, and its button
starts the move. Undo cannot take it back.
_Avoid_: move (alone), relocate, rename

**Move to project**:
Moving one agent's omp session to another project, with a restart, and its
tab to that project's Tern session. The files stay. The same list can move
only the tab, to the Tern session of the project that the agent is in.
_Avoid_: move (alone), move folder (that is the disk)

**Bundle**:
A folder of agent items (skills, subagents, rules, commands, MCP servers, extensions) that sessions
load. Every sphere that holds a project gives its own bundle and the
bundles that it also uses.
_Avoid_: pack, profile, plugin

**Also use**:
The other spheres' bundles that a sphere's agents get as well as its own.
_Avoid_: inherit, import, include

**Kit**:
The page of Arena that shows every bundle's items and which spheres'
agents can use each one. There you move items between bundles, deny an
item in a sphere, edit its fields or delete it.
_Avoid_: bundle editor, kit out, reach

**Kit folder**:
An optional folder where Simul keeps the bundles you give it and the
Shelf, so you can keep them in Git; the spheres file can live there too.
Kit shows more than it holds: global and Learned items, and bundles
managed elsewhere.
_Avoid_: store, repo, registry

**Managed elsewhere**:
A bundle that Simul does not write, because you keep it with another tool
or by hand. Kit shows where omp loads its items. You can deny them per
sphere. Use your tool to change its files.
_Avoid_: external, read-only, locked (a lock marks a restricted list)

**Shelf**:
A bundle that no sphere gets. **Move to… › Shelf** puts an item there.
**Delete** sends an item directly to the Trash from any writable bundle.
_Avoid_: trash (the macOS Trash), archive, disabled

**Learned**:
The skills that agents wrote for themselves while they worked. Every agent
gets them until you move one into a bundle or delete it; a sphere can
deny one.
_Avoid_: managed (omp's word and its folder's name)

**List**:
A named set of items that you define, each with its kind (`model:`,
`provider:`, `tool:`, `mcp:`, `skill:`, `rule:`, `agent:`, `extension:`) and a pattern;
one list can mix kinds. A sphere denies or allows a list; a bundle never does.
_Avoid_: limit, grant, group, policy

**Restricted list**:
A list whose items agents can use only where a sphere allows it; a lock
marks it. An item that no restricted list takes is open until a deny takes
it.
_Avoid_: private list, gated list, allow list

**Allow**:
A sphere's choice to open a restricted list to its agents. A project gets
the allows of the first sphere in match order and any spheres tied with it.
_Avoid_: grant, enable, permit

**Deny**:
A sphere's or a project's choice that agents there cannot use what a list
takes. A project gets its own denies and those of every sphere that holds it, and a deny always wins over
an allow.
_Avoid_: limit, block ("blocked" is an agent's reason), remove (the old file's key)

**Focus**:
Apple's Focus. Simul follows it to choose which spheres show; it never
changes what agents get.
_Avoid_: mode (in text), lens

**Shown spheres**:
The spheres that Simul shows now: Follow Focus, All, or the ones you choose.
_Avoid_: focus (for Simul's own choice), scope, view

**Preset** (planned):
What one run adds for an agent: a model, more bundles, more denies. It
belongs to the run, not to a sphere.
_Avoid_: role, profile
