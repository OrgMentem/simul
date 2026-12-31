--!strict
-- Simul's pure logic: no `tern` calls, so `tests/simul.test.luau` runs
-- it under the plain `luau` CLI. `window.luau` feeds it what `cx.agents:list()`
-- reports and acts on the answers.

local cache = require("./cache")
local Contracts = require("./contracts")
local Links = require("./links")
local OmpWords = require("./omp_words")
local Pane = require("./move_panes")
local trim = require("./trim")
local require = require("./once")(function(path: string): any return (require(path)) end)

local simul = {}

-- An agent as the window half keeps it after each poll.
export type Agent = {
	pane: number,
	waits: { string }?, -- what it waits for (FEED.md `wait.ids`)
	waits_at: number?, -- when omp's feed said so
	wait_since: number?, -- tracked start when the transcript moves `since` earlier
	state: string, -- "working", "waiting_input", "idle", "exited", "parked" or a newer value
	name: string,
	project: string,
	cwd: string,
	home: string?, -- `cwd` in the main checkout or the source folder when `cwd` is in a linked worktree (simul.repo) or an ovnfs checkout
	model: string?,
	session: number?,
	since: number, -- os.time() when it entered `state`
	-- The state it was in before `state`, when known.
	from: string?,
	-- When that state began (`from_at` of its spell entry), when known: a
	-- finished turn's reason must have been written after it.
	from_at: number?,
	-- Some window has had its pane focused since it entered `state`.
	looked: boolean?,
	-- You read its card in Simul during this spell (lib/read.luau,
	-- `simul.mark_read`): it counts as seen even while Tern's alert stays.
	read: boolean?,
	-- The user dismissed it during this spell: it is out of the queue until its
	-- state changes.
	dismissed: boolean?,
	-- When it was dismissed (os.time()); nil for a dismissal stored before
	-- 0.378.3. A card dismissed at or after its wake time does not return to
	-- the queue (lib/snooze.luau `to_wake`).
	dismissed_at: number?,
	-- The `snooze_alert` setting when it was dismissed: whether that came after
	-- its wake time is judged by it, so a later change of the setting does not
	-- change the verdict (lib/snooze.luau `to_wake`).
	dismissed_alert: string?,
	-- The dismissal was automatic (the experimental `auto_dismiss` setting):
	-- the classifier read the finished turn as a report.
	auto_dismissed: boolean?,
	-- A wake brought this spell back. Do not automatically dismiss it again.
	woke: boolean?,
	-- The user snoozed it (0.79.0): out of the queue as a dismissal is, but it
	-- shows as its needs-you card at the top of the idle lane, and wakes back
	-- into the queue by hand, when its state changes, or (the `snooze_return`
	-- setting) when its cache nears cold.
	snoozed: boolean?,
	-- The snoozed card's own wake time (0.83.0): minutes of cache left when it
	-- wakes, "2", "5", "10" or "15"; nil takes the `snooze_alert` setting.
	snooze_alert: string?,
	-- When the snooze began: a crew's snoozed members wake together on a
	-- need that began after it (lib/snooze.luau).
	snoozed_at: number?,
	-- A crew snooze (lib/snooze.luau): the group's id and the members it
	-- snoozes, set on each member; `woke_group` keeps the id once the
	-- member woke, for the rest of its spell, so a member's snooze that lands
	-- after its group woke is dropped.
	snooze_group: string?,
	snooze_panes: { number }?,
	woke_group: string?,
	-- This idle spell began when Simul restarted it: omp's start is not a
	-- finished turn.
	restarted: boolean?,
	-- The restart came during a finished turn that had no new prompt yet: the
	-- restarted spell still counts as that turn.
	turn: boolean?,
	-- Tern raised its own alert during this idle spell: a turn ended out of
	-- sight. The spell keeps it, because Tern clears every alert when its app
	-- starts again (a Tern update), and the turn must stay in the queue.
	alerted: boolean?,
	last_message: string?,
	-- The focused pane of this window: the user can see it.
	focused: boolean,
	-- Tern has raised its own attention alert for it (the "Finished its turn"
	-- banner, the check on its tab), which stays until the user sees the pane.
	alert: boolean,
	-- How much of its context window omp reports used, when it reports it.
	context: Context?,
	-- omp's prediction of the user's next message, read with the context
	-- from its composer (`simul.composer`); nil when it offers none.
	prediction: string?,
	guess_blocked: boolean?, -- true: text, false: empty, nil: no reading
	guess_after: number?, -- a finish the host may not have read yet
	-- All of omp's guesses, the first being `prediction`, from its feed
	-- (lib/feed.luau `Feed.guesses`); nil for one guess.
	guesses: { string }?,
	-- What a restart would stop in it (lib/feed.luau `Feed.stops`).
	stops: string?,
	-- The prompt a rewind gave back to omp's composer, while the composer
	-- holds it (lib/rewound.luau); the card's field shows it too. With the
	-- session it showed in, its identity (Rewound.key), and whether a card's
	-- own resend asked for it.
	rewound: string?,
	rewound_in: string?,
	rewound_card: boolean?,
	-- Undo on the card's rewind mark, and beside a card resend's "edited",
	-- can go: the rewind moved to a new session (omp 19.4, lib/rewound.luau
	-- `Rewound.from`, `Rewound.can_unresend`). A rewind that stayed in its
	-- session (omp 19.5) has no Undo from the card.
	rewound_undo: boolean?,
	resend_undo: boolean?,
	-- The program the agent runs, `simul.program` of its command: "omp" for omp.
	program: string?,
	-- The session file of its omp, when Tern's agent list names one; the
	-- window reports it to the host half (window.luau `report_omp`).
	omp_session_file: string?,
	remote: Contracts.Remote?, -- its host and how that host's feed does; nil on this machine
	-- What is known about its prompt cache; nil when nothing is.
	cache: cache.Facts?,
	-- How the omp behind it runs (its process, version and session file), from
	-- the host half; nil for an agent that is not a local omp.
	launch: Launch?,
	-- The newest omp installed, when the host half could ask it.
	latest: string?,
	-- True for a parked agent's pane: its row brings the pane back to a tab.
	-- A parked one is state "parked" (no verb reaches it); `parked_state` is
	-- the state its lane follows (0.133.0): Tern's for a listed pane, the host
	-- half's `tern inspect` working flag for one Tern does not list.
	parked: boolean?,
	parked_state: string?,
	-- True for a parked pane Tern does not list, built from the host half's
	-- look (kv `parked`): it needs you as a closed window's agent does
	-- (lib/background.luau), and its "done" goes to kv `background_done`.
	unlisted: boolean?,
	-- The `agent_finished` result of its last finished turn ("done", "failed",
	-- "exited" or "closed"). The window records it on the state spell
	-- (`simul.finish`); it stays while the agent is idle or exited and is gone
	-- once the agent works or waits for input again.
	result: string?,
	hands: { Contracts.Hand }?,
	turn_started: number?,
	prompt_from: string?,
	prompt_env: Contracts.PromptEnv?,
	start_irc: Contracts.IrcStart?,
	steers: { Contracts.PromptEnv }?,
	task: string?, -- TurnFacts.task: the request this turn works on
	re_question: boolean?, -- TurnFacts.re_question
	turn_id: string?, -- Links.turn_id
	from_read: boolean?, -- Contracts.Agent.from_read
	omp_session: string?,
	forked_from: { string }?, -- Contracts.Agent.forked_from
	guessed: boolean?, -- Contracts.Agent.guessed
	lineage: Contracts.Lineage?,
	-- Whom it reports to now and the lead's messages your leave cancelled
	-- (Contracts.reports_to, from its lineage and your kv choice).
	reports_to: Contracts.ReportsTo?,
	cancelled: { string }?,
	prompt_sender: number?,
	user_prompt_at: number?,
	intent_kind: string?,
	placed_lane: Contracts.Lane?,
	link_reason: Contracts.Reason?,
	crew_edges: { Links.SavedEdge }?,
	-- Links.prepare's `reported`, for Links.unreported.
	reported: string?,
	reported_to: string?,
	-- The pane of the lead this agent reports to (Links.parents), from
	-- `simul.place`; nil for none. The bar shows a crew once (`simul.cards`).
	crew_up: number?,
	-- Set by the window on every poll (`WModel.mark_reasons`): the reason kind
	-- the card of an agent that needs the user shows ("dialog", "asks", …). The
	-- queue orders agents whose cache does not decide by it.
	reason_kind: string?,
	-- What the queue weighs the agent's reason as (`simul.queue_kind`); nil:
	-- `reason_kind`. Set with it by `WModel.mark_reasons`.
	queue_kind: string?,
	-- Tern lists the agent but no longer draws it: its row has no model and its
	-- pane has no surface (`simul.undrawn`). Its pane looks
	-- blank, so it is in the queue until a restart draws it again.
	undrawn: boolean?,
	sleep: "asleep"?,
	-- A restart cut its work off, and it sleeps (lib/cut_off.luau): it is in
	-- the queue until it goes on or you dismiss it.
	cut_off: Contracts.CutOff?,
	-- omp works on a /handoff sent from a roster (lib/handoffs.luau), sent at
	-- this epoch s: the agent keeps its real state, but sits in the working
	-- lane until it ends.
	handing_off: number?,
	-- Its working turn's open mid-turn request (TurnFacts.midturn, a
	-- `midturn` reason with its `at`): it waits for you to act outside the
	-- chat while its turn goes on (`simul.mid_turn`).
	midturn: Contracts.Reason?,
	-- The spell's `request_dismissed` and `request_read` (Spell).
	request_dismissed: number?,
	request_read: number?,
}

export type Launch = Pane.Launch

-- What the host half stores as `versions`: the newest omp installed, the
-- binary that says so, and the launch of each local omp pane by its window id.
export type Versions = { latest: string?, bin: string?, panes: { [number]: Launch } }

-- omp's context meter: `value` is 0 to 1; `label` and `total` are the percent
-- and the context window as omp writes them ("41%", "1M"); `title` is omp's own
-- tooltip.
export type Context = { value: number, label: string?, total: string?, title: string? }

-- When each pane entered its state, keyed by `tostring(pane)` so it encodes as
-- a JSON object in `tern.kv`. Every window shares the map, and a remote pane can
-- have a different id in each window, so an entry also records when a window
-- last listed it (`seen`) and is dropped only once no window has for a while.
-- `from` is the state before this one and `from_at` when that state began;
-- `looked` is set once a window has had
-- the pane focused during this spell, `read` once you read its card in Simul
-- (`simul.mark_read`); `dismissed` once the user dismissed it,
-- with `dismissed_at` (os.time()) and `dismissed_alert` (the `snooze_alert`
-- setting then) when (lib/snooze.luau `to_wake`), and
-- `auto` with it when the dismissal was automatic (`auto_dismiss`);
-- `restarted` when the spell is the idle that follows a restart, and `turn`
-- when that restart came during a finished turn (see `simul.settle_restarts`).
-- `alerted` once Tern raised its alert during an idle spell (`simul.track`),
-- and `returned` when the spell came back after an exit or began with another
-- agent in the pane (Tern's alerts during it are not kept). `unstarted` on an
-- idle spell that Tern still lists as working: omp never began that prompt
-- (lib/feed.luau `Feed.settle`). `session` is the
-- omp session and `program` the agent program the spell belongs to, when known
-- (`replaced`). `replied`, on a finished turn's idle spell, is when that
-- session last replied. `before`, on a turn that no poll saw work, is the
-- session of the spell it ended, while no reply has told whose turn it was,
-- and `before_seen` is that spell's `seen` (`simul.finish`). `guess` is the session a folder match last named for it
-- (`row.guessed`), which only says whether a dismissal's turn went on. `result` is how the last finished turn ended
-- (`simul.finish`). `held`, on an `exited` spell, is the idle spell the
-- exit cut short, which comes back when the pane is idle again
-- (`simul.track`). On an `idle` spell after a long exit it is that spell
-- still, until the pane's session is known; or a turn with `before` that
-- another session took the card of, which that session's reply can still claim.
export type Spell = {
	state: string,
	at: number,
	seen: number,
	guess_after: number?, -- a turn ended without a poll seeing it work
	-- When a window last kept this entry only because the daemon holds the
	-- pane: no window had listed it for a while.
	kept: number?,
	-- When a window listed a `kept` working or waiting pane again but had no
	-- feed yet to say whether its state is the one this entry holds.
	unsure: number?,
	from: string?,
	from_at: number?,
	looked: boolean?,
	read: boolean?,
	parked_read_turn: number?, -- last parked read taken or ruled out on this spell
	parked_read_session: string?, -- the read's session, not necessarily the spell's
	dismissed: boolean?,
	dismissed_at: number?,
	dismissed_alert: string?,
	-- What the agent waited for when you dismissed it (FEED.md `wait.ids`):
	-- the dismissal ends when one of them is answered and it still waits.
	dismissed_waits: { string }?,
	dismissed_waits_at: number?, -- when the feed that named them was written
	auto: boolean?,
	woke: boolean?,
	snoozed: boolean?,
	snooze_alert: string?,
	snoozed_at: number?,
	snooze_group: string?,
	snooze_panes: { number }?,
	woke_group: string?,
	restarted: boolean?,
	turn: boolean?,
	alerted: boolean?,
	returned: boolean?,
	empty: boolean?, -- the feed confirmed that this idle spell had no turn
	unstarted: boolean?,
	result: string?,
	session: string?,
	replied: number?,
	before: string?,
	before_seen: number?,
	guess: string?,
	program: string?,
	held: Spell?,
	-- A working spell's mid-turn request (simul.mid_turn) that you dismissed,
	-- and the one whose card you read, each by the request's `at`
	-- (`simul.mark_request`). Kept apart from `dismissed` and `read`: they
	-- end no crew link and say nothing of the turn's end.
	request_dismissed: number?,
	request_read: number?,
}
export type Since = { [string]: Spell }

-- How often a listed pane's `seen` is renewed, and how long an unlisted entry
-- is kept, in seconds. Each renewal rewrites the shared `since` map (and the
-- plugin's whole kv.json); half of KEEP_UNSEEN still keeps a listed pane.
local SEEN_EVERY = 60
-- How long after a dismissal a turn's end, or its last message, must come to
-- be another turn than the one dismissed, in seconds.
local TURN_UNSEEN = 2
-- How long before the first poll that sees it a turn's end must lie for the
-- idle spell to start there, in seconds: the slack a card gives a turn's time
-- (lib/wmodel.luau).
local TURN_LATE = 60
local KEEP_UNSEEN = 120
-- How old `kept` is before a window writes it again: short of KEEP_UNSEEN, so
-- a daemon that lists nothing for a moment drops no entry.
local KEEP_RENEW = 90
-- How long a window that lists a kept pane again waits for its feed: the host
-- has no facts of a closed window's panes and reads them anew (6 to 18 s in a
-- sandbox, 2026-12-25).
local FEED_LATE = 30

export type Counts = { working: number, waiting: number, idle: number }

-- Sort rank per state; unknown states sort after these. "parked" is an omp
-- whose pane is in no tab (the host half finds it; Tern's agent list does not
-- name it): it goes last, out of the queue and the counts.
local RANK: { [string]: number } = { waiting_input = 1, working = 2, idle = 3, exited = 4, parked = 5 }

simul.is_agent = Pane.is_agent
simul.other_agent = Pane.other_agent

-- How many agents are working, waiting for input and idle. Exited agents and
-- states this version does not know are not counted. Only `state` counts, so
-- every kind of agent block is included.
function simul.count(agents: { Agent }): Counts
	local counts = { working = 0, waiting = 0, idle = 0 }
	for _, agent in agents do
		if agent.state == "working" then
			counts.working += 1
		elseif agent.state == "waiting_input" then
			counts.waiting += 1
		elseif agent.state == "idle" then
			counts.idle += 1
		end
	end
	return counts
end

-- One stored spell: known keys of the right type, else nil. `held` is read
-- `depth` levels deep: an exit holds an idle spell, which can hold another.
local function read_spell(entry: any, depth: number): Spell?
	if type(entry) ~= "table" or type(entry.state) ~= "string" or type(entry.at) ~= "number" then
		return nil
	end
	return {
		state = entry.state,
		at = entry.at,
		seen = if type(entry.seen) == "number" then entry.seen else entry.at,
		guess_after = if type(entry.guess_after) == "number" then entry.guess_after else nil,
		kept = if type(entry.kept) == "number" then entry.kept else nil,
		unsure = if type(entry.unsure) == "number" then entry.unsure else nil,
		from = if type(entry.from) == "string" then entry.from else nil,
		from_at = if type(entry.from_at) == "number" then entry.from_at else nil,
		looked = if entry.looked == true then true else nil,
		read = if entry.read == true then true else nil,
		parked_read_turn = if type(entry.parked_read_turn) == "number" then entry.parked_read_turn else nil,
		parked_read_session = if type(entry.parked_read_session) == "string" then entry.parked_read_session else nil,
		dismissed = if entry.dismissed == true then true else nil,
		dismissed_at = if entry.dismissed == true and type(entry.dismissed_at) == "number" then entry.dismissed_at else nil,
		dismissed_alert = if entry.dismissed == true and Contracts.read_choice("snooze_alert", entry.dismissed_alert) == entry.dismissed_alert then entry.dismissed_alert else nil,
		dismissed_waits = if entry.dismissed == true then simul.waits(entry.dismissed_waits) else nil,
		dismissed_waits_at = if entry.dismissed == true and type(entry.dismissed_waits_at) == "number" then entry.dismissed_waits_at else nil,
		auto = if entry.dismissed == true and entry.auto == true then true else nil,
		woke = if entry.woke == true then true else nil,
		snoozed = if entry.dismissed == true and entry.snoozed == true then true else nil,
		snooze_alert = if entry.dismissed == true and entry.snoozed == true and type(entry.snooze_alert) == "string" then entry.snooze_alert else nil,
		snoozed_at = if entry.dismissed == true and entry.snoozed == true and type(entry.snoozed_at) == "number" then entry.snoozed_at else nil,
		snooze_group = if entry.dismissed == true and entry.snoozed == true and type(entry.snooze_group) == "string" then entry.snooze_group else nil,
		snooze_panes = if entry.dismissed == true and entry.snoozed == true then simul.panes(entry.snooze_panes) else nil,
		woke_group = if type(entry.woke_group) == "string" then entry.woke_group else nil,
		restarted = if entry.restarted == true then true else nil,
		turn = if entry.turn == true then true else nil,
		alerted = if entry.alerted == true then true else nil,
		returned = if entry.returned == true then true else nil,
		empty = if entry.empty == true then true else nil,
		unstarted = if entry.unstarted == true then true else nil,
		result = if type(entry.result) == "string" then entry.result else nil,
		session = if type(entry.session) == "string" then entry.session else nil,
		replied = if type(entry.replied) == "number" then entry.replied else nil,
		before = if type(entry.before) == "string" then entry.before else nil,
		before_seen = if type(entry.before_seen) == "number" then entry.before_seen else nil,
		guess = if type(entry.guess) == "string" then entry.guess else nil,
		program = if type(entry.program) == "string" then entry.program else nil,
		held = if depth == 0 then nil else read_spell(entry.held, depth - 1),
		request_dismissed = if type(entry.request_dismissed) == "number" then entry.request_dismissed else nil,
		request_read = if type(entry.request_read) == "number" then entry.request_read else nil,
	}
end

-- The persisted entry times from what `tern.kv` holds: known keys of the right
-- type, else nothing.
function simul.since(raw: any): Since
	local out: Since = {}
	if type(raw) ~= "table" then
		return out
	end
	for key, entry in raw do
		local spell = if type(key) == "string" then read_spell(entry, 2) else nil
		if spell ~= nil then
			out[key] = spell
		end
	end
	return out
end

-- The spell a card acts on: the idle spell an exit holds, whose card is the
-- one the user still saw while the exit lasted, else the pane's entry. A
-- dismissal made on that card then comes back with the spell (`simul.track`),
-- and a poll that reads the stored dismissals again reads them here.
function simul.acted(entry: Spell): Spell
	return if entry.state == "exited" and entry.held ~= nil then entry.held :: Spell else entry
end
local acted = simul.acted

-- When the work of a finished turn's idle spell began; nil for another spell.
local function work_began(spell: Spell): number?
	return if spell.state == "idle" and (spell.from == "working" or spell.from == "waiting_input") then spell.from_at else nil
end

-- Whether a reply can be the one that ended a turn with no owner yet
-- (`before`): from shortly before its end was recorded, or since the last look
-- before it (the Mac can sleep between the reply and the record).
local function of_turn(spell: Spell, turn_at: number): boolean
	return turn_at >= math.min(spell.at - TURN_LATE, spell.before_seen or spell.at)
end

-- Whether a pane's session says nothing yet of whose turn `spell` is
-- (`before`): its reply is not read, or it is the session before the turn,
-- or a fork of it, with an older reply.
local function unclaimed(spell: Spell, session: string, forked_from: { string }?, turn_at: number?): boolean
	local prior = spell.before
	if prior == nil or turn_at == nil then
		return prior ~= nil
	end
	return not of_turn(spell, turn_at)
		and (session == prior or (forked_from ~= nil and table.find(forked_from, prior) ~= nil))
end

-- Whether the held idle spell `spell` is that of the pane's `session`: by its
-- name, or for a turn with no owner yet (`before`) by a reply from the turn's
-- time or later (a later one then begins its own spell).
local function owns(spell: Spell, session: string?, turn_at: number?): boolean
	if spell.before ~= nil then
		return session ~= nil and turn_at ~= nil and of_turn(spell, turn_at)
	end
	return session ~= nil and session == spell.session
end

-- Whether a pane's row is another agent than the one `spell` belongs to:
-- another agent program, or an omp session that does not continue the spell's
-- (`forked_from`). What either side does not know says nothing. A session
-- that wrote its last message after the spell's work began ran that work (omp
-- names a new session at its first reply, often after the turn ended): the
-- spell and its finished turn stay. Not when the spell's own session replied
-- later (`replied`): that one ran it, and you resumed the other.
local function replaced(spell: Spell, program: string?, session: string?, forked_from: { string }?, turn_at: number?): boolean
	if spell.program ~= nil and program ~= nil and program ~= spell.program then
		return true
	end
	-- A spell that never ran a turn and saw no session: a turn written well
	-- after it began, in a session first named now, is one you resumed.
	if spell.session == nil and session ~= nil and spell.state == "idle" and spell.dismissed ~= true and spell.alerted ~= true
		and spell.restarted ~= true and spell.from ~= "working" and spell.from ~= "waiting_input"
		and turn_at ~= nil and turn_at >= spell.at + TURN_UNSEEN then
		return true
	end
	-- A session you resumed after a turn that no poll saw work, or one whose
	-- reply to it the host has still to read: `simul.track` holds the turn.
	if spell.before ~= nil and session ~= nil and turn_at ~= nil and not of_turn(spell, turn_at)
		and not unclaimed(spell, session, forked_from, turn_at) then
		return true
	end
	if spell.session == nil or session == nil or session == spell.session
		or (forked_from ~= nil and table.find(forked_from, spell.session) ~= nil) then
		return false
	end
	local ran: number? = nil
	if spell.state == "working" or spell.state == "waiting_input" then
		ran = spell.at
	elseif spell.state == "idle" and spell.dismissed ~= true then
		ran = work_began(spell)
	end
	return ran == nil or turn_at == nil or turn_at < ran or (spell.replied ~= nil and turn_at < spell.replied)
end

-- The fields of a dismissal or snooze (`simul.dismiss`).
local DISMISSAL = { "dismissed", "dismissed_alert", "dismissed_waits", "dismissed_waits_at", "auto", "snoozed", "snooze_alert", "snoozed_at", "snooze_group", "snooze_panes" }

-- The spell that the idle spell `entry` holds, with what you did on the card
-- meanwhile.
local function unheld(entry: Spell): Spell
	local back = table.clone(entry.held :: Spell)
	back.looked = back.looked or entry.looked
	if entry.read then
		back.read, back.parked_read_turn, back.parked_read_session = true, entry.parked_read_turn, entry.parked_read_session
	end
	if entry.dismissed then
		for _, field in DISMISSAL do
			(back :: any)[field] = (entry :: any)[field]
		end
		back.dismissed_at = entry.dismissed_at
	elseif entry.woke then
		for _, field in DISMISSAL do
			(back :: any)[field] = nil
		end
		back.dismissed_at = nil
		back.woke, back.woke_group = true, entry.woke_group
	end
	return back
end

-- The ids of what an agent waits for, as read from kv or a record; nil for none.
function simul.waits(value: any): { string }?
	if type(value) ~= "table" then return nil end
	local out: { string } = {}
	for _, id in value do
		if type(id) == "string" and #id <= 16 and #out < 8 then table.insert(out, id) end
	end
	return if #out > 0 then out else nil
end

-- Whether a dismissed agent waits for something else now: one of the waits you
-- dismissed (`dismissed_waits`) is over, and `open` are the ones since, from a
-- feed written (`at`) after the one your card showed: another window can still
-- hold an older feed. A further one that opens behind the
-- question you dismissed does not bring that question back.
function simul.waits_on(entry: Spell, open: { string }?, at: number?): boolean
	if entry.dismissed ~= true or entry.dismissed_waits == nil or open == nil or at == nil or at <= (entry.dismissed_waits_at or 0) then
		return false
	end
	for _, id in entry.dismissed_waits do
		if table.find(open, id) == nil then return true end
	end
	return false
end

-- The raw alert can outlive the spell that earned it. A replacement's
-- plain idle spell ignores it just as track does. A later finish, even
-- one between polls, starts a spell of its own.
function simul.spell_alert(entry: Spell, alert: boolean): boolean
	return alert and not (entry.state == "idle" and entry.returned == true and entry.from == nil and entry.alerted ~= true)
end

-- Records when each listed pane entered its current state, and the state it
-- left. A spell belongs to one agent (`replaced`): another one in the pane,
-- a new omp session or another program, begins a plain spell with no state
-- before it, so no finished turn, age or dismissal carries over. A session
-- that has a last message (`turn_at`, the transcript's) is one you resumed:
-- a dismissal or snooze then stays on its card. A turn that ended where no
-- poll saw it is dated by that message: an idle spell whose pane wrote one
-- after it began (after its dismissal) gives way to a new one, and a working
-- or waiting pane first seen idle long after a message newer than its last
-- listing starts there. Compaction, a
-- resume and a handoff write no such message, and a rewind goes back to an
-- older one. A row read from a folder match (`guessed`) may be another
-- pane's: it names no session and dates nothing, and its time only ends a
-- dismissal that saw the same guess. Keeps the time of a pane whose state did not change, stamps `now` on a
-- new or changed one, marks a pane `looked` once it is focused, and drops
-- entries that no window has listed for `KEEP_UNSEEN` seconds (another window
-- may still list a pane this one does not). `daemon` are the daemon's panes
-- (lib/daemon_panes.luau): a true one, which this window does not show, keeps
-- its entry however long no window lists it, as a closed window's agents
-- still run; it goes `KEEP_UNSEEN` seconds after the daemon last had it. A
-- false one is shown here, so this window knows its agent is gone. `watching`
-- is when this window began to list panes: an entry also stays `KEEP_UNSEEN` seconds past it, as
-- a window that opens after none ran finds every `seen` old and lists some
-- agents only from its second poll on (a relaunched sandbox window listed 2
-- of 5 omps at first). Dropped there, an agent loses its spell (`from`,
-- `turn`, `dismissed`, `looked`), and a finished turn leaves the queue. A kept
-- working or waiting spell that no window saw for `KEEP_UNSEEN` seconds may
-- stand for a later turn or question: a plain new one starts if the feed's
-- `state_since` is later, or, without one for `FEED_LATE` seconds, if the
-- entry was `kept`, as a closed window's is; what you dismissed meanwhile
-- stays dismissed. `kept` marks an entry that would have gone without the
-- daemon's list, so it is not written while the window is `away`: after a
-- sleep, a relaunch or a silent daemon, an absent feed resets nothing in a
-- window that polls again within that time of the first one.
-- `state_since` has fractions and `seen` whole seconds. Returns the
-- new map and whether it changed. The `result` of a finished turn stays while
-- the pane is idle or exited and goes when it works or waits for input.
--
-- A Tern restart must not take a finished turn out of the queue (user,
-- 2026-11-16: "After a restart of the tern daemon the cards that were in
-- needs you were then in idle"). A Tern update relaunches the app, which
-- clears every alert, and then restarts the session daemon, which runs each
-- omp again in its pane with `--resume` (pane ids stay). So:
--   * Tern's alert on an idle pane marks the spell `alerted`, which outlasts
--     the alert (`simul.finished`). Not after an exit: Tern also alerts for an
--     omp that exits, and that is no turn.
--   * An idle spell that goes `exited` is held on the exited spell, and comes
--     back whole (start, `from`, `looked`, dismissal) when the pane is idle
--     again within `KEEP_UNSEEN` seconds, or later with the same omp
--     session (a daemon that stood still for minutes, a Mac that was off).
--     A window that opens after a boot can poll before the host half has
--     published any session. A plain idle spell then starts and holds the
--     finished or dismissed one until the session is known: the same one
--     brings it back, unless `/clear` emptied it; another one drops it, and so
--     does a turn or a restart meanwhile. On the user's Tern, 2026-11-16 12:49,
--     the window listed idle panes as exited for 2 to 3 s while the old
--     daemon stopped, then idle under the new one. An omp that quits at a
--     shell prompt leaves the list instead (sandbox, Tern 0.9.22), so a pane
--     goes from exited to idle only when its omp runs again in place. The
--     spell that comes back is `returned`: an alert during it is the exit's
--     (a new turn begins a new spell), so it marks nothing. A latch that
--     cleared with the alert would let a window that read the alert before
--     a safe point mark the spell after another window saw it clear.
function simul.track(
	since: Since,
	panes: { { pane: number, state: string, focused: boolean?, alert: boolean?, turn_at: number?,
		omp_session: string?, forked_from: { string }?, program: string?, guessed: boolean?, remote: boolean?, cleared_at: number?, unstarted: boolean?, state_since: number?, waits: { string }?, waits_at: number? } },
	now: number,
	watching: number?,
	daemon: { [number]: boolean }?,
	away: boolean?
): (Since, boolean)
	local out: Since = {}
	local changed = false
	-- When one entry is due for renewal, the ones due within half the time go
	-- with it: one write of the map, not one for each agent.
	local renew_s = SEEN_EVERY
	for _, row in panes do
		local entry = since[tostring(row.pane)]
		if entry ~= nil and entry.state == row.state and now - entry.seen >= SEEN_EVERY then
			renew_s = SEEN_EVERY / 2
			break
		end
	end
	for _, row in panes do
		local key = tostring(row.pane)
		local entry = since[key]
		local before = if entry ~= nil then entry.state else nil
		-- A remote pane can share a local one's id: it names no program.
		local program = if not row.remote and row.program ~= nil and simul.is_agent(nil, nil, row.program) then row.program else nil
		-- Facts of a session can outlive its omp in a pane another program took.
		local named = if program == nil or program == "omp" then row.omp_session else nil
		local session = if row.guessed then nil else named
		local guess = if row.guessed then named else nil
		local turn_at = if row.guessed then nil else row.turn_at
		if row.guessed and entry ~= nil and entry.dismissed_at ~= nil then
			local seen = entry.session or entry.guess
			if seen ~= nil and (named == seen or (row.forked_from ~= nil and table.find(row.forked_from, seen) ~= nil)) then
				turn_at = row.turn_at
			end
		end
		local last = if entry ~= nil then acted(entry) else nil
		local current = session
		if last ~= nil and row.state == "idle" and session ~= nil and unclaimed(last, session, row.forked_from, turn_at) then
			session = nil
		end
		-- `/clear` keeps the session and ends its finished turn. Facts read
		-- before this spell began may miss the turn that just ended.
		local empty = if row.state == "idle" and not row.guessed then row.cleared_at else nil
		local emptied = empty ~= nil and (last == nil or (last.state == "idle" and not last.empty
			and (if last.held ~= nil and last.held.before ~= nil then empty >= last.held.at + TURN_UNSEEN
				elseif last.from ~= nil or last.alerted or last.turn then empty >= last.at + TURN_UNSEEN
				else not last.dismissed)))
		-- The entry, when its working or waiting state can be another one than
		-- the pane's now, and since when a window waits for the feed to tell.
		local doubt: Spell?, unsure: number? = nil, nil
		if entry ~= nil and entry.state == row.state and (row.state == "working" or row.state == "waiting_input")
			and now - entry.seen >= KEEP_UNSEEN then
			local kept = entry.kept or 0
			unsure = if entry.unsure ~= nil and entry.unsure >= kept then entry.unsure else nil
			local other = if row.state_since ~= nil then math.floor(row.state_since) > entry.seen else kept > entry.seen
			if other then doubt = entry end
		end
		if emptied or (last ~= nil and row.state ~= "exited" and replaced(last, program, session, row.forked_from, turn_at)) then
			local fresh: Spell = {
				state = row.state,
				at = now,
				seen = now,
				looked = if row.focused == true then true else nil,
				returned = if row.state == "idle" then true else nil,
				empty = if empty then true else nil,
				unstarted = row.unstarted,
				session = current,
				guess = guess,
				program = program,
				held = if last ~= nil and last.before ~= nil and row.state == "idle" and not emptied and (program == nil or program == "omp") then last else nil,
			}
			-- A first alert together with a reply written since the last
			-- idle observation belongs to this session, not its predecessor.
			if last ~= nil and row.state == "idle" and row.alert == true and last.state == "idle" and not last.alerted and not last.dismissed
				and session ~= nil and session ~= last.session and turn_at ~= nil and turn_at >= last.seen then
				fresh.alerted = true
			end
			if last ~= nil and row.state == "idle" and turn_at ~= nil and last.dismissed then
				for _, field in DISMISSAL do
					(fresh :: any)[field] = (last :: any)[field]
				end
				-- Now, so the resumed session's last message is not a newer turn.
				fresh.dismissed_at = now
			end
			out[key] = fresh
			changed = true
		elseif entry ~= nil and entry.state == "idle" and row.state == "idle"
			and turn_at ~= nil and turn_at >= (entry.dismissed_at or entry.at) + TURN_UNSEEN then
			local at = math.floor(turn_at)
			out[key] = {
				state = "idle",
				at = at,
				seen = now,
				from = "working",
				from_at = at,
				looked = if row.focused == true then true else nil,
				alerted = if row.alert == true then true else nil,
				unstarted = row.unstarted,
				session = session or entry.session,
				guess = guess or entry.guess,
				program = program or entry.program,
			}
			changed = true
		elseif entry ~= nil and entry.state == "idle" and row.state == "idle" and entry.held ~= nil and session ~= nil
			and (entry.held.before == nil or owns(entry.held, session, turn_at)) then
			local back: Spell
			if owns(entry.held, session, turn_at) and empty == nil then
				back = unheld(entry)
				back.returned = true
				back.session, back.before, back.before_seen = session, nil, nil
			else
				back = table.clone(entry)
				back.held = nil
			end
			back.seen = now
			back.looked = if back.looked or row.focused == true then true else nil
			back.unstarted = row.unstarted
			out[key] = back
			changed = true
		elseif doubt ~= nil and row.state_since == nil and (unsure == nil or now - unsure < FEED_LATE) then
			if unsure ~= nil then
				out[key] = doubt
			else
				local waits = table.clone(doubt)
				waits.unsure = now
				out[key] = waits
				changed = true
			end
		elseif doubt ~= nil then
			out[key] = {
				state = row.state,
				at = if row.state_since ~= nil then math.min(math.floor(row.state_since), now) else now,
				seen = now,
				looked = if row.focused == true then true else nil,
				session = session or entry.session,
				guess = guess or entry.guess,
				program = program or entry.program,
				-- By the request's own time, so they match no other request.
				request_dismissed = entry.request_dismissed,
				request_read = entry.request_read,
			}
			changed = true
		elseif entry ~= nil and entry.state == "waiting_input" and row.state == "waiting_input" and simul.waits_on(entry, row.waits, row.waits_at) then
			-- You dismissed one question, answered it in the pane, and the next
			-- one opened before a look saw the agent work between them.
			out[key] = {
				state = "waiting_input",
				at = now,
				seen = now,
				from = "working",
				from_at = now,
				looked = if row.focused == true then true else nil,
				session = session or entry.session,
				guess = guess or entry.guess,
				program = program or entry.program,
			}
			changed = true
		elseif entry and entry.state == row.state then
			local looked = entry.looked or row.focused == true
			-- After a confirmed empty conversation even a same-second reply
			-- can own the alert. A resumed transcript alone proves no such turn.
			local replied = entry.empty and session ~= nil and session == entry.session
				and turn_at ~= nil and turn_at >= entry.at
			local marked = entry.alerted == true
				or (row.state == "idle" and row.alert == true and entry.from ~= "exited" and (entry.returned ~= true or replied == true))
			local renamed = row.state ~= "exited" and ((session ~= nil and session ~= entry.session) or (program ~= nil and program ~= entry.program)
				or (guess ~= nil and guess ~= entry.guess and entry.dismissed ~= true))
			if now - entry.seen >= renew_s or looked ~= (entry.looked or false) or marked ~= (entry.alerted or false) or renamed
				or row.unstarted ~= entry.unstarted then
				local renewed = table.clone(entry)
				renewed.seen = now
				renewed.looked = if looked then true else nil
				renewed.alerted = if marked then true else nil
				if marked and replied then
					renewed.empty, renewed.returned = nil, nil
				end
				renewed.unstarted = row.unstarted
				renewed.unsure = nil
				if renamed then
					renewed.session = session or entry.session
					if session ~= nil then renewed.before, renewed.before_seen = nil, nil end
					renewed.program = program or entry.program
					renewed.guess = if entry.dismissed then entry.guess else guess or entry.guess
				end
				out[key] = renewed
				changed = true
			else
				out[key] = entry
			end
		elseif entry and entry.state == "exited" and row.state == "idle" and entry.held ~= nil
			and (now - entry.at < KEEP_UNSEEN or owns(entry.held, session, turn_at)) then
			local back = table.clone(entry.held :: Spell)
			if back.before ~= nil and session ~= nil then
				back.session, back.before, back.before_seen = session, nil, nil
			end
			back.seen = now
			back.looked = if back.looked or row.focused == true then true else nil
			back.returned = true
			back.unstarted = row.unstarted
			out[key] = back
			changed = true
		else
			local held: Spell? = nil
			local at = now
			if row.state == "exited" and entry ~= nil and entry.state == "idle" then
				held = table.clone(entry)
			elseif row.state == "idle" and entry ~= nil and entry.state == "exited" and entry.held ~= nil
				and session == nil and (entry.held.session ~= nil or entry.held.before ~= nil) then
				local spell = if entry.held.held ~= nil then unheld(entry.held) else entry.held :: Spell
				if spell.from == "working" or spell.from == "waiting_input" or spell.alerted or spell.turn or spell.dismissed then
					held = spell
				end
			end
			if row.state == "idle" and entry ~= nil and (before == "working" or before == "waiting_input")
				and turn_at ~= nil and turn_at >= entry.seen and now - turn_at > TURN_LATE then
				at = math.floor(turn_at)
			end
			out[key] = {
				state = row.state,
				at = at,
				seen = now,
				from = before,
				from_at = if entry then entry.at else nil,
				looked = if row.focused == true then true else nil,
				alerted = if row.state == "idle" and row.alert == true and before ~= "exited" then true else nil,
				unstarted = row.unstarted,
				result = if entry ~= nil and (row.state == "idle" or row.state == "exited") then entry.result else nil,
				session = session or (if entry ~= nil then entry.session else nil),
				guess = guess or (if entry ~= nil then entry.guess else nil),
				program = program or (if entry ~= nil then entry.program else nil),
				held = held,
			}
			changed = true
		end
		local tracked = out[key]
		local began = work_began(tracked)
		if began ~= nil and session ~= nil and session == tracked.session and turn_at ~= nil and turn_at >= began
			and (tracked.replied == nil or turn_at > tracked.replied) then
			if tracked == entry then
				tracked = table.clone(tracked)
				out[key] = tracked
			end
			tracked.replied = turn_at
			changed = true
		end
		-- The pane can return before its transcript, with a turn that ended
		-- before this idle spell began. Only a read from the parked card expires.
		if tracked.parked_read_turn ~= nil and tracked.read and not row.remote and not row.guessed
			and row.turn_at ~= nil and require("./background").after(row.turn_at, tracked.parked_read_turn) then
			if tracked == entry then
				tracked = table.clone(tracked)
				out[key] = tracked
			end
			tracked.read = nil
			changed = true
		end
	end
	for key, entry in since do
		if out[key] == nil then
			local last = if watching ~= nil and watching > entry.seen then watching else entry.seen
			local pane = tonumber(key)
			local holds: boolean? = nil
			if daemon ~= nil and pane ~= nil then holds = daemon[pane] end
			local kept = entry.kept or 0
			if holds == true and not away and now - last >= KEEP_UNSEEN and now - kept >= KEEP_RENEW then
				local renewed = table.clone(entry)
				renewed.kept = now
				out[key] = renewed
				changed = true
			elseif holds == true or now - (if holds == false then last else math.max(last, kept)) < KEEP_UNSEEN then
				out[key] = entry
			else
				changed = true
			end
		end
	end
	return out, changed
end

-- When the transition into `state` began, for a claim: the time `since` holds
-- for a pane in `state`, else `now` (no window has listed the change yet).
function simul.began(since: Since, pane: number, state: string, now: number): number
	local entry = since[tostring(pane)]
	return if entry ~= nil and entry.state == state then entry.at else now
end

-- `since` with the acted spell of the pane at `key` replaced by `spell`.
local function put_acted(since: Since, key: string, entry: Spell, spell: Spell): Since
	local out = table.clone(since)
	if entry.state == "exited" and entry.held ~= nil then
		local outer = table.clone(entry)
		outer.held = spell
		out[key] = outer
	else
		out[key] = spell
	end
	return out
end

-- `since` with the pane's current spell marked dismissed: it leaves the queue
-- until its state changes. `auto` marks a dismissal the experimental
-- `auto_dismiss` setting made, so the idle card can say so. With `spell`, only
-- that spell is dismissed: when the stored entry has moved on to another
-- spell (another window recorded a new one while a poll waited), nothing
-- changes. A spell is its state, its start and the start of the state before
-- it, so two spells that begin in the same second still differ. Unchanged
-- when the pane has no entry. During an exit, the held idle spell is the one
-- dismissed (`acted`). The mark keeps its time and `alert`, the `snooze_alert`
-- setting then (`dismissed_alert`).
function simul.dismiss(since: Since, pane: number, auto: boolean?, spell: { state: string, at: number, from_at: number? }?, snooze: boolean?, alert: string?, waits: { string }?, waits_at: number?): Since
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil then
		return since
	end
	local target = acted(entry)
	-- Another window may have woken the report since the poll chose it.
	if auto and target.woke then return since end
	if spell ~= nil and (target.state ~= spell.state or target.at ~= spell.at or target.from_at ~= spell.from_at) then
		return since
	end
	local now = os.time()
	local marked = table.clone(target)
	marked.dismissed = true
	marked.dismissed_at = now
	-- What you dismiss while a window waits for the feed is what shows now.
	if marked.unsure ~= nil then marked.seen, marked.unsure = now, nil end
	marked.dismissed_alert = alert
	marked.dismissed_waits = if target.state == "waiting_input" then waits else nil
	marked.dismissed_waits_at = if marked.dismissed_waits ~= nil then waits_at else nil
	marked.auto = if auto == true then true else nil
	marked.snoozed = if snooze == true then true else nil
	marked.snooze_alert = nil
	marked.snoozed_at = if snooze == true then now else nil
	marked.snooze_group, marked.snooze_panes = nil, nil
	return put_acted(since, key, entry, marked)
end

-- Whether `target` is the spell a card showed that began at `at`, in `state`
-- when the card names it. The first spell a window recorded for a pane has no
-- `from`, and the card's start can be earlier than its `at` (the transcript's
-- time, `simul.state_began`): that spell matches any `at` up to its own.
local function same_spell(target: Spell, at: number, state: string?): boolean
	return (state == nil or target.state == state) and (target.at == at or (target.from == nil and at <= target.at))
end

-- The spell a card showed when you pressed its dismiss or snooze, with the
-- mid-turn request it showed, by its `at`.
export type Card = { since: number, state: string, request: number?, waits: { string }?, waits_at: number? }

-- Whether that press is too late: the pane has moved to another spell, or
-- asks mid-turn for something the card did not show. It then does nothing.
-- An unlisted agent has no spell to compare.
function simul.card_late(since: Since, agent: Agent, card: Card): boolean
	if agent.unlisted then
		return false
	end
	-- A parked card's state is "parked"; the stored spell keeps Tern's. Once its
	-- pane is back in a tab, the start alone names the spell.
	local parked = card.state == "parked"
	local state: string? = if parked then agent.parked_state else card.state
	local entry = since[tostring(agent.pane)]
	local same = if entry ~= nil then same_spell(acted(entry), card.since, state)
		else agent.since == card.since and (agent.state == card.state or (parked and agent.parked_state == nil))
	local request = agent.midturn
	return not same or (request ~= nil and simul.mid_turn(agent) and request.at ~= card.request)
end

-- `since` with the pane's current spell marked `read`: you read its card in
-- Simul (lib/read.luau), so it counts as seen (`simul.seen`) until its state
-- changes, which `simul.track` makes a new spell without the mark. `at` is
-- the card's spell start: when the stored spell began at another time (a
-- newer spell, or another window recorded one while the action waited),
-- nothing changes (`same_spell`). With `state`, the spell must be in that state too (two spells can
-- begin in the same second). Unchanged when the pane has no entry or the
-- spell is read already. During an exit, the held idle spell is the one
-- marked (`acted`). The second result: the spell is read now (it was
-- marked here or before); false when there is no such spell.
function simul.mark_read(since: Since, pane: number, at: number, state: string?): (Since, boolean)
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil then
		return since, false
	end
	local target = acted(entry)
	if not same_spell(target, at, state) then
		return since, false
	end
	if target.read == true then
		return since, true
	end
	local marked = table.clone(target)
	marked.read = true
	marked.parked_read_turn, marked.parked_read_session = nil, nil
	return put_acted(since, key, entry, marked), true
end

-- A list of pane numbers as stored (at most 32), or nil.
function simul.panes(raw: any): { number }?
	if type(raw) ~= "table" then
		return nil
	end
	local out: { number } = {}
	for _, pane in raw do
		if type(pane) == "number" and #out < 32 then
			table.insert(out, pane)
		end
	end
	return if #out > 0 then out else nil
end

-- `since` with a snoozed pane's crew snooze group (lib/snooze.luau).
-- Unchanged when the pane is not snoozed.
function simul.snooze_group(since: Since, pane: number, id: string, panes: { number }): Since
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil or acted(entry).snoozed ~= true then
		return since
	end
	local marked = table.clone(acted(entry))
	marked.snooze_group, marked.snooze_panes = id, panes
	return put_acted(since, key, entry, marked)
end

-- The crew snooze groups a member woke with (Contracts.CREW_WOKE_KEY), id ->
-- when, with `id` marked at `now`; marks past an action's expiry go, as no
-- snooze of theirs can land any more. Kept outside the spells, so a member
-- that woke and began a new turn still stops its group's late snoozes.
function simul.woke_mark(raw: any, id: string, now: number): { [string]: number }
	local out: { [string]: number } = {}
	if type(raw) == "table" then
		for key, at in raw do
			if type(key) == "string" and type(at) == "number" and now - at < Contracts.TIME.action_expiry_s then
				out[key] = at
			end
		end
	end
	out[id] = now
	return out
end

-- Whether a member of crew snooze group `id` woke (simul.woke_mark).
function simul.woke(raw: any, id: string): boolean
	return type(raw) == "table" and type(raw[id]) == "number"
end

-- `since` with a snoozed pane's own wake time (minutes of cache left, or nil
-- for the setting's). Unchanged when the pane is not snoozed.
function simul.snooze_alert(since: Since, pane: number, alert: string?): Since
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil or acted(entry).snoozed ~= true then
		return since
	end
	local marked = table.clone(acted(entry))
	marked.snooze_alert = alert
	return put_acted(since, key, entry, marked)
end

-- `since` with the pane's dismissal (or snooze) taken back: it is in the
-- queue again for this spell. Unchanged when the pane has no entry.
function simul.wake(since: Since, pane: number): Since
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil or acted(entry).dismissed ~= true then
		return since
	end
	local marked = table.clone(acted(entry))
	marked.woke = true
	marked.woke_group = marked.snooze_group or marked.woke_group
	marked.dismissed_waits, marked.dismissed_waits_at = nil, nil
	marked.dismissed, marked.dismissed_at, marked.dismissed_alert, marked.auto, marked.snoozed, marked.snooze_alert, marked.snoozed_at = nil, nil, nil, nil, nil, nil, nil
	marked.snooze_group, marked.snooze_panes = nil, nil
	return put_acted(since, key, entry, marked)
end

-- `since` with how the pane's last turn ended (`agent_finished`'s result):
-- "done", "failed", "exited" or "closed". `simul.track` keeps it while the pane
-- is idle or exited and drops it when the pane works or waits for input. A
-- pane no window has listed yet gets an entry at `now`, so the result is not
-- lost before the first poll; it counts as exited for "exited" and "closed",
-- else idle (a wrong guess is replaced by the next poll's state).
--
-- A turn can fit between two idle polls, even in a focused pane where Tern
-- raises no alert. Its finish establishes the turn on a plain idle spell;
-- it does not start another spell if a poll already saw the turn end.
-- A turn that ends ("done" or "failed") while the pane holds the spell from
-- before an exit is a new turn that no poll saw work, so it ends that spell
-- with its dismissal and marks: stored as exited with a held spell (omp ran
-- again and ended a turn before a poll saw it idle), the pane is stored as
-- working since the exit, and the next idle spell is a finished turn; in a
-- spell that came back (`returned`), a new idle spell after a turn begins.
-- So does one in an idle spell dismissed or snoozed at least TURN_UNSEEN
-- seconds ago: a turn that began and ended between two polls. A second
-- window's event for the turn you dismissed comes sooner. Not in a restart's
-- idle, where `simul.track` judges by the turn's time.
function simul.finish(since: Since, pane: number, result: string, now: number): Since
	local key = tostring(pane)
	local entry = since[key]
	local out = table.clone(since)
	local turn = result == "done" or result == "failed"
	if turn and (entry == nil or (entry.state == "idle" and not entry.restarted and not entry.dismissed
		and not entry.alerted and entry.from ~= "working" and entry.from ~= "waiting_input")) then
		out[key] = {
			state = "idle", at = now, seen = now, from = "working", from_at = now, result = result, guess_after = now,
			session = if entry then entry.session else nil,
			guess = if entry then entry.guess else nil,
			program = if entry then entry.program else nil,
		}
	elseif entry == nil then
		local state = if result == "exited" or result == "closed" then "exited" else "idle"
		out[key] = { state = state, at = now, seen = now, result = result }
	elseif turn and entry.state == "exited" and entry.held ~= nil then
		out[key] = { state = "working", at = now, seen = now, from = entry.state, from_at = entry.at, result = result }
	elseif turn and (entry.returned == true or (entry.state == "idle" and entry.restarted ~= true
		and entry.dismissed_at ~= nil and now - entry.dismissed_at >= TURN_UNSEEN)) then
		-- Of the spell's session, or of a new one that no poll saw yet: a
		-- reply from the turn's time tells (`unclaimed`).
		out[key] = {
			state = entry.state, at = now, seen = now, from = "working", from_at = now, result = result,
			before = entry.session or entry.before, before_seen = entry.seen,
		}
	else
		local marked = table.clone(entry)
		marked.result = result
		-- A quick turn may leave the idle spell unchanged. Keep the
		-- finish across a reload until the host catches up.
		if turn and entry.state == "idle" then marked.guess_after, marked.held = now, nil end
		out[key] = marked
	end
	return out
end

-- The jump history a window keeps in `tern.kv` (`history`), so a reload keeps
-- "Previous agent" and "Jump back": the recently focused agents, newest first,
-- at most `keep`, and where the last jump left from.
export type History = { recent: { number }, back: { pane: number, session: number? }? }

function simul.history(raw: any, keep: number): History
	local out: History = { recent = {}, back = nil }
	if type(raw) ~= "table" then
		return out
	end
	if type(raw.recent) == "table" then
		for _, pane in raw.recent do
			if type(pane) == "number" and #out.recent < keep and not table.find(out.recent, pane) then
				table.insert(out.recent, pane)
			end
		end
	end
	local back = raw.back
	if type(back) == "table" and type(back.pane) == "number" then
		out.back = { pane = back.pane, session = if type(back.session) == "number" then back.session else nil }
	end
	return out
end

-- The state each pane was in as `since` holds it, keyed like the poll's `prev`:
-- what a window that just loaded compares its first poll with, so a wait that
-- began while it reloaded still sounds, and one that already did does not.
function simul.stored_states(since: Since): { [number]: string }
	local out: { [number]: string } = {}
	for key, entry in since do
		local pane = tonumber(key)
		if pane ~= nil then
			out[pane] = entry.state
		end
	end
	return out
end

-- The restarts not yet settled, keyed by `tostring(pane)` as `tern.kv` holds
-- them: when (`os.time()`) each began, when its restart reported success, and
-- whether it came during a finished turn (`turn`) and whether that turn had
-- been looked at (`looked`), which the restarted spell keeps. `from`, on the
-- new pane of a restart in a new pane, is the pane its agent left, whose
-- spell the new pane takes once it shows omp's idle start
-- (`simul.move_spell`). `split`: the restart runs omp in a new pane
-- (lib/restart.luau DIRECT), whose first listing is no arrival
-- (lib/arrival.luau `echo`).
export type Mark = { began: number, done: number?, turn: boolean?, looked: boolean?, from: number?, split: boolean? }
export type Restarts = { [string]: Mark }

function simul.restarts(raw: any): Restarts
	local out: Restarts = {}
	if type(raw) == "table" then
		for key, mark in raw do
			if type(key) == "string" and type(mark) == "table" and type(mark.began) == "number" then
				out[key] = {
					began = mark.began,
					done = if type(mark.done) == "number" then mark.done else nil,
					turn = if mark.turn == true then true else nil,
					looked = if mark.looked == true then true else nil,
					from = if type(mark.from) == "number" then mark.from else nil,
					split = if mark.split == true then true else nil,
				}
			end
		end
	end
	return out
end

-- The mark of a restart of `agent` that begins at `now`. A finished turn the
-- user had not dismissed stays one through the restart: a restart for a new
-- omp is not an answer to the agent.
function simul.restart_mark(agent: Agent, now: number): Mark
	local turn = simul.finished(agent) and agent.dismissed ~= true
	return {
		began = now,
		turn = if turn then true else nil,
		looked = if turn and (agent.looked == true or agent.read == true or agent.focused) then true else nil,
	}
end

-- Marks every idle spell of a pane while its restart is pending
-- (`restarted`), so a restart is never a finished turn of its own: not omp's
-- start after it, and not Tern's alert for the old omp's exit when the pane
-- stays idle throughout. A restart that came during a finished turn passes it
-- on (`turn`, and `looked` when the user had seen it), so the agent keeps its
-- place in the queue. A restart settles once a spell that began after it is
-- idle, or `grace` seconds after it reported success; one older than `keep`
-- seconds is dropped. The new pane of a restart in a new pane (`from`) takes
-- the old pane's spell instead, when its first spell is omp's idle start, and
-- that settles it. Returns the new map, the restarts left, and whether
-- either changed.
function simul.settle_restarts(since: Since, restarts: Restarts, now: number, keep: number, grace: number): (Since, Restarts, boolean)
	local out = since
	local left: Restarts = {}
	local changed = false
	for key, mark in restarts do
		local pane = tonumber(key)
		local carried = if mark.from ~= nil and pane ~= nil then simul.move_spell(out, mark.from, pane, mark, now) else nil
		if carried ~= nil then
			out, changed = carried, true
			continue
		end
		local entry = out[key]
		local idle = entry ~= nil and entry.state == "idle"
		if idle and entry.restarted ~= true then
			if out == since then
				out = table.clone(since)
			end
			local marked = table.clone(entry)
			marked.restarted, marked.held = true, nil
			if mark.turn then
				marked.turn = true
				if mark.looked then
					marked.looked = true
				end
			end
			out[key] = marked
			changed = true
		end
		local settled = (idle and entry.at >= mark.began) or (mark.done ~= nil and now - mark.done > grace)
		if settled or now - mark.began > keep then
			changed = true
		else
			left[key] = mark
		end
	end
	return out, left, changed
end

-- `since` with the idle spell of pane `old` moved to pane `new`, where a
-- restart started its agent again (lib/moves.luau): the spell keeps its
-- start, the state before it, the user's look and dismissal and the turn's
-- result, so the card keeps its lane, its time and its classified reason
-- (whose turn must end near the spell's start, lib/wmodel.luau `of_spell`).
-- It is the idle that follows a restart (`restarted`), during a finished
-- turn as the restart's `mark` says (else as the spell says). Only onto
-- omp's idle start in `new` (its first spell, idle, with no state before it
-- and no result): a turn that ran there already is the agent's newer one.
-- Nil when `old` has no idle spell (an exit holds one), or `new` shows no
-- idle start.
function simul.move_spell(since: Since, old: number, new: number, mark: Mark?, now: number): Since?
	local entry = since[tostring(old)]
	if entry == nil then
		return nil
	end
	local spell = acted(entry)
	local target = since[tostring(new)]
	if spell.state ~= "idle" or target == nil or target.state ~= "idle" or target.from ~= nil or target.result ~= nil then
		return nil
	end
	local turn = if mark ~= nil then mark.turn == true
		elseif spell.restarted then spell.turn == true
		else spell.from == "working" or spell.from == "waiting_input" or spell.alerted == true
	local moved = table.clone(spell)
	moved.held, moved.returned = nil, nil
	moved.seen = now
	moved.restarted = true
	moved.turn = if turn then true else nil
	if (mark ~= nil and mark.looked) or target.looked then
		moved.looked = true
	end
	-- The old pane's entry stays until no window lists it (`simul.track`): a
	-- poll that listed both panes still reads it.
	local out = table.clone(since)
	out[tostring(new)] = moved
	return out
end

-- The recently focused agents, newest first: `pane` moves to the front, panes
-- no longer in `alive` drop out, and at most `keep` stay.
function simul.remember(recent: { number }, pane: number?, alive: { [number]: boolean }, keep: number): { number }
	local out: { number } = {}
	if pane ~= nil and alive[pane] then
		table.insert(out, pane)
	end
	for _, other in recent do
		if #out >= keep then
			break
		end
		if other ~= pane and alive[other] then
			table.insert(out, other)
		end
	end
	return out
end

-- The agent to go back to: the most recently focused one that is not
-- `focused` and passes `shown`, or nil when there is none.
function simul.previous_agent(recent: { number }, focused: number?, shown: ((number) -> boolean)?): number?
	for _, pane in recent do
		if pane ~= focused and (shown == nil or shown(pane)) then
			return pane
		end
	end
	return nil
end

-- The agents that began waiting for input since the last poll: known panes
-- (`prev` maps a pane to its state) whose state changed to waiting. A pane not
-- in `prev` (new, or the first poll) never counts, nor does the focused pane:
-- the user is looking at it. An agent Tern raised its own alert for does not
-- count either: Tern's banner and Needs-you entry already say it waits (Tern
-- 0.9.14), as they do for a finished turn (`simul.finish_kind`).
function simul.newly_waiting(prev: { [number]: string }, agents: { Agent }): { Agent }
	local out: { Agent } = {}
	for _, agent in agents do
		local before = prev[agent.pane]
		if before ~= nil and before ~= agent.state and agent.state == "waiting_input" and not agent.focused and not agent.alert then
			table.insert(out, agent)
		end
	end
	return out
end

-- The time of each listed agent's open mid-turn request (`simul.mid_turn`),
-- by pane, for `simul.newly_asking` at the next poll.
function simul.asking(agents: { Agent }): { [number]: number }
	local out: { [number]: number } = {}
	for _, agent in agents do
		local request = agent.midturn
		if request ~= nil and simul.mid_turn(agent) then
			out[agent.pane] = request.at or 0
		end
	end
	return out
end

-- The agents whose mid-turn request is new since the last poll (`before`,
-- `now`: simul.asking of both polls): none before, or one made at another
-- time. Not the focused pane: the user is looking at it. Tern raises no
-- alert for a working agent, so this is the only signal besides the card.
function simul.newly_asking(before: { [number]: number }, now: { [number]: number }, agents: { Agent }): { Agent }
	local out: { Agent } = {}
	for _, agent in agents do
		local at = now[agent.pane]
		if at ~= nil and before[agent.pane] ~= at and not agent.focused then
			table.insert(out, agent)
		end
	end
	return out
end

-- Whether a finished turn gets Simul's sound: the agent reported `done` or
-- `failed` (a closed or exited agent is not a finished turn), the user is not
-- looking at its pane, and Tern raised no alert of its own for it. Returns the
-- notice kind ("finished" or "failed"), or nil.
function simul.finish_kind(result: string, agent: Agent): string?
	if result ~= "done" and result ~= "failed" then
		return nil
	end
	if agent.focused or agent.alert then
		return nil
	end
	return if result == "failed" then "failed" else "finished"
end

-- Roster order: waiting, working, idle, exited, then unknown states. Waiting
-- and working agents that have been so longest come first; idle and exited
-- ones that changed most recently come first, so a turn that just ended sits
-- at the top of its group.
function simul.sort(agents: { Agent })
	table.sort(agents, simul.state_before)
end

-- Whether `a` comes before `b` in roster order. Any agent-like record with a
-- state, a since and a pane takes part, so a merged list of agents from
-- several windows (lib/wmodel.luau `WModel.merge`) is ordered as one window's.
function simul.state_before(a: { read state: string, read since: number, read pane: number }, b: { read state: string, read since: number, read pane: number }): boolean
	local ra, rb = RANK[a.state] or 99, RANK[b.state] or 99
	if ra ~= rb then
		return ra < rb
	end
	if a.since ~= b.since then
		if a.state == "idle" or a.state == "exited" then
			return a.since > b.since
		end
		return a.since < b.since
	end
	return a.pane < b.pane
end

-- The agent in `state` to show next: the one after `focused` in roster order
-- (longest waiting first, most recently idle first), wrapping around, or the
-- first when `focused` is not such an agent. Nil when no agent is in `state`.
function simul.next_agent(agents: { Agent }, state: string, focused: number?): Agent?
	local matching: { Agent } = {}
	for _, agent in agents do
		if agent.state == state then
			table.insert(matching, agent)
		end
	end
	if #matching == 0 then
		return nil
	end
	simul.sort(matching)
	for i, agent in matching do
		if agent.pane == focused then
			return matching[i % #matching + 1]
		end
	end
	return matching[1]
end

-- Whether the user has seen an agent that needs them, for the bar, which dims
-- its marker, and the rail, which dims its pip: you read its card in Simul
-- during this spell (`read`, lib/read.luau), or a window has its pane
-- focused, or had it focused during this spell (`looked`), and Tern's own
-- alert for it is gone. Tern raises that alert when a turn ends where the
-- user cannot see it, also in the focused pane of a window behind another
-- app (proven in a 0.9.7 sandbox), and keeps it until the user sees the pane,
-- so the focus alone is not enough. A read in Simul needs your taps or keys
-- there, so Tern's alert does not count against it (`Alert.clear` cleared none
-- on Tern 0.9.44 to 0.9.56, lib/alert.luau). After a restart, Tern's alert for the
-- old omp's exit is not one: the turn it carries counts.
function simul.seen(agent: Agent): boolean
	-- A mid-turn request is seen when you read its own card, or look at the
	-- pane now: a look earlier in the working spell was not at it.
	local request = agent.midturn
	if request ~= nil and simul.mid_turn(agent) then
		return agent.focused or agent.request_read == request.at
	end
	if agent.read == true then
		return true
	end
	if agent.restarted then
		return agent.focused or agent.looked == true
	end
	return not agent.alert and (agent.focused or agent.looked == true)
end

type Keyed = { agent: Agent, rank: number, deadline: number, weight: number }

-- Queue order of the agents that need the user: what waiting costs them now.
-- 1: the cache is in the last quarter of its lifetime, earliest deadline first.
-- 2: the cache is warm, earliest deadline first. 3: lifetime unknown. 4: the
-- cache is already cold. In 3 and 4 the cost does not decide, so the reason
-- does (IMPORTANCE), then the longest wait.
local QUEUE_RANK: { [string]: number } = { expiring = 1, warm = 2, unknown = 3, cold = 4 }

-- How much a reason weighs, most important first: an agent Tern no longer
-- draws (nothing else can be done with it before a restart), one that a
-- restart cut off (its work stands still) or a question open
-- in the pane (the turn waits), a question in the message, an offer that waits
-- for a go-ahead, work that cannot go on, a failed handoff,
-- a wait on someone else, then a report. The kinds are the reasons' (Contracts.ReasonKind).
-- A classified `asks` weighs as `asks` when its main request decides, tells
-- or signs in, and as `offers` when it asks for a step or a wait
-- (`simul.queue_kind`).
local IMPORTANCE: { [string]: number } = {
	undrawn = 1,
	cut_off = 1,
	dialog = 1,
	waiting = 1,
	midturn = 1,
	asks = 2,
	offers = 3,
	blocked = 4,
	failed = 4,
	not_taken = 5,
	unanswered = 5,
	awaits = 5,
	done = 6,
	finished = 6,
}

-- An agent's IMPORTANCE; without a marked kind, a wait for input counts as
-- one and anything else as a finished turn.
local function weight(agent: Agent): number
	return simul.reason_weight(agent.queue_kind or agent.reason_kind, agent.state)
end

-- The kind a reason weighs as in the queue: its own, except that a classified
-- `asks` whose main request is a step (do) or a wait counts as `offers`.
function simul.queue_kind(reason: Contracts.Reason?): string?
	if reason == nil then
		return nil
	end
	if reason.kind == "asks" and reason.source == "classifier" then
		local main = Contracts.main_request(reason.requests)
		local group = if main ~= nil then Contracts.request_group(main.kind) else nil
		if group == "step" or group == "wait" then
			return "offers"
		end
	end
	return reason.kind
end

-- The weight of a reason kind; without one, a wait for input counts as one
-- and anything else as a finished turn.
function simul.reason_weight(kind: string?, state: string): number
	local named: string = kind or (if state == "waiting_input" then "waiting" else "finished")
	return IMPORTANCE[named] or IMPORTANCE.finished
end

-- The state the lanes follow: a parked agent's activity (`parked_state`).
function simul.activity(agent: Agent): string
	if agent.state == "parked" and agent.parked_state ~= nil then
		return agent.parked_state
	end
	return agent.state
end

-- A finished turn the agent has not been given a new prompt for: the agent is
-- idle and was working or waiting for your answer before, or Tern alerted it
-- during this spell (its alert stands, or `alerted` kept it through a Tern
-- restart). A wait that ends in idle is a turn you ended at its question (a
-- cancelled `ask` aborts omp's turn): its card stays in the queue rather than
-- leaving until Tern's alert brings it back as a new arrival (user,
-- 2026-12-08: "the card disappears and re-enters the queue"). It stays so
-- while the user looks at it, and ends when the agent works again or exits,
-- or its pane closes. The idle after a restart is one only when the restart
-- came during a finished turn (`turn`). A parked agent counts by its
-- activity (0.133.0).
function simul.finished(agent: Agent): boolean
	if simul.activity(agent) ~= "idle" then
		return false
	end
	if agent.restarted then
		return agent.turn == true
	end
	return agent.from == "working" or agent.from == "waiting_input" or agent.alert or agent.alerted == true
end

-- Whether a working agent waits for you to act outside the chat while its
-- turn goes on (a mid-turn request, CONTEXT.md): its turn's request is open
-- and you have not dismissed that request (`request_dismissed`, by its
-- `at`). A later request (newer text that asks again, another `needs_you`
-- call) brings the card back. It is no finished turn: the card goes back to
-- working when the request ends.
function simul.mid_turn(agent: Agent): boolean
	local request = agent.midturn
	if agent.state ~= "working" or request == nil or request.at == nil or agent.undrawn == true then
		return false
	end
	return agent.request_dismissed ~= request.at
end

-- `since` with the pane's current working spell marking one mid-turn request
-- (`field`: "request_dismissed" or "request_read"), named by its `at`, which
-- no other request shares. Unchanged when the pane does not work (the turn
-- ended: the mark would name nothing) or holds that mark already.
function simul.mark_request(since: Since, pane: number, field: string, at: number): Since
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil or entry.state ~= "working" or (entry :: any)[field] == at then
		return since
	end
	local marked = table.clone(entry);
	(marked :: any)[field] = at
	local out = table.clone(since)
	out[key] = marked
	return out
end

-- Placement decides attention before the queue and roster count agents.
function simul.needs_you(agent: Agent): boolean
	if agent.placed_lane ~= nil then return agent.placed_lane == "needs" end
	if simul.mid_turn(agent) then
		return true
	end
	return agent.dismissed ~= true
		and (agent.state == "waiting_input" or agent.undrawn == true or agent.cut_off ~= nil or simul.finished(agent))
end

-- Which listed agents Tern no longer draws. `blank` holds, by pane, when each
-- was first seen bare (kept from poll to poll); `bare`, the panes bare now: an
-- omp that Tern lists with no model and whose pane has no surface (Tern lost
-- its agent block, or it draws plain rows). One that stays
-- bare for `grace` seconds is undrawn. A pane that draws again, or that left
-- the list, is forgotten. A fresh omp is bare for a second or two before its
-- first frame, which `grace` leaves out.
function simul.undrawn(blank: { [number]: number }, bare: { [number]: boolean }, now: number, grace: number): ({ [number]: number }, { [number]: boolean })
	local kept: { [number]: number } = {}
	local out: { [number]: boolean } = {}
	for pane in bare do
		local since = blank[pane] or now
		kept[pane] = since
		if now - since >= grace then
			out[pane] = true
		end
	end
	return kept, out
end

-- Whether a codepoint is a symbol or an icon glyph, not a letter: arrows,
-- technical and shape symbols, dingbats (U+2190 to U+2BFF), private use
-- (Nerd Font icons) and emoji. Letters of other scripts are not, so a title
-- that starts with "Über" has no icon.
local function is_glyph(cp: number): boolean
	return (cp >= 0x2190 and cp <= 0x2BFF)
		or (cp >= 0xE000 and cp <= 0xF8FF)
		or (cp >= 0x1F000 and cp <= 0x1FAFF)
		or cp >= 0xF0000
end

-- An omp session title in three parts: the icon glyph it starts with (one
-- symbol or private-use character, with an emoji selector if any, then a
-- space), the tag (2 to `LIMIT.tag` capitals, digits, `-` or `_`, then `: `)
-- and the rest. "<icon> RELOAD: Improve Simul" gives the icon, "RELOAD"
-- and "Improve Simul". The tag keeps its case; lowercase words before a
-- colon ("note: text") are no tag.
function simul.title_parts(title: string): (string?, string?, string)
	local icon: string? = nil
	local rest = title
	if #title > 0 and utf8.len(title) ~= nil then
		local first = utf8.codepoint(title, 1)
		if first >= 0x80 and is_glyph(first) then
			local stop = utf8.offset(title, 2) or (#title + 1)
			if string.sub(title, stop, stop + 2) == "\u{FE0F}" then
				stop += 3
			end
			if string.sub(title, stop, stop) == " " then
				icon = string.sub(title, 1, stop - 1)
				rest = string.match(string.sub(title, stop + 1), "^%s*(.*)$") or ""
			end
		end
	end
	local name, after = string.match(rest, "^([A-Z0-9_%-]+): (.*)$")
	if name ~= nil and #name >= 2 and #name <= Contracts.LIMIT.tag then
		return icon, name, string.match(after :: string, "^%s*(.*)$") or ""
	end
	return icon, nil, rest
end

-- Adapt the window's raw agents once, then use the same pure placement as the
-- host ledger. The window never writes links_v1.
function simul.place(agents: { Agent }, now: number, ledger: any?)
	local rows: { [number]: Contracts.Agent } = {}
	for _, a in agents do
		a.placed_lane, a.link_reason = nil, nil
		local lane: Contracts.Lane = if a.handing_off and not a.undrawn and not a.dismissed then "working" elseif simul.needs_you(a) then "needs" elseif simul.activity(a) == "working" then "working" else "idle"
		rows[a.pane] = {
			pane = a.pane, title = a.name, project = a.project, cwd = a.cwd, state = a.state :: Contracts.State,
			lane = lane, since = a.since, seen = a.looked == true, dismissed = a.dismissed == true, dismissed_at = a.dismissed_at, alert = a.alert,
			turn_started = a.turn_started, hands = a.hands, prompt_from = a.prompt_from, undrawn = a.undrawn, cut_off = a.cut_off, handing_off = a.handing_off,
			prompt_env = a.prompt_env, start_irc = a.start_irc, steers = a.steers, task = a.task, re_question = a.re_question, turn_id = a.turn_id, from_read = a.from_read,
			omp_session = a.omp_session, forked_from = a.forked_from, guessed = a.guessed, lineage = a.lineage, reports_to = a.reports_to, cancelled = a.cancelled,
			remote = a.remote,
			reason = if simul.mid_turn(a) then a.midturn
				elseif a.intent_kind or a.reason_kind then { kind = (a.intent_kind or a.reason_kind) :: Contracts.ReasonKind, source = "signal" }
				else nil,
		}
	end
	Links.prepare(rows, ledger)
	local edges = Links.reconcile(rows, Links.read(ledger), now)
	local placed = Links.place_all(rows, now, edges)
	for _, a in agents do
		local p = placed[a.pane]
		a.placed_lane, a.crew_edges = p.lane, edges
		a.reported, a.reported_to = rows[a.pane].reported, rows[a.pane].reported_to
		a.prompt_sender, a.user_prompt_at = rows[a.pane].prompt_sender, rows[a.pane].user_prompt_at
		if p.kind then
			local target = if p.target then rows[p.target] else nil
			local name = if target then select(2, simul.title_parts(target.title)) or target.title else "Agent"
			a.link_reason = { kind = p.kind, source = "signal", need = if p.kind == "unanswered" then name .. " finished without replying" else name .. " has not started on the message" }
		end
	end
	-- Each worker's lead (Links.parents, as the roster's cards), so the bar and
	-- the widget show a crew once (`simul.cards`).
	local parent = Links.parents(rows)
	for _, a in agents do a.crew_up = parent[a.pane] end
end

-- The queue rank of a cache tone ("expiring", "warm", "unknown", "cold").
function simul.queue_rank(tone: string): number
	return QUEUE_RANK[tone] or 3
end

export type QueueKey = { rank: number, deadline: number, weight: number, since: number, pane: number }

-- Whether `a` comes before `b` in the queue: the rank first, the earliest
-- deadline in ranks 1 and 2, the heavier reason in ranks 3 and 4, then the
-- longest wait. A key is the same for an agent of this window and one of
-- another (`WModel.merge`).
function simul.queue_before(a: QueueKey, b: QueueKey): boolean
	if a.rank ~= b.rank then
		return a.rank < b.rank
	end
	if a.rank <= 2 and a.deadline ~= b.deadline then
		return a.deadline < b.deadline
	end
	if a.rank >= 3 and a.weight ~= b.weight then
		return a.weight < b.weight
	end
	if a.since ~= b.since then
		return a.since < b.since
	end
	return a.pane < b.pane
end

-- The agents that need the user, in queue order at `now`. The roster keeps its
-- own order (`simul.sort`); this is the order of the needs-you lane, the hotkey
-- and the bar. Where the cache does not decide (ranks 3 and 4), the most
-- important reason comes first, then the longest wait.
function simul.attention(agents: { Agent }, now: number): { Agent }
	local keyed: { Keyed } = {}
	for _, agent in agents do
		if simul.needs_you(agent) then
			local state = cache.state(agent.cache, now)
			table.insert(keyed, {
				agent = agent,
				rank = QUEUE_RANK[state.state] or 3,
				deadline = state.deadline or math.huge,
				weight = weight(agent),
			})
		end
	end
	table.sort(keyed, function(a: Keyed, b: Keyed): boolean
		return simul.queue_before(
			{ rank = a.rank, deadline = a.deadline, weight = a.weight, since = a.agent.since, pane = a.agent.pane },
			{ rank = b.rank, deadline = b.deadline, weight = b.weight, since = b.agent.since, pane = b.agent.pane }
		)
	end)
	local out: { Agent } = {}
	for _, row in keyed do
		table.insert(out, row.agent)
	end
	return out
end

-- `queue` (simul.attention's order) with each crew once, at its first and
-- most urgent member: the needs-you cards, as the roster counts them
-- (Contracts.lane_counts). The bar's markers, their jumps and the widget use it.
-- `shown`: the agents of the view `queue` is from, which decides the crews
-- (Contracts.crew_roots).
function simul.cards(queue: { Agent }, shown: { Agent }): { Agent }
	local parent: { [number]: number } = {}
	local panes: { [number]: boolean } = {}
	for _, agent in shown do
		panes[agent.pane] = true
		if agent.crew_up ~= nil then parent[agent.pane] = agent.crew_up end
	end
	local roots = Contracts.crew_roots(parent, panes)
	local out: { Agent } = {}
	local seen: { [number]: boolean } = {}
	for _, agent in queue do
		local root = roots[agent.pane]
		if root == nil or not seen[root] then
			if root ~= nil then seen[root] = true end
			table.insert(out, agent)
		end
	end
	return out
end

-- The agent the user should go to first, or nil when nothing needs them.
function simul.head(agents: { Agent }, now: number): Agent?
	return simul.attention(agents, now)[1]
end

-- The agent that needs the user `step` places from `focused` in queue order
-- (1 is the next, -1 the previous), wrapping around, or the first (with -1,
-- the last) when `focused` is not one of them. Nil when nothing needs the
-- user. It is `focused` itself when that is the only one.
function simul.next_attention(agents: { Agent }, focused: number?, now: number, step: number?): Agent?
	local list = simul.attention(agents, now)
	local by = step or 1
	if #list == 0 then
		return nil
	end
	for i, agent in list do
		if agent.pane == focused then
			return list[(i - 1 + by) % #list + 1]
		end
	end
	return if by < 0 then list[#list] else list[1]
end

-- Notices claimed so far, by `"<pane>:<kind>"`. Windows share the map through
-- `tern.kv`. An entry holds when the transition began (`began`), when its owner
-- claimed it (`at`) and which window did (`owner`).
export type Claims = { [string]: { began: number, at: number, owner: string } }

-- `began` times this many seconds apart name the same transition: two windows
-- stamp a finish from their own clocks, a second or so apart.
local CLAIM_SLACK = 2
-- How long a claim is kept, in seconds.
local CLAIM_KEEP = 600

-- The claims from what `tern.kv` holds: known keys of the right type, else
-- nothing.
function simul.claims(raw: any): Claims
	local out: Claims = {}
	if type(raw) ~= "table" then
		return out
	end
	for key, entry in raw do
		if type(key) == "string" and type(entry) == "table" and type(entry.began) == "number"
			and type(entry.at) == "number" and type(entry.owner) == "string" then
			out[key] = { began = entry.began, at = entry.at, owner = entry.owner }
		end
	end
	return out
end

-- Tries to claim the notice of one transition: `kind` ("waiting", "finished"
-- or "failed") of `pane`, that began at `began`. Wins unless some
-- window already claimed the same transition, that is the same pane and kind
-- with a `began` within `CLAIM_SLACK`. A new transition of the same pane and
-- kind wins again. Returns whether `owner` won and the claims to store (those
-- given when it did not). Claims older than `CLAIM_KEEP` seconds are dropped.
function simul.claim(
	claims: Claims,
	pane: number,
	kind: string,
	began: number,
	now: number,
	owner: string
): (boolean, Claims)
	local key = tostring(pane) .. ":" .. kind
	local held = claims[key]
	if held ~= nil and math.abs(held.began - began) <= CLAIM_SLACK then
		return false, claims
	end
	local out: Claims = {}
	for other, entry in claims do
		if other ~= key and now - entry.at <= CLAIM_KEEP then
			out[other] = entry
		end
	end
	out[key] = { began = began, at = now, owner = owner }
	return true, out
end

-- Whether `claims` (read back after storing) still holds `owner`'s claim of
-- that transition. `tern.kv` has no compare-and-set, so a window that wrote at
-- the same moment as another can lose its claim here.
function simul.holds(claims: Claims, pane: number, kind: string, began: number, owner: string): boolean
	local held = claims[tostring(pane) .. ":" .. kind]
	return held ~= nil and held.owner == owner and math.abs(held.began - began) <= CLAIM_SLACK
end

-- Refresh failures toast once for a run of failures, not once per poll.
-- `open`: a failure run is under way; `failed`: the poll that just ended
-- failed. Returns the new `open` and whether this poll starts a run (its
-- toast is due): the first failure after a success, or after the start, does;
-- failures while the run lasts do not, whatever their cause; a success ends
-- the run, so the next failure starts a new one.
function simul.episode(open: boolean, failed: boolean): (boolean, boolean)
	return failed, failed and not open
end

-- User settings, shared by every window through `tern.kv`.
export type Settings = {
	-- Play a system sound when an agent starts waiting or ends a turn that
	-- Tern did not announce.
	sound: boolean,
	-- List the agents of the other Tern windows in each roster.
	all_windows: boolean,
	other_lanes: string,
	-- Experimental (0.70.0): a finished turn that the classifier reads as a
	-- report (it found no request) leaves the queue by itself
	-- (WModel.auto_dismissals); off by default.
	auto_dismiss: boolean,
	-- The open card marks what its reply asks (lib/asks.luau); on by default,
	-- and only while the classifier is on.
	ask_marks: boolean,
	-- The daily update check (lib/update.luau); on by default.
	update_check: boolean,
	-- Installs minor and patch releases when update checks are on; off by default.
	update_auto: boolean,
	-- Tern does not hibernate the agents in Needs you (lib/keep_awake.luau);
	-- on by default.
	keep_awake: boolean,
	-- Agents of this machine and of another host write to each other
	-- (lib/remote_mail.luau); off by default.
	remote_messages: boolean,
	return_key: string?,
	-- The model or omp role the classifier asks, or `off` for the phrase rules
	-- alone (Contracts.CHOICES); the host half reads it for each finished turn.
	classify_model: string?,
	-- The colour scheme of the rail, the reason pill and the projects glyph
	-- (0.73.0; Contracts.CHOICES.palette): signal, multicolour or mono.
	palette: string?,
	-- 0.79.0 (Contracts.CHOICES): snooze's alert time and what happens then.
	snooze_alert: string?,
	snooze_return: string?,
	-- 0.168.0: on the phone, Tern's own top bar goes while the roster is on
	-- screen (base.css, root class `is-barless`); on by default since 0.169.0.
	bar_hide: boolean,
	-- Contracts.Settings, lib/way_back.luau; on by default.
	phone_return: boolean,
	-- 0.234.0 (Contracts.Settings): views follow the Focus; on by default.
	follow_focus: boolean,
	-- 0.173.0 (Contracts.Settings): where Simul's arrival banner shows
	-- (`everywhere`, `lane` or `off` since 0.387.0), and whether Tern's
	-- agent banners show while the roster is focused (`hide` or `show`;
	-- Contracts.CHOICES).
	arrival_banner: string,
	tern_banners: string?,
	-- 0.262.0 (Contracts.CHOICES, lib/hints.luau): the Mac dock's key hints.
	key_hints: string?,
	-- 0.198.0 (Contracts.CHOICES): the start budget, a token count (32000
	-- default) or `off`.
	start_budget: string?,
	discovery: string?, -- "7", "30" or "off" (Contracts.CHOICES)
	-- 0.92.0: the folder a new project goes in and the repos layer reads
	-- (lib/new_folder.luau `read_setting`); nil: SIMUL_ROOTS, else `~`.
	project_root: string?,
}

-- Settings from what `tern.kv` holds: known keys of the right type, else the
-- defaults.
function simul.settings(raw: any): Settings
	local out: Settings = { sound = false, all_windows = false, other_lanes = "normal", auto_dismiss = false, ask_marks = true, update_check = true, update_auto = false, keep_awake = true, remote_messages = false, bar_hide = true, phone_return = true, follow_focus = true, arrival_banner = "everywhere", tern_banners = "hide", return_key = "auto", classify_model = Contracts.CLASSIFY.model, palette = "signal", snooze_alert = "5", snooze_return = "stay", key_hints = "learn", start_budget = "32000", discovery = "off" }
	if type(raw) ~= "table" then
		return out
	end
	out.return_key = require("./return_key").read(raw.return_key)
	out.project_root = require("./new_folder").read_setting(raw.project_root)
	out.palette = Contracts.read_choice("palette", raw.palette)
	out.snooze_alert = Contracts.read_choice("snooze_alert", raw.snooze_alert)
	out.snooze_return = Contracts.read_choice("snooze_return", raw.snooze_return)
	-- Before 0.394, Compact and desktop Spotlight could both be on.
	out.other_lanes = if raw.other_lanes ~= nil then Contracts.read_choice("other_lanes", raw.other_lanes)
		elseif raw.quiet == true then "compact"
		elseif raw.active_card == "spot" then "dim"
		else "normal"
	out.key_hints = Contracts.read_choice("key_hints", raw.key_hints)
	out.start_budget = Contracts.read_choice("start_budget", raw.start_budget)
	out.discovery = Contracts.read_choice("discovery", raw.discovery)
	out.tern_banners = Contracts.read_choice("tern_banners", raw.tern_banners)
	-- A boolean from before 0.387.0: on is the new default, off stays off.
	out.arrival_banner = if raw.arrival_banner == false then "off"
		else Contracts.read_choice("arrival_banner", raw.arrival_banner)
	if type(raw.sound) == "boolean" then
		out.sound = raw.sound
	end
	if type(raw.all_windows) == "boolean" then
		out.all_windows = raw.all_windows
	end
	if type(raw.auto_dismiss) == "boolean" then
		out.auto_dismiss = raw.auto_dismiss
	end
	if type(raw.ask_marks) == "boolean" then
		out.ask_marks = raw.ask_marks
	end
	if type(raw.update_check) == "boolean" then
		out.update_check = raw.update_check
	end
	if type(raw.update_auto) == "boolean" then
		out.update_auto = raw.update_auto
	end
	if type(raw.keep_awake) == "boolean" then
		out.keep_awake = raw.keep_awake
	end
	if type(raw.remote_messages) == "boolean" then
		out.remote_messages = raw.remote_messages
	end
	if type(raw.bar_hide) == "boolean" then
		out.bar_hide = raw.bar_hide
	end
	if type(raw.phone_return) == "boolean" then
		out.phone_return = raw.phone_return
	end
	if type(raw.follow_focus) == "boolean" then
		out.follow_focus = raw.follow_focus
	end
	out.classify_model = Contracts.read_model(raw.classify_model)
	return out
end

-- `settings` with `name` flipped. Unknown names change nothing.
function simul.toggle(settings: Settings, name: string): Settings
	local out = table.clone(settings)
	if name == "sound" then
		out.sound = not settings.sound
	elseif name == "all_windows" then
		out.all_windows = not settings.all_windows
	elseif name == "auto_dismiss" then
		out.auto_dismiss = not settings.auto_dismiss
	elseif name == "ask_marks" then
		out.ask_marks = not settings.ask_marks
	elseif name == "update_check" then
		out.update_check = not settings.update_check
	elseif name == "update_auto" then
		out.update_auto = not settings.update_auto
	elseif name == "keep_awake" then
		out.keep_awake = not settings.keep_awake
	elseif name == "remote_messages" then
		out.remote_messages = not settings.remote_messages
	elseif name == "bar_hide" then
		out.bar_hide = not settings.bar_hide
	elseif name == "phone_return" then
		out.phone_return = not settings.phone_return
	elseif name == "follow_focus" then
		out.follow_focus = not settings.follow_focus
	end
	return out
end

local basename = Pane.basename
simul.program = Pane.program
simul.name = Pane.name

-- The nearest folder above `path`; nil at a root (`/`, `C:\`, `\\server\share`).
local function parent(path: string): string?
	local up = string.match(path, "^(.*)[/\\][^/\\]+[/\\]*$")
	if up == nil or up == "" or string.match(up, "^%a:$") or string.match(up, "^[/\\][/\\][^/\\]*$") then
		return nil
	end
	return up
end

-- The project of a working directory: the name of the nearest folder at or
-- above `cwd` that holds `.git`, else the name of `cwd` itself. `has_git(dir)`
-- answers whether `dir/.git` exists; nil means the directory cannot be checked
-- from here (a remote host), so the name of `cwd` is used. Empty for an
-- unknown directory. A linked worktree is its main repository's project:
-- `git_file(dir)` gives the text of `dir/.git` when it is a file (a linked
-- worktree's `gitdir: <repo>/.git/worktrees/<name>`), so an agent omp started
-- in `~/.omp/wt/wt-<stamp>` (`worktree.onStart: create`) stays on its repo's
-- card. The second result is then `cwd`'s place in the main checkout (the
-- same folder under the repo's own root): the project card's directory, so
-- its plus and its past sessions stay in the main checkout (0.64.0).
function simul.repo(cwd: string, has_git: ((dir: string) -> boolean)?, git_file: ((dir: string) -> string?)?): (string, string?)
	if cwd == "" then
		return "", nil
	end
	local dir: string? = if has_git then cwd else nil
	while dir ~= nil do
		if (has_git :: (string) -> boolean)(dir) then
			local text = if git_file ~= nil then git_file(dir) else nil
			local main = if text ~= nil then string.match(text, "^gitdir:%s*(.-)/%.git/worktrees/[^/\r\n]+%s*$") else nil
			if main ~= nil and main ~= "" then
				-- Git can write the link relative to the worktree.
				if string.sub(main, 1, 1) == "." then main = require("./spheres").norm(dir .. "/" .. main, "") or main end
				return basename(main), main .. string.sub(cwd, #(dir :: string) + 1)
			end
			return basename(dir), nil
		end
		dir = parent(dir)
	end
	return basename(cwd), nil
end

function simul.project(cwd: string, has_git: ((dir: string) -> boolean)?, git_file: ((dir: string) -> string?)?): string
	return (simul.repo(cwd, has_git, git_file))
end

simul.clip = Pane.clip

-- One short name for the widget and the closed-card mark.
function simul.short_title(title: string): string
	local _, tag, rest = simul.title_parts(title)
	return tag or simul.clip(rest, 14)
end

-- A markdown table's delimiter row: `| --- | :-: |`.
local function table_rule(line: string): boolean
	return string.find(line, "|", 1, true) ~= nil and string.find(line, "-", 1, true) ~= nil and string.match(line, "^[%s|:%-]+$") ~= nil
end

-- A table row's cells with words, joined by " · ".
local function table_cells(line: string): string
	-- One `|` off each end of the trimmed line.
	local inner = trim(line)
	if string.byte(inner, 1) == 124 then
		inner = string.sub(inner, 2)
	end
	if string.byte(inner, -1) == 124 then
		inner = string.sub(inner, 1, -2)
	end
	local cells: { string } = {}
	for _, cell in string.split(inner, "|") do
		local words = trim(cell)
		if words ~= "" then
			table.insert(cells, words)
		end
	end
	return table.concat(cells, " · ")
end

-- `text` without the markdown marks that read as noise on one line: headings,
-- quote and list markers, code fences, the inline marks Contracts.unmark
-- drops, and table pipes: a table is one line, its rows joined by "; " and
-- its cells by " · ", since a closed card runs its lines together. `prose`:
-- tables go whole (a closed card's preview tells what happened; the open card
-- shows the table).
function simul.plain(text: string, prose: boolean?): string
	local source = string.split(text, "\n")
	local lines: { string } = {}
	local i = 1
	while i <= #source do
		local line = source[i]
		local rule = source[i + 1]
		if rule ~= nil and table_rule(rule) and string.find(line, "|", 1, true) ~= nil then
			local rows = { table_cells(line) }
			i += 2
			while i <= #source and string.find(source[i], "|", 1, true) ~= nil do
				table.insert(rows, table_cells(source[i]))
				i += 1
			end
			if not prose then
				table.insert(lines, table.concat(rows, "; "))
			end
		else
			if string.match(line, "^%s*```") == nil and string.match(line, "^%s*~~~") == nil then
				line = string.gsub(line, "^%s*#+%s+", "")
				line = string.gsub(line, "^%s*>%s?", "")
				line = string.gsub(line, "^%s*[%-%*+]%s+", "")
				table.insert(lines, line)
			end
			i += 1
		end
	end
	return Contracts.unmark(table.concat(lines, "\n"))
end

-- When an agent's state began, for the roster's time and the queue's order.
-- `since` is when the windows first listed it in that state; with no `from`
-- that is only when Simul first saw it (after a Tern or plugin start),
-- not when the state began. For an idle, waiting or parked agent the
-- transcript knows better: `written` is when its newest turn was written, the
-- moment it stopped. A later `written` is a turn after `since` and changes
-- nothing.
function simul.state_began(since: number, from: string?, state: string, written: number?): number
	if from == nil and written ~= nil and written < since and (state == "idle" or state == "waiting_input" or state == "parked") then
		return written
	end
	return since
end

-- Whether a window's pane info (`cx.session:pane`) puts the pane in one of the
-- window's tabs: a parked pane has no tab.
function simul.in_tab(info: any): boolean
	return type(info) == "table" and info.tab ~= nil and info.parked ~= true
end

-- The omp panes in no tab, from a decoded `tern inspect --json`, by pane id: a
-- pane none of the sessions' tabs holds is parked (in a deck,
-- or left when its tab or session closed) and still runs. Only panes with an
-- omp session file count, so a parked shell or plugin block is left out.
-- `working`: Tern's flag for the pane (an unlisted parked agent's lane).
export type Parked = { title: string, cwd: string, file: string, working: boolean, quiet_ms: number }
function simul.parked_panes(info: any): { [number]: Parked }
	local out: { [number]: Parked } = {}
	if type(info) ~= "table" or type(info.panes) ~= "table" or type(info.sessions) ~= "table" then
		return out
	end
	local in_tab: { [number]: boolean } = {}
	for _, session in info.sessions do
		if type(session) == "table" and type(session.tabs) == "table" then
			for _, tab in session.tabs do
				if type(tab) == "table" and type(tab.blocks) == "table" then
					for _, block in tab.blocks do
						if type(block) == "table" and type(block.id) == "number" then
							in_tab[block.id] = true
						end
					end
				end
			end
		end
	end
	for _, pane in info.panes do
		if
			type(pane) == "table"
			and type(pane.pane) == "number"
			and not in_tab[pane.pane]
			and type(pane.omp_session_file) == "string"
			and pane.omp_session_file ~= ""
		then
			out[pane.pane] = {
				title = if type(pane.title) == "string" then pane.title else "",
				cwd = if type(pane.cwd) == "string" then pane.cwd else "",
				file = pane.omp_session_file,
				working = pane.working == true,
				quiet_ms = if pane.working ~= true and type(pane.quiet_ms) == "number" and pane.quiet_ms > 0 then pane.quiet_ms else 0,
			}
		end
	end
	return out
end

export type BackgroundPane = Pane.BackgroundPane
simul.background_panes = Pane.background_panes
simul.open_windows = Pane.open_windows

-- The window keys to look for a closed window's sessions under: the first
-- window's "" and the numbers from 2 to `high`, less the open ones. Tern
-- names a closed window's key nowhere (`tern ls --window K` lists the open
-- ones), so they are probed.
function simul.background_keys(open: { [string]: boolean }, high: number): { string }
	local out: { string } = {}
	if not open[""] then
		table.insert(out, "")
	end
	for key = 2, high do
		local name = tostring(key)
		if not open[name] then
			table.insert(out, name)
		end
	end
	return out
end

-- The context meter of an omp pane, read from its composer: the node with the
-- role `omp.composer.context` anywhere in the surface tree (`main`, `dock` or
-- `layer`, as `cx.session:surface` returns them). Nil when the tree holds none
-- or the node has no number, so a pane that does not report it shows nothing.
-- The node id moves between omp versions, so the role finds it.
function simul.context(tree: any): Context?
	if type(tree) ~= "table" then
		return nil
	end
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < 500 do
		local node = table.remove(stack) :: any
		visited += 1
		local props = node.p
		if type(props) == "table" and props.role == "omp.composer.context" then
			if type(props.value) == "number" and props.value == props.value then
				return {
					value = math.clamp(props.value, 0, 1),
					label = if type(props.label) == "string" and props.label ~= "" then props.label else nil,
					total = if type(props.total) == "string" and props.total ~= "" then props.total else nil,
					title = if type(props.title) == "string" and props.title ~= "" then props.title else nil,
				}
			end
		end
		if type(node.c) == "table" then
			for i = #node.c, 1, -1 do
				table.insert(stack, node.c[i])
			end
		end
	end
	return nil
end

-- How Simul reads a pane's dock (`cx.session:surface` options) for omp's
-- composer and queue. omp 19.4 draws its subagent tray before both, 15
-- nodes for each subagent the session started: a session with 42 had 631
-- tray nodes, and a 300-node read ended inside the tray (probed
-- 2026-12-02), so a send said the pane had no composer. 5000 is Tern's most;
-- the walks below look at as many.
simul.DOCK_NODES = 5000
simul.DOCK_READ = { as = "table", root = "dock", depth = 12, nodes = simul.DOCK_NODES } :: { [string]: any }
-- Why a send refuses a dock read that left nodes out (`simul.cut`): what is
-- missing may hold omp's composer or its newest queued message.
simul.CUT_READ = "its pane holds more than Simul can read"
-- omp 19.4's composer alone: its dock slot `dock/composer` holds the field
-- and the context meter (14 nodes, probed 2026-12-02), past any subagent
-- tray. Tern answers nil for an id the pane lacks, as it does for a pane
-- with no surface, so a nil answer proves nothing about the pane.
simul.COMPOSER_READ = { as = "table", root = "dock/composer", depth = 12, nodes = 300 } :: { [string]: any }

-- omp's composer field in a pane's surface tree: the `editor` node of the row
-- with the role `omp.composer.line` (omp 18.16, Tern 0.9.10: id
-- `j.line/input`, under `omp.editor`; the field itself has no role). `text` is
-- what is typed there; `ghost` omp's inline guess after the caret: with
-- `composer.predictions` and an empty field, the whole predicted next message
-- (with typed text, only the rest of it). `sf`: the surface's id, which each
-- event to the field names (omp 19.2 drops one without it; lib/ask.luau
-- `Ask.stamp`). Nil when the tree holds none.
export type Composer = { id: string, text: string, ghost: string?, sf: string? }

function simul.composer(tree: any): Composer?
	if type(tree) ~= "table" then
		return nil
	end
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < simul.DOCK_NODES do
		local node = table.remove(stack) :: any
		visited += 1
		local props = node.p
		if type(props) == "table" and props.role == "omp.composer.line" and type(node.c) == "table" then
			for _, child in node.c do
				local p = if type(child) == "table" then child.p else nil
				if child.k == "editor" and type(child.id) == "string" and type(p) == "table" then
					local surface = tree.surface
					local sf = if type(surface) == "table" and type(surface.id) == "string" and surface.id ~= "" then surface.id else nil
					return {
						id = child.id,
						text = if type(p.text) == "string" then p.text else "",
						ghost = if type(p.ghost) == "string" and p.ghost ~= "" then p.ghost else nil,
						sf = sf,
					}
				end
			end
		end
		if type(node.c) == "table" then
			for i = #node.c, 1, -1 do
				table.insert(stack, node.c[i])
			end
		end
	end
	return nil
end

-- What omp's submit does with `text`: a slash command or code runs, any other
-- text is a plain message (`simul.elsewhere`).
function simul.submit_use(text: string): "send" | "run"
	local C = require("./contracts")
	return if string.sub(C.composer_body(text, 1), 1, 1) == "/" or C.runs_code(text) ~= nil then "run" else "send"
end

-- Why `use` of omp's composer goes wrong now, or nil. While omp 19.8 shows a
-- subagent (`omp.composer.focus`), what you send, recall or edit goes to it.
-- A draft addressed to an agent (`omp.composer.to`) takes a submit there, and
-- the words Simul puts back would lose the address. A focused /btw note
-- (`omp.editor.btw`) or tangent (its mode row, the only one besides a note's
-- whose click is `interrupt`) takes a plain submit only: commands, code, the
-- follow-up key and recall still act on the main session. Esc leaves a
-- subagent, note or tangent and stops no turn, but stops the main turn over
-- an address. The model and thinking keys act on the subagent omp shows.
-- While omp takes dictation (the row is red while it records and has no
-- click while it transcribes) it drops every submit.
--
-- `use`: "send" a plain submit, "run" a submit of a command or code, "stop"
-- Esc, "keys" the model and thinking chords, nil what submits nothing (the
-- follow-up key, recall, edit). A tree with none of these, and no tree, gives
-- nil.
function simul.elsewhere(tree: any, use: ("send" | "run" | "stop" | "keys")?): string?
	if type(tree) ~= "table" then
		return nil
	end
	local aside = use == "send" or use == "stop"
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < simul.DOCK_NODES do
		local node = table.remove(stack) :: any
		visited += 1
		local props = node.p
		if type(props) == "table" then
			local role = props.role
			if role == "omp.composer.focus" then
				return "omp shows a subagent: go back to main in the pane first"
			elseif use == "keys" then
				-- Only the viewed session matters to them.
			elseif role == "omp.composer.to" and use ~= "stop" then
				return "omp's draft is addressed to an agent: clear the address in the pane first"
			elseif aside and role == "omp.editor.btw" then
				return "omp's field is on a side question: go back to the chat in the pane first"
			elseif aside and role == "omp.composer.mode" and type(props.actions) == "table" and props.actions.click == "interrupt" then
				return "omp's field is on a tangent: go back to Main in the pane first"
			elseif (use == "send" or use == "run") and role == "omp.composer.dictation" and (props.tone == "error" or props.actions == nil) then
				return "omp is taking dictation: finish it in the pane first"
			end
		end
		if type(node.c) == "table" then
			for i = #node.c, 1, -1 do
				table.insert(stack, node.c[i])
			end
		end
	end
	return nil
end

-- Whether a surface read left nodes out: Tern's `more` on the tree or on a
-- node of it. A composer missing from such a read may lie past its end.
function simul.cut(tree: any): boolean
	if type(tree) ~= "table" then
		return false
	end
	if type(tree.more) == "number" and tree.more > 0 then
		return true
	end
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < simul.DOCK_NODES do
		local node = table.remove(stack) :: any
		visited += 1
		if type(node.more) == "number" and node.more > 0 then
			return true
		end
		if type(node.c) == "table" then
			for _, child in node.c do
				table.insert(stack, child)
			end
		end
	end
	return false
end

-- The Close button of omp's BTW history sheet in a pane's surface tree, or
-- nil when no sheet is open. Under Tern, omp 18.19 shows a /btw answer in a
-- modal `overlay` with the role `omp.overlay.btwHistory` in the `layer`
-- region; its Close is a button with `actions.click = "close"` (id
-- `r.actions/close`). While the sheet is open, Tern holds a `cx.agents:ask`
-- until it closes and omp takes no follow-up key (⌃Q), though the composer's
-- submit still goes through (probed in a Tern 0.9.18 sandbox with a real
-- haiku omp 18.19, 2026-11-12). Close hides the sheet and leaves a running
-- answer running.
function simul.btw_close(tree: any): string?
	local layer = if type(tree) == "table" then tree.layer else nil
	if type(layer) ~= "table" or type(layer.c) ~= "table" then
		return nil
	end
	for _, overlay in layer.c do
		local props = if type(overlay) == "table" then overlay.p else nil
		if type(props) == "table" and props.role == "omp.overlay.btwHistory" then
			local stack: { any } = { overlay }
			local visited = 0
			while #stack > 0 and visited < 800 do
				local node = table.remove(stack) :: any
				visited += 1
				local p = node.p
				if type(p) == "table" and type(p.actions) == "table" and p.actions.click == "close" and type(node.id) == "string" then
					return node.id
				end
				if type(node.c) == "table" then
					for i = #node.c, 1, -1 do
						table.insert(stack, node.c[i])
					end
				end
			end
		end
	end
	return nil
end

-- omp's queue in a pane's surface tree (omp 18.16 `queued-messages.ts`): the
-- rows with the role `omp.queue.item`, oldest first, each with its text as
-- omp shows it (OmpWords.queue_text) and the id of its Edit (`omp.queue.edit`,
-- action `queue.edit`, which gives back the newest message whichever row it
-- is on), and whether it is a steer. Empty when the tree holds no queue.
export type Queued = { text: string, edit: string?, steer: boolean }

function simul.queue(tree: any): { Queued }
	local out: { Queued } = {}
	if type(tree) ~= "table" then
		return out
	end
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < simul.DOCK_NODES do
		local node = table.remove(stack) :: any
		visited += 1
		local props = node.p
		if type(props) == "table" and props.role == "omp.queue.item" and type(node.c) == "table" then
			-- The row's title is its group (OmpWords.QUEUE_STEERING).
			local item: Queued = { text = "", steer = props.title == OmpWords.QUEUE_STEERING }
			for _, child in node.c do
				local p = if type(child) == "table" then child.p else nil
				if type(p) == "table" then
					if child.k == "text" and type(p.text) == "string" then
						item.text = p.text
					elseif p.role == "omp.queue.edit" and type(child.id) == "string" then
						item.edit = child.id
					end
				end
			end
			table.insert(out, item)
		elseif type(node.c) == "table" then
			for i = #node.c, 1, -1 do
				table.insert(stack, node.c[i])
			end
		end
	end
	return out
end

-- The row omp's Edit gives back: its last steer, else its last follow-up
-- (omp 18.16 `popLastQueuedMessage`). Nil for an empty queue.
function simul.queue_next(queue: { Queued }): Queued?
	local steer: Queued? = nil
	for _, item in queue do
		if item.steer then
			steer = item
		end
	end
	return steer or queue[#queue]
end

-- omp's guess at the user's next message: the composer's ghost while its field
-- is empty and the agent is idle. omp keeps the old ghost for a moment after a
-- send, while the agent already works, so a working agent has none. `empty`
-- is the feed's word on the field (lib/feed.luau `Feed.composer`). The feed can
-- be up to 250 ms older than the screen snapshot that holds the ghost, and a
-- typed prefix of the prediction leaves only its rest as ghost; so both must
-- say empty: the feed's `empty` is not false (nil: an older extension) and the
-- same snapshot's field text is "". The ghost itself is display text.
function simul.prediction(composer: Composer?, state: string, empty: boolean?): string?
	if composer == nil or state ~= "idle" or empty == false or composer.text ~= "" then
		return nil
	end
	return composer.ghost
end

-- A context fraction as a whole percentage.
function simul.percent(value: number): number
	return math.floor(value * 100 + 0.5)
end

-- The export: `attention.json`, which the SketchyBar item and the Hammerspoon
-- hotkey read. Schema 3: `{ schema, live, at, window, queue, active }`; `window`
-- names the window that wrote the file (the host half's stale mark has none);
-- `queue` is every
-- needs-you card (`simul.cards`: a crew once), in the order of `simul.attention` (its first entry
-- is the head the hotkey jumps to), and empty when none does; each entry says
-- whether the user has seen it (`seen`, which an older file lacks: unseen);
-- `active` is the pane of the queued agent in front of the user, nil when the
-- focused pane is not in the queue; `live` is false, with neither, once no Tern
-- window exports any more.
simul.EXPORT_SCHEMA = 3

export type Entry = {
	pane: number,
	project: string,
	-- The session title (the pane title), when the agent has one of its own:
	-- nil when its name only repeats the project or the program. The bar shows
	-- it instead of the project when two agents of one project need the user.
	title: string?,
	-- The cache state when written: "warm", "expiring", "cold" or "unknown".
	state: string,
	-- Epoch seconds when the cache dies, and its lifetime; nil when unknown.
	deadline: number?,
	ttl: number?,
	-- Epoch seconds when the agent began to wait (or finished its turn).
	since: number,
	-- The user has seen it since it began to wait or finished its turn
	-- (`simul.seen`): the bar dims its marker.
	seen: boolean,
	spheres: { string }?,
}

export type Attention = { schema: number, live: boolean, at: number, window: string?, queue: { Entry }?, active: number?, focus: Contracts.Focus?, elsewhere: number? }

-- The pane of `focused` when it is in `queue`, else nil: the agent the bar
-- outlines.
function simul.active(queue: { Entry }, focused: number?): number?
	for _, entry in queue do
		if entry.pane == focused then
			return focused
		end
	end
	return nil
end

-- The queue at `now` as the file carries it: one entry per needs-you card
-- (`simul.cards`, a crew at its most urgent member). The project falls back
-- to the agent's name when its directory is unknown.
function simul.queue_entries(agents: { Agent }, now: number, spheres: { [number]: { string } }?): { Entry }
	local out: { Entry } = {}
	for _, agent in simul.cards(simul.attention(agents, now), agents) do
		local state = cache.state(agent.cache, now)
		local project = if agent.project ~= "" then agent.project else agent.name
		table.insert(out, {
			pane = agent.pane,
			project = project,
			title = if agent.name ~= project and agent.name ~= agent.program then agent.name else nil,
			state = state.state,
			deadline = if state.deadline ~= nil then math.floor(state.deadline + 0.5) else nil,
			ttl = if state.ttl ~= nil then math.floor(state.ttl + 0.5) else nil,
			since = agent.since,
			seen = simul.seen(agent),
			spheres = if spheres ~= nil then spheres[agent.pane] or {} else nil,
		})
	end
	return out
end

local function entry_key(entry: Entry): string
	return string.format(
		"%d|%s|%s|%s|%s|%s|%d|%s",
		entry.pane,
		entry.project,
		entry.title or "",
		entry.state,
		if entry.deadline ~= nil then string.format("%d", entry.deadline) else "",
		if entry.ttl ~= nil then string.format("%d", entry.ttl) else "",
		entry.since,
		if entry.seen then "seen" else ""
	)
end

-- What identifies an export for the bar: the file is written again only when
-- this changes, never as time passes (the bar computes colors from the
-- deadlines).
function simul.queue_key(queue: { Entry }, active: number?, focus: Contracts.Focus?, elsewhere: number?): string
	local parts = table.create(#queue)
	for i, entry in queue do
		parts[i] = entry_key(entry)
		if entry.spheres ~= nil and entry.spheres[1] ~= nil then parts[i] ..= "|sphere:" .. entry.spheres[1] end
	end
	local text = if #queue == 0 then "-" else table.concat(parts, ";")
	if focus ~= nil then text ..= "|focus:" .. Contracts.focus_key(focus) end
	if focus ~= nil and elsewhere ~= nil then text ..= "|elsewhere:" .. tostring(elsewhere) end
	return if active ~= nil then string.format("%s@%d", text, active) else text
end

-- What a decoded `attention.json` says about the queue and the active agent,
-- as `simul.queue_key` spells it, or nil when the file is stale, of another
-- schema or not a file at all. A window compares it with what it meant to write.
function simul.file_key(raw: any): string?
	if type(raw) ~= "table" or raw.schema ~= simul.EXPORT_SCHEMA or raw.live ~= true then
		return nil
	end
	local active = if type(raw.active) == "number" then raw.active else nil
	local focus = if raw.focus ~= nil then Contracts.read_focus(raw.focus) else nil
	local elsewhere = if focus ~= nil and type(raw.elsewhere) == "number" then raw.elsewhere else nil
	local queue = raw.queue
	if type(queue) ~= "table" then
		return simul.queue_key({}, active, focus, elsewhere)
	end
	local out: { Entry } = {}
	for _, entry in queue do
		if type(entry) ~= "table" or type(entry.pane) ~= "number" or type(entry.project) ~= "string" or type(entry.state) ~= "string" or type(entry.since) ~= "number" then
			return nil
		end
		local sphere = if type(entry.spheres) == "table" then entry.spheres[1] else nil
		table.insert(out, {
			pane = entry.pane,
			project = entry.project,
			title = if type(entry.title) == "string" then entry.title else nil,
			state = entry.state,
			deadline = if type(entry.deadline) == "number" then entry.deadline else nil,
			ttl = if type(entry.ttl) == "number" then entry.ttl else nil,
			since = entry.since,
			seen = entry.seen == true,
			spheres = if type(sphere) == "string" then { sphere } else nil,
		})
	end
	return simul.queue_key(out, active, focus, elsewhere)
end

-- The file's content: stale (`live` false, no queue, no active agent) when
-- `live` is false.
function simul.attention_file(queue: { Entry }, live: boolean, now: number, active: number?, focus: Contracts.Focus?, elsewhere: number?, window: string?): Attention
	return {
		schema = simul.EXPORT_SCHEMA,
		live = live,
		at = now,
		window = if live then window else nil,
		queue = if live then queue else nil,
		active = if live then active else nil,
		focus = if live then focus else nil,
		elsewhere = if live and focus ~= nil then elsewhere else nil,
	}
end

-- The exact wire shape, shared with the injected poll tests. The host's
-- stale writer still needs only attention_file; this adds explicit JSON nulls.
function simul.attention_json(file: Attention, json: any): any
	local out: { [string]: any } = {
		schema = file.schema, live = file.live, at = file.at, window = file.window,
		bar_click = if file.window ~= nil then 1 else nil,
		queue = json.null, active = if file.active ~= nil then file.active else json.null,
	}
	if file.queue ~= nil then
		local items = json.array()
		for _, entry in file.queue do
			local row = {
				pane = entry.pane, project = entry.project,
				title = if entry.title ~= nil then entry.title else json.null,
				state = entry.state,
				deadline = if entry.deadline ~= nil then entry.deadline else json.null,
				ttl = if entry.ttl ~= nil then entry.ttl else json.null,
				since = entry.since, seen = entry.seen,
			}
			local sphere = if entry.spheres ~= nil then entry.spheres[1] else nil
			row.spheres = json.array(if sphere ~= nil then { sphere } else {})
			table.insert(items, row)
		end
		out.queue = items
	end
	if file.live and file.focus ~= nil then
		out.elsewhere = file.elsewhere
		out.focus = {
			mode = if file.focus.mode ~= nil then file.focus.mode else json.null,
			view = if file.focus.view ~= nil then json.array(table.clone(file.focus.view)) else json.null,
		}
	end
	return out
end

-- What the bar item drew (connectors/sketchybar/plugins/simul.sh): besides the pill it
-- writes `bar-markers` beside attention.json, one line `<at> <window> <pane>
-- <pane> ...` (the file's time, the window that wrote it or `-`, and the panes
-- in marker order, the head first). The marker commands jump by that line, not
-- by a queue they work out at the key press: a cache that turned cold since
-- the last draw would reorder it. The bar keeps the file in step with what it
-- shows (written when SketchyBar took a draw, removed when it took the hide),
-- so the line is valid as long as the file exists, whatever its age. No file
-- means no bar draws markers.
simul.BAR_MARKERS_FILE = "bar-markers"

-- The agent behind bar marker `n` (1 is the head, against the notch) in the
-- text of `bar-markers`: its pane, and the name of the window that exported it
-- (nil when the file does not say). The second result says why there is none:
-- "absent" when there is no text (no bar), "unreadable" when it is not a
-- marker line or the marker's pane is not a number, "none" when fewer than `n`
-- markers are drawn.
function simul.drawn_marker(text: string?, n: number): ({ pane: number, window: string? }?, string?)
	if type(text) ~= "string" then
		return nil, "absent"
	end
	local at, window, rest = string.match(text, "^(%d+) (%S+)([^\n]*)")
	if at == nil then
		return nil, "unreadable"
	end
	local panes: { string } = {}
	for pane in string.gmatch(rest, "%S+") do
		table.insert(panes, pane)
	end
	local token = panes[n]
	if token == nil then
		return nil, "none"
	end
	local pane = tonumber(token)
	-- The bar draws an entry with no pane too, but there is nowhere to go.
	if pane == nil then
		return nil, "unreadable"
	end
	return { pane = pane, window = if window == "-" then nil else window }, nil
end

-- The export lease: only the window that holds it writes `attention.json`, and
-- it renews the lease while it lives. A window that stops (closed, or hung) lets
-- the lease go stale, so another window takes over, and the host half marks the
-- file stale when none does. `dir` is where the holder writes, so the host
-- marks the same file. `n` is how many agents need the user in the holder's
-- own view (`simul.lease_step`).
export type Lease = { owner: string, at: number, dir: string, n: number?, rev: number?, merged_at: number?, merged_until: number? }

-- A lease renews this often, and is stale this long after its last renewal,
-- in seconds. Each renewal rewrites the plugin's whole kv.json, and a window
-- whose timer hook pauses (5 s, then 10 s, ...) must not lose the lease to a
-- window with fewer agents (the bar then shows the wrong queue): 3 s and 9 s
-- made 20 rewrites a minute and lost it on a 10 s pause.
simul.LEASE_RENEW = 10
simul.LEASE_STALE = 30

-- The lease from what `tern.kv` holds: a complete entry, else nothing.
function simul.lease(raw: any): Lease?
	if type(raw) == "table" and type(raw.owner) == "string" and type(raw.at) == "number" and type(raw.dir) == "string" then
		return {
			owner = raw.owner, at = raw.at, dir = raw.dir,
			n = if type(raw.n) == "number" then raw.n else nil,
			rev = if type(raw.rev) == "number" then raw.rev else nil,
			merged_at = if type(raw.merged_at) == "number" then raw.merged_at else nil,
			merged_until = if type(raw.merged_until) == "number" then raw.merged_until else nil,
		}
	end
	return nil
end

-- Whether nobody holds the lease any more at `now`.
function simul.lease_stale(lease: Lease?, now: number): boolean
	return lease == nil or now - lease.at > simul.LEASE_STALE
end

-- A merged view needs its own successful-publish beat: export renewal alone
-- must not make an old merged file look fresh. The export keeps its longer
-- takeover grace, while readers fall back after two holder heartbeats.
-- `merged_until` is the earliest source-window expiry, so sharing cannot
-- extend an already old source's normal list-staleness limit.
function simul.lease_merged_fresh(lease: Lease?, now: number): boolean
	return lease ~= nil and lease.rev ~= nil and lease.merged_at ~= nil
		and now >= lease.at and now - lease.at <= 2 * simul.LEASE_RENEW
		and now >= lease.merged_at and now - lease.merged_at <= 2 * simul.LEASE_RENEW
		and lease.merged_until ~= nil and now < lease.merged_until
end

-- What `owner` does with the lease at `now`, with `queued` agents that need the
-- user in its own view and `listed` agents in its own sessions: "keep" (it
-- holds it and it is fresh), "renew" (it holds it and it is due, or its count
-- changed), "take" (nobody holds it, or another window holds it with fewer
-- agents in its queue) or "yield" (another window holds it with as many or
-- more). A window lists only the agents of its own sessions: an empty second
-- window that held the lease wrote an empty queue, and the bar stayed blank
-- while agents needed the user. So a window that has no agent (listed or parked) never takes
-- the lease, not even a stale one: the window with the agents takes it back
-- when it polls again. A holder that loses its agents keeps the lease and
-- writes the empty queue. A lease without a count, written by an older
-- version, counts as empty.
function simul.lease_step(held: Lease?, owner: string, now: number, queued: number, listed: number): string
	if simul.lease_stale(held, now) then
		return if listed > 0 then "take" else "yield"
	end
	local lease = held :: Lease
	local count = lease.n or 0
	if lease.owner ~= owner then
		return if queued > count then "take" else "yield"
	end
	return if count ~= queued or now - lease.at >= simul.LEASE_RENEW then "renew" else "keep"
end

-- Poll drivers

-- A window polls from several drivers of different hook kinds, because Tern
-- pauses a hook kind (5 s, doubling up to 5 min) after one call runs over
-- 50 ms, and a stall of the whole app is enough. A stall can only pause a hook
-- that runs while it lasts, and a poll runs for milliseconds where a beat runs
-- for microseconds. So the drivers relay: only one polls, and the others beat.
-- The first driver always polls. A later one takes over once Tern has paused
-- the hook of every driver before it (its `budget` event): the pause is a
-- fact, so nothing needs to wait. A driver before it that stopped with no
-- pause holds its turn until it has been silent for `takeover` ms, while the
-- later one beat with no gap all that time. That wait outlasts the stall that
-- stopped it, and a window that sleeps (all its drivers silent together)
-- breaks the streak. A driver that comes back takes its turn again.
-- (User, 2026-12-15: a card kept its context size from before a snapcompact,
-- because the timer hook was paused for 5 minutes and the sleep loop waited
-- out the 2-minute wait before it polled.)

-- A driver's run of beats: when it began and the last one, in ms.
export type Beat = { first: number, last: number }

simul.TAKEOVER_MS = 120000

-- Tern's hook kind of each driver, as its `budget` events name it: the
-- timer's `tern.timer`, the sleep loop's `tern.sleep(…):next` and the watch
-- loop's process callback.
simul.DRIVER_HOOKS = { "timer", "await", "process" }

-- The beat at `now` after `beat`: a gap of more than `gap` ms starts a new run.
function simul.beat(beat: Beat?, now: number, gap: number): Beat
	if beat == nil or now - beat.last > gap then
		return { first = now, last = now }
	end
	return { first = beat.first, last = now }
end

-- Whether driver `rank` (1 is the first) may poll at `now`, from each driver's
-- last run of beats and the hooks Tern has paused (`paused`: when each one
-- resumes, by hook name, on the clock of `now`).
function simul.may_poll(beats: { [number]: Beat }, rank: number, now: number, takeover: number, paused: { [string]: number }?): boolean
	if rank == 1 then
		return true
	end
	-- Whether a driver before it stopped with no pause from Tern.
	local stalled = false
	for i = 1, rank - 1 do
		local resumes = if paused ~= nil then paused[simul.DRIVER_HOOKS[i]] else nil
		if resumes == nil or resumes <= now then
			local before = beats[i]
			if before ~= nil and now - before.last < takeover then
				return false
			end
			stalled = true
		end
	end
	if not stalled then
		return true
	end
	local own = beats[rank]
	return own ~= nil and now - own.first >= takeover
end

-- omp versions and restarts

simul.build_name = Pane.build_name

-- The version `omp --version` prints (`omp/18.12.6`), else nil.
function simul.version_line(text: any): string?
	if type(text) ~= "string" then
		return nil
	end
	return string.match(text, "omp/(%d+%.%d+%.%d+[%w%.%-]*)")
end

-- -1, 0 or 1 as version `a` is older than, the same as or newer than `b`. The
-- three numbers decide; with the same numbers a pre-release (`18.13.0-rc.1`)
-- is older than the release.
function simul.version_compare(a: string, b: string): number
	local a1, a2, a3, arest = string.match(a, "^(%d+)%.(%d+)%.(%d+)(.*)$")
	local b1, b2, b3, brest = string.match(b, "^(%d+)%.(%d+)%.(%d+)(.*)$")
	if a1 == nil or b1 == nil then
		return if a == b then 0 elseif a < b then -1 else 1
	end
	local na = { tonumber(a1) :: number, tonumber(a2) :: number, tonumber(a3) :: number }
	local nb = { tonumber(b1) :: number, tonumber(b2) :: number, tonumber(b3) :: number }
	for i = 1, 3 do
		if na[i] ~= nb[i] then
			return if na[i] < nb[i] then -1 else 1
		end
	end
	if arest == brest then
		return 0
	elseif arest == "" then
		return 1
	elseif brest == "" then
		return -1
	end
	return if (arest :: string) < (brest :: string) then -1 else 1
end

simul.launch = Pane.launch

-- `versions` as `tern.kv` holds it: the complete entries only, keyed by pane.
function simul.versions(raw: any): Versions
	local out: Versions = { panes = {} }
	if type(raw) ~= "table" then
		return out
	end
	out.latest = if type(raw.latest) == "string" then raw.latest else nil
	out.bin = if type(raw.bin) == "string" then raw.bin else nil
	if type(raw.panes) == "table" then
		for key, entry in raw.panes do
			local pane = tonumber(key)
			if pane ~= nil and type(entry) == "table" and type(entry.pid) == "number" and type(entry.argv) == "table" then
				local argv: { string } = {}
				local whole = true
				for _, arg in entry.argv do
					if type(arg) ~= "string" then
						whole = false
						break
					end
					table.insert(argv, arg)
				end
				if whole and #argv > 0 then
					out.panes[pane] = {
						pid = entry.pid,
						version = if type(entry.version) == "string" then entry.version else nil,
						via = if type(entry.via) == "string" then entry.via else nil,
						argv = argv,
						cwd = if type(entry.cwd) == "string" then entry.cwd else "",
						shell = if type(entry.shell) == "number" then entry.shell else nil,
						shell_cwd = if type(entry.shell_cwd) == "string" then entry.shell_cwd else nil,
						file = if type(entry.file) == "string" and entry.file ~= "" then entry.file else nil,
					}
				end
			end
		end
	end
	return out
end

simul.restart_argv = Pane.restart_argv
simul.shell_quote = Pane.shell_quote

-- Whether `word` holds a control character (a byte under space, or DEL). Typed
-- into a pane, such a character is a key (Enter, Ctrl-C) that ends or changes
-- the line whatever the quoting, so a line with one is never typed.
function simul.has_control(word: string): boolean
	return string.find(word, "[\0-\31\127]") ~= nil
end

-- Why a session file cannot be resumed by a typed `omp --resume <file>`, or nil
-- when it can: a control character in its name is a key (Enter, Ctrl-C) when
-- typed. Checked before anything is stopped or closed for the resume.
function simul.resume_blocker(file: string): string?
	if simul.has_control(file) then
		return "its session file name has a control character, which cannot be typed into a shell"
	end
	return nil
end

-- The command line that starts `launch` again on the newest omp and resumes
-- its session, typed at the prompt of the shell it ran in. A bare program name
-- (`omp`) is typed as it was, so the shell finds omp the way it did at launch;
-- a path (an old build started by its path) is replaced by `bin`, the newest
-- omp. When omp moved to another directory than its shell's (`/move`), the
-- line changes to it first. Nil without a shell or a session file.
function simul.restart_line(launch: Launch, bin: string?): string?
	if launch.shell == nil or launch.file == nil then
		return nil
	end
	local program = launch.argv[1]
	if string.find(program, "/", 1, true) or string.find(program, "\\", 1, true) then
		program = bin or "omp"
	end
	local command = simul.restart_command(launch, program)
	if command == nil then return nil end
	local words = table.create(#command)
	for i, word in command do words[i] = simul.shell_quote(word) end
	local line = table.concat(words, " ")
	if launch.cwd ~= "" and launch.shell_cwd ~= nil and launch.cwd ~= launch.shell_cwd then
		line = "cd -- " .. simul.shell_quote(launch.cwd) .. " && " .. line
	end
	if simul.has_control(line) then
		return nil
	end
	return line
end

simul.restart_command = Pane.restart_command

-- Whether an agent runs an older omp than the newest installed.
function simul.outdated(agent: Agent): boolean
	local launch = agent.launch
	return launch ~= nil and launch.version ~= nil and agent.latest ~= nil
		and simul.version_compare(launch.version :: string, agent.latest :: string) < 0
end

-- Why an agent cannot be restarted now, or nil when it can: only an idle omp
-- with a session file to resume is restarted, in its shell or, when omp is the
-- pane's own program, in a new pane in its place. A working agent would lose
-- its turn, and a waiting one its question. An agent Tern no longer draws
-- (`undrawn`) restarts working or waiting too: nothing else brings it back, and
-- the restart sheet says what stops with it.
function simul.restart_blocker(agent: Agent): string?
	local launch = agent.launch
	local undrawn = agent.undrawn == true
	if agent.sleep == "asleep" then
		return "Tern hibernated it, so no omp runs in it"
	elseif launch == nil then
		return "not a local omp"
	elseif agent.state == "working" and not undrawn then
		return "working"
	elseif agent.state == "waiting_input" and not undrawn then
		return "waiting for input"
	elseif agent.state == "parked" then
		return "it is parked: bring it back to a tab first"
	elseif agent.state ~= "idle" and agent.state ~= "working" and agent.state ~= "waiting_input" then
		return agent.state
	elseif launch.file == nil then
		return "Tern names no session file for it"
	elseif launch.shell ~= nil and simul.restart_line(launch, nil) == nil then
		-- Under a shell the line is typed; a control character in it is a key.
		return "its folder or session file name has a control character, which cannot be typed into a shell"
	end
	return nil
end

-- A feed update can restart idle agents on any omp version.
function simul.restart_refusal(agent: Agent, reason: "feed"?): string?
	local blocker = simul.restart_blocker(agent)
	if blocker == nil then
		if reason == "feed" and agent.state ~= "idle" then
			return "it is busy"
		elseif reason ~= "feed" and agent.undrawn ~= true and not simul.outdated(agent) then
			return "it runs the newest omp"
		end
	end
	return blocker
end

-- The agents that run an older omp (`outdated`), and those of them that can be
-- restarted now, in roster order: idle ones only, also when Tern no longer
-- draws one (a working or waiting one restarts from its own card). Third, the
-- idle ones left out because background jobs or subagents run in them: the
-- palette's restart asks nothing, so only the review may stop those.
function simul.restart_plan(agents: { Agent }): ({ Agent }, { Agent }, { Agent })
	local outdated: { Agent } = {}
	local ready: { Agent } = {}
	local held: { Agent } = {}
	for _, agent in agents do
		if simul.outdated(agent) then
			table.insert(outdated, agent)
			if agent.state == "idle" and simul.restart_blocker(agent) == nil then
				table.insert(if agent.stops ~= nil then held else ready, agent)
			end
		end
	end
	return outdated, ready, held
end

-- The restart row's hint when none of the `outdated` agents can restart now:
-- the reason, when it is not only that they work or wait for input.
function simul.restart_wait_hint(outdated: { Agent }): string
	local other: string? = nil
	for _, agent in outdated do
		local blocker = simul.restart_blocker(agent)
		if blocker ~= nil and blocker ~= "working" and blocker ~= "waiting for input" then
			other = blocker
			break
		end
	end
	if other == nil then
		return "None is idle. Agents that work or wait for input are not restarted."
	elseif #outdated == 1 then
		return "It cannot restart now: " .. other .. "."
	end
	return "None can restart now. Restart older omp in Simul says why for each."
end

-- Why a restart's `sh` failed, as one reason for the toast: a timeout may have
-- come after omp was stopped, so it says to look at the pane; exit 9 (omp
-- stopped, no new pane) gives the recovery words, whatever the Tern CLI wrote
-- before them and however long; else the script's stderr, else its exit code.
function simul.restart_reason(status: number, timed_out: boolean, stderr: string, limit_s: number): string
	if timed_out then
		return string.format("it took longer than %d s; omp may be stopped, look at its pane", limit_s)
	end
	if status == 9 then
		return "omp stopped but did not start in a new pane; resume it from its project's past sessions"
	end
	local reason = simul.clip(stderr, 120)
	if reason == "" then
		return string.format("exit %d", status)
	end
	return reason
end

-- What a failed bring-here says. The script prints `closed` on stdout once the
-- agent's pane in the closed window has closed; a failure after that left the
-- agent stopped, not running there. Returns whether the pane closed, the toast's
-- title and its detail. `label` names the window, `limit_s` is the script's time.
function simul.bring_failure(status: number, timed_out: boolean, stdout: string, stderr: string, label: string, limit_s: number): (boolean, string, string)
	local closed = string.find("\n" .. stdout, "\nclosed\n", 1, true) ~= nil
	local reason = simul.clip(stderr, 120)
	if closed then
		if timed_out then
			reason = string.format("it took longer than %d s", limit_s)
		elseif reason == "" then
			reason = string.format("exit %d", status)
		end
		return true, "Simul closed it in " .. label .. " but omp has not exited", reason .. ". Resume it from its project's past sessions."
	end
	if timed_out then
		reason = string.format("closing its pane took longer than %d s", limit_s)
	elseif reason == "" then
		reason = string.format("exit %d", status)
	end
	return false, "Simul could not bring it here", reason
end

-- What a failed bring-here says when its script timed out before it printed
-- `closed`: `status` and `timed_out` are those of a look for the pane. A pane
-- the look cannot find is closed (the CLI closed it and then hung); one it finds
-- is still open; any other answer (the CLI timed out, could not connect, failed)
-- cannot tell. Only the CLI's own missing-pane answer, "no block is called
-- `<pane>`" on stderr, proves the pane is gone.
function simul.bring_after_timeout(status: number, timed_out: boolean, stderr: string, label: string, limit_s: number): (boolean, string, string)
	if status == 0 and not timed_out then
		return simul.bring_failure(-1, true, "", "", label, limit_s)
	elseif not timed_out and string.find(stderr, "no block is called", 1, true) ~= nil then
		return simul.bring_failure(-1, true, "closed\n", "", label, limit_s)
	end
	return false, "Simul could not tell whether it closed it in " .. label, "Its pane may be closed. Resume it from its project's past sessions if it is gone."
end

-- After a roster restart the card itself is the cue. A palette restart can
-- ask for a success toast when the roster is not visible.
function simul.restart_notice(done: { string }, failed: { { name: string, reason: string } }, latest: string?, success_toast: boolean): (string?, string?)
	local target = if latest ~= nil then "omp " .. latest else "the newest omp"
	local text: string
	if #failed == 0 then
		if not success_toast then return nil, nil end
		-- c11-ok: palette restart with no roster in view.
		return if #done == 1 then string.format("%s restarted on %s", done[1], target)
			else string.format("%d agents restarted on %s", #done, target), nil -- c11-ok: same palette path.
	elseif #done == 0 then
		text = if #failed == 1 then string.format("Could not restart %s", failed[1].name) else string.format("Could not restart %d agents", #failed)
	else
		text = string.format("%d of %d agents restarted on %s", #done, #done + #failed, target) -- c11-ok: partial success.
	end
	local parts: { string } = {}
	for _, item in failed do
		table.insert(parts, item.name .. ": " .. item.reason)
	end
	return text, table.concat(parts, "; ")
end

return simul
