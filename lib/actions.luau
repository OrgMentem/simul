--!strict
-- Window-side actions for one roster (wave 2, Actions slice). Reads the block's
-- outbox, checks identity and state again, acts, and writes acks with
-- dispatch records (lib/contracts.luau). Acts: jump, dismiss, read, send
-- (cx.agents:ask to an idle agent; to a working omp its steer or follow-up
-- through its composer; never to waiting_input), answer (the ask dialog open in the
-- agent's pane, through lib/ask.luau's events), interrupt, close
-- (cx.agents:stop; a parked agent through `tern close`, which reaches a pane
-- in no tab that no window call does; a background agent through `tern close
-- --window`), start (omp in a new tab without focus, its first message
-- through `ask` at once, then cx.layout:move_to_new_tab into the project's
-- session without focus), resume (omp on a past session in a new tab, moved
-- the same way), bring (a background agent's pane closes in its closed
-- window, then omp resumes its session in a new tab here), unpark, restart,
-- full text, settings. A send, an answer or an interrupt that reaches its
-- agent clears Tern's own alert for it (`verbs.seen`), as a dismissal does.
--
-- The module is pure apart from the callbacks in `Ctx`; it keeps only a little
-- memory per window half (what it already asked, the text of a send that waits
-- for its `ask`, the acks it made). A reload gives a new half and new memory, so
-- it can adopt only dispatch records still present in kv.

local Ask = require("./ask")
local C = require("./contracts")
local Commands = require("./commands")
local Feed = require("./feed")
local SendGuard = require("./send_guard")
local Model = require("./model")
local OmpWords = require("./omp_words")
local Spill = require("./spill")
local StartOptions = require("./start_options")
local trim = require("./trim")
local simul = require("./simul")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Actions = {}

-- The read of a pane's transcript region that a command's display words
-- start from: its top-level nodes (ids and roles), as many as Tern gives.
local MAIN_ROWS = { as = "table", root = "main", depth = 1, nodes = 5000 }

-- The calls that reach agents and panes. The window builds them from the
-- callback's fresh `cx` (cx.agents:ask, transcript, interrupt, stop;
-- cx.layout:new_tab for `open`; cx.layout:move_to_new_tab; the listed agent's
-- `delivery_error`), or from fixture.verbs in the fixture. A call that raises
-- returns false and the error.
-- The end of an act that a process does; `cx`: a window to act in; `panes`:
-- the panes a restart left its agents in.
export type ActDone = (ok: boolean, why: string?, cx: any?, panes: { number }?) -> ()

-- What the start of a new project gives Kit to write: the bundles to add to its folder's entry, and the
-- ones to take off it.
export type Bundles = { use: { string }, stop: { string } }

export type Verbs = {
	-- `rewound`: the prompt a rewind gave back to omp's composer that the
	-- text stands for (lib/rewound.luau `Rewound.key`), which then does not
	-- come back after it. `resend`: the text is a resend's edit
	-- (lib/resend.luau), which goes only while omp holds that rewind. The
	-- third value is true when Tern holds the text for a pane that is not
	-- ready (`try_ask`'s "queued"), where it can still fail (`held_prompt`).
	ask: (cx: any, pane: number, text: string, literal: boolean?, rewound: string?, resend: boolean?) -> (boolean, string?, boolean?),
	-- omp's own paths for text while it works, through its composer (whatever
	-- is typed there stays): `steer` is its ⏎, which omp takes at its next
	-- step; `follow_up` its ⌃Q, which waits in omp's queue until the turn
	-- ends. Tern accepts a prompt mid-turn, but `ask` does not let us
	-- choose between these two actions.
	steer: (cx: any, pane: number, text: string, rewound: string?) -> (boolean, string?),
	follow_up: (cx: any, pane: number, text: string, rewound: string?) -> (boolean, string?),
	-- omp's Edit on its queue (`queue.edit`, its ⌥↑), which gives back its
	-- newest queued message, only when that message is `text`; the composer
	-- then gets back what was typed there, so the text leaves omp altogether.
	recall: (cx: any, pane: number, text: string) -> (boolean, string?),
	-- omp's Edit & resend on its newest user message, when that message is
	-- `text` as the card shows it (a cut one ends in "…"): omp goes back to
	-- before the message (omp 19.4 in a new session, omp 19.5 on a new
	-- branch of the same one) and puts it in its composer.
	edit_turn: (cx: any, pane: number, text: string) -> (boolean, string?),
	-- The rewind page (lib/rewind_page.luau), on omp's own rewind page in
	-- the agent's pane: `rewind_read` opens it (`open`; true third value:
	-- the read waits for it) or, when it shows ("read" third value), leaves
	-- its read to `rewind_poll`, which stores it under `key` for the record
	-- `req` of block generation `gen`; `rewind_do` moves on it (a
	-- node's act or a key: RewindPage.Op) and returns omp's pick before;
	-- `rewind_to` rewinds to omp's pick `pick` on page `sf`, or closes the
	-- page (`cancel`); `rewind_poll` looks at a pending ack's RewindPage.Check.
	rewind_read: (cx: any, pane: number, want: number, key: string, req: string, gen: string, open: boolean?) -> (boolean, string?, (boolean | string)?),
	rewind_do: (cx: any, pane: number, op: any) -> (boolean, string?, string?),
	rewind_to: (cx: any, pane: number, key: string, pick: string?, sf: string?, cancel: boolean?, going: boolean?) -> (boolean, string?, string?),
	rewind_poll: (cx: any, check: any, now_s: number, now_ms: number) -> (string?, string?, any?),
	-- The rewind on the card (lib/rewind_card.luau): its read (the
	-- extension's outline of omp session `session`, stored under `key` for
	-- record `req`), and its rewind or Undo (RC.Ask); that one's third value
	-- is its request's nonce.
	card_read: (cx: any, pane: number, key: string, req: string, gen: string, session: string?) -> (boolean, string?),
	card_to: (cx: any, pane: number, ask: any, session: string?) -> (boolean, string?, string?),
	-- Wakes a pane Tern hibernated for the read `req` under `key`;
	-- `rewind_poll` reads the outline once omp is back (RC.poll_wake).
	card_wake: (cx: any, pane: number, key: string, req: string) -> (boolean, string?),
	-- One look at the wake of a hibernated pane for an act that needs a live
	-- omp (lib/hibernate.luau `step`); the first starts it. `state` starts
	-- empty and is the verb's own. Nil while it goes on, "ready" once omp is
	-- back, or "failed" and why.
	wake: (cx: any, pane: number, state: { [string]: any }, now_s: number) -> (string?, string?),
	-- Whether a pane the list calls awake may sleep: the host's look is up to
	-- 10 s old. It shows no omp composer, was idle long enough for Tern to
	-- hibernate it, or Simul woke it a moment ago (lib/hibernate.luau
	-- `unsure`).
	unsure: (cx: any, pane: number, now_s: number) -> boolean,
	-- Whether the pane is on another host than this Simul.
	remote: (cx: any, pane: number) -> boolean,
	-- Text from the new-agent form for a session it resumed: put after
	-- whatever omp's composer holds, unsent. False while the pane shows no
	-- omp composer yet (omp is still starting), or when the edit failed.
	-- `claim` gets what the composer holds right before the edit; false
	-- from it leaves the composer as it is.
	fill: (cx: any, pane: number, text: string, claim: (held: string) -> boolean) -> (boolean, string?),
	-- omp's `/resume` of the session a rewind left, while omp's composer
	-- still holds the message it gave back (`rewound`, its Rewound.key): omp
	-- opens that session again, and the message leaves its composer.
	undo_rewind: (cx: any, pane: number, rewound: string?, resend: boolean?) -> (boolean, string?),
	transcript: (cx: any, pane: number, last: number) -> { { role: string, text: string } }?,
	interrupt: (cx: any, pane: number) -> (boolean, string?),
	stop: (cx: any, pane: number) -> (boolean, string?),
	-- Clears Tern's own alert for an agent, as if you had looked at its pane
	-- (its inbox entry and tab mark); called after a send, an answer or an
	-- interrupt reached the agent. Never raises.
	seen: (cx: any, pane: number) -> (),
	-- Closes a pane in no tab through the Tern CLI (`tern close`), which acts
	-- in the session daemon and so reaches a pane that Tern lists in no tab
	-- but no window call reaches (move, unpark, arrange, close and the agents
	-- API all refuse one another window parked, and Tern can leave one so
	-- after a daemon replacement). It starts the close and returns at once;
	-- `done` gets its end, and only that tells the roster that the agent is
	-- closed.
	close_parked: (cx: any, pane: number, file: string, idle: boolean, review: C.CloseReview?, done: ActDone) -> (boolean, string?),
	-- omp at its idle prompt in `cwd`, a full path to a folder, with no first
	-- message, as a new tab of the session the user is in, without moving his
	-- focus (`start` then gives it its first message); with `file`, omp
	-- resumes that session (`omp --resume <file>`). Fails when `cwd` is not a
	-- folder. Fresh starts pass their options; resumes leave them unset.
	-- `feed`: `loads_feed` said that the new omp loads Simul's extension.
	open: (cx: any, cwd: string, file: string?, options: StartOptions.Options?, feed: boolean?) -> (number?, string?),
	-- Optional: starts a look whether an omp opened now loads Simul's
	-- extension, which a start on a model or a level needs (lib/start_options.luau);
	-- `done` gets false when it does not, or when that is not known in time.
	loads_feed: ((cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()) -> (boolean, string?))?,
	-- A new project's folder (`cwd`, a full path), made before `open`: false
	-- and why when it exists and holds something, or cannot be made.
	make_folder: (cx: any, cwd: string) -> (boolean, string?),
	-- A temp start's folder: starts a process that makes a new folder for
	-- `stamp` in this user's own temporary folder (lib/new_folder.luau
	-- `temp_argv`) and returns at once; `done` gets the outcome as
	-- `init_repo`'s does, and the folder's full path. False and why when it
	-- did not start.
	make_temp: (cx: any, stamp: string, done: (ok: boolean, why: string?, cx: any?, cwd: string?) -> ()) -> (boolean, string?),
	-- Optional, a sandbox's: starts a check of `cwd` (its real place, links
	-- followed, must be one the sandbox may make) and returns at once; `done`
	-- gets the outcome as `init_repo`'s does. False and why when it did not start.
	guard_folder: ((cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()) -> (boolean, string?))?,
	-- Optional: the session you are in now, which a temp start from it keeps
	-- its agent in while the folder's process runs.
	current_session: ((cx: any) -> number?)?,
	-- Starts `git init` in `cwd` and returns at once; `done` gets its outcome
	-- (and the callback's fresh `cx`) when it ends. False and why when it did
	-- not start.
	init_repo: (cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()) -> (boolean, string?),
	-- Starts Kit's write that gives a new project's folder `cwd` its own bundles
	-- (lib/kit_cli.luau `new_project`) and returns at once; `done` gets the
	-- outcome as `init_repo`'s does. False and why when it did not start.
	use_bundles: (cx: any, cwd: string, bundles: Bundles, done: (ok: boolean, why: string?, cx: any?) -> ()) -> (boolean, string?),
	-- Starts the check whether omp can make a worktree for `cwd`
	-- (lib/new_worktree.luau) and returns at once; `done` gets the outcome as
	-- `init_repo`'s does: false and why when it cannot, or when that is not known.
	can_worktree: (cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()) -> (boolean, string?),
	-- Open a shell tab in `cwd` and focus it. Fails when `cwd` is not a folder.
	shell: (cx: any, cwd: string) -> (number?, string?),
	-- One of omp's own screens (`screen`: "extensions", "context", "model" or
	-- "settings") in `cwd`, as a card over the roster in pane `home`. Fails
	-- when `cwd` is not a folder or `screen` is not a lowercase word. `renew`:
	-- a new roster may take the place of one that Tern floats nothing over.
	omp_screen: (cx: any, cwd: string, screen: string, home: number, renew: boolean?) -> (number?, string?),
	-- Puts the card over the roster in pane `home` away (lib/omp_card.luau).
	close_omp_screen: (cx: any, home: number) -> (),
	-- Tern's git block for the repo that holds `cwd` (a full path), shown: a
	-- git block of this window whose root holds `cwd` comes forward, else a
	-- new one opens, beside agent pane `beside` (its session and tab shown
	-- first) or as a new tab. Desktop windows only (`cx.git`). It starts the
	-- open and returns at once; a failure later says so in a toast.
	git: (cx: any, cwd: string, beside: number?) -> (boolean, string?),
	-- Tern's Files pane (the file tree) for agent pane `pane`'s folder: its
	-- session and tab come forward, it takes the focus and the pane shows,
	-- which lists its folder (also outside a repository). The pane must be in
	-- this window. Desktop windows only (the window half runs there).
	files: (cx: any, pane: number) -> (boolean, string?),
	move_to_new_tab: (cx: any, pane: number, session: number?) -> (boolean, string?),
	-- Optional: moves a pane just opened for `cwd` into its project's session
	-- (lib/project_session.luau), made when none is named like the project,
	-- without a switch of the view. False and why when it is certain at once
	-- that nothing moves; a later failure goes to the log. Also for a pane that
	-- sits in another project's session. `done` gets the end, also a late one.
	to_project: ((cx: any, pane: number, cwd: string, done: ((ok: boolean, why: string?) -> ())?) -> (boolean, string?))?,
	delivery_error: (cx: any, pane: number) -> string?,
	-- What became of a prompt Tern holds: "failed" (and its delivery error),
	-- "gone" (the agent exited, and Tern dropped it), "lost" (the window lost
	-- the pane: it may have the prompt), "typed", "pending" while it is held,
	-- or typed to an agent that reports no work and is not idle yet; nil when
	-- it cannot be told.
	held_prompt: (cx: any, pane: number) -> (string?, string?),
	-- omp's receipts for the submissions of session `session` in pane
	-- `pane` (FEED.md §4.11, written by Simul's omp extension), oldest first:
	-- nil when that session has no fresh feed of that pane's omp, or its
	-- extension keeps no receipts. Optional: without it no omp keeps receipts.
	receipts: ((cx: any, session: string, pane: number) -> { Feed.Receipt }?)?,
	-- The same from the feed the omp in `pane` writes now, whatever its session.
	newest_receipts: ((cx: any, pane: number) -> { Feed.Receipt }?)?,
	-- The session of the omp in `pane` by the feed it writes now; nil unknown.
	session_now: ((cx: any, pane: number, pid: number?) -> string?)?,
	-- Says to the omp in `pane` which session a text is for (lib/send_guard.luau).
	expect: ((cx: any, session: string, pane: number, want: SendGuard.Want) -> ((() -> ())?, string?))?,
	-- What omp did with each /handoff and /compact of session `session` in
	-- pane `pane` (FEED.md §4.12), oldest first, and when the feed was
	-- written: nil, nil when that session has no fresh feed of that pane's
	-- omp; nil and the time when its extension keeps no compaction runs. The
	-- third value is true when the runs come from a 0.391.0 writer, which
	-- keeps only handoffs (lib/feed.luau `Feed.compactions`). Optional.
	compactions: ((cx: any, session: string, pane: number) -> ({ Feed.Compaction }?, number?, boolean?))?,
	-- What omp did with each `/btw <question>` (FEED.md §4.13), with the same
	-- returns as `compactions`. Optional.
	side_runs: ((cx: any, session: string, pane: number) -> ({ Feed.SideRun }?, number?))?,
	-- The live model (`model`), thinking level (`effort`: the feed's
	-- `effort_configured`) and the start of the running turn (`run_started`,
	-- epoch s) of session `session`'s fresh feed of pane `pane`'s omp
	-- (lib/feed.luau `Feed.live_facts`): nil without one. `turn_started` dates
	-- the prompt, not omp's run; only that matches the card's turn marker.
	live_facts: ((cx: any, session: string, pane: number) -> { model: string?, run_started: number?, effort: string?, turn_started: number? }?)?,
	-- A background agent, in a session of the closed window `window`, which no
	-- window call reaches: `bring` closes its pane there through the Tern CLI,
	-- waits for its omp to exit (one omp writes a session file), then opens
	-- `omp --resume <file>` in `cwd` as a new tab here, as `open` does;
	-- `close_background` only closes the pane. Both start and return at once,
	-- and `done` gets their end. `idle`: the pane closes only while a fresh
	-- look shows it not working.
	bring: (cx: any, pane: number, window: string, cwd: string, file: string, idle: boolean, review: C.CloseReview?, done: ActDone, lost: boolean?) -> (boolean, string?),
	close_background: (cx: any, pane: number, window: string, file: string, idle: boolean, review: C.CloseReview?, done: ActDone) -> (boolean, string?),
	-- A fresh read of one agent (nil and an error when the read fails). Actions
	-- calls it right before `ask`, `interrupt`, `stop`, an answer and each
	-- restart target, except on the pane `start` has just opened.
	agent: (cx: any, pane: number) -> ({ state: string, cwd: string, session: number?, omp_session_file: string?, pid: number? }?, string?),
	-- The pane's ask dialog. True means the read of its ask card failed:
	-- nil, or another dialog, is then no proof that the question closed.
	dialog: (cx: any, pane: number) -> (Ask.Read?, boolean?),
	-- One TSP event to the pane's surface (`cx.session:event`).
	event: (cx: any, pane: number, ev: Ask.Event) -> (boolean, string?),
	-- Keys typed into the pane (`cx:run`): omp's dialog reads them as keys
	-- (lib/ask.luau `keys` events).
	keys: (cx: any, pane: number, text: string) -> (boolean, string?),
	-- A read of the pane's surface, `cx.session:surface(pane, opts)` as Tern
	-- answers it (a read with `root` has that node under `main`); nil when the
	-- read fails or the pane has none. Only a command's display words are
	-- read here: its outcome comes from the feed.
	surface: (cx: any, pane: number, opts: { [string]: any }) -> any?,
}

export type Ctx = {
	window: string,
	gen: string, -- this window half's OWNER token
	now: number,
	now_ms: number?, -- tern.now() of this poll (the rewind page's short waits)
	roster_pane: number,
	agents: { any }, -- this poll's simul.Agent rows (after the crew placement, lib/links.luau)
	-- The agents in the sessions of closed windows, as this window last read them.
	background: { C.Background }?,
	home: string?, -- the home folder: a typed `~/…` directory is under it
	verbs: Verbs,
	-- The window's own 0.13 verbs, which the matching acts call:
	dismiss: (cx: any, pane: number, mode: string?, alert: string?, group: { id: string, panes: { number } }?, at: number?, card: simul.Card?) -> (),
	-- You read the agent's needs-you card in Simul (lib/read.luau): its spell
	-- that began at `at` (the card's `since`) in `state` counts as seen
	-- (`simul.mark_read`). False when the window has no such spell.
	mark_read: (cx: any, pane: number, at: number, state: string?, request: number?) -> boolean,
	-- Each target is a { pane, identity } the restart sheet froze when it opened.
	-- `idle`: one tap's restart, which stops no turn (as a feed update). Raises
	-- when none can start; else `done` gets the end of them all.
	restart: (cx: any, targets: { { pane: number, identity: C.Identity, stops: string? } }, reason: "feed"?, idle: boolean?, done: ActDone) -> (),
	-- Moves an idle agent's omp session to the folder `to`, and restarts it
	-- there (lib/session_move_window.luau); `done` gets the end and its pane.
	-- Optional: a fixture moves none.
	session_move: ((cx: any, pane: number, session: string, to: string, done: ActDone) -> (boolean, string?))?,
	unpark: (cx: any, pane: number, file: string?) -> boolean,
	close_review: ((file: string, pane: number) -> C.CloseReview?)?,
	settings: (cx: any, name: string, value: any, base: string?, change: C.ActionChange?) -> (),
	-- One error toast (text, then the cause as the sub line); optional.
	toast: ((cx: any, text: string, sub: string?) -> ())?,
	-- Stores the resumed session's edit or clipboard claim for launch `id`:
	-- in its ack while that waits, and in the kept messages when
	-- they hold it (`kept`). False when the mark could not be stored.
	claim_fill: ((id: string?, kept: boolean) -> boolean)?,
	-- Puts text on the clipboard (`cx:copy`): a resumed session's message
	-- that omp never took goes back to you there (optional).
	copy: ((cx: any, text: string) -> ())?,
	-- Handles this roster's records now (a `git init` ended): optional.
	wake: ((cx: any) -> ())?,
	-- An answer's events went to the dialog in this pane: the window reads
	-- it again soon, as its next question shows there (optional).
	answered: ((cx: any, pane: number) -> ())?,
	-- An answer waits for omp to draw a step (a form's answers in one go, a
	-- field's text): the window reads the pane again soon and handles the
	-- roster's records then (optional).
	waiting: ((cx: any, pane: number) -> ())?,
	-- The plugin's data folder and a read of a file there (at most
	-- `max_bytes`; nil when it fails): a long text beside the outbox
	-- (lib/spill.luau). Without them such a record fails.
	data: string?,
	read: ((path: string, max_bytes: number) -> string?)?,
	-- False until a poll of this window half has built `agents`: a record
	-- that names an agent waits for that list (nil: it exists).
	listed: boolean?,
}

type Message = { role: string, text: string }

local FINAL: { [string]: boolean } = {
	done = true,
	refused = true,
	failed = true,
	sent = true,
	not_sent = true,
	not_delivered = true,
	unconfirmed = true,
}

-- What one new ack may add to the ack key's bytes: a send's dispatch record with
-- twelve fingerprints is about 800. The check runs before the effect, so the
-- effect never happens for an ack the key could not hold.
local ACK_RESERVE = 1536

-- Memory of this window half ----------------------------------------------------
-- One table each for every roster this half serves (home and `all_windows`
-- rosters alike): keys are action ids and draft ids, and both begin with
-- their roster's pane (`<roster pane>.<block gen>.<counter>`), so `handle`
-- forgets only its own roster's entries (`prune`), and the window forgets a
-- roster's entries once it stops serving it (`Actions.forget`).

-- Dispatches this half has called `ask` for (by draft id).
local asked: { [string]: boolean } = {}
-- Drafts this half has built a dispatch for: a draft never gets a second one.
local dispatched: { [string]: boolean } = {}
-- The text of a send between its `sending` ack and its `ask`; the dispatch
-- record holds only a fingerprint.
local pending_text: { [string]: string } = {}
-- The ack made for each record, so a record whose ack did not reach the key (a
-- failed write) gets the same ack again, never a second effect.
local memo: { [string]: C.Ack } = {}
-- Receipt order stays in memory: a look with no new evidence needs no write.
local probed: { [string]: number } = {}
-- Dispatches no longer in either key. Any roster's pass can retire them,
-- even if their own roster has since closed.
local retired: { [string]: boolean } = {}
-- A closed roster leaves a claim and a draft id, not an ack to replay.
-- In particular, a stale `sending` key must not recover a queued ack.
local forgotten: { [string]: C.Ack } = {}
-- The starts that wait for `git init` (by record id): what to open once it
-- ends, and how it ended.
-- `stage`: the step whose process runs (a sandbox's `guard`, `git`, `kit`, then
-- `feed`), or `ready` for a folder that needs none before `feed`;
-- `owner`: the roster pane whose record it is; `session`: the session the start came from, which a project-less folder's
-- tab goes back to; `final`: the ack once the start ended, replayed until the
-- block consumes it (a lost write must not turn a started agent into a
-- failure). An entry whose record left the outbox is dropped (`handle`).
type Making = {
	owner: number, cwd: string, prompt: string, options: any, git: boolean, session: number?,
	-- The tab is open. Its first command waits for omp's composer.
	pane: number?, opened: number?,
	-- A start in an existing folder that asks for a worktree: the check whether omp can make one.
	worktree: boolean?,
	-- What `loads_feed` said, once it ended.
	feed: boolean?,
	-- A temp start's stamp; `cwd` is the folder `make_temp` made, once it ended.
	temp: string?,
	-- A new project's own bundles, which Kit writes before omp opens and reads them.
	bundles: Bundles?,
	stage: string, result: { ok: boolean, why: string?, cwd: string? }?, final: C.Ack?,
	-- When (`ctx.now`) a pass began the next step. It stays only if Tern stopped
	-- the pass in it (`cut_short`), which nothing else tells.
	began: number?,
}
local making: { [string]: Making } = {}
-- When (`ctx.now`) this half began each start and resume (by record id), until
-- it returned: one that stays was stopped by Tern, as `Making.began`.
local begun: { [string]: number } = {}
-- How long after that it counts as stopped.
local CUT_S = 10
-- The closes, brings and restarts whose process has not ended, by record id;
-- and how long one may take before its end counts as unknown (longer than each
-- process's own limit).
type LateResult = { ok: boolean, why: string?, panes: { number }? }
local late_acts: { [string]: { pane: number?, result: LateResult?, wait_s: number? } } = {}
local LATE_WAIT_S = 90
-- A move to another project restarts omp, and takes steps before and after it
-- (lib/session_move_window.luau TOTAL_MS); under the 120 s after which a roster
-- of another window stops waiting.
local MOVE_WAIT_S = 115
-- When (`ctx.now`) each answer's text that waits for omp's field first waited.
local waits: { [string]: number } = {}
type FormFocus = { original: number, expected: number, previous: number? }
-- `final`: its ack is made. The entry stays until a pass reads that ack in
-- the key, so a failed write is tried again after the roster moved too.
type FormProgress = Ask.Progress & { at: number, pane: number, window: string?, ask: string, sf: string?, focus: FormFocus?, final: boolean? }
local forms: { [string]: FormProgress } = {}
-- The first message of each agent this half started (by pane), and when it
-- went, while omp may still refuse it (`watch_starts`); `seen`: Tern listed
-- the agent; `typed`: Tern gave it the message.
local starts: { [number]: { text: string, at: number, seen: boolean?, typed: boolean? } } = {}
-- The text each resumed session's composer gets (by pane), and when its
-- resume went, while omp starts (`watch_starts`). `id`: its launch's record;
-- `kept`: the data folder holds it; `claimed`: marked there as going in;
-- `recovered`: an earlier load marked it, so it may be in omp already.
-- `receipt`: the same mark as Ack.resume_receipt. Older claims lack one.
type Fill = { text: string, at: number, id: string?, kept: boolean?, claimed: boolean?, recovered: boolean?, receipt: string? }
local fills: { [number]: Fill } = {}
-- Whether `fills` changed since `Actions.fills_saved` last kept it.
local fills_dirty = false

-- How long an answer's text waits for omp to open its field, in seconds
-- (whole seconds of `ctx.now`: 3 to 4 s).
Actions.WAIT_S = 4
-- How long a form's answers in one go may take, from its first step to omp's
-- Submit: a few reads per tab (each 40 to 300 ms), and omp's Submit check.
Actions.FORM_S = 20
-- How long a new agent's first message is watched for omp's refusal: Tern
-- holds it until omp can take it, which a slow start delays.
Actions.START_WATCH_S = 120
-- When Kit's write of a new project's bundles has surely ended: longer than the
-- process's own limit (lib/kit_cli.luau PROJECT_MS), which holds over a reload.
Actions.KIT_WAIT_S = 25

-- Forgets everything, as a reload does.
function Actions.reset()
	table.clear(begun)
	table.clear(probed)
	table.clear(retired)
	table.clear(forgotten)
	asked, dispatched, pending_text, memo, making, waits, forms, starts, fills = {}, {}, {}, {}, {}, {}, {}, {}, {}
	late_acts = {}
	fills_dirty = false
end

-- Fingerprints -----------------------------------------------------------------

-- SHA-256 as hex, Tern's native `tern.sha256` (Tern 0.9.22). Tests replace it:
-- the plain `luau` CLI has no `tern`.
Actions.sha256 = function(data: string): string
	return tern.sha256(data)
end

-- A short fingerprint of a text: its length in bytes and the first 64 bits
-- of its SHA-256 in lowercase hex, over the whole text. Surrounding space
-- does not count, Unicode spaces too: omp's composer trims them (JavaScript
-- trim()) before omp's receipts (FEED.md §4.11) name the submission by the
-- same fingerprint.
function Actions.fingerprint(text: string): string
	local body = C.composer_body(text, 1)
	return string.format("%d:%s", #body, string.lower(string.sub(Actions.sha256(body), 1, 16)))
end

-- The fingerprint of a text's words alone (ASCII letter runs of 3 or more,
-- joined by a space), for a text that may hold one of omp's emoticons: omp
-- sends the emoji in its place (`autocomplete/emoji.ts`), which no letter run
-- of either side holds. Nil for a text with no such mark or no word.
function Actions.loose(text: string): string?
	if not (string.find(text, "[:;]['%-]*[()DPpOo|/\\*3]") or string.find(text, "</?3") or string.find(text, "[xX]D")
		or string.find(text, "[8B]%-%)") or string.find(text, "[oO]%.[oO]")) then
		return nil
	end
	local words: { string } = {}
	for word in string.gmatch(text, "%a+") do
		if #word >= 3 then table.insert(words, word) end
	end
	return if words[1] ~= nil then Actions.fingerprint(table.concat(words, " ")) else nil
end

-- Identity ---------------------------------------------------------------------

-- Whether a listed agent still matches what the block saw; why not, otherwise.
function Actions.identity_ok(agent: any?, id: C.Identity): (boolean, string?)
	if agent == nil then
		return false, "the agent is gone"
	end
	if agent.pane ~= id.pane then
		return false, "the agent is gone"
	end
	if agent.cwd ~= id.cwd then
		return false, "its directory changed"
	end
	if agent.session ~= id.session then
		return false, "its session changed"
	end
	if agent.state ~= id.state or agent.since ~= id.since then
		return false, "its state changed"
	end
	return true, nil
end

local function file_session(agent: any?): string?
	local file = if agent ~= nil then agent.omp_session_file else nil
	return if type(file) == "string" then Feed.session_id(file) else nil
end

-- Whether Tern's session file names another omp session than `seen`, the
-- one the block's list showed. False when either is unknown.
local function moved_session(agent: any?, seen: string?): boolean
	local now = if seen ~= nil then file_session(agent) else nil
	return now ~= nil and now ~= seen
end

-- The feed can lead Tern by seconds. Only the process Tern names on the
-- fresh row can overrule its file: a dead writer's feed can be just as new.
local function writer_session(cx: any, ctx: Ctx, pane: number, row: any): string?
	if ctx.verbs.session_now == nil or type(row.pid) ~= "number" or row.pid <= 0 then return nil end
	return ctx.verbs.session_now(cx, pane, row.pid)
end

local function elsewhere(cx: any, ctx: Ctx, pane: number, row: any?, seen: string?): boolean
	if seen == nil or row == nil then return false end
	-- Tern can still name the old file when the active writer has switched.
	-- This matters especially for keys and interrupts: omp cannot guard them.
	local writer = writer_session(cx, ctx, pane, row)
	if writer ~= nil and writer ~= seen then return true end
	if not moved_session(row, seen) then return false end
	local listed = Model.by_pane(ctx.agents, pane)
	return listed == nil or listed.omp_session ~= seen or writer ~= seen
end

-- Whether omp left the session `seen`: the feed read now is another one's, and
-- Tern's session file or omp's own newest feed says the same.
local function left_session(cx: any, ctx: Ctx, agent: any?, seen: string?, source: string?): boolean
	if agent == nil or seen == nil then return false end
	-- A receipt read from the dispatch feed can be ahead of the list.
	local current = source or agent.omp_session
	if current == seen then return false end
	return moved_session(agent, seen)
		or (type(current) == "string" and ctx.verbs.session_now ~= nil and ctx.verbs.session_now(cx, agent.pane) == current)
end

-- A send goes only to an agent at its prompt, or to a working one with a
-- delivery mode (C.Mode).
local NOT_IDLE: { [string]: string } = {
	waiting_input = "answer in its pane",
	working = "the agent is working",
	exited = "the agent has exited",
	parked = "the agent is parked",
}

-- The modes a send carries to the window. `interrupt` never does: the block
-- stops the turn (act `interrupt`) and sends the text once the agent is idle.
local MODES: { [string]: boolean } = { steer = true, follow_up = true }

-- The send's mode, when its payload names a valid one.
local function mode_of(payload: { [string]: any }?): C.Mode?
	local mode = if payload ~= nil then payload.mode else nil
	return if type(mode) == "string" and MODES[mode] then mode :: C.Mode else nil
end

-- Acks -------------------------------------------------------------------------

local function make_ack(ctx: Ctx, status: C.Status, detail: string?): C.Ack
	return { status = status, gen = ctx.gen, at = ctx.now, detail = detail }
end

local function copy_dispatch(d: C.Dispatch): C.Dispatch
	return {
		draft = d.draft,
		pane = d.pane,
		identity = d.identity,
		text_fp = d.text_fp,
		loose_fp = d.loose_fp,
		floor = d.floor,
		floor_here = d.floor_here,
		receipt = d.receipt,
		lost = d.lost,
		deadline = d.deadline,
		gen = d.gen,
		state = d.state,
		mode = d.mode,
		literal = d.literal,
		omp_session = d.omp_session,
		bypass = d.bypass,
		told = d.told,
		rewound = d.rewound,
		resend = d.resend,
		tern_holds = d.tern_holds,
		prompt = d.prompt,
		watch_until = d.watch_until,
		command = d.command,
	}
end

-- Receipts ---------------------------------------------------------------------

-- omp's receipts for the agent in `pane` (FEED.md §4.11), from its
-- session's feed: nil when it has no fresh feed that keeps them.
-- `told`: the feed found at dispatch, while the list names another one.
local function receipts_for(cx: any, ctx: Ctx, pane: number, told: string?): ({ Feed.Receipt }?, string?)
	if ctx.verbs.receipts == nil then return nil, nil end
	local agent = Model.by_pane(ctx.agents, pane)
	local session = if agent ~= nil then agent.omp_session else nil
	local list = if type(session) == "string" then ctx.verbs.receipts(cx, session, pane) else nil
	if list == nil and told ~= nil and told ~= session then return ctx.verbs.receipts(cx, told, pane), told end
	return list, session
end

-- omp's compaction runs for the agent in `pane` (FEED.md §4.12), and when
-- its feed was written: nil, nil when it has no fresh feed; nil and the time
-- when the feed's writer keeps no compaction runs. The third value is true
-- for a 0.391.0 writer, which keeps only handoff runs.
local function compactions_for(cx: any, ctx: Ctx, pane: number, session: string?): ({ Feed.Compaction }?, number?, boolean?)
	if type(session) ~= "string" or ctx.verbs.compactions == nil then
		return nil, nil, nil
	end
	return ctx.verbs.compactions(cx, session, pane)
end

-- omp's side-question runs for the agent in `pane` (FEED.md §4.13), with
-- the returns of `compactions_for`.
local function side_runs_for(cx: any, ctx: Ctx, pane: number, session: string?): ({ Feed.SideRun }?, number?)
	if type(session) ~= "string" or ctx.verbs.side_runs == nil then
		return nil, nil
	end
	return ctx.verbs.side_runs(cx, session, pane)
end

-- The live facts of the agent in `pane`'s fresh feed (`Verbs.live_facts`):
-- nil without one.
local function live_facts_for(cx: any, ctx: Ctx, pane: number): { model: string?, run_started: number?, effort: string? }?
	local agent = Model.by_pane(ctx.agents, pane)
	local session = if agent ~= nil then agent.omp_session else nil
	if type(session) ~= "string" or ctx.verbs.live_facts == nil then
		return nil
	end
	return ctx.verbs.live_facts(cx, session, pane)
end

-- What names a receipt or a run: when omp got it, by the clock that wrote it.
local function stamp(row: { at: number, key: number? }): number
	return row.key or row.at
end

-- When omp got the newest submission of a receipt list (0 for none), or nil
-- for no list: a send's receipt comes after it.
local function newest(list: { Feed.Receipt }?): number?
	if list == nil then
		return nil
	end
	local at = 0
	for _, receipt in list do
		at = math.max(at, stamp(receipt))
	end
	return at
end

-- Dispatch and receipt claims must agree on action order, including
-- counters of different lengths (`.9` before `.10`).
local function action_before(a: string, b: string): boolean
	local pa, na = string.match(a, "^(.*)%.(%d+)$")
	local pb, nb = string.match(b, "^(.*)%.(%d+)$")
	if pa ~= nil and pa == pb then
		return (tonumber(na) :: number) < (tonumber(nb) :: number)
	end
	return a < b
end

-- The ack time advances with the evidence. The send's own time does not.
local function sent_at(d: C.Dispatch): number
	return if d.command ~= nil then d.command.at else d.deadline - C.TIME.receipt_timeout_s
end

-- The feed belongs to the destination pane, not the roster that sent the
-- text. Include the window's other rosters and recently consumed claims.
-- The current pass may have advanced an ack since reading it from the key.
local function other_dispatches(d: C.Dispatch, id: string, acks: { [string]: C.Ack }, visit: (C.Dispatch, boolean, string) -> ())
	local function check(other_id: string, ack: C.Ack)
		local other = ack.dispatch
		if other_id ~= id and other ~= nil and other.pane == d.pane then
			visit(other, not FINAL[ack.status], other_id)
		end
	end
	for other_id, ack in memo do
		check(other_id, ack)
	end
	for other_id, ack in acks do
		if memo[other_id] == nil then check(other_id, ack) end
	end
	-- A forgotten draft can keep its own proof, never reserve new proof.
	for draft, ack in forgotten do
		local other = ack.dispatch
		if draft ~= d.draft and other ~= nil and other.pane == d.pane then
			visit(other, false, draft)
		end
	end
end

-- The receipt that stands for send `d` (ack `id`): the one it claimed
-- before, else the oldest with its fingerprint that omp got after the send's
-- record was made (`floor`) and that no other send to the pane claimed, so
-- equal texts sent close together take one each, in order. With none, the
-- oldest such one with its words (`loose_fp`) that no other send still waits
-- for by its own fingerprint. Nil when there is none (yet), or the claimed
-- one left omp's list.
local function claim(list: { Feed.Receipt }, d: C.Dispatch, id: string, acks: { [string]: C.Ack }, source: string?): Feed.Receipt?
	if #list == 0 then return nil end
	local loose = d.loose_fp
	-- omp timestamps inputs to the millisecond. Two identical inputs in
	-- that millisecond cannot be told apart, even after an earlier claim.
	local function unique(candidate: Feed.Receipt): Feed.Receipt?
		for _, other in list do
			if other ~= candidate and stamp(other) == stamp(candidate) and other.fp == candidate.fp then return nil end
		end
		return candidate
	end
	if d.receipt ~= nil then
		for _, receipt in list do
			if stamp(receipt) == d.receipt and (receipt.fp == d.text_fp or (loose ~= nil and receipt.loose == loose)) then
				return unique(receipt)
			end
		end
		return nil
	end
	-- Receipts follow the process across /new. Only a claim made before
	-- the switch identifies a carried submission. A refusal can first
	-- appear in the new feed, as can the receipt for /new itself.
	local foreign = source ~= nil and d.omp_session ~= nil and source ~= d.omp_session
		and (d.command == nil or not Commands.leaves_session(d.command.text))
	-- The sends that claimed a receipt of each time: two of omp's inputs can share
	-- one millisecond, so a time alone takes no other text's receipt.
	local claimed: { [number]: { C.Dispatch } } = {}
	local feed = d.told or d.omp_session
	local reserved: { C.Dispatch }? = nil
	local awaited: { [string]: boolean } = {}
	other_dispatches(d, id, acks, function(other, pending, other_id)
		if other.receipt ~= nil then
			if other.text_fp ~= d.text_fp and not d.floor_here and d.floor ~= nil and other.receipt <= d.floor then return end
			local at = claimed[other.receipt] or {}
			table.insert(at, other)
			claimed[other.receipt] = at
		elseif pending and not other.tern_holds then
			-- A new session can carry an old receipt over. Its own sends
			-- have first claim on matching receipts after their floors.
			local theirs = other.told or other.omp_session
			if theirs ~= feed and (source == nil or theirs ~= source) then return end
			awaited[other.text_fp] = true
			if other.text_fp == d.text_fp then
				local first, mine = sent_at(other), sent_at(d)
				if theirs ~= feed or first < mine or (first == mine and action_before(other_id, id)) then
					local waiting = reserved or {}
					table.insert(waiting, other)
					reserved = waiting
				end
			end
		end
	end)
	local function later(receipt: Feed.Receipt, send: C.Dispatch): boolean
		return (if send.floor_here then receipt.at else stamp(receipt)) > (send.floor or -1)
	end
	local function available(receipt: Feed.Receipt): boolean
		-- A free composer after a switch can end the wait, but it
		-- cannot identify an unclaimed input as delivered or dropped.
		if foreign and receipt.state ~= "refused" and not (receipt.state == "taken" and receipt.via == "free") then return false end
		local key = stamp(receipt)
		local at = claimed[key]
		if at ~= nil then
			for _, other in at do
				if receipt.fp == other.text_fp or (other.loose_fp ~= nil and receipt.loose == other.loose_fp) then return false end
			end
		end
		-- Rotation can check sends out of order. Count proof even below
		-- our own floor when reserving a receipt for another send.
		local waiting = reserved
		if waiting ~= nil then
			for i, other in waiting do
				if later(receipt, other) then
					table.remove(waiting, i)
					claimed[key] = { other }
					return false
				end
			end
		end
		return later(receipt, d)
	end
	for _, receipt in list do
		if receipt.fp == d.text_fp and available(receipt) then
			return unique(receipt)
		end
	end
	if loose ~= nil then
		for _, receipt in list do
			if receipt.loose == loose and not awaited[receipt.fp] and available(receipt) then
				return unique(receipt)
			end
		end
	end
	return nil
end

-- The acks table to work on: a copy of the valid one, else an empty one. The
-- ack records stay shared until a step replaces one (they are never mutated).
local function working(acks: C.Acks?, ctx: Ctx): C.Acks
	local out: C.Acks = { schema = C.SCHEMA, window = ctx.window, gen = ctx.gen, acks = {} }
	if acks ~= nil and acks.schema == C.SCHEMA and type(acks.acks) == "table" then
		for id, ack in acks.acks do
			out.acks[id] = ack
			-- A reload adopts dispatches read-only. Remember their claims even
			-- if the first outbox we see has already lost their records.
			local d = ack.dispatch
			if d ~= nil and memo[id] == nil then
				memo[id] = ack
				dispatched[d.draft] = true
			end
		end
	end
	return out
end

-- Bytes a string takes in JSON: quotes, backslashes and control characters are
-- escaped (a control character with no short form takes six).
local function escaped(text: string): number
	local quotes = select(2, string.gsub(text, '["\\]', ""))
	local controls = select(2, string.gsub(text, "%c", ""))
	local short = select(2, string.gsub(text, "[\n\r\t]", ""))
	return #text + quotes + short + 5 * (controls - short)
end

-- Approximate encoded size: enough to keep the key inside its budget.
local function size(value: any): number
	local kind = type(value)
	if kind == "string" then
		return escaped(value) + 2
	elseif kind == "table" then
		local total = 2
		for key, item in value do
			total += size(key) + size(item) + 2
		end
		return total
	end
	return #tostring(value)
end

-- Whether the acks table carries another header than this half's: the next
-- write stamps the new window and generation (a reload) or replaces another schema.
local function stale_header(acks: C.Acks, ctx: Ctx): boolean
	return acks.schema ~= C.SCHEMA or acks.gen ~= ctx.gen or acks.window ~= ctx.window
end

-- The size of an ack without its full text, and the size of that text.
local function ack_sizes(ack: C.Ack): (number, number)
	local text = ack.text
	local total = size(ack)
	if text == nil then
		return total, 0
	end
	return total - (size("text") + size(text) + 2), escaped(text)
end

-- Counts and bytes the ack key uses. The ack key's budget has room for one full
-- text on top, so the largest text is left out.
local function usage(map: { [string]: C.Ack }): (number, number, number)
	local count, bytes, texts, largest = 0, 0, 0, 0
	for _, ack in map do
		local base, text = ack_sizes(ack)
		count += 1
		bytes += base + text
		if text > 0 then
			texts += 1
			largest = math.max(largest, text)
		end
	end
	return count, bytes - largest, texts
end

-- Splits a message list into the last assistant message's text, cut at the
-- limit, past omp's resume notice (OmpWords.RESUME_NOTICE). With
-- `newest`, only the newest assistant message counts (an agent that waits on
-- a dialog: the text it asked with, or none).
local function last_assistant(messages: { Message }, newest: boolean?): (string?, boolean)
	for i = #messages, 1, -1 do
		local message = messages[i]
		if newest and message.role == "assistant" and (type(message.text) ~= "string" or trim(message.text) == "") then
			return nil, false
		end
		if message.role == "assistant" and type(message.text) == "string" and trim(message.text) ~= "" and trim(message.text) ~= OmpWords.RESUME_NOTICE then
			-- The footer belongs to omp's final assistant node, even when that
			-- node has no reply. Do not substitute an earlier message for it.
			local text = C.without_omp_turn_usage(message.text)
			local limit = C.LIMIT.full_text
			if #text <= limit then
				return text, false
			end
			-- By bytes, on a UTF-8 boundary: back off while the byte after the
			-- cut continues a character.
			local at = limit
			while at > 0 and bit32.band(string.byte(text, at + 1) or 0, 0xC0) == 0x80 do
				at -= 1
			end
			return string.sub(text, 1, at), true
		end
	end
	return nil, false
end

local ASLEEP = "Tern hibernated the agent just now: try again"

-- A fresh read of one agent against what the block saw. A send needs the agent
-- at its prompt (or, with `working_ok`, working: a send with a mode); the
-- other verbs need the state the identity names. The fresh read has no state
-- start, so the listing's `since` check stays with `identity_ok`. Returns the
-- fresh state too. A pane Tern hibernated reports idle, but only a prompt
-- through `cx.agents:ask` (`wakes`) reaches it: Tern keeps the prompt, wakes
-- the pane and sends it once omp is ready. Keys, slash commands and omp's own
-- actions need the live pane: `handle` wakes it for them first (`needs_wake`).
local function fresh_ok(cx: any, ctx: Ctx, pane: number, identity: C.Identity, to_idle: boolean, working_ok: boolean?, wakes: boolean?): (boolean, string?, string?, any?)
	local now, err = ctx.verbs.agent(cx, pane)
	if now == nil then
		return false, err or "the agent could not be read", nil
	end
	if to_idle then
		local listed = Model.by_pane(ctx.agents, pane)
		if not wakes and listed ~= nil and listed.sleep == "asleep" then
			return false, ASLEEP, now.state
		end
		local blocked = if working_ok and now.state == "working" then nil else NOT_IDLE[now.state]
		if blocked ~= nil then
			return false, blocked, now.state, now
		end
		if now.state ~= "idle" and now.state ~= "working" then
			return false, "its state changed", now.state, now
		end
	elseif now.state ~= identity.state then
		return false, "its state changed", now.state
	end
	if now.cwd ~= identity.cwd then
		return false, "its directory changed", now.state
	end
	if now.session ~= identity.session then
		return false, "its session changed", now.state
	end
	return true, nil, now.state, now
end

-- Drops from a memory table what roster `mine` (its pane and a dot, the
-- prefix of its ids) no longer holds in its outbox. Another roster's entries
-- stay: its outbox is not the one read, and a send of it that waits between
-- its `sending` ack and the next `dispatch` must keep its text and its ask.
local function prune(memory: { [string]: any }, keep: { [string]: boolean }, mine: string)
	for key in memory do
		if not keep[key] and string.sub(key, 1, #mine) == mine then
			memory[key] = nil
		end
	end
end

-- The wakes under way (`act_awake`), by record id: omp's session when the wake
-- began, and what `verbs.wake` keeps.
local wakes: { [string]: { session: string?, state: { [string]: any } } } = {}

-- Whether a form's answers from this roster are on their way: some steps are
-- in omp, and its final ack is not yet read back from the key (`act_form`).
-- The second result names the window the block takes the answer from.
-- At wind-down, an older block's unaddressed record may never come back
-- here. Release it at its deadline without writing another home's ack. A
-- final ack is released once the block no longer waits for it.
function Actions.forming(roster_pane: number, leaving_at: number?): (boolean, string?)
	if next(forms) == nil then return false, nil end
	local mine = tostring(roster_pane) .. "."
	for id, progress in forms do
		if string.sub(id, 1, #mine) == mine then
			local limit = if progress.window == nil then Actions.FORM_S
				elseif progress.final then C.TIME.list_stale_s else math.huge
			if leaving_at ~= nil and leaving_at - progress.at >= limit then
				forms[id] = nil
			else
				return true, progress.window
			end
		end
	end
	return false, nil
end

-- The remote ack key went away. The roster may return, so keep the
-- answers for replay, but let other rosters expire finished dispatches.
function Actions.retire_remote(roster_pane: number, held: C.Acks?)
	local mine = tostring(roster_pane) .. "."
	-- After a reload the key can be the only copy of a claim.
	if held ~= nil then
		for id, ack in held.acks do
			if ack.dispatch ~= nil and memo[id] == nil then memo[id] = ack end
		end
	end
	for id, ack in memo do
		if ack.dispatch ~= nil and FINAL[ack.status] and string.sub(id, 1, #mine) == mine then
			retired[id], probed[id] = true, nil
		end
	end
end

-- The window stopped serving this roster (window.luau `wind_down`).
-- Keep its claims for the other rosters, even when it closed before it
-- could consume the ack. A rolled-back outbox cannot submit it again.
function Actions.forget(roster_pane: number)
	local mine = tostring(roster_pane) .. "."
	prune(probed, {}, mine)
	prune(forms, {}, mine)
	for id, ack in memo do
		local d = ack.dispatch
		if string.sub(id, 1, #mine) == mine then
			if d ~= nil then forgotten[d.draft] = forgotten[d.draft] or ack end
			memo[id], retired[id] = nil, nil
		end
	end
	prune(asked, {}, mine)
	prune(dispatched, {}, mine)
	prune(pending_text, {}, mine)
	prune(waits, {}, mine)
	prune(late_acts, {}, mine)
	prune(wakes, {}, mine)
end

-- Acts -------------------------------------------------------------------------

-- Runs one window callback; a raise gives `failed`, the callback's own return
-- (when it is a boolean) tells whether it worked.
local function call(ctx: Ctx, fn: () -> ...any, fail_detail: string?): C.Ack
	local ok, result = pcall(fn)
	if not ok then
		return make_ack(ctx, "failed", tostring(result))
	end
	if result == false then
		return make_ack(ctx, "failed", fail_detail)
	end
	return make_ack(ctx, "done", nil)
end

local function verb_ack(ctx: Ctx, ok: boolean, err: string?): C.Ack
	if ok then
		return make_ack(ctx, "done", nil)
	end
	return make_ack(ctx, "failed", err or "failed")
end

-- Why the images of a text on its way cannot reach the agent, or nil: they go
-- as paths of this machine, and omp drops a mention of a file it does not find
-- without a word.
local function images_refusal(cx: any, record: C.Action, ctx: Ctx): string?
	return if record.payload ~= nil and record.payload.images == true and ctx.verbs.remote(cx, record.pane :: number)
		then "the agent runs on another host, which cannot read a file on this one" else nil
end

-- The first ack may be the only one that survives a reload. Save the exact
-- wire fingerprint and what would prove delivery before the window types.
-- A bare /btw opens history. An older writer may have no runs of this kind.
-- Neither can be recovered from a generic `taken` receipt.
local function prepare_command(cx: any, ctx: Ctx, d: C.Dispatch, agent: C.Agent, text: string): string
	if d.literal or not Model.has_composer(agent) or not C.is_command(text) then
		d.prompt = true
		return text
	end
	local slash, args = Commands.parse(text)
	local name = slash or C.runs_code(text) or "continue"
	local wire = if slash ~= nil then Commands.wire(text) or text else text
	if wire ~= text then
		d.text_fp, d.loose_fp = Actions.fingerprint(wire), Actions.loose(wire)
	end
	if name == "btw" and args == "" then return wire end

	local local_handoff = (name == "handoff" or name == "compact") and Commands.is_local_handoff(wire)
	local compact = (name == "handoff" or name == "compact") and not local_handoff
	local method = if compact then Commands.asked(wire) else nil
	local runs: { any }?, written: number?, legacy: boolean? = nil, nil, nil
	if compact then
		runs, written, legacy = compactions_for(cx, ctx, d.pane, agent.omp_session)
		if legacy and method ~= "handoff" then runs = nil end
	elseif name == "btw" then
		runs, written = side_runs_for(cx, ctx, d.pane, agent.omp_session)
	end
	if runs == nil and written ~= nil then return wire end
	local facts = if name == "continue" or (name == "switch" and args ~= "") then live_facts_for(cx, ctx, d.pane) else nil
	-- A switch to the same model (possibly just a speed change) need
	-- not change anything in the feed, so only its receipt can tell.
	local switch = if name == "switch" and facts ~= nil and not Commands.switch_names(args, facts.model) then facts else nil
	local kind = if local_handoff then "handoff-local" elseif not compact then name
		elseif Commands.is_handoff(name, args) then "handoff" else "compact"
	d.command = {
		name = kind,
		text = string.sub(text, 1, 600),
		at = ctx.now,
		beside = agent.state == "working",
		feed = if compact or name == "btw" then true else nil,
		floor = newest(runs),
		asked = method,
		live = if switch ~= nil then true else nil,
		model = if switch ~= nil then switch.model else nil,
		effort = if switch ~= nil then switch.effort else nil,
		qfp = if name == "btw" then Actions.fingerprint(args) else nil,
		turn_before = if name == "continue" then agent.turn_started else nil,
		run_before = if name == "continue" and facts ~= nil then facts.run_started else nil,
	}
	d.deadline = ctx.now + Commands.wait_s(kind)
	return wire
end

local function act_send(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local text = if payload ~= nil then payload.text else nil
	if type(text) ~= "string" or trim(text) == "" then
		return make_ack(ctx, "failed", "nothing to send")
	end
	local identity = record.identity
	if record.pane == nil or identity == nil or identity.pane ~= record.pane then
		return make_ack(ctx, "not_sent", "the agent changed")
	end
	local agent = Model.by_pane(ctx.agents, record.pane)
	-- A session switch can also change the state. Tell the card which
	-- session it left so an edited retry does not name that session again.
	-- A resend has its own guard (the rewind), which can start a session.
	local seen = if payload ~= nil and payload.rewound == nil and type(payload.omp_session) == "string" then payload.omp_session else nil
	local ok, reason = Actions.identity_ok(agent, identity)
	-- The listing lacks a pid. When it agrees with the card but not Tern's
	-- file, dispatch checks the writer against the fresh row before typing.
	if (moved_session(agent, seen) and (not ok or agent.omp_session ~= seen or ctx.verbs.session_now == nil))
		or (not ok and left_session(cx, ctx, agent, seen)) then
		return make_ack(ctx, "not_sent", "its session changed")
	end
	if not ok then
		return make_ack(ctx, "not_sent", reason)
	end
	-- A working agent takes a send with a mode (omp's steer, follow-up, or
	-- the turn stopped first); an idle one a plain prompt.
	local mode = mode_of(payload)
	local blocked = if mode ~= nil and agent.state == "working" then nil else NOT_IDLE[agent.state]
	if blocked ~= nil then
		return make_ack(ctx, "not_sent", blocked)
	end
	if agent.state ~= "idle" and agent.state ~= "working" then
		return make_ack(ctx, "not_sent", "the agent changed")
	end
	local unseen = images_refusal(cx, record, ctx)
	if unseen ~= nil then
		return make_ack(ctx, "not_sent", unseen)
	end

	local draft = if payload ~= nil and type(payload.draft) == "string" then payload.draft else record.id
	-- A draft this half has dispatched never gets a second dispatch.
	if dispatched[draft] or forgotten[draft] ~= nil then
		return make_ack(ctx, "unconfirmed", "already dispatched")
	end
	local literal = payload ~= nil and payload.literal == true
	if not literal then text = C.reply_text(agent.program, text) end
	local before = newest((receipts_for(cx, ctx, record.pane)))
	local dispatch: C.Dispatch = {
		draft = draft,
		pane = record.pane,
		identity = identity,
		text_fp = Actions.fingerprint(text),
		loose_fp = Actions.loose(text),
		-- omp's receipts so far: the send's own comes after them. With no
		-- feed to read, an older receipt of the same text is not the send's.
		floor = before or (ctx.now - 1),
		floor_here = if before == nil then true else nil,
		deadline = ctx.now + C.TIME.receipt_timeout_s,
		gen = ctx.gen,
		state = "sending",
		mode = mode,
		literal = if literal then true else nil,
		-- A retry or a send after the card's own /new has no guard. Its
		-- receipts still belong to one session, re-read at dispatch.
		omp_session = seen or file_session(agent) or (if not agent.guessed then agent.omp_session else nil),
		bypass = if seen == nil then true else nil,
		rewound = if payload ~= nil and type(payload.rewound) == "string" then payload.rewound else nil,
		resend = if payload ~= nil and payload.resend == true and type(payload.rewound) == "string" then true else nil,
	}
	pending_text[draft] = prepare_command(cx, ctx, dispatch, agent, text)
	dispatched[draft] = true
	local ack = make_ack(ctx, "sending", nil)
	ack.dispatch = dispatch
	return ack
end

local function act_text(cx: any, record: C.Action, ctx: Ctx): C.Ack
	if record.pane == nil then
		return make_ack(ctx, "failed", "unavailable")
	end
	local messages = ctx.verbs.transcript(cx, record.pane, C.TIME.receipt_last)
	local text: string?, was_cut: boolean = nil, false
	if messages ~= nil then
		text, was_cut = last_assistant(messages, type(record.payload) == "table" and record.payload.newest == true)
	end
	if text == nil then
		return make_ack(ctx, "failed", "unavailable")
	end
	local ack = make_ack(ctx, "done", if was_cut then "cut" else nil)
	ack.text = text
	return ack
end

-- A directory typed into the new-agent sheet as a full path: `~` and `~/…` are
-- under the home folder, as Tern's own start expands them, and a trailing
-- slash goes. Nil when it is not a full path: Tern opens a new tab whose
-- folder is not a full path, or is missing, in the home folder, with no error
-- (probed 2026-11-01).
local function full_directory(path: string, home: string?): string?
	local dir = path
	if dir == "~" or string.sub(dir, 1, 2) == "~/" then
		if home == nil or string.sub(home, 1, 1) ~= "/" then
			return nil
		end
		dir = home .. string.sub(dir, 2)
	end
	if string.sub(dir, 1, 1) ~= "/" then
		return nil
	end
	local trimmed = string.gsub(dir, "/+$", "")
	return if trimmed == "" then "/" else trimmed
end

-- A start that did not happen: the ack with the cause. The roster says it
-- once: under the new-agent form's field, or in a toast when that form is
-- no longer open (roster.luau `absorb`).
local function start_failed(ctx: Ctx, why: string): C.Ack
	return make_ack(ctx, "failed", why)
end

-- Tern stopped this half while it opened an agent (a busy Mac: a hook has 50 ms
-- of its own), so the tab may be there. Trying again could open a second one.
local function cut_short(ctx: Ctx): C.Ack
	local ack = make_ack(ctx, "failed", "Tern stopped Simul while it opened the agent. Look for the agent before you try again.");
	(ack :: any).unknown = true
	return ack
end

-- Runs a start or a resume (`run`) once: a record that an earlier pass began and
-- did not end opens nothing more. Nil: that pass may still run.
local function once(cx: any, record: C.Action, ctx: Ctx, run: (any, C.Action, Ctx) -> C.Ack): C.Ack?
	local at = begun[record.id]
	if at ~= nil then
		return if ctx.now - at > CUT_S then cut_short(ctx) else nil
	end
	begun[record.id] = ctx.now
	local ack = run(cx, record, ctx)
	begun[record.id] = nil
	return ack
end

-- omp opens in the folder, takes a plain prompt through `ask`, and its tab
-- moves to the project's session (`to_project`). A temp agent's folder
-- belongs to no project: `temp` holds the session its start came from (nil
-- when unknown), where its tab goes back to when you switched away while the
-- folder was made.
local function launch(cx: any, ctx: Ctx, id: string, cwd: string, prompt: string, options: any, temp: { session: number? }?, feed: boolean?): C.Ack
	local pane, err = ctx.verbs.open(cx, cwd, nil, options, feed)
	if pane == nil then
		return start_failed(ctx, err or "the agent did not open")
	end
	local text = C.reply_text("omp", prompt)
	local command = C.is_command(text)
	if command then
		-- A command can finish without a turn. Tern would keep an `ask`
		-- pending and reject the next prompt. Keep the form's record until
		-- the new pane has a composer instead.
		making[id] = {
			owner = ctx.roster_pane, cwd = cwd, options = options, git = false, stage = "composer",
			prompt = Commands.wire(text) or text, pane = pane, opened = ctx.now,
		}
	else
		local ok, why = ctx.verbs.ask(cx, pane, prompt)
		if not ok then
			ctx.verbs.stop(cx, pane)
			return start_failed(ctx, why or "the first message did not go")
		end
		-- omp may refuse it yet (no key for its model, a login that expired).
		starts[pane] = { text = prompt, at = ctx.now }
	end
	if temp ~= nil then
		if temp.session ~= nil and ctx.verbs.current_session ~= nil and ctx.verbs.current_session(cx) ~= temp.session then
			ctx.verbs.move_to_new_tab(cx, pane, temp.session)
		end
	elseif ctx.verbs.to_project ~= nil then
		ctx.verbs.to_project(cx, pane, cwd)
	end
	if command then return make_ack(ctx, "making", "composer") end
	return make_ack(ctx, "done", tostring(pane))
end

-- The tab already exists. A reload or a callback cut short during submission
-- must not type the command a second time.
local function uncertain_start(ctx: Ctx): C.Ack
	local ack = start_failed(ctx, "The agent opened. Check its pane before you send the command again.");
	(ack :: any).unknown = true
	return ack
end

local function first_command(cx: any, ctx: Ctx, wait: Making): C.Ack?
	local pane = assert(wait.pane)
	if ctx.now - assert(wait.opened) >= Actions.START_WATCH_S then
		return start_failed(ctx, "The agent opened but showed no message field. The command did not go")
	end
	if simul.composer(ctx.verbs.surface(cx, pane, simul.DOCK_READ)) == nil then return nil end
	wait.final = uncertain_start(ctx)
	local ok, why = ctx.verbs.steer(cx, pane, wait.prompt)
	if not ok then return start_failed(ctx, why or "the first command did not go") end
	starts[pane] = { text = wait.prompt, at = ctx.now, typed = true }
	return make_ack(ctx, "done", tostring(pane))
end

-- Whether a start must know if its omp loads Simul's extension. An older
-- answer does not do: the config can change between two starts.
local function asks_feed(ctx: Ctx, options: any): boolean
	if ctx.verbs.loads_feed == nil or type(options) ~= "table" then return false end
	local role, thinking = StartOptions.choice(options)
	return role ~= nil or thinking ~= nil
end

-- A start that waits, step by step; `wait.stage` is the step that just
-- ended (`start`, a sandbox's `guard`, `temp`, `git`, `kit` or `feed`). A temp start's
-- folder is made new by a process (`make_temp`), and omp opens in the folder
-- it names. Otherwise a sandbox's `guard_folder` runs first; then the folder
-- is made; then, for a new project, `git init` and its bundles; omp opens when
-- nothing is left to wait for. Returns the ack: `making` while a process
-- runs, else the start's end.
local function proceed(cx: any, ctx: Ctx, id: string, wait: Making): C.Ack
	local function process(start: (cx: any, arg: string, done: (ok: boolean, why: string?, cx: any?, cwd: string?) -> ()) -> (boolean, string?), arg: string, stage: string, fallback: string): C.Ack
		wait.stage, wait.result = stage, nil
		local started, err = start(cx, arg, function(ok: boolean, reason: string?, done_cx: any?, made: string?)
			wait.result = { ok = ok, why = reason, cwd = made }
			if done_cx ~= nil and ctx.wake ~= nil then
				ctx.wake(done_cx)
			end
		end)
		if not started then
			return start_failed(ctx, err or fallback)
		end
		return make_ack(ctx, "making", if stage == "kit" then stage else nil)
	end
	local ended = wait.stage
	local temp = if wait.temp ~= nil then { session = wait.session } else nil
	-- The folder is ready: the look at the extension comes last, just before omp opens.
	local function open(): C.Ack
		if asks_feed(ctx, wait.options) then
			return process(ctx.verbs.loads_feed :: any, wait.cwd, "feed", "the look at omp's profile did not start")
		end
		return launch(cx, ctx, id, wait.cwd, wait.prompt, wait.options, temp)
	end
	if ended == "feed" then
		return launch(cx, ctx, id, wait.cwd, wait.prompt, wait.options, temp, wait.feed)
	elseif ended == "ready" then
		return open()
	end
	if wait.worktree then
		if ended == "start" then
			return process(ctx.verbs.can_worktree, wait.cwd, "worktree", "the Git check did not start")
		end
		return open()
	end
	if wait.temp ~= nil then
		if ended == "start" then
			return process(ctx.verbs.make_temp, wait.temp, "temp", "the temp folder was not started")
		end
		return open()
	end
	if ended == "start" and ctx.verbs.guard_folder ~= nil then
		return process(ctx.verbs.guard_folder :: any, wait.cwd, "guard", "the folder check did not start")
	end
	if ended ~= "git" and ended ~= "kit" then
		local made, why = ctx.verbs.make_folder(cx, wait.cwd)
		if not made then
			return start_failed(ctx, why or "could not make the folder")
		end
		if wait.git then
			return process(ctx.verbs.init_repo, wait.cwd, "git", "git init did not start")
		end
	end
	local bundles = wait.bundles
	if ended ~= "kit" and bundles ~= nil then
		return process(function(kit_cx: any, cwd: string, done: any): (boolean, string?)
			return ctx.verbs.use_bundles(kit_cx, cwd, bundles, done)
		end, wait.cwd, "kit", "Kit did not start")
	end
	return open()
end

-- A new agent in a directory with its first message: the new-agent sheet, or
-- a project card's line on the send (user, 2026-11-01: "it should only spawn
-- the agent when the user sends the prompt", and "keep roster in view"). It
-- opens omp in a new tab without moving the focus (`open`) and gives it the
-- plain message through `ask` at once (commands wait for the composer):
-- Tern holds a prompt until omp can take it
-- (probed in a 0.9.9 sandbox on 2026-11-01: `ask` right after the tab opened,
-- and omp answered the message). `cx.agents:start` would also take the
-- prompt, but it shows the new tab, and the roster would leave the view. The
-- tab then moves to the project's own session (the session named like the
-- project, made when none is: lib/project_session.luau), without a switch of
-- the view; a failed move leaves a started
-- agent, which is still a success. A refused message closes the new pane, so
-- no agent runs without it. A failure is an ack that gives the message back
-- to the form, which says why (`start_failed`).
-- `payload.make` (a new project, a temp agent): the folder is made first and
-- the start refused when that fails (it exists and holds something, or cannot
-- be made). With `make.git`, `git init` runs in it before omp opens, which
-- takes a process: the ack is `making`, and `Actions.dispatch` ends the start
-- when the process has ended. `make.bundles` (full paths to add and to take
-- off) waits the same way: the folder's own Kit, written before omp opens there. With `make.temp` (the stamp), `payload.cwd` is
-- only what the form shows: a process makes a new folder in this user's own
-- temporary folder and omp opens there. A start in an existing folder that asks
-- for a worktree waits in the same way for `can_worktree`, and each start on a
-- model or a level for `loads_feed`.
local function act_start(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local typed = if payload ~= nil then payload.cwd else nil
	local prompt = if payload ~= nil then payload.prompt else nil
	if type(typed) ~= "string" or typed == "" or type(prompt) ~= "string" or trim(prompt) == "" then
		return make_ack(ctx, "failed", "needs a directory and a prompt")
	end
	local options = if payload ~= nil then payload.options else nil
	local make = if payload ~= nil and type(payload.make) == "table" then payload.make else nil
	local temp = if make ~= nil then (make :: any).temp else nil
	if temp ~= nil and (type(temp) ~= "string" or string.match(temp, "^[%w%-]+$") == nil or #temp > 64) then
		return start_failed(ctx, "not a temp folder name: " .. tostring(temp))
	end
	local cwd = if temp ~= nil then "" else full_directory(typed, ctx.home)
	if cwd == nil then
		return start_failed(ctx, "not a full path: " .. typed)
	end
	-- omp makes no worktree, and says nothing, where it cannot: the start asks
	-- first, so no agent runs in the folder itself by surprise.
	local worktree = make == nil and type(options) == "table" and options.worktree == true
	if make ~= nil or worktree or asks_feed(ctx, options) then
		local bundles: Bundles? = nil
		if temp == nil and make ~= nil and type((make :: any).bundles) == "table" then
			local change = { use = {}, stop = {} }
			for side, paths in change :: any do
				local given = (make :: any).bundles[side]
				for _, path in if type(given) == "table" then given else {} do
					if type(path) ~= "string" or string.sub(path, 1, 1) ~= "/" then
						return start_failed(ctx, "not a bundle's path: " .. tostring(path))
					end
					table.insert(paths, path)
				end
			end
			bundles = change
		end
		local wait: Making = {
			bundles = bundles,
			worktree = worktree or nil,
			owner = ctx.roster_pane, cwd = cwd, prompt = prompt, options = options, git = temp == nil and make ~= nil and (make :: any).git == true, temp = temp, stage = if make ~= nil or worktree then "start" else "ready", result = nil,
			session = if temp ~= nil and ctx.verbs.current_session ~= nil then ctx.verbs.current_session(cx) else nil,
		}
		making[record.id] = wait
		local ack = proceed(cx, ctx, record.id, wait)
		if ack.status ~= "making" then
			making[record.id] = nil -- the pass's own ack is remembered (`memo`)
		end
		return ack
	end
	return launch(cx, ctx, record.id, cwd, prompt, options, nil)
end

-- How old an edit's record may be: its block gives up WAKE_S and its own 15 s
-- after the send (roster.luau), or those 15 s alone when it saw the pane
-- awake.
local EDIT_WAKE_S = 50
local EDIT_LOOK_S = 8

-- A record its block has given up on must not run late: omp would rewind
-- after the card said it did not, a second resume would open the same session
-- file, a stop would land after `The turn did not stop`, and a late answer
-- would go before the one you gave next. The age (s) is just under the
-- block's own limit. Nil: no limit but
-- TIME.action_expiry_s.
local function late_after(record: C.Action): number?
	local act = record.act
	if act == "resume" then
		return C.TIME.resume_wait_s - 5
	elseif act == "interrupt" then
		return C.TIME.stop_wait_s - 5
	elseif act == "answer" then
		return C.TIME.receipt_timeout_s - 5
	elseif act == "edit-turn" then
		return if record.payload ~= nil and record.payload.wake == true then EDIT_WAKE_S else EDIT_LOOK_S
	end
	return nil
end

-- A resumed session's message that cannot reach omp: on the clipboard, whole,
-- and the toast's words that say so ("" with no message or no clipboard).
local function give_back(cx: any, ctx: Ctx, text: string?): string
	if text == nil or ctx.copy == nil then return "" end
	ctx.copy(cx, text)
	return ". Your message is on the clipboard."
end

-- A past session of a project card (its last line, or an older one): omp
-- resumes it in a new tab (`open` with the file), which moves to the project's
-- session as the plus's agent does, without a switch of the view. The block
-- names a file it listed: an absolute path to a `.jsonl` file on one line.
-- A failure is one error toast from here and an ack that gives the line back.
-- `payload.text` (the new-agent form's message, when you chose a past session
-- there): it goes into omp's composer unsent once omp shows it (`watch_starts`);
-- a resume that fails puts it on the clipboard (`give_back`).
local function act_resume(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local cwd = if payload ~= nil then payload.cwd else nil
	local file = if payload ~= nil then payload.file else nil
	if
		type(cwd) ~= "string"
		or cwd == ""
		or type(file) ~= "string"
		or string.sub(file, 1, 1) ~= "/"
		or string.sub(file, -6) ~= ".jsonl"
		or string.find(file, "[\r\n]") ~= nil
	then
		return make_ack(ctx, "failed", "needs a directory and a session file")
	end
	local text = if payload ~= nil and type(payload.text) == "string" and trim(payload.text) ~= "" then payload.text else nil
	local pane, err = ctx.verbs.open(cx, cwd, file)
	if pane == nil then
		if ctx.toast ~= nil then
			ctx.toast(cx, "Simul could not resume a session", (err or "could not start") .. give_back(cx, ctx, text))
		end
		return make_ack(ctx, "failed", err or "could not start")
	end
	if ctx.verbs.to_project ~= nil then
		ctx.verbs.to_project(cx, pane, cwd)
	end
	if text ~= nil then
		fills[pane] = { text = text, at = ctx.now, id = record.id }
		fills_dirty = true
	end
	return make_ack(ctx, "done", tostring(pane))
end

-- One of omp's own screens, from a project page's "in omp" buttons and a
-- check's fix (payload.cwd, payload.screen). The window starts omp with the
-- screen's slash command as its prompt: omp runs a built-in command a prompt
-- sends as if typed, so no model turn starts.
local function act_omp_screen(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local cwd = if payload ~= nil then payload.cwd else nil
	local screen = if payload ~= nil then payload.screen else nil
	if type(cwd) ~= "string" or type(screen) ~= "string" then
		return make_ack(ctx, "failed", "needs a directory and a screen")
	end
	local pane, err = ctx.verbs.omp_screen(cx, cwd, screen, ctx.roster_pane, (payload :: any).renew == true)
	if pane == nil then
		if ctx.toast ~= nil then
			ctx.toast(cx, "Simul could not open omp's /" .. screen, err or "could not start")
		end
		return make_ack(ctx, "failed", err or "could not start")
	end
	return make_ack(ctx, "done", tostring(pane))
end

-- Open a terminal in the folder from the context menu.
local function act_terminal(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local cwd = if payload ~= nil then payload.cwd else nil
	if type(cwd) ~= "string" or string.sub(cwd, 1, 1) ~= "/" or string.find(cwd, "[\r\n]") ~= nil then
		return make_ack(ctx, "failed", "needs a directory")
	end
	local pane, err = ctx.verbs.shell(cx, cwd)
	if pane == nil then
		if ctx.toast ~= nil then
			ctx.toast(cx, "Simul could not open a terminal", err or "could not start")
		end
		return make_ack(ctx, "failed", err or "could not start")
	end
	return make_ack(ctx, "done", tostring(pane))
end

-- The Run layer's ops (lib/runs.luau): a run, its pane and its URL, and
-- your own commands. A failure toasts what Simul could not do.
local function act_run(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local Runs = require("./runs")
	local ok, err = Runs.act(cx, record.payload)
	pcall(Runs.tick, cx)
	if not ok then
		if ctx.toast ~= nil then ctx.toast(cx, "Simul could not do that run", err or "failed") end
		return make_ack(ctx, "failed", err or "failed")
	end
	return make_ack(ctx, "done", nil)
end

-- Tern's git block for a folder the block listed (a project card's git facts,
-- a repos line, or an agent's folder with that agent's pane beside it).
local function act_git(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local cwd = if payload ~= nil then payload.cwd else nil
	if type(cwd) ~= "string" or string.sub(cwd, 1, 1) ~= "/" or string.find(cwd, "[\r\n]") ~= nil then
		return make_ack(ctx, "failed", "needs a directory")
	end
	local beside = if payload ~= nil and type(payload.pane) == "number" then payload.pane else nil
	local ok, err = ctx.verbs.git(cx, cwd, beside)
	if not ok then
		if ctx.toast ~= nil then
			ctx.toast(cx, "Simul could not open the git block", err or "could not open")
		end
		return make_ack(ctx, "failed", err or "could not open")
	end
	return make_ack(ctx, "done", nil)
end

-- Tern's Files pane (the file tree) for the agent pane `record.payload.pane`
-- (a card menu entry): its session and tab come forward, it takes the focus
-- and the pane shows, which lists its folder.
local function act_files(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local pane = if payload ~= nil and type(payload.pane) == "number" then payload.pane else nil
	if pane == nil then
		return make_ack(ctx, "failed", "needs the agent's pane")
	end
	local ok, err = ctx.verbs.files(cx, pane)
	if not ok then
		if ctx.toast ~= nil then
			ctx.toast(cx, "Simul could not show the Files pane", err or "could not show")
		end
		return make_ack(ctx, "failed", err or "could not show")
	end
	return make_ack(ctx, "done", nil)
end

-- The checks before a verb on one agent: the record names it with the identity
-- the block saw, and both the list and a fresh read still match it. Nil when
-- the verb may run, else the refusal.
local function guard(cx: any, record: C.Action, ctx: Ctx): C.Ack?
	local identity = record.identity
	if record.pane == nil or identity == nil or identity.pane ~= record.pane then
		return make_ack(ctx, "refused", "the agent changed")
	end
	local listed = Model.by_pane(ctx.agents, record.pane)
	local ok, reason = Actions.identity_ok(listed, identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why, _, row = fresh_ok(cx, ctx, record.pane, identity, false)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	-- A queued follow-up can leave Tern working through two prompts. Its
	-- state spell (`since`) cannot identify the turn the user reviewed.
	if (record.act == "interrupt" or record.act == "close" or record.act == "answer")
		and (identity.state == "working" or identity.state == "waiting_input") then
		-- A field answer carries its target in the payload. Picks and forms
		-- carry it in the identity. A later ask can reuse every node id.
		local target = if record.act == "answer" and record.payload ~= nil then record.payload.omp_session else nil
		local session = identity.omp_session or target or listed.omp_session
		if (target ~= nil and session ~= target) or (listed.omp_session ~= nil and session ~= listed.omp_session)
			or (if record.act == "close" then moved_session(row, session) else elsewhere(cx, ctx, record.pane, row, session)) then
			return make_ack(ctx, "refused", "its session changed")
		end
		-- An older roster did not freeze the prompt. Its window may still
		-- have a marker from the last poll to compare with the fresh feed.
		local started = identity.turn_started or listed.turn_started
		if started ~= nil and listed.turn_started ~= nil and listed.turn_started ~= started then
			return make_ack(ctx, "refused", "its turn changed")
		end
		if started ~= nil and session ~= nil and ctx.verbs.live_facts ~= nil then
			local facts = ctx.verbs.live_facts(cx, session, record.pane)
			if facts ~= nil and facts.turn_started ~= nil and facts.turn_started ~= started then
				return make_ack(ctx, "refused", "its turn changed")
			end
		end
	end
	return nil
end

local function act_guarded(cx: any, record: C.Action, ctx: Ctx, verb: (any, number) -> (boolean, string?)): C.Ack
	local refused = guard(cx, record, ctx)
	if refused ~= nil then
		return refused
	end
	local worked, err = verb(cx, record.pane :: number)
	return verb_ack(ctx, worked, err)
end

local function late_ack(ctx: Ctx, result: LateResult): C.Ack
	local ack = verb_ack(ctx, result.ok, result.why)
	ack.panes = result.panes
	return ack
end

-- An act that a process does (`start` begins it): `done` only once the process
-- has ended well. Until then the ack is `making`, which `dispatch` ends, so
-- the roster changes nothing. A second close or bring of its pane waits for none.
local function late_act(ctx: Ctx, record: C.Action, start: (done: ActDone) -> (boolean, string?), wait_s: number?): C.Ack
	local pane = record.pane
	for _, other in late_acts do
		if pane ~= nil and other.pane == pane and other.result == nil then
			return make_ack(ctx, "refused", if other.wait_s == MOVE_WAIT_S then "it is moving to another project" else "it is being closed")
		end
	end
	local wait: { pane: number?, result: LateResult?, wait_s: number? } = { pane = pane, wait_s = wait_s }
	local worked, err = start(function(ok: boolean, why: string?, done_cx: any?, panes: { number }?)
		wait.result = { ok = ok, why = why, panes = panes }
		-- An end before `start` returns is this call's own answer: a wake now
		-- would run the record, which has no ack yet, again.
		if late_acts[record.id] == wait and done_cx ~= nil and ctx.wake ~= nil then
			ctx.wake(done_cx)
		end
	end)
	if not worked then
		return verb_ack(ctx, false, err)
	end
	local result = wait.result
	if result ~= nil then
		return late_ack(ctx, result)
	end
	late_acts[record.id] = wait
	return make_ack(ctx, "making", if wait_s == MOVE_WAIT_S then "late:move" else "late")
end

-- A sheet freezes the prompt, not turn.last (the previous answer). Keep
-- only the identities of live jobs and subagents, never their commands.
-- The script checks these again after its final inspect.
function Actions.close_review(api: any, file: string, pane: number, now: number): (C.CloseReview?, string?)
	local session = Feed.session_id(file)
	if session == nil then return nil, nil end
	local value = Feed.read_file(api, session)
	if Feed.live_facts(value, session, now, pane) == nil or (value.session_file ~= nil and value.session_file ~= file) then return nil, nil end
	local stops = Feed.ends(value, now, pane)
	if value.pane ~= pane or value.session_file ~= file or type(value.pid) ~= "number" or value.pid <= 0 then return nil, stops end
	local review: C.CloseReview = { pid = value.pid }
	if value.state == "working" or value.state == "waiting-for-input" then
		local turn = value.turn
		if type(turn) == "table" and turn.working == true and type(turn.started_at) == "number" and turn.started_at > 0 then
			review.turn = turn.started_at
		end
		if value.state == "waiting-for-input" and type(value.wait) == "table" then review.wait = value.wait.since end
	end
	if stops ~= nil then
		local work: { { any } } = {}
		for _, job in value.jobs or {} do
			if job.status == "running" then table.insert(work, { "job", job.id, job.label, job.started or 0 }) end
		end
		for _, sub in value.subagents or {} do
			if sub.state ~= "done" then table.insert(work, { "sub", sub.id or "", sub.name or "", sub.spawned_at or sub.started_at or 0 }) end
		end
		if #work > 0 then review.work = work end
	end
	return review, stops
end

-- An old record with no turn can never authorize a working close. The
-- window checks the feed now, before even starting the asynchronous verb.
local function turn_changed(ctx: Ctx, file: string, pane: number, review: C.CloseReview?): string?
	if type(review) == "table" and type(review.turn) == "number" and ctx.close_review ~= nil then
		local live = ctx.close_review(file, pane)
		if live ~= nil and live.turn == review.turn and live.pid == review.pid then return nil end
	end
	return "Simul cannot confirm the same turn. Reopen its window."
end

-- Another window's parked pane is out of reach of cx.agents:get. Check
-- the list here and pass the original conditions to the CLI script.
local function act_close_parked(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local identity = record.identity :: C.Identity
	local agent = Model.by_pane(ctx.agents, record.pane)
	if agent == nil then
		return make_ack(ctx, "refused", "the agent is gone")
	end
	if agent.state ~= "parked" then
		return make_ack(ctx, "refused", "its state changed")
	end
	if agent.cwd ~= identity.cwd then
		return make_ack(ctx, "refused", "its directory changed")
	end
	local working = identity.parked_working == true
	if (agent.parked_state == "working") ~= working or (working and agent.since ~= identity.since) then
		return make_ack(ctx, "refused", "its state changed")
	end
	local file = identity.parked_file
	if type(file) ~= "string" or file == "" or agent.omp_session_file ~= file then
		return make_ack(ctx, "refused", "its session changed")
	end
	if working then
		local why = turn_changed(ctx, file, identity.pane, identity.review)
		if why ~= nil then return make_ack(ctx, "refused", why) end
		if identity.turn_started ~= nil and identity.turn_started ~= (identity.review :: C.CloseReview).turn then
			return make_ack(ctx, "refused", "its turn changed")
		end
	end
	return late_act(ctx, record, function(done: ActDone)
		return ctx.verbs.close_parked(cx, identity.pane, file, not working, identity.review, done)
	end)
end

-- A background agent the block named: still listed, in the window and with
-- the session file the block saw (`payload.window`, `payload.file`). There is
-- no fresh window call: the script inspects the specified window.
local function act_background(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local window = if payload ~= nil then payload.window else nil
	local file = if payload ~= nil then payload.file else nil
	if record.pane == nil or type(window) ~= "string" or type(file) ~= "string" or file == "" or payload == nil then
		return make_ack(ctx, "refused", "needs a background agent")
	end
	for _, row in ctx.background or {} do
		if row.pane ~= record.pane then continue end
		if row.window ~= window or row.file ~= file then
			return make_ack(ctx, "refused", "the agent changed")
		end
		-- Older Bring records omitted idle even for a confirmation. Only
		-- a frozen turn can distinguish that case from an idle request.
		local review = payload.review
		local idle = if record.act == "bring" then payload.idle == true or (review == nil and not row.working) else payload.idle ~= false
		if idle and row.working then
			return make_ack(ctx, "refused", "it started working")
		elseif not idle then
			local why = turn_changed(ctx, file, row.pane, review)
			if why ~= nil or not row.working then return make_ack(ctx, "refused", why or "its state changed") end
		end
		return late_act(ctx, record, function(done: ActDone)
			if record.act == "bring" then
				return ctx.verbs.bring(cx, row.pane, window, row.cwd, file, idle, review, done)
			end
			return ctx.verbs.close_background(cx, row.pane, window, file, idle, review, done)
		end)
	end
	return make_ack(ctx, "refused", "the agent is gone")
end

-- An answer to the ask dialog open in the agent's pane (lib/ask.luau): to an
-- agent that still waits for input as the block saw it, and only while a
-- fresh read of the dialog shows the question the card showed. Its events go
-- in order; the first that fails stops the rest.
--
-- A note's text (`payload.text`) can arrive before omp draws the note
-- editor. Until it opens, no ack goes and later records for the pane wait.
-- `ctx.waiting` reads the pane again soon; after WAIT_S the plan refuses it.
-- The events go to the surface the dialog was read from (`read.sf`, Ask.stamp).
local function send_events(cx: any, ctx: Ctx, pane: number, events: { Ask.Event }, read: Ask.Read?): (boolean, string?)
	for _, ev in Ask.stamp(events, if read ~= nil then read.sf else nil) do
		local sent, err = ctx.verbs.event(cx, pane, ev)
		if not sent then
			return false, err
		end
	end
	return true, nil
end

local function read_form(cx: any, ctx: Ctx, pane: number): (Ask.Read?, boolean?)
	local agent = Model.by_pane(ctx.agents, pane)
	if agent == nil or agent.state ~= "waiting_input" then
		return nil, agent == nil
	end
	return ctx.verbs.dialog(cx, pane)
end

local function same_form(progress: FormProgress, read: Ask.Read): boolean
	return progress.sf == read.sf and progress.ask == Ask.root_id(read)
end

local function open_form_field(read: Ask.Read): number?
	if read.card then
		for j, field in read.fields or {} do
			if field.fold == nil then
				return j
			end
		end
	end
	return nil
end

-- Return focus only if the same ask still shows the field this action opened.
local function restore_form_focus(cx: any, ctx: Ctx, progress: FormProgress, read: Ask.Read?)
	local focus = progress.focus
	if focus == nil or focus.expected == focus.original then
		return
	end
	read = read or read_form(cx, ctx, progress.pane)
	if read == nil or not same_form(progress, read) or open_form_field(read) ~= focus.expected then
		return
	end
	local fields = read.fields
	local original = if fields ~= nil then fields[focus.original] else nil
	if original ~= nil and original.fold ~= nil and original.open_act ~= nil then
		send_events(cx, ctx, progress.pane, { { ev = "action", id = original.fold, act = original.open_act } }, read)
	end
end

-- A form's answers in one go (`payload.form`, lib/form_answers.luau
-- `target`): each call reads the pane's form and sends the events that bring
-- it closer to the card's answers (lib/ask.luau `Ask.converge`), then waits
-- for the next read (`ctx.waiting`), until omp took Submit (done), refused it
-- (omp's errors), or FORM_S passed. Before Submit the record must still name
-- the agent that asks; after it, an agent that no longer asks took it.
-- `handle` marks the form final with its ack.
local function act_form(cx: any, record: C.Action, ctx: Ctx): C.Ack?
	local pane = record.pane :: number
	local progress = forms[record.id]
	local target = (record.payload :: any).form
	local read: Ask.Read?
	-- A pinned record loses its reply route when the block gives up on
	-- the window. Never send a late step, even if the first one was on time.
	if record.window ~= nil and ctx.now - record.at >= C.TIME.list_stale_s then
		return make_ack(ctx, "refused", "it waited too long")
	end
	if progress == nil or not progress.submitted then
		local refused = guard(cx, record, ctx)
		if refused ~= nil then
			return refused
		end
	end
	if progress == nil then
		if (record.identity :: C.Identity).state ~= "waiting_input" then
			return make_ack(ctx, "refused", "the agent asks nothing")
		end
		local unseen = images_refusal(cx, record, ctx)
		if unseen ~= nil then
			return make_ack(ctx, "refused", unseen)
		end
		read = read_form(cx, ctx, pane)
		if read == nil then
			return make_ack(ctx, "refused", "the question is gone")
		end
		local ask = Ask.root_id(read)
		if ask == nil or (target.ask ~= nil and target.ask ~= ask) then
			return make_ack(ctx, "refused", "the question changed")
		end
		local open = open_form_field(read)
		local focus: FormFocus? = if open ~= nil then { original = open, expected = open } else nil
		local started: FormProgress = { submitted = false, at = ctx.now, pane = pane, window = record.window, ask = ask, sf = read.sf, focus = focus }
		progress = started
		forms[record.id] = started
	else
		local failed: boolean?
		read, failed = read_form(cx, ctx, pane)
		if failed then
			if ctx.now - progress.at >= Actions.FORM_S then
				return make_ack(ctx, "refused", "Simul could not read the form. Check the agent's pane")
			end
			if ctx.waiting ~= nil then ctx.waiting(cx, pane) end
			return nil
		end
		if read ~= nil and not same_form(progress, read) then
			if not progress.submitted then
				return make_ack(ctx, "refused", "the question changed")
			end
			-- A replacement ask cannot be a refusal of the prior Submit.
			read = nil
		end
	end
	local focus = progress.focus
	local open = if read ~= nil then open_form_field(read) else nil
	if focus ~= nil and read ~= nil and read.step == "question" then
		if open == focus.expected then
			focus.previous = nil
		elseif open == nil or open ~= focus.previous then
			-- The pane moved by itself. Only a repeat of the read immediately
			-- before our opening can still be waiting on that event.
			progress.focus, focus = nil, nil
		end
	end
	local events, status, why = Ask.converge(read, target, progress)
	if status ~= "wait" or ctx.now - progress.at >= Actions.FORM_S then
		if status == "done" then
			ctx.verbs.seen(cx, pane)
			if ctx.answered ~= nil then
				ctx.answered(cx, pane)
			end
			return make_ack(ctx, "done", nil)
		end
		restore_form_focus(cx, ctx, progress, read)
		local ack = make_ack(ctx, "refused", if status == "wait" then "omp did not take the answers in time" else why)
		-- omp refused Submit with its errors on the fields: the card shows the
		-- form with them (lib/v_card.luau `form_nodes`), so no notice repeats.
		if status == "refused" and progress.submitted and read ~= nil then
			for _, field in read.fields or {} do
				if field.error ~= nil then
					ack.inline = true
					break
				end
			end
		end
		return ack
	end
	local sent, err = send_events(cx, ctx, pane, events, read)
	if not sent then
		restore_form_focus(cx, ctx, progress, nil)
		return make_ack(ctx, "failed", err or "omp did not take the answer")
	end
	if progress.submitted then
		-- The Submit event reached omp. It now owns validation focus.
		progress.focus = nil
	elseif focus ~= nil then
		for _, event in events do
			local at = if type(event.act) == "string" then tonumber(string.match(event.act, "^open:(%d+)$")) else nil
			if at ~= nil then
				focus.previous, focus.expected = open, at + 1
			end
		end
	end
	if ctx.waiting ~= nil then
		ctx.waiting(cx, pane)
	end
	return nil
end

-- omp's console (lib/ask.luau `read_console`), named by omp's console id.
-- Text (`payload.text`) goes to shown console `payload.input` as one action
-- on its node, each line ended by Return (see lib/ask.luau's header for why
-- never as keys): a fresh read must show that console, taking input, or
-- nothing goes. Show goes to minimized console `payload.job` the same way.
-- Showing answers nothing, so Tern's alert stays; either way the pane is
-- read again soon (`ctx.answered`'s chase), so the card follows.
local function act_console(cx: any, record: C.Action, ctx: Ctx, pane: number, read: Ask.Read): C.Ack
	local payload: { [string]: any } = record.payload or {}
	if payload.step ~= "console" then
		return make_ack(ctx, "refused", "answer the console in its pane")
	end
	local ev: Ask.Event? = nil
	local text = if type(payload.text) == "string" then payload.text else nil
	if payload.show == true then
		ev = Ask.console_show(read, payload.job)
	elseif text ~= nil and type(payload.input) == "string" then
		-- The command too: a new omp in the pane counts its consoles from 1.
		if payload.question ~= simul.clip(read.question, C.LIMIT.question) then
			return make_ack(ctx, "refused", "the console changed")
		end
		-- One Return at the end: a newline left at the text's end would answer
		-- the program's next prompt too.
		local lines = string.gsub(string.gsub(text, "[\r\n]%s*$", ""), "\r?\n", "\r")
		ev = Ask.console_input(read, payload.input, lines .. "\r")
	else
		return make_ack(ctx, "refused", "answer the console in its pane")
	end
	if ev == nil then
		return make_ack(ctx, "refused", "the console changed")
	end
	local sent, err = send_events(cx, ctx, pane, { ev }, read)
	if not sent then
		return make_ack(ctx, "failed", err or (if text ~= nil then "omp did not take the answer" else "omp did not show the console"))
	end
	if text ~= nil then
		ctx.verbs.seen(cx, pane)
	end
	if ctx.answered ~= nil then
		ctx.answered(cx, pane)
	end
	return make_ack(ctx, "done", nil)
end

local function act_answer(cx: any, record: C.Action, ctx: Ctx): C.Ack?
	if record.payload ~= nil and type(record.payload.form) == "table" then
		return act_form(cx, record, ctx)
	end
	local refused = guard(cx, record, ctx)
	if refused ~= nil then
		return refused
	end
	local pane = record.pane :: number
	if (record.identity :: C.Identity).state ~= "waiting_input" then
		return make_ack(ctx, "refused", "the agent asks nothing")
	end
	local unseen = images_refusal(cx, record, ctx)
	if unseen ~= nil then
		return make_ack(ctx, "refused", unseen)
	end
	local read = ctx.verbs.dialog(cx, pane)
	if read ~= nil and read.console ~= nil then
		return act_console(cx, record, ctx, pane, read)
	elseif record.payload ~= nil and record.payload.step == "console" then
		-- Drawn for a console that is gone: never for another dialog's field.
		return make_ack(ctx, "refused", "the console changed")
	end
	local events: { Ask.Event }?, why: string? = nil, "the question is gone"
	if read ~= nil then
		-- A record from an older list can lack the root. The question text
		-- and card number alone cannot authorize a Cancel or a deck action.
		local payload = record.payload
		if payload ~= nil and (payload.cancel == true or read.deck ~= nil) and payload.ask == nil then
			waits[record.id] = nil
			return make_ack(ctx, "refused", "the question changed")
		end
		events, why = Ask.plan(read, payload)
	end
	if events == nil then
		-- A text answer whose field omp has not drawn yet, or a deck's Undo
		-- queued behind one omp has not drawn yet (Ask.NOT_YET): the pane is
		-- read again soon, up to WAIT_S.
		if record.payload ~= nil and (type(record.payload.text) == "string" or why == Ask.NOT_YET) then
			local first = waits[record.id] or ctx.now
			waits[record.id] = first
			if ctx.now - first < Actions.WAIT_S then
				if ctx.waiting ~= nil then
					ctx.waiting(cx, pane)
				end
				return nil
			end
		end
		waits[record.id] = nil
		return make_ack(ctx, "refused", why)
	end
	waits[record.id] = nil
	local sent, err = send_events(cx, ctx, pane, events, read)
	if not sent then
		return make_ack(ctx, "failed", err or "omp did not take the answer")
	end
	ctx.verbs.seen(cx, pane)
	if ctx.answered ~= nil then
		ctx.answered(cx, pane)
	end
	-- omp gives an answer no receipt: `check_answers` waits to see the dialog
	-- change, and says so when it does not.
	local ack = make_ack(ctx, "confirming", nil)
	ack.check = { pane = pane, sig = Ask.signature(read :: Ask.Read), at = ctx.now, since = (record.identity :: C.Identity).since,
		call = if (read :: Ask.Read).key ~= nil then true else nil,
		cancel = if record.payload ~= nil and record.payload.cancel == true then record.payload.ask else nil }
	return ack
end

-- Restart: only the targets the sheet froze that still match, by the window's
-- list and by a fresh read each, go to the window's callback (which checks each
-- once more right before it restarts it).
local function act_restart(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local targets = if record.payload ~= nil then record.payload.targets else nil
	if type(targets) ~= "table" or #targets == 0 then
		return make_ack(ctx, "failed", "no agents named")
	end
	local ready: { { pane: number, identity: C.Identity, stops: string? } } = {}
	for _, target in targets do
		local identity = if type(target) == "table" then target.identity else nil
		if type(identity) == "table" and type(target.pane) == "number" and identity.pane == target.pane then
			local ok = Actions.identity_ok(Model.by_pane(ctx.agents, target.pane), identity)
			if ok then
				ok = fresh_ok(cx, ctx, target.pane, identity, false)
			end
			if ok then
				table.insert(ready, { pane = target.pane, identity = identity, stops = if type(target.stops) == "string" then target.stops else nil })
			end
		end
	end
	if #ready == 0 then
		return make_ack(ctx, "refused", "the agents changed")
	end
	return late_act(ctx, record, function(done: ActDone)
		local started = call(ctx, function()
			ctx.restart(cx, ready, if record.payload ~= nil and record.payload.reason == "feed" then "feed" else nil,
				record.payload ~= nil and record.payload.idle == true, done)
		end)
		return started.status == "done", started.detail
	end)
end

-- An agent to another project: its session, with a restart (payload.to), or
-- only its tab, to the Tern session of the project it is in. Only the agent
-- the block saw; its omp at its prompt and with no work that the restart
-- would stop (`needs_wake` woke it).
local function act_session_move(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local identity, pane = record.identity, record.pane
	if identity == nil or pane == nil then return make_ack(ctx, "failed", "no agent named") end
	local agent = Model.by_pane(ctx.agents, pane)
	local ok, why = Actions.identity_ok(agent, identity)
	local to = if record.payload ~= nil then record.payload.to else nil
	if to == nil then
		if ok then ok, why = fresh_ok(cx, ctx, pane, identity, false) end
		if not ok then return make_ack(ctx, "refused", why) end
		local place = ctx.verbs.to_project
		if place == nil then return make_ack(ctx, "failed", "this window cannot move it") end
		return late_act(ctx, record, function(done: ActDone)
			return place(cx, pane, identity.cwd, function(placed: boolean, unplaced: string?) done(placed, unplaced, cx) end)
		end)
	end
	local session = (record.payload :: any).session
	local move = ctx.session_move
	if type(to) ~= "string" or type(session) ~= "string" then return make_ack(ctx, "failed", "no project named") end
	local now: any = nil
	if ok then ok, why, _, now = fresh_ok(cx, ctx, pane, identity, true) end
	if ok and (identity.state ~= "idle" or now.state ~= "idle") then ok, why = false, "it is busy" end
	if ok and (agent.omp_session ~= session or elsewhere(cx, ctx, pane, now, session)) then ok, why = false, "its session changed" end
	if ok and agent.stops ~= nil then ok, why = false, "it has background work" end
	if not ok then return make_ack(ctx, "refused", why) end
	if move == nil then return make_ack(ctx, "failed", "this window cannot move it") end
	return late_act(ctx, record, function(done: ActDone)
		return move(cx, pane, session, to, done)
	end, MOVE_WAIT_S)
end

-- Takes a queued send back out of a working omp (payload.text, as it was
-- sent): only the agent the block saw, still working.
local function act_recall(cx: any, record: C.Action, ctx: Ctx, acks: { [string]: C.Ack }): C.Ack
	local text = if record.payload ~= nil then record.payload.text else nil
	if type(text) ~= "string" or record.pane == nil then
		return make_ack(ctx, "failed", "no message named")
	end
	local agent = Model.by_pane(ctx.agents, record.pane)
	local identity = record.identity
	-- The draft can predate this turn. Check its owner, not its state spell:
	-- a follow-up can remain queued across several turns.
	if agent == nil or identity == nil or identity.pane ~= record.pane or agent.cwd ~= identity.cwd or agent.session ~= identity.session then
		return make_ack(ctx, "refused", "the agent changed")
	end
	-- The draft follows the card, even while an older message remains
	-- pinned. Its dispatch, not identical text in a new queue, owns Edit.
	local id = if record.payload ~= nil then record.payload.draft else nil
	local held = if type(id) == "string" then memo[id] or acks[id] else nil
	local send = if held ~= nil then held.dispatch else nil
	if send ~= nil and (send.pane ~= record.pane or FINAL[send.state]) then
		return make_ack(ctx, "refused", "it is not omp's newest queued message")
	end
	local session = if send ~= nil then send.omp_session else nil
	session = session or identity.omp_session or agent.omp_session
	local fresh, why, _, row = fresh_ok(cx, ctx, record.pane, identity, true, true)
	if not fresh then return make_ack(ctx, "refused", why) end
	if (identity.omp_session ~= nil and identity.omp_session ~= session)
		or (agent.omp_session ~= nil and agent.omp_session ~= session)
		or elsewhere(cx, ctx, record.pane, row, session) then
		return make_ack(ctx, "refused", "its session changed")
	end
	local worked, err = ctx.verbs.recall(cx, record.pane, text)
	return verb_ack(ctx, worked, err)
end

-- omp's Edit & resend on the open card's prompt (payload.text, as the card
-- shows it): only the agent the block saw, an omp at its prompt or working
-- (omp stops the turn first, as its own pen does).
local function act_edit_turn(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local text = if record.payload ~= nil then record.payload.text else nil
	local identity = record.identity
	if type(text) ~= "string" or trim(text) == "" or record.pane == nil or identity == nil then
		return make_ack(ctx, "failed", "no message named")
	end
	local agent = Model.by_pane(ctx.agents, record.pane)
	local program = if agent ~= nil then agent.program else nil
	if type(program) == "string" and program ~= "omp" then
		return make_ack(ctx, "refused", "only omp can rewind")
	end
	local ok, reason = Actions.identity_ok(agent, identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why = fresh_ok(cx, ctx, record.pane, identity, true, true)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	local unseen = images_refusal(cx, record, ctx)
	if unseen ~= nil then
		return make_ack(ctx, "refused", unseen)
	end
	local worked, err = ctx.verbs.edit_turn(cx, record.pane, text)
	return verb_ack(ctx, worked, err)
end

-- The rewind page (lib/rewind_page.luau): only an omp agent of this list.
local function rewind_agent(record: C.Action, ctx: Ctx): (any?, C.Ack?)
	local agent = Model.by_pane(ctx.agents, record.pane)
	if agent == nil then
		return nil, make_ack(ctx, "refused", "the agent is gone")
	end
	local program = agent.program
	if type(program) == "string" and program ~= "omp" then
		return nil, make_ack(ctx, "refused", "only omp can rewind")
	end
	return agent, nil
end

local function now_ms(ctx: Ctx): number
	return ctx.now_ms or ctx.now * 1000
end

-- An ack that waits for omp (Actions.tick `check_rewinds`).
local function rewind_wait(ctx: Ctx, record: C.Action, kind: string, want: number, before: string?, op: string?, sf: string?, extra: { [string]: any }?): C.Ack
	local ack = make_ack(ctx, "confirming", nil)
	ack.rewind = {
		kind = kind, pane = record.pane, at = ctx.now, ms = now_ms(ctx), key = C.rewind_key(ctx.roster_pane),
		req = record.id, want = want, gen = record.gen, before = before, op = op, sf = sf,
	}
	if extra ~= nil then
		for k, v in extra do ack.rewind[k] = v end
	end
	return ack
end

-- The rewind on the card's read (payload.card): the extension's outline,
-- which only a live omp has. A pane Tern hibernated wakes first.
local function act_card_read(cx: any, record: C.Action, ctx: Ctx): C.Ack
	if record.pane == nil then
		return make_ack(ctx, "failed", "nothing to read")
	end
	local agent, refused = rewind_agent(record, ctx)
	if refused ~= nil then return refused end
	if agent.sleep == "asleep" then
		local waking, why = ctx.verbs.card_wake(cx, record.pane, C.rewind_key(ctx.roster_pane), record.id)
		if not waking then return verb_ack(ctx, false, why) end
		return rewind_wait(ctx, record, "wake", 1, nil, nil, nil, { card = true })
	end
	local worked, err = ctx.verbs.card_read(cx, record.pane, C.rewind_key(ctx.roster_pane), record.id, record.gen, require("./rewind_card").session_of(agent))
	return verb_ack(ctx, worked, err)
end

-- The rewind on the card's Rewind here (payload.target), or its Undo of the
-- last one (payload.undo), with the guards of the card's own resend; the
-- ack waits for the extension's answer (lib/rewind_card.luau `poll_go`).
local function act_card_to(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload :: { [string]: any }
	local target, identity = payload.target, record.identity
	local undo = payload.undo == true
	if record.pane == nil or identity == nil
		or (undo and type(payload.of) ~= "string")
		or (not undo and (type(target) ~= "string" or string.match(target, "^[%w%-_]+$") == nil)) then
		return make_ack(ctx, "failed", "no point named")
	end
	if type(record.at) == "number" and ctx.now - record.at > require("./rewind_page").WAIT_S then
		return make_ack(ctx, "refused", "it waited too long: check omp's pane")
	end
	local agent, refused = rewind_agent(record, ctx)
	if refused ~= nil then return refused end
	local ok, reason = Actions.identity_ok(agent, identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why = fresh_ok(cx, ctx, record.pane, identity, true, true)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	local ask = if undo then { undo = true, of = payload.of }
		else { undo = false, target = target, last = if type(payload.last) == "string" then payload.last else nil }
	local session = require("./rewind_card").session_of(agent)
	local worked, err, nonce = ctx.verbs.card_to(cx, record.pane, ask, session)
	if not worked then
		return verb_ack(ctx, false, err)
	end
	return rewind_wait(ctx, record, "go", 1, nil, nil, nil, { card = true, session = session, nonce = nonce })
end

-- The rewind page's read: omp's own rewind page in the agent's pane,
-- opened first (payload.open), from omp's newest payload.turns messages.
local function act_rewind_read(cx: any, record: C.Action, ctx: Ctx): C.Ack
	if record.payload ~= nil and record.payload.card == true then return act_card_read(cx, record, ctx) end
	local want = if record.payload ~= nil then tonumber(record.payload.turns) else nil
	if record.pane == nil or want == nil or want < 1 then
		return make_ack(ctx, "failed", "nothing to read")
	end
	local _, refused = rewind_agent(record, ctx)
	if refused ~= nil then return refused end
	want = math.floor(want)
	local worked, err, opened = ctx.verbs.rewind_read(cx, record.pane, want, C.rewind_key(ctx.roster_pane), record.id, record.gen, record.payload.open == true)
	if worked and opened then
		return rewind_wait(ctx, record, if opened == "read" then "read" else "open", want, nil)
	end
	return verb_ack(ctx, worked, err)
end

local MOVE_KEYS: { [string]: boolean } = { up = true, down = true, left = true, right = true, a = true }

-- A move on omp's rewind page (payload.op: a node's own act, or a key),
-- then a read once omp moved its pick.
local function act_rewind_do(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local op = if payload ~= nil then payload.op else nil
	local want = if payload ~= nil then tonumber(payload.turns) else nil
	local valid = type(op) == "table" and ((op.kind == "act" and type(op.id) == "string" and type(op.act) == "string")
		or (op.kind == "key" and MOVE_KEYS[op.key] == true))
	if record.pane == nil or not valid or want == nil or want < 1 then
		return make_ack(ctx, "failed", "no move named")
	end
	local _, refused = rewind_agent(record, ctx)
	if refused ~= nil then return refused end
	local worked, err, before = ctx.verbs.rewind_do(cx, record.pane, op)
	if not worked then
		return verb_ack(ctx, false, err)
	end
	return rewind_wait(ctx, record, "do", math.floor(want), before, if op.kind == "key" then op.key else nil)
end

-- Rewind here on omp's rewind page (payload.pick, payload.sf), with the
-- guards of the card's own resend; or its Cancel (payload.cancel).
local function act_rewind_to(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	if record.pane == nil then
		return make_ack(ctx, "failed", "no agent named")
	end
	if type(payload) == "table" and payload.card == true then return act_card_to(cx, record, ctx) end
	if type(payload) == "table" and payload.cancel == true then
		local worked, err = ctx.verbs.rewind_to(cx, record.pane, C.rewind_key(ctx.roster_pane), nil, nil, true, payload.going == true)
		return verb_ack(ctx, worked, err)
	end
	local pick = if type(payload) == "table" then payload.pick else nil
	local sf = if type(payload) == "table" then payload.sf else nil
	local identity = record.identity
	if type(pick) ~= "string" or type(sf) ~= "string" or identity == nil then
		return make_ack(ctx, "failed", "no point named")
	end
	-- A rewind the page gave up waiting for never runs late: the page then
	-- lets you rewind again, maybe to another point.
	if type(record.at) == "number" and ctx.now - record.at > require("./rewind_page").WAIT_S then
		return make_ack(ctx, "refused", "it waited too long: check omp's pane")
	end
	local agent, refused = rewind_agent(record, ctx)
	if refused ~= nil then return refused end
	local ok, reason = Actions.identity_ok(agent, identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why = fresh_ok(cx, ctx, record.pane, identity, true, true)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	local worked, err, before = ctx.verbs.rewind_to(cx, record.pane, C.rewind_key(ctx.roster_pane), pick, sf, false)
	if not worked then
		return verb_ack(ctx, false, err)
	end
	return rewind_wait(ctx, record, "go", 1, before, nil, sf)
end

-- Undo on the card's mark of a rewind made in omp's pane (payload.rewound,
-- the Rewound.key of the message it gave back), or on a card resend's
-- "edited" mark (payload.resend): only the agent the block saw, an omp at
-- its prompt.
local function act_undo_rewind(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local key = if record.payload ~= nil then record.payload.rewound else nil
	local resend = record.payload ~= nil and record.payload.resend == true
	local identity = record.identity
	if (not resend and (type(key) ~= "string" or key == "")) or record.pane == nil or identity == nil then
		return make_ack(ctx, "failed", "no rewind named")
	end
	local agent = Model.by_pane(ctx.agents, record.pane)
	local program = if agent ~= nil then agent.program else nil
	if type(program) == "string" and program ~= "omp" then
		return make_ack(ctx, "refused", "only omp can undo a rewind")
	end
	local ok, reason = Actions.identity_ok(agent, identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why = fresh_ok(cx, ctx, record.pane, identity, true, not resend)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	local worked, err = ctx.verbs.undo_rewind(cx, record.pane, if resend then nil else key, resend)
	return verb_ack(ctx, worked, err)
end

-- One press of omp's model-cycle or thinking chord (payload.chord, `ctrl+p`,
-- `shift+tab`) in an omp at its prompt or working: a role switch from the
-- card's menu sends one per step (lib/role_switch.luau). Only a chord a
-- terminal can type goes.
local function act_model_cycle(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local chord = if record.payload ~= nil then record.payload.chord else nil
	local bytes = if type(chord) == "string" then require("./omp_keys").bytes(chord) else nil
	local identity = record.identity
	if bytes == nil or record.pane == nil or identity == nil then
		return make_ack(ctx, "failed", "no key to type")
	end
	local listed = Model.by_pane(ctx.agents, record.pane)
	local ok, reason = Actions.identity_ok(listed, identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why, _, row = fresh_ok(cx, ctx, record.pane, identity, true, true)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	-- Unlike a prompt, a key has no guard inside omp. Check every press,
	-- even when /resume left the pane idle in the same Tern session.
	local session = identity.omp_session
	local file = file_session(row)
	-- A file that matched and then changed is not lag, even while the
	-- same process still publishes the old session's last update.
	if session ~= nil and ((listed.omp_session ~= nil and listed.omp_session ~= session)
		or (file ~= nil and file ~= session and file_session(listed) == session)
		or (writer_session(cx, ctx, record.pane, row) or file or listed.omp_session) ~= session) then
		return make_ack(ctx, "refused", "its session changed")
	end
	local sent, err = ctx.verbs.keys(cx, record.pane, bytes)
	return verb_ack(ctx, sent, err)
end

-- omp's chip on its composer while it would compact before the next send
-- (omp 19.5: role `omp.composer.mode`, "… on send (cold resume) · ⌫ at start
-- or click to cancel"), found in a read of the pane's dock.
local function cold_chip(node: any): any?
	if type(node) ~= "table" then return nil end
	local p = node.p
	if type(p) == "table" and p.role == "omp.composer.mode" and type(p.actions) == "table" and p.actions.click == "compaction.cancel" then
		return node
	end
	for _, child in if type(node.c) == "table" then node.c else {} do
		local found = cold_chip(child)
		if found ~= nil then return found end
	end
	return nil
end

-- omp's own compaction before the next send of an idle agent, cancelled by
-- a click on its composer chip, as Tern's own click would (verified with
-- omp 19.5.1, 2026-12-13: the next send then runs no cold compaction). No
-- chip: omp has nothing to cancel.
local function act_cold_skip(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local identity = record.identity
	if record.pane == nil or identity == nil then
		return make_ack(ctx, "failed", "no agent")
	end
	local ok, reason = Actions.identity_ok(Model.by_pane(ctx.agents, record.pane), identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local fresh, why = fresh_ok(cx, ctx, record.pane, identity, true)
	if not fresh then
		return make_ack(ctx, "refused", why)
	end
	local tree = ctx.verbs.surface(cx, record.pane, { as = "table", root = "dock", depth = 12, nodes = 5000 })
	local chip = cold_chip(if type(tree) == "table" then tree.main else nil)
	if chip == nil then
		return make_ack(ctx, "done", nil)
	end
	local ev = Ask.stamp({ { ev = "action", id = chip.id, act = "compaction.cancel" } }, Ask.surface_id(tree))[1]
	local sent, err = ctx.verbs.event(cx, record.pane, ev)
	return verb_ack(ctx, sent, err)
end

local function act(cx: any, record: C.Action, ctx: Ctx, acks: { [string]: C.Ack }): C.Ack?
	local kind = record.act
	local pane = record.pane
	local payload = record.payload
	if kind == "send" then
		return act_send(cx, record, ctx)
	elseif kind == "cold-skip" then
		return act_cold_skip(cx, record, ctx)
	elseif kind == "answer" then
		return act_answer(cx, record, ctx)
	elseif kind == "recall" then
		return act_recall(cx, record, ctx, acks)
	elseif kind == "model-cycle" then
		return act_model_cycle(cx, record, ctx)
	elseif kind == "edit-turn" then
		return act_edit_turn(cx, record, ctx)
	elseif kind == "rewind-read" then
		return act_rewind_read(cx, record, ctx)
	elseif kind == "rewind-do" then
		return act_rewind_do(cx, record, ctx)
	elseif kind == "rewind-to" then
		return act_rewind_to(cx, record, ctx)
	elseif kind == "wake-omp" then
		-- `needs_wake` woke it, or it was awake.
		local ok, reason = false, "no agent named"
		local agent = Model.by_pane(ctx.agents, pane)
		if record.identity ~= nil then ok, reason = Actions.identity_ok(agent, record.identity) end
		if ok and agent.sleep == "asleep" then ok, reason = false, "it waited too long" end
		return make_ack(ctx, if ok then "done" else "refused", if not ok then reason elseif record.payload ~= nil and record.payload.woke == true then "woke" else nil)
	elseif kind == "undo-rewind" then
		return act_undo_rewind(cx, record, ctx)
	elseif kind == "text" then
		return act_text(cx, record, ctx)
	elseif kind == "start" then
		return once(cx, record, ctx, act_start)
	elseif kind == "resume" then
		return once(cx, record, ctx, act_resume)
	elseif kind == "omp-screen" then
		return act_omp_screen(cx, record, ctx)
	elseif kind == "omp-card-close" then
		ctx.verbs.close_omp_screen(cx, ctx.roster_pane)
		return make_ack(ctx, "done", nil)
	elseif kind == "terminal" then
		return act_terminal(cx, record, ctx)
	elseif kind == "run" then
		return act_run(cx, record, ctx)
	elseif kind == "git" then
		return act_git(cx, record, ctx)
	elseif kind == "files" then
		return act_files(cx, record, ctx)
	elseif kind == "interrupt" then
		-- A stop for a text that then could not go would only end the turn.
		local unseen = if pane ~= nil then images_refusal(cx, record, ctx) else nil
		if unseen ~= nil then return make_ack(ctx, "refused", unseen) end
		local ack = act_guarded(cx, record, ctx, ctx.verbs.interrupt)
		if ack.status == "done" then
			ctx.verbs.seen(cx, pane :: number)
		end
		return ack
	elseif kind == "bring" then
		return act_background(cx, record, ctx)
	elseif kind == "close" then
		if payload ~= nil and payload.window ~= nil then
			return act_background(cx, record, ctx)
		end
		local identity = record.identity
		if record.pane ~= nil and identity ~= nil and identity.pane == record.pane and identity.state == "parked" then
			return act_close_parked(cx, record, ctx)
		end
		return act_guarded(cx, record, ctx, ctx.verbs.stop)
	elseif kind == "settings" then
		local name = if payload ~= nil then payload.name else nil
		if type(name) ~= "string" then
			return make_ack(ctx, "failed", "no setting named")
		end
		local value = if payload ~= nil then payload.value else nil
		local base = if payload ~= nil then payload.base else nil
		return call(ctx, function()
			ctx.settings(cx, name, value, base, if payload ~= nil then payload.change else nil)
		end)
	elseif kind == "restart" then
		return act_restart(cx, record, ctx)
	elseif kind == "session-move" then
		return act_session_move(cx, record, ctx)
	elseif pane == nil then
		return make_ack(ctx, "failed", "no pane named")
	elseif kind == "dismiss" then
		-- payload.mode: nil (dismiss), "snooze" or "wake" (0.79.0), "alert" with
		-- payload.alert, a snoozed card's own wake time (0.83.0), "crew-snooze"
		-- (0.352.0): a snooze of one of a crew's members (lib/snooze.luau), with
		-- its group (0.353.0): payload.group, its id, and payload.panes, the
		-- members it snoozes.
		local mode = if payload ~= nil and (payload.mode == "snooze" or payload.mode == "wake" or payload.mode == "alert" or payload.mode == "crew-snooze" or payload.mode == "request") then payload.mode else nil
		local alert = if (mode == "alert" or mode == "snooze" or mode == "crew-snooze") and payload ~= nil and type(payload.alert) == "string" and C.read_choice("snooze_alert", payload.alert) == payload.alert then payload.alert else nil
		local group: { id: string, panes: { number } }? = nil
		if mode == "crew-snooze" and payload ~= nil and type(payload.group) == "string" and #payload.group <= 64 and type(payload.panes) == "table" then
			local panes: { number } = {}
			for _, member in payload.panes do
				if type(member) == "number" and #panes < 32 then table.insert(panes, member) end
			end
			group = { id = payload.group, panes = panes }
		elseif mode == "wake" and payload ~= nil and type(payload.group) == "string" and #payload.group <= 64 then
			-- A wake names the snooze group it wakes ("" for none), so a late
			-- one leaves a newer snooze alone.
			group = { id = payload.group, panes = {} }
		end
		-- A wake (0.379.2) names the dismissal it judged (payload.at,
		-- `dismissed_at`), so a late one leaves a newer one alone. A
		-- "request" dismissal (a mid-turn request's card, simul.mid_turn)
		-- names that request by its `at`, and takes nothing else.
		local at = if (mode == "wake" or mode == "request") and payload ~= nil and type(payload.at) == "number" then payload.at else nil
		if mode == "request" and at == nil then
			return make_ack(ctx, "failed", "no request named")
		end
		-- A dismissal or snooze names the spell its card showed, so a late one
		-- does nothing (`simul.card_late`); an older roster's names none.
		local card = if (mode == nil or mode == "snooze" or mode == "crew-snooze") and payload ~= nil and type(payload.since) == "number" and type(payload.state) == "string"
			then { since = payload.since, state = payload.state, request = if type(payload.request) == "number" then payload.request else nil,
				waits = simul.waits(payload.waits), waits_at = if type(payload.waits_at) == "number" then payload.waits_at else nil }
			else nil
		return call(ctx, function()
			ctx.dismiss(cx, pane :: number, mode, alert, group, at, card)
		end)
	elseif kind == "read" then
		-- 0.388.0: payload.at and payload.state name the spell the card
		-- showed, so a late read leaves a newer spell unread (two idle
		-- spells of one pane in the same second, with a turn between them,
		-- are not told apart). A window half that just loaded has no list
		-- yet: the read waits for it (`Actions.handle`).
		local at = if payload ~= nil and type(payload.at) == "number" then payload.at else nil
		if at == nil then
			return make_ack(ctx, "failed", "no spell named")
		end
		local state = if payload ~= nil and type(payload.state) == "string" then payload.state else nil
		-- A mid-turn card's read names its request too (payload.request, its
		-- `at`): only that request counts as read, not one that replaced it.
		local request = if payload ~= nil and type(payload.request) == "number" then payload.request else nil
		return call(ctx, function()
			return ctx.mark_read(cx, pane :: number, at :: number, state, request)
		end, "no such spell")
	elseif kind == "unpark" then
		return call(ctx, function()
			return ctx.unpark(cx, pane :: number, if record.payload ~= nil then record.payload.file else nil)
		end, "could not bring it back")
	end
	return make_ack(ctx, "refused", "unknown action")
end

-- Whether the agent in `pane` is listed with another program than omp
-- (Claude Code, Codex, Copilot). An agent with no program is taken for omp,
-- and so is one with an omp session (the host half found its omp session
-- file): Tern names the program by the first word of the line its shell
-- ran, so `cd /work && omp` lists as `cd` and `SIMUL_FEED_DIR=/x/feed omp`
-- as `feed` (sandbox, omp 19.5.1, 2026-12-12).
local function not_omp(ctx: Ctx, pane: number): boolean
	local agent = Model.by_pane(ctx.agents, pane)
	return agent ~= nil and not Model.has_composer(agent)
end

-- What omp runs at once in its pane instead of sending it as a message (a
-- slash command, code, or its continue shortcut: Contracts.is_command).
-- Another agent has no omp composer: its code or lone `c` goes as a plain
-- text, as Tern takes it. A lone `c` picked to go after the turn waits in
-- omp's queue as before: omp takes the shortcut only at its submit, where it
-- would stop the running turn (`resume`).
local function omp_runs(ctx: Ctx, pane: number, text: string, mode: C.Mode?): boolean
	if C.continues(text) and mode == "follow_up" then
		return false
	end
	return C.is_command(text) and not ((C.runs_code(text) ~= nil or C.continues(text)) and not_omp(ctx, pane))
end

-- Acts that only a live omp takes, on a pane Tern hibernated: a slash command,
-- code or omp's continue shortcut (Tern would send it as a prompt), and what
-- goes to omp's transcript or composer; and `wake-omp`, which is the wake
-- alone. The record waits, unacked, while the
-- pane wakes (`verbs.wake`), and the pane's later records wait behind it. A
-- plain prompt does not wait: `ask` wakes the pane by itself.
local function needs_wake(cx: any, record: C.Action, ctx: Ctx): boolean
	local agent = Model.by_pane(ctx.agents, record.pane)
	local identity = record.identity
	if agent == nil or identity == nil or not Actions.identity_ok(agent, identity) then
		return false
	end
	local payload = record.payload
	if record.act == "edit-turn" then
		-- The block waits for the wake only when it knew of it (`wake`): else
		-- it gives the edit up first, and omp would rewind after that.
		if agent.sleep == "asleep" then return payload ~= nil and payload.wake == true end
	elseif record.act == "send" then
		local text = if payload ~= nil and payload.literal ~= true then payload.text else nil
		if type(text) ~= "string" or not omp_runs(ctx, agent.pane, C.reply_text(agent.program, text), nil) then
			return false
		end
	elseif record.act == "session-move" then
		-- Its tab alone moves while it sleeps.
		if payload == nil or payload.to == nil then return false end
	elseif record.act == "wake-omp" then
		-- The switch that asked gave up by then: no wake for nothing.
		if ctx.now - record.at > require("./role_switch").WAKE_S then return false end
	elseif record.act ~= "undo-rewind" then
		return false
	end
	return agent.sleep == "asleep" or (agent.state == "idle" and ctx.verbs.unsure(cx, agent.pane, ctx.now))
end

-- How old a record of another window may be when its wake ends (s): its block
-- takes it as unanswered after TIME.list_stale_s.
local REMOTE_WAKE_S = C.TIME.list_stale_s - 5

-- One look at a record's wake: nil while it goes on, else the record's ack.
local function act_awake(cx: any, record: C.Action, ctx: Ctx, run: (record: C.Action) -> C.Ack?): C.Ack?
	local pane = record.pane :: number
	local agent = Model.by_pane(ctx.agents, pane)
	local session = require("./rewind_card").session_of(agent)
	local held = wakes[record.id]
	if held == nil then
		held = { session = session, state = {} }
		wakes[record.id] = held
	end
	local status, why = ctx.verbs.wake(cx, pane, held.state, ctx.now)
	local limit = if record.window ~= nil then REMOTE_WAKE_S else math.huge
	if record.act == "edit-turn" then
		limit = math.min(limit, if record.payload ~= nil and record.payload.wake == true then EDIT_WAKE_S else EDIT_LOOK_S)
	end
	if status ~= "failed" and ctx.now - record.at > limit then
		status, why = "failed", "the agent did not wake in time"
	elseif status == "ready" and held.session ~= nil and session ~= nil and session ~= held.session then
		-- omp's own session (the identity has Tern's): you opened another one
		-- in the pane meanwhile.
		status, why = "failed", "its session changed"
	end
	if status == nil then
		return nil
	end
	wakes[record.id] = nil
	-- Its omp did not run before, so the wake gave the pane another one.
	if record.act == "wake-omp" and held.state.awake ~= true and held.state.omp == nil then
		record = table.clone(record)
		record.payload = { woke = true }
	end
	if status ~= "ready" then
		return make_ack(ctx, if record.act == "send" then "not_sent" else "refused", why)
	end
	-- The resumed omp can start its idle state anew: the identity takes the
	-- new start. `needs_wake` checked the whole identity before the wake, and
	-- another state, folder or session still refuses.
	if agent ~= nil and record.identity ~= nil then
		agent.sleep = nil
		record = table.clone(record)
		record.identity = table.clone(record.identity :: C.Identity)
		;(record.identity :: C.Identity).since = agent.since
	end
	return run(record)
end

-- The tab opened, but the outbox still owns its message. The pane, not
-- the message (which may be in a spill file), travels in the launch ack.
-- Also whether the ack says the message was going into the composer.
local function resume_pane(ack: C.Ack): (number?, boolean)
	if ack.status ~= "confirming" or ack.detail == nil then return nil, false end
	local filling = string.match(ack.detail, "^resume:(%d+):filling$")
	return tonumber(filling or (string.match(ack.detail, "^resume:(%d+)$"))), filling ~= nil
end

-- Mark the launch before an edit or a clipboard copy. An edit claim can
-- become a clipboard claim when a reload cannot confirm the edit.
function Actions.filling(ack: C.Ack): C.Ack?
	local pane, marked = resume_pane(ack)
	if pane == nil then return nil end
	local fill = fills[pane]
	local receipt = if fill ~= nil then fill.receipt else nil
	-- Once the file holds the retry, the outbox must never replay it,
	-- even if the final ack fails after the file is removed.
	if fill ~= nil and fill.kept and receipt == "copying" then receipt = "clipboard" end
	if marked and ack.resume_receipt == receipt then return ack end
	return { status = "confirming", gen = ack.gen, at = ack.at, detail = "resume:" .. tostring(pane) .. ":filling", resume_receipt = receipt }
end

-- Handles the outbox's new records; returns the acks to write, whether they
-- differ from `acks`, and the ids of the records the outbox holds (nil when it
-- could not be read; `dispatch` takes them). A record runs at most once: its
-- ack is remembered, so a record whose ack did not reach the key gets the same
-- ack again, and a dispatched send is never sent again (a reload adopts it
-- read-only).
-- `finishing`: a roster left this window. Read its whole outbox for
-- liveness, but only advance forms that already sent a step here.
function Actions.handle(cx: any, outbox: C.Outbox?, acks: C.Acks?, ctx: Ctx, finishing: boolean?): (C.Acks, boolean, { [string]: boolean }?)
	local out = working(acks, ctx)
	local map = out.acks
	if outbox ~= nil and outbox.schema ~= C.SCHEMA then
		return out, acks ~= nil and stale_header(acks, ctx), nil
	end
	local records: { C.Action } = if outbox ~= nil then outbox.records else {}
	local live: { [string]: boolean } = {}
	for _, record in records do
		live[record.id] = true
	end

	local changed = acks ~= nil and stale_header(acks, ctx)
	local box_gen = if outbox ~= nil then outbox.gen else ""
	-- A passive watch holds only the ack, never a sendable record. Leave
	-- room for active sends even if many agents lose their feeds together.
	local watches, watch_bytes = 0, 0
	for id, ack in map do
		if not live[id] and (FINAL[ack.status] or resume_pane(ack) ~= nil) then
			local until_at = if ack.dispatch ~= nil then ack.dispatch.watch_until else nil
			if until_at ~= nil and ctx.now < until_at and watches < 8 then
				local bytes = size(ack)
				if watch_bytes + bytes <= C.LIMIT.ack_bytes / 4 then
					watches += 1
					watch_bytes += bytes
					continue
				end
			end
			map[id] = nil
			changed = true
		end
	end
	-- KV can briefly restore an older, nonempty outbox. Drop consumed acks
	-- from the key above, but keep dispatches in memory through the replay
	-- window. Count from the latest ack so even a long-held receipt stays
	-- claimed after delivery. The text itself goes at dispatch.
	for draft, ack in forgotten do
		if ctx.now - ack.at > C.TIME.action_expiry_s then forgotten[draft] = nil end
	end
	local mine = tostring(ctx.roster_pane) .. "."
	for id in probed do
		if map[id] == nil and string.sub(id, 1, #mine) == mine then probed[id] = nil end
	end
	local live_drafts: { [string]: boolean } = {}
	for _, record in records do
		live_drafts[record.id] = true
		local draft = if record.payload ~= nil then record.payload.draft else nil
		if type(draft) == "string" then
			live_drafts[draft] = true
		end
	end
	for id, ack in memo do
		local d = ack.dispatch
		if d ~= nil and retired[id] and ctx.now - ack.at > C.TIME.action_expiry_s and map[id] == nil and not live[id] then
			retired[id], memo[id] = nil, nil
			asked[d.draft], dispatched[d.draft], pending_text[d.draft] = nil, nil, nil
		elseif string.sub(id, 1, #mine) == mine then
			if d == nil then
				if not live[id] then memo[id] = nil end
			elseif live[id] or map[id] ~= nil then
				retired[id] = nil
				live_drafts[d.draft] = true
			elseif ctx.now - ack.at <= C.TIME.action_expiry_s then
				retired[id] = true
				live_drafts[d.draft] = true
			else
				memo[id] = nil
			end
		end
	end
	prune(begun, live, mine)
	-- A start that waited for a process is forgotten with its record: this
	-- roster's only (`live` holds this roster's records; the other rosters'
	-- starts, and their finished acks, are theirs to keep).
	for id, wait in making do
		if wait.owner == ctx.roster_pane and not live[id] then
			making[id] = nil
		end
	end
	prune(asked, live_drafts, mine)
	prune(late_acts, live, mine)
	prune(dispatched, live_drafts, mine)
	prune(pending_text, live_drafts, mine)
	prune(wakes, live, mine)
	-- A waiting answer's state goes with its record (ids start with the
	-- roster's pane, so another roster's stay).
	for id in waits do
		if not live[id] and string.sub(id, 1, #mine) == mine then
			waits[id] = nil
		end
	end
	for id, progress in forms do
		if not live[id] and string.sub(id, 1, #mine) == mine then
			forms[id] = nil
			if not progress.final then restore_form_focus(cx, ctx, progress, nil) end
		end
	end
	-- A pane whose answer waits for its step: its later records wait too.
	local waiting: { [number]: boolean } = {}
	local count, bytes, texts = usage(map)
	for _, record in records do
		local progress = forms[record.id]
		if finishing and progress == nil then continue end
		if record.gen ~= box_gen or (progress ~= nil and (progress.window ~= record.window or progress.pane ~= record.pane
			or record.act ~= "answer" or record.payload == nil or type(record.payload.form) ~= "table")) then
			if progress ~= nil then forms[record.id] = nil end
			continue
		end
		local stored = map[record.id]
		if stored ~= nil then
			if progress ~= nil then forms[record.id] = nil end
			-- A lost write can take the key back to `sending` or to an
			-- earlier receipt step. Never give a claimed receipt back.
			local d = stored.dispatch
			local kept = memo[record.id]
			local latest = if kept ~= nil then kept.dispatch else nil
			if d ~= nil and latest ~= nil and kept ~= nil and ((d.state == "sending" and latest.state ~= "sending")
				or (not FINAL[d.state] and FINAL[latest.state]) or (d.receipt == nil and latest.receipt ~= nil)
				or (latest.command ~= nil and latest.command.run ~= nil and (d.command == nil or d.command.run == nil))) then
				map[record.id] = kept
				changed = true
			end
			continue
		end
		if record.pane ~= nil and waiting[record.pane] then
			continue
		end
		-- A full key makes new records wait unhandled (in order); the block
		-- keeps them, and they are acked when room comes back.
		if count >= C.LIMIT.ack_records or (record.act == "text" and texts > 0) then
			break
		end
		local expiry = if record.window ~= nil then C.TIME.list_stale_s else C.TIME.action_expiry_s
		local expired = ctx.now - record.at > expiry
		local remembered = memo[record.id]
		if remembered ~= nil then
			-- The initial ack write failed before dispatch. No key accepted
			-- this send and this half still has the unsubmitted text.
			local d = remembered.dispatch
			if expired and d ~= nil and d.state == "sending" and pending_text[d.draft] ~= nil then
				pending_text[d.draft] = nil
				local refused = copy_dispatch(d)
				refused.state = "refused"
				remembered = make_ack(ctx, "refused", "expired")
				remembered.dispatch = refused
				memo[record.id] = remembered
			end
			local base, text = ack_sizes(remembered)
			if bytes + base > C.LIMIT.ack_bytes then break end
			map[record.id] = remembered
			changed = true
			count += 1
			bytes += base
			if text > 0 then texts += 1 end
			continue
		end
		if bytes + ACK_RESERVE > C.LIMIT.ack_bytes then break end
		local ack: C.Ack?
		-- A long text waits in a file beside the outbox (lib/spill.luau).
		local full, gone = Spill.load(record, ctx.read, ctx.data or "")
		-- A record already at work (a wait, a form, a wake, an open that Tern
		-- stopped: `once`) has its own limits.
		local active = waits[record.id] ~= nil or forms[record.id] ~= nil or wakes[record.id] ~= nil or begun[record.id] ~= nil
		local late = late_after(record)
		if late ~= nil and (ctx.now - record.at <= late or active) then
			late = nil
		end
		-- Match sync_acks at the sending roster. This limits admission, not
		-- an accepted action's receipt, form, wake or process.
		if expired and not active and record.act ~= "resume" then
			ack = make_ack(ctx, "refused", "expired")
		elseif full == nil then
			ack = make_ack(ctx, "failed", gone)
		elseif late ~= nil then
			local why = "it waited too long"
			if full.act == "resume" and ctx.toast ~= nil then
				local text = if full.payload ~= nil and type(full.payload.text) == "string" and trim(full.payload.text) ~= "" then full.payload.text else nil
				ctx.toast(cx, "Simul could not resume a session", why .. give_back(cx, ctx, text))
			end
			ack = make_ack(ctx, "refused", why)
		elseif ctx.listed == false and (full.identity ~= nil or full.act == "restart" or full.act == "read") then
			-- A window half that just loaded has no list yet, so every agent
			-- would read as gone: a send right after a release was refused as
			-- "the agent changed" (user, 2026-11-26). It waits for the list;
			-- the pane's records that need no list (a transcript read) go on.
			continue
		elseif wakes[full.id] ~= nil or needs_wake(cx, full, ctx) then
			ack = act_awake(cx, full, ctx, function(awake: C.Action): C.Ack?
				return act(cx, awake, ctx, map)
			end)
		else
			ack = act(cx, full, ctx, map)
		end
		if ack == nil then
			if record.pane ~= nil then
				waiting[record.pane] = true
			end
			continue
		end
		local form = forms[record.id]
		if form ~= nil then form.final = true end
		map[record.id] = ack
		memo[record.id] = ack
		changed = true
		count += 1
		-- A recalled send left omp: its receipt stops (it never shows).
		local recalled = if record.act == "recall" and ack.status == "done" and record.payload ~= nil then record.payload.draft else nil
		local held = if type(recalled) == "string" then map[recalled] else nil
		if held ~= nil and held.dispatch ~= nil then
			local d = copy_dispatch(held.dispatch)
			d.state = "done"
			local closed: C.Ack = { status = "done", gen = ctx.gen, at = ctx.now, detail = "recalled", dispatch = d }
			map[recalled :: string] = closed
			if memo[recalled :: string] ~= nil then
				memo[recalled :: string] = closed
			end
		end
		local base, text = ack_sizes(ack)
		bytes += base
		if text > 0 then
			texts += 1
		end
	end
	return out, changed, live
end

-- Hands one send to its agent: a plain prompt to an idle agent (`ask`), or
-- omp's steer or follow-up to a working one, through its composer.
-- A slash command or code goes through omp's composer as typed there, idle
-- or working (Tern's `ask` would send a command as a prompt, and hold code
-- as a pending prompt that refuses every later `ask`).
local function deliver(cx: any, ctx: Ctx, pane: number, text: string, mode: C.Mode?, literal: boolean?, rewound: string?, resend: boolean?): (boolean, string?, boolean?)
	if literal then
		return ctx.verbs.ask(cx, pane, text, true)
	elseif omp_runs(ctx, pane, text, mode) then
		return ctx.verbs.steer(cx, pane, text, rewound)
	elseif mode == "follow_up" then
		return ctx.verbs.follow_up(cx, pane, text, rewound)
	elseif mode == "steer" then
		return ctx.verbs.steer(cx, pane, text, rewound)
	end
	return ctx.verbs.ask(cx, pane, text, nil, rewound, resend)
end

-- Whether omp runs a text at once: a slash command or code (Contracts.is_command).
Actions.command = C.is_command

-- Command outcomes ----------------------------------------------------------------
--
-- What omp did with a slash command, code or its continue shortcut comes
-- from Simul's omp extension (FEED.md §4.11-4.13), never from omp's words: a
-- compaction's run (`compaction_step`), a side question's run (`side_step`),
-- else the text's receipt (`receipt_step`; for /switch the feed's model, and
-- for the continue shortcut the turn's start). omp's screen gives only words
-- for the card to show; when omp draws them otherwise, the card shows
-- Simul's words and the state still holds.

-- The node under `main` of a surface read (a read with `root` puts it there).
local function region(tree: any): any?
	return if type(tree) == "table" then tree.main else nil
end

-- A send's own input reaches the feed this long after its record's
-- whole-second time at most: the second's rest, omp's input, and the
-- writer's 250 ms flush (FEED.md §1). Past RUN_QUIET_S the feed holds
-- every input omp got, as the writer writes within 250 ms of a change.
local RUN_SEEN_S = 1.5
local RUN_QUIET_S = 3
-- A run omp got this long after the send's second is not the send's: an
-- input hook can hold omp's input for a moment.
local RUN_LATE_S = 10
-- A compaction omp works on beside a turn ends after that turn (a handoff
-- is applied then): the wait goes on while the agent works, up to this long
-- after the send.
local RUN_MAX_S = 1800
-- Runs that omp started (a compaction's or a side question's): one of them
-- beats a run that omp did not start.
local STARTED: { [string]: boolean } = { running = true, done = true, failed = true, cancelled = true, started = true }

-- The run (a Feed.Compaction or a Feed.SideRun) that stands for send `d`
-- (ack `id`): the one it claimed before, else, once the feed holds the
-- send's own input (written RUN_SEEN_S after the send's second, or
-- RUN_QUIET_S passed), a run that omp got after the send's floor and near
-- the send, and that no other send of the same kind to the pane claimed;
-- a compaction's run also asked for the send's method (`asked`, FEED.md
-- §4.12), so a /compact typed in the pane with another method is not it.
-- A side question's runs match by its question's fingerprint (`qfp`, FEED.md
-- §4.13) when any run that could be the send's has one (writers from
-- 0.395.0); else, as a compaction's, by time, not by text. omp turns a typed
-- emoticon into an emoji before its input hook, so when no `qfp` is the
-- send's, a run whose input has its words (`worded`, as a receipt's
-- `loose`) and whose question no other send asks is, unless runs of two
-- questions have those words. A run omp
-- started beats one it refused (omp runs one compaction and one side
-- question at a time, so of a send and the same command typed in the pane a
-- moment apart, the started one is the one that ran); then the newest. Nil
-- when there is none (yet), or the claimed one left omp's list.
local function claim_run(list: { any }, written: number?, d: C.Dispatch, id: string, acks: { [string]: C.Ack }, now: number, worded: ((any) -> boolean)?): any?
	local command = assert(d.command)
	-- The stored run key is the writer's timestamp. If two runs have
	-- that key, a later poll cannot tell which one it chose.
	local function unique(candidate: any?): any?
		if candidate ~= nil then
			for _, run in list do
				if run ~= candidate and stamp(run) == stamp(candidate) then return nil end
			end
		end
		return candidate
	end
	if command.run ~= nil then
		for _, run in list do
			if stamp(run) == command.run then
				return unique(run)
			end
		end
		return nil
	end
	if (written == nil or written < command.at + RUN_SEEN_S) and now < command.at + RUN_QUIET_S then
		return nil
	end
	local side = command.name == "btw"
	-- A handoff a 0.391.0 Simul sent has no `asked`; a handoff's is always
	-- "handoff" (and an old writer's `handoffs` rows read as asked so).
	local asked = command.asked or (if command.name == "handoff" then "handoff" else nil)
	local claimed: { [number]: boolean } = {}
	-- The questions other sends still look for.
	local awaited: { [string]: boolean } = {}
	other_dispatches(d, id, acks, function(other, pending)
		local theirs = other.command
		if theirs ~= nil and (theirs.name == "btw") == side then
			if theirs.run ~= nil then
				claimed[theirs.run] = true
			elseif pending and theirs.qfp ~= nil then
				awaited[theirs.qfp] = true
			end
		end
	end)
	-- No floor: the feed was missing at the send, so this machine's clock tells.
	local floor = command.floor
	local eligible: { any } = {}
	local by_qfp = false
	for _, run in list do
		local later = if floor ~= nil then stamp(run) > floor else run.at > command.at - 1
		if later and run.at < command.at + RUN_LATE_S and not claimed[stamp(run)] and (side or run.asked == asked) then
			table.insert(eligible, run)
			by_qfp = by_qfp or (side and command.qfp ~= nil and run.qfp ~= nil)
		end
	end
	local function best(mine: (any) -> boolean): any?
		local found: any? = nil
		for _, run in eligible do
			if mine(run) then
				local better = found == nil
					or (STARTED[run.state] and not STARTED[found.state])
					or (STARTED[run.state] == STARTED[found.state] and run.at > found.at)
				if better then
					found = run
				end
			end
		end
		return found
	end
	local found = best(function(run) return not by_qfp or run.qfp == command.qfp end)
	if found == nil and by_qfp and worded ~= nil then
		local function alike(run: any): boolean
			return not awaited[run.qfp] and worded(run)
		end
		-- Two questions with the same words (only short or non-Latin ones
		-- besides `btw`): which is the send's cannot be told.
		local asked: string? = nil
		for _, run in eligible do
			if alike(run) then
				if asked ~= nil and run.qfp ~= asked then return nil end
				asked = run.qfp
			end
		end
		found = best(alike)
	end
	return unique(found)
end

-- Keeps the run a send claimed (`stamp`) in its command record, so a later
-- look finds the same run and other sends leave it.
local function keep_run(d: C.Dispatch, run: any?)
	local command = assert(d.command)
	if run ~= nil and command.run ~= stamp(run) then
		local claimed = table.clone(command)
		claimed.run = stamp(run)
		-- A question matched by its words may contain omp's replacement
		-- for an emoticon. Late proof must name that exact input. Do not
		-- adopt a different fingerprint on a legacy time-only match.
		if command.name == "btw" and run.qfp ~= nil and command.qfp ~= nil then
			d.text_fp = run.fp
		end
		d.command = claimed
	end
end

-- omp's own words for what a command did, for the card to show: its newest
-- warning or error after the send (with `toasts`, also a status toast: omp
-- refuses a side question in one). Display only. Beside a turn a notice
-- counts only when it names the command ("A /btw question is still
-- running"): the turn's own notices (a model fallback, a tool's warning) are
-- not the command's. Nil when the transcript before the send was not read,
-- or omp drew it again since (it does after a compaction).
local function notice_words(cx: any, ctx: Ctx, d: C.Dispatch, toasts: boolean): string?
	local command = assert(d.command)
	if command.after == nil then
		return nil
	end
	local found, rebuilt = Commands.new_rows(ctx.verbs.surface(cx, d.pane, MAIN_ROWS), command.after)
	if rebuilt then
		return nil
	end
	for i = #found, 1, -1 do
		local row = found[i]
		local role = if type(row.p) == "table" then row.p.role else nil
		if role == "omp.notice.warning" or role == "omp.notice.error" or (toasts and role == "omp.toast.status") then
			local whole = region(ctx.verbs.surface(cx, d.pane, { as = "table", root = row.id, depth = 8, nodes = 400 }))
			local words = Commands.text_of(whole or row, Commands.TEXT)
			if words ~= "" and (not command.beside or string.find(words, "/" .. command.name, 1, true) ~= nil) then
				return words
			end
		end
	end
	return nil
end

-- One look at a compaction's run in the feed (FEED.md §4.12): a /handoff
-- (`name` "handoff") or another /compact. omp applies a handoff it writes
-- beside a turn once that turn ends, so the wait goes on while the agent
-- works. No result in the wait is an unknown outcome, never a success (C11).
local function compaction_step(cx: any, ctx: Ctx, d: C.Dispatch, id: string, acks: { [string]: C.Ack }, session: string?): (C.Status, string?)
	local command = assert(d.command)
	local handoff = command.name == "handoff"
	local noun = if handoff then "handoff" else "compaction"
	local list, written, legacy = compactions_for(cx, ctx, d.pane, session)
	-- A 0.391.0 writer keeps only handoffs.
	if legacy and not handoff then return "sent", nil end
	local run: Feed.Compaction? = if list ~= nil then claim_run(list, written, d, id, acks, ctx.now) else nil
	keep_run(d, run)
	local state = if run ~= nil then run.state else nil
	if run ~= nil and state == "done" then
		return "sent", nil
	elseif run ~= nil and state == "cancelled" then
		return "failed", if handoff then "Handoff cancelled" else "Compaction cancelled"
	elseif run ~= nil and state == "failed" then
		return "failed", run.error or "the " .. noun .. " did not finish"
	elseif run ~= nil and state == "not_started" then
		return "failed", notice_words(cx, ctx, d, false) or "omp did not start the " .. noun
	end
	if state == "running" then
		local agent = Model.by_pane(ctx.agents, d.pane)
		if agent ~= nil and agent.state == "working" then
			d.deadline = math.max(d.deadline, math.min(ctx.now + Commands.wait_s(command.name), command.at + RUN_MAX_S))
		end
	end
	if ctx.now >= d.deadline then
		return "unconfirmed", "omp did not confirm the " .. noun
	end
	-- lib/handoffs.luau moves the card on HANDOFF_PROGRESS: only a handoff
	-- omp started.
	return "confirming", if state == "running" and handoff then Commands.HANDOFF_PROGRESS else Commands.running(command.name)
end

-- One look at a side question's run in the feed (FEED.md §4.13): omp
-- started it (a new topic in its BTW history), or did not (another side
-- question runs, or no model). A submit alone proves nothing: omp can give
-- the question back to its composer.
local function side_step(cx: any, ctx: Ctx, d: C.Dispatch, id: string, acks: { [string]: C.Ack }, session: string?, receipts: { Feed.Receipt }?): (C.Status, string?)
	local list, written = side_runs_for(cx, ctx, d.pane, session)
	local loose = d.loose_fp
	-- A run's `fp` and `at` are those of its input's receipt, which carries
	-- the words alone.
	local worded = if loose == nil then nil else function(run: any): boolean
		if receipts == nil then return false end
		for _, receipt in receipts do
			if receipt.at == run.at and receipt.fp == run.fp then
				return receipt.loose == loose
			end
		end
		return false
	end
	local run: Feed.SideRun? = if list ~= nil then claim_run(list, written, d, id, acks, ctx.now, worded) else nil
	keep_run(d, run)
	if run ~= nil and run.state == "started" then
		return "sent", nil
	elseif run ~= nil and run.state == "not_started" then
		return "failed", notice_words(cx, ctx, d, true) or "omp did not start the side question"
	end
	if ctx.now >= d.deadline then
		return "unconfirmed", "omp did not confirm the side question"
	end
	return "confirming", "Waiting for omp to accept the side question"
end

-- How long after omp settled a /switch's receipt the feed's model must have
-- changed: the writer writes within 250 ms of a change (FEED.md §1), and omp
-- sets the session's model while it runs the command.
local SWITCH_S = 3

-- omp's receipts for the command `d`: after one that leaves the session
-- (`/new`), those in the feed omp writes now, which Tern names only seconds
-- later. Not for a message: what omp took since is no answer to one of the old
-- session.
local function command_receipts(cx: any, ctx: Ctx, d: C.Dispatch, id: string, acks: { [string]: C.Ack }): ({ Feed.Receipt }?, string?)
	local list, source = receipts_for(cx, ctx, d.pane, d.told)
	if ctx.verbs.newest_receipts == nil or not Commands.leaves_session((d.command :: any).text) then return list, source end
	local found = if list ~= nil then claim(list, d, id, acks, source) else nil
	if found ~= nil and found.state ~= "held" then return list, source end
	return ctx.verbs.newest_receipts(cx, d.pane) or list, nil
end

-- One look at another command's receipt (FEED.md §4.11): `back` when omp's
-- composer holds it again; `taken` once omp ran it (`via` "free") or put it
-- in the conversation (`via` "message": omp has no such command, or code
-- went to the model as a message). A receipt omp still holds at the
-- deadline is no outcome: the wait goes on while the agent works (omp holds
-- a command while a tool runs), then it is unconfirmed. No receipt in the
-- wait is an unknown outcome, never a success (C11).
--
-- A /switch with arguments whose send saw the feed's live facts
-- (`command.live`) goes by the feed's model and thinking level instead: omp
-- takes a /switch it refuses ("Model nope not found") as freely as one it
-- runs, so a free receipt cannot tell them apart. Sent once the model, or the
-- level known at the send (`/switch A:high` on model A changes only that),
-- differs from the one at the send; failed when omp settled the receipt
-- (`taken` or `back`) and both stayed for SWITCH_S, with omp's notice as the
-- card's words. A writer without live facts keeps the receipt rule.
local function receipt_step(cx: any, ctx: Ctx, d: C.Dispatch, receipt: Feed.Receipt?, source: string?): (C.Status, string?)
	local command = assert(d.command)
	-- A different session's model cannot confirm a switch in this one.
	local listed = if command.live then Model.by_pane(ctx.agents, d.pane) else nil
	local facts = if listed ~= nil and listed.omp_session == d.omp_session then live_facts_for(cx, ctx, d.pane) else nil
	-- Losing a field during a feed update does not prove a switch. Only
	-- compare values the writer supplied on both sides of the command.
	if facts ~= nil and ((command.model ~= nil and facts.model ~= nil and facts.model ~= command.model)
		or (command.effort ~= nil and facts.effort ~= nil and facts.effort ~= command.effort)) then
		return "sent", nil
	end
	if receipt ~= nil then
		if d.receipt == nil and receipt.via == "free" and source ~= nil and d.omp_session ~= nil
			and source ~= d.omp_session and not Commands.leaves_session(command.text) then
			return "unconfirmed", "its session changed"
		end
		d.receipt, d.text_fp, d.loose_fp = stamp(receipt), receipt.fp, nil
		if receipt.state == "taken" and receipt.via == "message" then
			return "sent", if C.is_slash(command.text)
				then "omp has no /" .. (Commands.parse(command.text) or command.name) .. " command: it sent the text to the model"
				else "omp sent it to the model as a message"
		elseif receipt.state == "taken" and receipt.via ~= "command" and command.beside and not Commands.leaves_session(command.text)
			and (d.omp_session == nil or left_session(cx, ctx, Model.by_pane(ctx.agents, d.pane), d.omp_session, source)) then
			-- A free composer cannot tell a completed command from one
			-- that /new dropped. Only positive delivery evidence counts.
			return "unconfirmed", if d.omp_session == nil then "omp did not confirm the command" else "its session changed"
		elseif command.live and receipt.state ~= "held" then
			if command.settled == nil then
				local kept = table.clone(command)
				kept.settled = receipt.done_at or ctx.now
				d.command, command = kept, kept
			end
		elseif receipt.state == "back" then
			return "failed", "omp put it back in its composer"
		elseif receipt.state == "taken" and receipt.via == "command" then
			-- omp runs a skill: it says and opens nothing for it. A menu open in
			-- the pane now is from what you type there.
			return "sent", nil
		elseif receipt.state == "taken" then
			-- What omp said or opened, for the card only (C11: a success
			-- that shows elsewhere, such as the model after /switch, has no
			-- words).
			local words = notice_words(cx, ctx, d, false)
			if words == nil then
				local opened = Commands.opened(region(ctx.verbs.surface(cx, d.pane, { as = "table", root = "layer", depth = 2, nodes = 40 })))
				words = if opened ~= nil then "omp opened " .. opened .. " in its pane" else nil
			end
			return "sent", words
		end
	end
	local settled = command.settled
	if settled ~= nil and facts ~= nil and command.model ~= nil and facts.model ~= nil
		and (command.effort == nil or facts.effort ~= nil) then
		if ctx.now >= settled + SWITCH_S then
			return "failed", notice_words(cx, ctx, d, false) or "omp did not change the model or its thinking level"
		end
		return "confirming", nil
	end
	local held = receipt ~= nil and receipt.state == "held"
	if held then
		local agent = Model.by_pane(ctx.agents, d.pane)
		if agent ~= nil and agent.state == "working" then
			d.deadline = math.max(d.deadline, math.min(ctx.now + Commands.wait_s(command.name), command.at + RUN_MAX_S))
		end
	end
	if ctx.now >= d.deadline then
		return "unconfirmed", if held then "omp still holds it" else "omp did not confirm the command"
	end
	return "confirming", Commands.running(command.name)
end

-- One look at omp's continue shortcut: omp fires no input for it, so it has
-- no receipt (FEED.md §4.11); omp starts a turn instead. Sent once the
-- agent's turn started after the send: Tern shows it working, its turn
-- started in the send's second or later, or the feed's run did (`run_started`
-- of `Verbs.live_facts`: omp's continue starts a run with a hidden developer
-- message, which leaves the feed's `turn.started_at`, and so Tern's turn
-- start, where it was). No turn in the wait is unknown.
local function continue_step(cx: any, ctx: Ctx, d: C.Dispatch): (C.Status, string?)
	local command = assert(d.command)
	local agent = Model.by_pane(ctx.agents, d.pane)
	if agent ~= nil and agent.omp_session == d.omp_session and not moved_session(agent, d.omp_session) then
		local function newer(at: number?, before: number?): boolean
			return at ~= nil and at >= command.at and (if before ~= nil then at > before else not command.beside or at >= command.at + 1)
		end
		if (command.beside == false and agent.state == "working") or newer(agent.turn_started, command.turn_before) then
			return "sent", nil
		end
		local facts = live_facts_for(cx, ctx, d.pane)
		if facts ~= nil and newer(facts.run_started, command.run_before) then
			return "sent", nil
		end
	end
	if ctx.now >= d.deadline then
		return "unconfirmed", "omp did not start a turn"
	end
	return "confirming", Commands.running(command.name)
end

-- One look at a command's outcome: by its run in the feed (`feed`), else by
-- omp's turn for the continue shortcut, else by its receipt.
local function command_step(cx: any, ctx: Ctx, d: C.Dispatch, id: string, acks: { [string]: C.Ack }): (C.Status, string?)
	local command = assert(d.command)
	-- After the card's /new the live writer can lead the list. Dispatch
	-- recorded the session it actually typed into. Read both the run and
	-- its receipt there, never in the stale list's session.
	local target = if command.feed and d.bypass and d.told == d.omp_session then d.told else nil
	local list: { Feed.Receipt }?, source: string?
	if target ~= nil then
		source = target
		if ctx.verbs.receipts ~= nil then list = ctx.verbs.receipts(cx, target, d.pane) end
	else
		list, source = command_receipts(cx, ctx, d, id, acks)
	end
	-- Refused for its session: omp never got it, so it has no run.
	local receipt = if list ~= nil then claim(list, d, id, acks, source) else nil
	if receipt ~= nil and receipt.state == "refused" then
		d.receipt = stamp(receipt)
		Feed.refused(d.pane, receipt.at)
		return "not_sent", "its session changed"
	end
	if command.feed then
		if target == nil then
			local agent = Model.by_pane(ctx.agents, d.pane)
			target = if agent ~= nil then agent.omp_session else nil
		end
		if command.run == nil and d.omp_session ~= nil and target ~= nil and target ~= d.omp_session then
			-- A new session's run of the same command is not proof.
			return "unconfirmed", "its session changed"
		end
		if command.name == "btw" then
			return side_step(cx, ctx, d, id, acks, target, list)
		end
		return compaction_step(cx, ctx, d, id, acks, target)
	end
	-- A compaction that an older Simul sent and read on omp's screen: its
	-- outcome cannot be told now, and silence is never a success (C11).
	if (command.name == "handoff" or command.name == "compact") and not not_omp(ctx, d.pane) then
		return "unconfirmed", "omp did not confirm the " .. (if command.name == "handoff" then "handoff" else "compaction")
	end
	if command.name == "continue" then
		return continue_step(cx, ctx, d)
	end
	return receipt_step(cx, ctx, d, receipt, source)
end

-- Calls `ask` for each send this half wrote as `sending` and has not asked yet
-- (run it after the window wrote handle's acks), after a fresh read of its agent,
-- and moves it to `queued`; to `not_sent` when the read fails or the agent no
-- longer is at its prompt in the same place; to `failed` with the error when
-- `ask` fails. A dispatch from another generation is never asked. `held`: the
-- record ids the outbox held at this pass's `handle` (nil: unknown).
function Actions.dispatch(cx: any, acks: C.Acks, ctx: Ctx, held: { [string]: boolean }?): (C.Acks, boolean)
	local out = working(acks, ctx)
	local changed = stale_header(acks, ctx)
	-- The starts that wait for a process (git init, a sandbox's guard) go on
	-- when it has ended: omp opens, or the start fails with the reason. A start
	-- whose record the block's outbox no longer holds (`handle` forgets it) or
	-- that this half knows nothing of (it loaded again) fails without opening
	-- omp. A roster that reloads keeps the record, and its restored form waits
	-- on it (roster.luau `adopt_outbox`), so it cannot start a second agent
	-- beside it. An ended start keeps its ack, replayed while the block has
	-- not consumed it: a lost write is no failure.
	local waiting: { string } = {}
	for id, ack in out.acks do
		if ack.status == "making" then
			table.insert(waiting, id)
		end
	end
	table.sort(waiting)
	for _, id in waiting do
		local wait = making[id]
		local ack = out.acks[id]
		local final: C.Ack? = nil
		if ack.detail == "late" or ack.detail == "late:move" then
			local act_wait = late_acts[id]
			local result = if act_wait ~= nil then act_wait.result else nil
			if result ~= nil then
				final = late_ack(ctx, result)
			elseif act_wait == nil or ack.gen ~= ctx.gen or ctx.now - ack.at > (act_wait.wait_s or LATE_WAIT_S) then
				final = make_ack(ctx, "failed", if ack.detail == "late:move" then "the move stopped before its end. If the agent is in its new folder, restart it, then type /reload in its pane"
					else "its end is not confirmed. Look at the agent")
			end
		elseif wait ~= nil and wait.final ~= nil then
			final = wait.final
		elseif wait ~= nil and wait.stage == "composer" and ack.gen == ctx.gen then
			final = first_command(cx, ctx, wait)
			wait.final = final
		elseif ack.detail == "composer" then
			final = uncertain_start(ctx)
		elseif wait == nil or ack.gen ~= ctx.gen then
			-- This half forgot the start: the roster dropped the record
			-- (`handle`), or this half reloaded. A roster that still holds the
			-- record says it; one that does not (or an outbox not read) cannot,
			-- so a toast from here. Kit's write goes on without this half: the
			-- message comes back after it, so that no second start races it.
			if ack.detail ~= "kit" or ctx.now - ack.at > Actions.KIT_WAIT_S then
				local why = "Simul reloaded while the new agent waited; nothing was opened"
				if (held == nil or not held[id]) and ctx.toast ~= nil then
					ctx.toast(cx, "Simul could not open the new agent", why)
				end
				final = start_failed(ctx, why)
			end
		elseif wait.result ~= nil then
			local result = wait.result
			wait.result = nil
			if wait.stage == "feed" then
				wait.feed = result.ok
			end
			if not result.ok and wait.stage ~= "feed" then
				final = start_failed(ctx, result.why or (if wait.stage == "kit" then "Kit did not add the bundles" else "git init failed"))
			elseif wait.stage == "temp" and (type(result.cwd) ~= "string" or string.sub(result.cwd, 1, 1) ~= "/") then
				final = start_failed(ctx, "the temp folder was not made")
			else
				if wait.stage == "temp" then
					wait.cwd = result.cwd :: string
				end
				wait.began = ctx.now
				local next_ack = proceed(cx, ctx, id, wait)
				wait.began = nil
				if next_ack.status ~= "making" or next_ack.detail == "composer" then
					final = next_ack
				elseif next_ack.detail ~= ack.detail then
					-- The ack says that Kit writes, for a half that reloads now.
					out.acks[id], changed = next_ack, true
					if memo[id] ~= nil then memo[id] = next_ack end
				end
			end
			if final ~= nil then
				wait.final = final
			end
		elseif wait.began ~= nil and ctx.now - wait.began > CUT_S then
			-- The start would wait for ever, and its form with it.
			final = cut_short(ctx)
			wait.final = final
		end
		if final ~= nil then
			out.acks[id] = final
			if memo[id] ~= nil then
				memo[id] = final
			end
			changed = true
		end
	end
	local ids: { string } = {}
	for id, ack in out.acks do
		local d = ack.dispatch
		if d ~= nil and d.state == "sending" and d.gen == ctx.gen and not asked[d.draft] then
			table.insert(ids, id)
		end
	end
	table.sort(ids, action_before)
	for _, id in ids do
		local ack = out.acks[id]
		local d = copy_dispatch(ack.dispatch :: C.Dispatch)
		-- Remembered before the call: whatever happens next, it is asked once.
		asked[d.draft] = true
		local text = pending_text[d.draft]
		pending_text[d.draft] = nil
		local state: C.Status, detail: string?
		if text == nil then
			state, detail = "failed", "the text is gone"
		else
			-- A fresh read of the agent right before the call: it may have moved
			-- on since the block saw it or since `handle` wrote the dispatch.
			-- Tern's `working` for a prompt omp never began (Feed.settle): the
			-- card shows the agent idle, and its plain reply goes through omp's
			-- composer, which takes it as a prompt.
			local unstarted = d.mode == nil and Feed.unstarted(d.pane)
			-- A plain prompt to an idle pane goes by `ask` (`deliver`).
			local wakes = d.literal or not omp_runs(ctx, d.pane, text, nil)
			local listed = Model.by_pane(ctx.agents, d.pane)
			local waking = listed ~= nil and listed.sleep == "asleep"
			local fresh, why, now_state, row = fresh_ok(cx, ctx, d.pane, d.identity, true, not d.literal and (d.mode ~= nil or unstarted), wakes)
			local busy = now_state == "working" and not unstarted
			-- The row read now: the list may predate a new session's file.
			if d.bypass then
				if fresh then
					local live = if not waking and not not_omp(ctx, d.pane) then writer_session(cx, ctx, d.pane, row) else nil
					d.omp_session = live or file_session(row) or d.omp_session
					if listed == nil or listed.omp_session ~= d.omp_session then d.told = d.omp_session end
				end
			elseif elsewhere(cx, ctx, d.pane, row, d.omp_session) then
				fresh, why = false, "its session changed"
			end
			if not fresh then
				state, detail = "not_sent", why
			else
				-- What a slash command, code or omp's continue shortcut did
				-- comes from Simul's omp extension (FEED.md §4.11-4.13),
				-- never from omp's screen (`command_step`).
				local how: C.Mode? = if busy then d.mode elseif now_state == "working" then "steer" else nil
				local runs = not d.literal and omp_runs(ctx, d.pane, text, how)
				local name, args = Commands.parse(text)
				-- The session the text is for, said to omp before Tern types it.
				-- Not for a sleeping pane (it wakes as another process), nor for
				-- omp's continue shortcut, which its extensions never see, or a
				-- bare /btw, which holds no text of yours.
				local take_back: (() -> ())? = nil
				if not d.bypass and d.omp_session ~= nil and ctx.verbs.expect ~= nil and listed ~= nil and type(listed.omp_session) == "string"
					and not d.literal and not waking and not C.continues(text) and not (name == "btw" and args == "") then
					take_back, d.told = ctx.verbs.expect(cx, listed.omp_session, d.pane, { id = d.draft, session = d.omp_session, fp = d.text_fp, loose = d.loose_fp, pid = row.pid })
				end
				local command = d.command
				if not runs and command ~= nil then
					-- A Continue shortcut sent as a follow-up is ordinary text.
					d.command, d.prompt = nil, true
					d.deadline = ctx.now + C.TIME.receipt_timeout_s
				elseif command ~= nil then
					if not command.feed and command.name ~= "continue" and d.floor_here and take_back == nil
						and receipts_for(cx, ctx, d.pane, d.told) == nil then
						-- No receipt support and no guard that can refuse it.
						d.command = nil
					else
						local sent = table.clone(command)
						sent.beside, sent.at = busy, ctx.now
						-- The old list's floor cannot exclude a run that
						-- already existed in the writer's new session.
						if sent.feed and d.bypass and d.told ~= nil then
							local prior: { any }? = if sent.name == "btw" then side_runs_for(cx, ctx, d.pane, d.told)
								else compactions_for(cx, ctx, d.pane, d.told)
							sent.floor = newest(prior) or sent.floor
						end
						-- The transcript gives only the words to show on the card.
						sent.after = Commands.baseline(ctx.verbs.surface(cx, d.pane, MAIN_ROWS))
						d.command = sent
					end
				end
				-- An agent that stopped working takes a plain prompt.
				local ok, err, holds = deliver(cx, ctx, d.pane, text, how, d.literal, d.rewound, d.resend)
				if not ok and take_back ~= nil then take_back() end
				if ok and d.command ~= nil then
					-- `tick` looks again until the feed gives an outcome
					-- (user, 2026-11-11: "if i use /handoff the card shows a
					-- message about something in the agents pane").
					d.deadline = ctx.now + Commands.wait_s(d.command.name)
					state, detail = command_step(cx, ctx, d, id, out.acks)
				elseif ok and runs then
					state = "sent"
				elseif ok then
					local omp = not not_omp(ctx, d.pane)
					-- A sleeping omp's feed is old until Tern wakes it. An
					-- omp that heard of the text can still refuse it. Wait
					-- for either even without a fresh feed.
					if omp and (waking or take_back ~= nil) then
						state = "queued"
					else
						local list, source
						if omp then list, source = receipts_for(cx, ctx, d.pane, d.told) end
						if list ~= nil then
							-- Claim what this read already shows. The next poll
							-- can be in a different session of this process.
							if source == d.omp_session then
								local receipt = claim(list, d, id, out.acks, source)
								if receipt ~= nil then d.receipt, d.text_fp, d.loose_fp = stamp(receipt), receipt.fp, nil end
							end
							state = "queued"
						elseif holds then
							-- Without receipts only Tern knows whether it
							-- typed a held prompt (`held_step`).
							state, d.tern_holds = "queued", true
						elseif omp and not d.floor_here then
							-- It kept receipts before Tern typed. Losing that
							-- feed during the send is not an acknowledgement.
							state = "queued"
						else
							state = "sent"
						end
					end
				end
				if ok then
					ctx.verbs.seen(cx, d.pane)
				else
					state, detail = "failed", err or "failed"
				end
			end
		end
		d.state = state
		local replaced: C.Ack = { status = state, gen = ctx.gen, at = ctx.now, detail = detail, dispatch = d }
		out.acks[id] = replaced
		-- If the window's write is lost, `handle` puts this ack back over the
		-- stored `sending` one.
		if memo[id] ~= nil then
			memo[id] = replaced
		end
		changed = true
	end
	return out, changed
end

-- Whether a new agent's first message, or a resumed session's text, is
-- still watched (`watch_starts`).
function Actions.watching(): boolean
	return next(starts) ~= nil or next(fills) ~= nil
end

-- The resumed sessions' messages to keep for the next load when they changed
-- since the last `fills_kept`, as `{ [pane as text]: { text, at, id, claimed, receipt } }`; nil
-- when unchanged. The caller calls `fills_kept` once it wrote them, so a
-- failed write is tried again.
function Actions.fills_saved(): { [string]: Fill }?
	if not fills_dirty then return nil end
	local out: { [string]: Fill } = {}
	for pane, fill in fills do
		out[tostring(pane)] = { text = fill.text, at = fill.at, id = fill.id, claimed = fill.claimed, receipt = fill.receipt }
	end
	return out
end

function Actions.fills_kept()
	fills_dirty = false
	for _, fill in fills do fill.kept = true end
end

-- Takes back what `fills_saved` kept, after a reload: each message waits for
-- its omp again (or runs out from its first wait). Bad entries are dropped.
function Actions.restore_fills(saved: any)
	if type(saved) ~= "table" then return end
	for key, fill in saved do
		local pane = tonumber(key)
		if pane ~= nil and fills[pane] == nil and type(fill) == "table" and type(fill.text) == "string" and type(fill.at) == "number" then
			local claimed = if fill.claimed == true then true else nil
			fills[pane] = { text = fill.text, at = fill.at, id = if type(fill.id) == "string" then fill.id else nil,
				kept = true, claimed = claimed, recovered = claimed, receipt = if claimed and type(fill.receipt) == "string" then fill.receipt else nil }
		end
	end
end

-- Before the window publishes the acks, separate a launch from the transfer
-- of its message. A reload may have adopted an older block's record. Only
-- recover its fill, never run the resume again or start its clock again.
function Actions.hold_fills(outbox: C.Outbox?, acks: C.Acks, ctx: Ctx): boolean
	if outbox == nil then return false end
	local changed = false
	for _, record in outbox.records do
		if record.act ~= "resume" then continue end
		local id = record.id
		local ack = acks.acks[id]
		if ack == nil then continue end
		local pane, filling = resume_pane(ack)
		if pane ~= nil and memo[id] == nil then
			if fills[pane] == nil then
				local full, why = Spill.load(record, ctx.read, ctx.data or "")
				local text = if full ~= nil and full.payload ~= nil then full.payload.text else nil
				if type(text) ~= "string" then
					ack = make_ack(ctx, "failed", "The session opened but " .. (why or "its message is missing"))
					acks.acks[id] = ack
					changed = true
				else
					local claimed = if filling then true else nil
					fills[pane] = { text = text, at = ack.at, id = id, claimed = claimed, recovered = claimed, receipt = ack.resume_receipt }
					fills_dirty = true
				end
			end
			memo[id] = ack
		elseif ack.status == "done" and fills_dirty and ack.detail ~= nil then
			local opened = tonumber(ack.detail)
			if opened ~= nil and fills[opened] ~= nil then
				local waiting = make_ack(ctx, "confirming", "resume:" .. ack.detail)
				waiting.at = ack.at
				acks.acks[id], memo[id] = waiting, waiting
				changed = true
			end
		end
	end
	return changed
end

-- After the composer and the store have had their turn, release only the
-- messages that no longer depend on their outbox. A failed save leaves
-- fills_dirty set; watch_starts also takes care of a pane that never draws.
function Actions.finish_fills(acks: C.Acks, ctx: Ctx): boolean
	local changed = false
	for id, ack in acks.acks do
		local pane = resume_pane(ack)
		if pane ~= nil and (not fills_dirty or fills[pane] == nil) then
			local done = make_ack(ctx, "done", tostring(pane))
			acks.acks[id], memo[id] = done, done
			changed = true
		end
	end
	return changed
end

-- Cross.claim_fill saves the kept messages and calls Actions.filling for
-- the pending launch. Roll back an edit we never attempted, but keep a
-- pending copy on its clipboard-only path even if the composer appears.
local function claim_resume(ctx: Ctx, fill: Fill, receipt: string): boolean
	if ctx.claim_fill == nil then return true end
	local claimed, previous = fill.claimed, fill.receipt
	fill.claimed, fill.receipt = true, receipt
	if fill.kept then fills_dirty = true end
	if ctx.claim_fill(fill.id, fill.kept == true) then return true end
	if receipt == "copying" then return false end
	fill.claimed, fill.receipt = claimed, previous
	if fill.kept then fills_dirty = true end
	return false
end

-- Looks at each new agent's first message for START_WATCH_S, in omp's
-- receipts (FEED.md §4.11): once omp took it the watch ends; when omp is free
-- and did not take it (no key for its model, a login that expired), a toast
-- says so. The start's ack is long done (the sheet closed at it), and omp
-- keeps the text in its own field. A new omp writes no receipts until its
-- feed binds, and one with no feed never does: its watch runs out quietly.
-- Tern holds the message until the program is ready: when the program ends
-- first, or Tern cannot deliver, the text goes on the clipboard. Tern may
-- list a new pane a little late.
function Actions.watch_starts(cx: any, ctx: Ctx)
	-- A resumed session's text goes in once omp shows its composer; after
	-- START_WATCH_S it goes on the clipboard, whole, and a toast says so.
	-- Messages that run out in one look go there together, oldest first, so
	-- no copy replaces another.
	-- One that an earlier load was putting in never goes in again: omp may
	-- have it, and you may have changed or sent it since. When the composer
	-- does not show it, it goes on the clipboard (`unsure`).
	local lost: { { text: string, at: number } } = {}
	local unsure: { { text: string, at: number } } = {}
	local unsent: { { text: string, at: number, why: string } } = {}
	local stale = 0
	local copying: { [number]: Fill }? = nil
	for pane, fill in fills do
		-- One that waited as long as a record may (a window closed
		-- meanwhile) never reaches the composer.
		local old = ctx.now - fill.at > C.TIME.action_expiry_s
		local shown: boolean? = nil
		local retry = fill.receipt == "copying"
		local filled = fill.receipt == "clipboard" or (not retry and not old and ctx.verbs.fill(cx, pane, fill.text, function(held: string): boolean
			if fill.recovered then
				shown = if fill.receipt == nil then held == fill.text else Actions.sha256(held) == fill.receipt
				return false
			end
			if ctx.claim_fill == nil then return true end
			-- Match the edit in the window's fill verb, without trimming either end.
			local edited = if string.find(held, "%S") ~= nil then held .. "\n\n" .. fill.text else fill.text
			return claim_resume(ctx, fill, Actions.sha256(edited))
		end))
		if filled or shown == true then
			fills[pane] = nil
			fills_dirty = true
		elseif retry or shown == false or ctx.now - fill.at > Actions.START_WATCH_S then
			if not claim_resume(ctx, fill, "copying") then continue end
			if copying == nil then copying = {} end
			copying[pane] = fill
			if fill.recovered then
				table.insert(unsure, fill)
			else
				if old then stale += 1 end
				table.insert(lost, fill)
			end
		end
	end
	for pane, start in starts do
		if ctx.now - start.at > Actions.START_WATCH_S then
			starts[pane] = nil
			continue
		end
		local fp, loose = Actions.fingerprint(start.text), Actions.loose(start.text)
		for _, receipt in receipts_for(cx, ctx, pane) or {} do
			if (receipt.fp == fp or (loose ~= nil and receipt.loose == loose)) and receipt.at >= start.at - 1 then
				if receipt.state == "taken" then
					starts[pane] = nil
				elseif receipt.state == "back" then
					starts[pane] = nil
					if ctx.toast ~= nil then
						ctx.toast(cx, "The new agent did not take its first message", "The text is back in omp's field.")
					end
				end
				start.typed = true
				break
			end
		end
		if starts[pane] == nil then
			continue
		end
		local what, why = ctx.verbs.held_prompt(cx, pane)
		if what == "typed" or what == "pending" then
			start.seen, start.typed = true, start.typed or what == "typed"
		elseif not start.typed and (what == "failed" or (what == "gone" and (start.seen or ctx.now - start.at >= 10))) then
			starts[pane] = nil
			table.insert(unsent, { text = start.text, at = start.at, why = if what == "failed" then why or "Tern could not deliver it" else "It ended first" })
		end
	end
	-- Everything that is lost in one look goes there in one copy.
	local texts: { { text: string, at: number } } = table.clone(lost)
	for _, fill in unsure do table.insert(texts, fill) end
	for _, start in unsent do table.insert(texts, start) end
	if #texts == 0 then return end
	table.sort(texts, function(a: { text: string, at: number }, b: { text: string, at: number }): boolean return a.at < b.at end)
	local parts: { string } = {}
	for _, one in texts do table.insert(parts, one.text) end
	local joined = table.concat(parts, "\n\n")
	local said = give_back(cx, ctx, joined)
	-- Keep the whole batch retryable until the copy returns. Record success
	-- before cleanup, so a failed removal cannot replace a later clipboard.
	if copying ~= nil then
		local kept = false
		for _, fill in copying do
			fill.receipt = "clipboard"
			if fill.kept then
				kept, fills_dirty = true, true
			elseif ctx.claim_fill ~= nil then
				ctx.claim_fill(fill.id, false)
			end
		end
		if kept and ctx.claim_fill ~= nil then ctx.claim_fill(nil, true) end
		for pane in copying do fills[pane] = nil end
		fills_dirty = true
	end
	if ctx.toast == nil then return end
	if said ~= "" and #texts > 1 then said = ". Your messages are on the clipboard." end
	if #lost > 0 then
		ctx.toast(cx, if #lost == 1 then "Your message did not reach the resumed session" else "Your messages did not reach the resumed sessions",
			if said ~= "" then (if stale == #lost then "It waited too long" else "omp showed no message field") .. said else simul.clip(joined, 300))
	end
	for _, fill in unsure do
		ctx.toast(cx, "Simul cannot confirm that your message reached the resumed session",
			if said ~= "" then "Check the session before you send it again" .. said else simul.clip(fill.text, 300))
	end
	for _, start in unsent do
		ctx.toast(cx, "The new agent did not take its first message", if said ~= "" then start.why .. said else simul.clip(start.text, 300))
	end
end

-- How long an answer's dialog may stay as it was before the card says omp
-- did not take it: omp takes an answer's events at once and draws the change
-- within a look or two.
Actions.ANSWER_CHECK_S = 5

-- Each answer that went to omp's dialog (`act_answer`'s `check`): `done` once
-- the dialog changed or closed, `failed` ("omp did not take the answer") once
-- it stayed as it was for ANSWER_CHECK_S. A later answer to the same pane is
-- proof enough for an earlier one: the card built it on the dialog that came
-- after, and two quick answers (Next, then Previous) can bring the first
-- dialog back before a look saw the change. Returns whether an ack changed.
local function check_answers(cx: any, ctx: Ctx, out: C.Acks): boolean
	local changed = false
	local newest: { [number]: { id: string, at: number } } = {}
	for id, ack in out.acks do
		local check = ack.check
		if check ~= nil then
			local seen = newest[check.pane]
			if seen == nil or check.at > seen.at or (check.at == seen.at and action_before(seen.id, id)) then
				newest[check.pane] = { id = id, at = check.at }
			end
		end
	end
	for id, ack in out.acks do
		local check = ack.check
		if ack.status ~= "confirming" or check == nil then
			continue
		end
		local status: C.Status?, detail: string? = nil, nil
		-- Editing the same form again does not prove that Cancel closed it.
		if check.cancel == nil and newest[check.pane].id ~= id then
			status = "done"
		else
			local read, failed = ctx.verbs.dialog(cx, check.pane)
			-- A confirm uses buttons, or a Yes/No picker in older omp.
			-- Consecutive confirms can reuse every node id, as approvals do.
			local confirm = read ~= nil and read.selector ~= nil and (read.list == nil
				or (#read.items == 2 and read.items[1].label == "Yes" and read.items[2].label == "No"))
			local agent = if check.call or confirm then Model.by_pane(ctx.agents, check.pane) else nil
			local later = agent ~= nil and check.since ~= nil and agent.since ~= nil and agent.since ~= check.since
			local moved = not failed and (read == nil or (if check.cancel ~= nil
				then Ask.root_id(read) ~= check.cancel else Ask.signature(read) ~= check.sig))
			if moved or later then
				status = "done"
			elseif ctx.now - check.at >= Actions.ANSWER_CHECK_S then
				status = "failed"
				detail = if failed then "Simul could not read the question. Check the agent's pane"
					elseif check.call then "omp still asks this. It can be a second, equal call: look at its pane"
					elseif confirm then "omp still asks this. It may be a second confirmation. Check the agent's pane"
					else "omp did not take the answer"
			end
		end
		if status ~= nil then
			local updated: C.Ack = { status = status, gen = ctx.gen, at = ctx.now, detail = detail }
			out.acks[id] = updated
			if memo[id] ~= nil then
				memo[id] = updated
			end
			changed = true
		end
	end
	return changed
end

-- The rewind page's acks that wait for omp (RewindPage.Check): each one
-- looked at every receipt step until its verb says it is over.
local function check_rewinds(cx: any, ctx: Ctx, out: C.Acks): boolean
	local changed = false
	for id, ack in out.acks do
		local check = ack.rewind
		if ack.status ~= "confirming" or type(check) ~= "table" then
			continue
		end
		local status, detail, moved = ctx.verbs.rewind_poll(cx, check, ctx.now, now_ms(ctx))
		if status == "done" or status == "failed" then
			-- A move that needs no new copy carries omp's pick and count.
			local updated: C.Ack = { status = status :: C.Status, gen = ctx.gen, at = ctx.now, detail = detail, rewind = moved }
			out.acks[id] = updated
			if memo[id] ~= nil then
				memo[id] = updated
			end
			changed = true
		end
	end
	return changed
end

-- One look at a prompt Tern holds for an agent that keeps no receipts: not
-- delivered with Tern's words, failed with its exit, sent once Tern typed it.
-- Tern lists a held prompt and the turn it starts alike, as working, so for
-- an agent that reports no work a turn that outlasts the wait ends
-- unconfirmed.
local function held_step(cx: any, ctx: Ctx, d: C.Dispatch): (C.Status, string?)
	local what, why = ctx.verbs.held_prompt(cx, d.pane)
	if what == "failed" then
		return "not_delivered", why
	elseif what == "gone" then
		return "failed", "the agent has exited"
	elseif what == "typed" then
		return "sent", nil
	elseif what == "lost" or ctx.now >= d.deadline then
		return "unconfirmed", nil
	end
	return "queued", nil
end

-- Only a receipt or run already claimed by this action can settle it
-- after timeout. A new submission of the same words proves nothing.
local function watch_late(d: C.Dispatch, now: number)
	if d.state ~= "unconfirmed" or d.omp_session == nil then return end
	local command = d.command
	if command ~= nil and command.feed then
		if command.run == nil then return end
	elseif d.receipt == nil or (command == nil and not d.prompt) then
		return
	end
	d.watch_until = now + 2 * C.TIME.receipt_timeout_s
end

local function late_proof(cx: any, ctx: Ctx, d: C.Dispatch, id: string, acks: { [string]: C.Ack }): boolean
	local session = d.omp_session
	local agent = Model.by_pane(ctx.agents, d.pane)
	if session == nil or agent == nil or agent.omp_session ~= session or moved_session(agent, session) then return false end
	local command = d.command
	local rows: { any }?, key: number? = nil, nil
	if command ~= nil and command.feed then
		key = command.run
		if command.name == "btw" then
			rows = side_runs_for(cx, ctx, d.pane, session)
		else
			rows = compactions_for(cx, ctx, d.pane, session)
		end
	elseif ctx.verbs.receipts ~= nil then
		key = d.receipt
		rows = ctx.verbs.receipts(cx, session, d.pane)
	end
	if rows == nil or key == nil then return false end
	-- As `claim` took it: omp may have changed the text (an emoticon).
	local loose = if command ~= nil and command.feed then nil else d.loose_fp
	local found: any = nil
	for _, row in rows do
		if stamp(row) == key and (row.fp == d.text_fp or (loose ~= nil and row.loose == loose)) then
			if found ~= nil then return false end
			found = row
		end
	end
	if found == nil then return false end
	if command ~= nil and command.feed then
		if found.state ~= (if command.name == "btw" then "started" else "done") then return false end
	elseif found.state ~= "taken" or (found.via ~= "message" and (d.prompt or found.via ~= "command")) then
		-- A free composer cannot prove that a command ran, or that a prompt
		-- was not dropped by /new before you came back to the session. Nor can
		-- a subsequent model change or a new turn identify this submission.
		return false
	end
	local shared = false
	other_dispatches(d, id, acks, function(other)
		if other.receipt == key or (other.command ~= nil and other.command.run == key) then
			shared = shared or other.text_fp == found.fp or (other.loose_fp ~= nil and other.loose_fp == found.loose)
		end
	end)
	return not shared
end

-- One receipt step: checks at most one pending dispatch against omp's
-- feed. Returns the acks, whether to store them and whether the roster
-- has a new outcome. An early look checks only the sends that armed it.
function Actions.tick(cx: any, acks: C.Acks, ctx: Ctx, early: { [string]: boolean }?): (C.Acks, boolean, boolean)
	local out = working(acks, ctx)
	local visible = false
	if early == nil then
		visible = check_answers(cx, ctx, out)
		visible = check_rewinds(cx, ctx, out) or visible
	end
	local changed = visible or stale_header(acks, ctx)
	-- Put the checked send last even when two looks share a clock second.
	local last = ctx.now * 1000
	local pick: string? = nil
	for id, ack in out.acks do
		local d = ack.dispatch
		if d == nil then
			continue
		end
		-- A `sending` dispatch of this half waits for its own `ask`.
		local pending = d.state == "queued" or d.state == "confirming" or (d.state == "sending" and (d.gen ~= ctx.gen or asked[d.draft] == true))
		local passive = d.state == "unconfirmed" and d.watch_until ~= nil and ctx.now < d.watch_until
		if pending or passive then
			local at = probed[id] or ack.at * 1000
			last = math.max(last, at)
			if early ~= nil then
				if not early[id] or d.gen ~= ctx.gen or (d.state ~= "queued" and d.state ~= "confirming") then continue end
				-- A rolled-back key must not give up a claim or reopen a result.
				-- The ordinary pass reconciles it in handle before ticking.
				local known = memo[id].dispatch
				if known == nil or known.state ~= d.state or known.receipt ~= d.receipt
					or (known.command ~= nil and (d.command == nil or known.command.run ~= d.command.run)) then continue end
			end
			local best = if pick ~= nil then probed[pick] or out.acks[pick].at * 1000 else nil
			if best == nil or at < best or (at == best and action_before(id, pick :: string)) then
				pick = id
			end
		end
	end
	if pick == nil then
		return out, changed, visible
	end

	probed[pick] = last + 1
	local ack = out.acks[pick]
	if ack.status == "unconfirmed" then
		local dispatch = assert(ack.dispatch)
		if not late_proof(cx, ctx, dispatch, pick, out.acks) then return out, changed, visible end
		probed[pick] = nil
		local proved = copy_dispatch(dispatch)
		-- Leave the result long enough for the block to read it after
		-- the original record has gone. Never enqueue it again.
		proved.state, proved.watch_until = "sent", ctx.now + C.TIME.list_stale_s
		local sent: C.Ack = { status = "sent", gen = ctx.gen, at = ctx.now, dispatch = proved }
		out.acks[pick] = sent
		if memo[pick] ~= nil then memo[pick] = sent end
		return out, true, true
	end
	local id = pick
	local previous = assert(ack.dispatch)
	local d = copy_dispatch(previous)
	local function finish(detail: string?): (C.Acks, boolean, boolean)
		local outcome = ack.status ~= d.state or ack.detail ~= detail
		-- Claims, missing evidence and extended deadlines survive a reload.
		-- The command changes by replacement, never in place.
		if not outcome and previous.state == d.state and previous.receipt == d.receipt and previous.lost == d.lost
			and previous.deadline == d.deadline and previous.command == d.command and previous.watch_until == d.watch_until then
			return out, changed, visible
		end
		local updated: C.Ack = { status = d.state, gen = ctx.gen, at = ctx.now, detail = detail, dispatch = d }
		out.acks[id] = updated
		if memo[id] ~= nil then memo[id] = updated end
		return out, true, visible or outcome
	end
	if d.command ~= nil or d.tern_holds or (d.state == "sending" and not d.prompt) then
		local status, said
		if d.state == "sending" and not d.prompt and (d.gen ~= ctx.gen or d.command == nil) then
			-- The old half may have stopped before typing. Even an exact
			-- receipt or run can belong to a command typed directly in omp.
			status = "unconfirmed"
			if d.command ~= nil then said = "omp did not confirm the command" end
		elseif d.tern_holds then
			status, said = held_step(cx, ctx, d)
		else
			status, said = command_step(cx, ctx, d, pick, out.acks)
		end
		d.state = status
		if said ~= "its session changed" then watch_late(d, ctx.now) end
		return finish(said)
	end
	-- omp's receipt (FEED.md §4.11): `held` while omp queues the text (a
	-- steer waits for the running tool, a follow-up for the turn's end, a
	-- prompt for a compaction), `taken` once omp took it, `back` when omp
	-- is free and its composer holds it. Tern's own delivery error comes
	-- first: Tern never handed omp the text.
	local detail: string? = nil
	local err = ctx.verbs.delivery_error(cx, d.pane)
	local list, source = receipts_for(cx, ctx, d.pane, d.told)
	local receipt = if list ~= nil then claim(list, d, pick, out.acks, source) else nil
	if type(err) == "string" then
		d.state, detail = "not_delivered", err
	elseif receipt ~= nil then
		local foreign = d.receipt == nil and source ~= nil and d.omp_session ~= nil and source ~= d.omp_session
		d.lost = nil
		if not foreign or receipt.state == "refused" then
			d.receipt, d.text_fp, d.loose_fp = stamp(receipt), receipt.fp, nil
		end
		-- /new and /resume drop omp's queue, and a free omp then counts what
		-- it held as taken: that is no delivery. A held one stays queued (an
		-- in-place /fork keeps omp's queue).
		if receipt.state == "refused" then
			Feed.refused(d.pane, receipt.at)
			d.state, detail = "not_sent", "its session changed"
		elseif foreign then
			-- An identical send may have reached omp before /new. Only
			-- a pre-switch claim can identify which send the queue lost.
			d.state, detail = "unconfirmed", "its session changed"
		elseif receipt.state == "taken" and receipt.via == "free" and left_session(cx, ctx, Model.by_pane(ctx.agents, d.pane), d.omp_session, source) then
			d.state, detail = "not_sent", "its session changed"
		elseif receipt.state == "taken" then
			d.state = "sent"
		elseif receipt.state == "back" then
			d.state, detail = "refused", "omp put it back in its composer"
		else
			d.state = "queued"
		end
	elseif list ~= nil and d.receipt == nil then
		-- omp has written none for it yet.
		d.state = if ctx.now >= d.deadline then "unconfirmed" else "confirming"
	else
		-- The evidence went: the feed (omp quit, an extension reload, a read
		-- that failed) or the receipt the send claimed. What omp did with
		-- the text is unknown until it comes back, and unconfirmed after
		-- the wait.
		d.lost = d.lost or ctx.now
		if ctx.now - (d.lost :: number) >= C.TIME.receipt_timeout_s then
			d.state = "unconfirmed"
		elseif d.state == "sending" then
			d.state = "confirming"
		end
	end
	watch_late(d, ctx.now)
	return finish(detail)
end

return Actions
