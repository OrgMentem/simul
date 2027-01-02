--!strict
-- Window-side list builder. Turns one poll's agents and facts into the
-- schema-2 `List` and the window `Summary` (lib/contracts.luau). Pure apart
-- from its own per-pane memo, so tests/wmodel.test.luau covers it with plain
-- `luau`; window.luau publishes the result.
--
-- It runs inside the window's 50 ms poll. Everything that costs string work
-- (the title split, the plain last message, the cut progress, tool and dialog)
-- is memoized per pane on the exact inputs, so an agent that did not change
-- costs table reads only.

local C = require("./contracts")
local Commands = require("./commands")
local cache = require("./cache")
local simul = require("./simul")
local Links = require("./links")
local OmpWords = require("./omp_words")
local Feed = require("./feed")
local Cold = require("./cold")
local Idle = require("./idle")
local require = require("./once")(function(path: string): any return (require(path)) end)

local WModel = {}

export type Input = {
	window: string, -- Contracts.window_name(cx:window_key())
	gen: string, -- the window half's OWNER token
	now: number,
	-- This window's agents after `simul.place`, in roster order. Each carries
	-- its cache facts, launch, latest and parked flag.
	agents: { simul.Agent },
	queue: { simul.Agent }, -- simul.attention(agents, now)
	turns: C.Turns?, -- kv turns_v2 (host facts)
	latest: string?, -- the newest omp
	others: { C.Other },
	-- The projects of this window's Tern sessions (lib/places.luau); the list
	-- keeps those that no agent's project names.
	places: { C.Place }?,
	-- The ask dialogs open in the panes of agents that wait for input, as the
	-- poll read them (lib/ask.luau `Ask.dialog`), by pane: a card answers them.
	-- A pane without one shows the transcript's dialog, if any.
	dialogs: { [number]: C.Dialog }?,
	-- The agents in the sessions of closed windows (the host half's look),
	-- in their roster order; the list carries at most LIMIT.background.
	background: { C.Background }?,
	spheres: { [number]: { string } }?,
	sphere_locals: { [number]: boolean }?,
	focus: C.Focus?,
	focus_spheres_file: string?,
	focus_home: string?,
	folder_spheres: { [string]: { string } }?,
	-- Whether the folder of an agent's pane is gone (Agent.cwd_gone).
	gone: ((pane: number, cwd: string) -> boolean)?,
	-- The name of the Tern session its tab is in, when that is not its project's.
	other_session: ((agent: simul.Agent) -> string?)?,
	-- Whether a local omp runs without Simul's extension, and whether this
	-- omp profile lacks it (lib/bare_omp.luau).
	bare: ((agent: simul.Agent, facts: C.TurnFacts?, now: number) -> boolean)?,
	no_extension: ((agent: simul.Agent) -> boolean?)?,
	-- A safe point of the window's poll (`lib/slice.luau`), called after
	-- each agent: a build of many agents does not run past Tern's 50 ms of
	-- Lua in one call (the user's Mac, 2026-12-15: 30 agents, 30 ms of Lua
	-- before the first safe point, more with the display off). True stops
	-- the build: its facts went old while it waited.
	pause: (() -> boolean)?,
	-- Told of an agent whose text Tern stopped a build in, which is left out
	-- for `seconds` (see `held`).
	on_held: ((agent: simul.Agent, seconds: number) -> ())?,
}

local LIMIT = C.LIMIT
-- A classified reason and a turn's text belong to the idle spell the turn began:
-- the turn was written at most this many seconds before the spell began.
local TURN_SLACK = 60

-- What one pane's strings come to, valid while its inputs stay the same.
type Derived = {
	name: string,
	project: string,
	message: string?, -- its start (`head`): a stream adds text at the end only
	source: string?, -- what `text`, `preview` and `markdown` come from
	program: string?,
	since: number, -- the spell `text` was chosen for (see of_spell)
	facts: C.TurnFacts?,
	stamp: number, -- the build that last used it
	title: string,
	project_cut: string,
	text: string?,
	preview: string?, -- `text` without its tables, when that differs and keeps words
	markdown: string?, -- C.Agent.markdown
	need: string?,
	progress: C.Progress?,
	tool: C.Tool?,
	step: C.Step?,
	dialog: C.Dialog?,
	interrupted: number?, -- the end of this spell's turn, when omp aborted it
	failed: number?, -- the end of this spell's turn, when it failed
	failure: string?, -- why it failed (C.Agent.failure)
}

-- C.Agent.role_overrides in the change key, roles sorted.
local function overrides_key(overrides: { [string]: string }?): string
	if overrides == nil then
		return ""
	elseif next(overrides) == nil then
		return "{}"
	end
	local parts: { string } = {}
	for role, selector in overrides do
		table.insert(parts, role .. "=" .. selector)
	end
	table.sort(parts)
	return table.concat(parts, ",")
end

local memo: { [number]: Derived } = {}
local builds = 0

-- The bytes of a message that `derive` marks up. A card shows LIMIT.text
-- characters of it, but Tern's last message of a working omp is the whole
-- streamed reply, thinking included: at 117,000 characters the pattern work
-- took 34 to 99 ms of Lua per agent on each poll, past the 50 ms of a window
-- call, and Tern paused the hooks that serve the cards.
local SOURCE_BYTES = 8192

-- The start of `text`, at most SOURCE_BYTES long, never cut inside a character.
local function head(text: string): string
	if #text <= SOURCE_BYTES then
		return text
	end
	return string.sub(text, 1, (utf8.offset(text, 0, SOURCE_BYTES + 1) or 1) - 1)
end

-- Tern stops a window call past its budget in the middle of whatever it does,
-- and pauses the hook that made it. The next poll met the same agent and was
-- stopped again, so one agent's text kept every card from working. `deriving`
-- names the pane whose strings are worked on now; `derive` never waits, so a
-- build that finds it set follows one that ended there, stopped or failed.
-- That agent then shows its title only for a while.
local deriving: number? = nil

type Held = {
	until_at: number,
	since: number, -- the agent's spell: a new state has new text, tried at once
	stopped_at: number,
}
local held: { [number]: Held } = {}

-- The first hold is short, as the agent may only have been the last of a slow
-- call. A stop soon after an earlier one holds for longer than the 10 minutes
-- in which Tern doubles a hook's pause.
local HOLD_S = 60
local HOLD_AGAIN_S = 15 * 60

-- Holds the agent the last build ended in, if any.
local function hold_stopped(input: Input)
	local pane = deriving
	deriving = nil
	if pane == nil then
		return
	end
	for _, agent in input.agents do
		if agent.pane == pane then
			local last = held[pane]
			local again = last ~= nil and input.now - last.stopped_at < 2 * HOLD_AGAIN_S
			local seconds = if again then HOLD_AGAIN_S else HOLD_S
			held[pane] = { until_at = input.now + seconds, since = agent.since, stopped_at = input.now }
			if input.on_held ~= nil then
				input.on_held(agent, seconds)
			end
			return
		end
	end
end

local function is_held(agent: simul.Agent, now: number): boolean
	local hold = held[agent.pane]
	return hold ~= nil and now < hold.until_at and hold.since == agent.since
end

-- `text` with no link where a cut left its last word open: Tern would link the
-- part that is left. A link keeps its words, an address its site's name.
local function close_cut(text: string): string
	local at = string.match(text, "^.*%s()") or 1
	local link = string.match(text, "^.*()%]%(", at)
	if link ~= nil and string.find(text, ")", link, true) == nil then
		local words = string.sub(text, 1, link - 1)
		local lead, label = string.match(words, "^(.*)%[(.*)$")
		text = (if lead ~= nil then lead .. label else words) .. "…"
		at = string.match(text, "^.*%s()") or 1
	end
	-- The word's first address: a later one is a part of it.
	local colon, slash = string.find(text, "://", at, true)
	if colon ~= nil and slash ~= nil and string.find(text, ")", slash, true) == nil then
		local from = math.max(at, colon - 32) -- the longest scheme looked for
		local scheme = string.find(string.sub(text, from, colon - 1), "%a[%w+%.%-]*$")
		local lead = string.sub(text, 1, if scheme ~= nil then from + scheme - 2 else colon - 1)
		local site = string.match(text, "^[%w%.%-]+", slash + 1)
		-- With no site (`file:///a`), the path stays.
		return lead .. (if site ~= nil then string.gsub(site, "^www%.", "") .. "…" else string.sub(text, slash + 1))
	end
	return text
end

-- C.Agent.markdown of `source`, whose plain text is `plain`: a start that holds
-- all of `plain`. Links, tables and marks take room that no reader sees, so a
-- cut at one length could leave out words `plain` has. It ends after a line,
-- else a word, else a character, and stays the same while a stream adds text.
local function start_of(source: string, plain: string): string
	for _, bytes in { LIMIT.text, 2 * LIMIT.text, 4 * LIMIT.text, 8 * LIMIT.text } do
		local most = 2 * bytes
		local eol = string.find(source, "\n", bytes, true)
		local space = string.find(source, "%s", bytes)
		local start: string
		if eol ~= nil and eol <= most then
			start = string.sub(source, 1, eol - 1) .. "\n\n…"
		elseif space ~= nil and space <= most then
			start = string.sub(source, 1, space - 1) .. " …"
		elseif #source > most then
			start = close_cut(string.sub(source, 1, (utf8.offset(source, 0, most + 1) or 1) - 1) .. "…")
		else
			break
		end
		if simul.clip(simul.plain(start), LIMIT.text) == plain then
			local last = if eol ~= nil and eol <= most then eol else space
			return if last ~= nil and last <= most and string.find(source, "%S", last) == nil then source else start
		end
	end
	-- Cut before it came here (the host's text), or by `head`.
	local cut = string.sub(source, -3) == "…" or #source > SOURCE_BYTES - 4
	return if cut then close_cut(source) else source
end

local function clip_opt(text: string?, max: number): string?
	if text == nil then
		return nil
	end
	return simul.clip(text, max)
end

local function cut_progress(progress: C.Progress): C.Progress
	return {
		phase = clip_opt(progress.phase, LIMIT.step),
		phase_i = progress.phase_i,
		phase_n = progress.phase_n,
		done = progress.done,
		total = progress.total,
		current = clip_opt(progress.current, LIMIT.step),
		unavailable = progress.unavailable,
	}
end

local function cut_dialog(dialog: C.Dialog): C.Dialog
	local options: { string } = {}
	for i, option in dialog.options do
		if i > LIMIT.options then
			break
		end
		options[i] = simul.clip(option, LIMIT.option)
	end
	return { question = simul.clip(dialog.question, LIMIT.question), options = options, more = dialog.more }
end

-- Tern can return to idle before the host has read the new reply. For
-- a short spell both replies can fall in the same os.time second. Wait
-- for an idle reading after it, unless the answer itself proves newer.
-- Compaction may also look like work without changing the answer.
local function awaiting_answer(agent: simul.Agent, facts: C.TurnFacts): boolean
	local after = agent.guess_after
	-- The host may already have published this spell's answer before
	-- Tern delivers its finish. A later finish still needs its own read.
	if after ~= nil and after == agent.since and agent.from == "working" and agent.from_at ~= nil
		and facts.turn_at ~= nil and facts.turn_at >= agent.from_at + 1 then return false end
	if agent.state == "idle" and not agent.restarted and agent.from_at ~= nil
		and (agent.from == "working" or agent.from == "waiting_input")
		and (facts.turn_at == nil or facts.turn_at < agent.from_at + 1) then
		after = math.max(after or 0, agent.since)
	end
	if after == nil then return false end
	local feed = facts.feed
	if feed == nil then return facts.at <= after end
	-- The host half already puts a remote feed's updated_at on this clock.
	return feed.state ~= "idle" or type(feed.updated_at) ~= "number" or feed.updated_at < after + 1
end

-- Whether `facts` belong to the agent's idle spell: their turn was written at
-- most TURN_SLACK seconds before the spell began. The feed can still hold
-- the previous turn's reply after a new prompt, even within that slack.
local function of_spell(agent: simul.Agent, facts: C.TurnFacts?): boolean
	local written = if facts ~= nil then facts.turn_at else nil
	return facts ~= nil and type(written) == "number" and written >= agent.since - TURN_SLACK
		and (facts.turn_started == nil or written >= facts.turn_started)
end

-- `message` is the start of the agent's last message, `prev` what the pane's
-- strings came to before.
local function derive(agent: simul.Agent, facts: C.TurnFacts?, message: string?, prev: Derived?): Derived
	-- The card shows the session title as omp names it, icon and tag included.
	local title = agent.name
	local text: string? = nil
	local preview: string? = nil
	local markdown: string? = nil
	-- The turn's own text from the transcript comes first: Tern's last message
	-- can be a notice omp wrote when it resumed the session, which is never
	-- the agent's text (OmpWords.RESUME_NOTICE).
	local source = message
	-- The plain find first: the pattern tries each byte of a long text.
	if source ~= nil and string.find(source, OmpWords.RESUME_NOTICE, 1, true) ~= nil
		and string.match(source, "^%s*(.-)%s*$") == OmpWords.RESUME_NOTICE then
		source = nil
	elseif source ~= nil and agent.program == "omp" then
		source = C.without_omp_turn_usage(source)
	end
	if facts ~= nil and facts.cleared ~= nil then
		source = facts.cleared
	elseif facts ~= nil and type(facts.text) == "string" and of_spell(agent, facts) then
		source = facts.text
	end
	-- omp 19.5 moves its branch inside the session file (a rewind, its Undo,
	-- /tree), and Tern's last message is the newest text of that file, which
	-- can belong to the branch omp left (2026-12-11 sandbox, omp 19.5.0: after
	-- a rewind of the first prompt the card showed the abandoned reply). After
	-- such a move (the feed's `tree`) the feed's text, which follows the
	-- branch, is the only one: the facts' text, or the feed's own last reply
	-- when the host trimmed that text from the facts; none only while the
	-- branch holds no reply.
	local feed = if facts ~= nil then facts.feed else nil
	if type(feed) == "table" and feed.tree ~= nil then
		local last = if type(feed.turn) == "table" then feed.turn.last else nil
		local reply = if type(last) == "table" and type(last.text) == "string" then last.text else nil
		source = if facts ~= nil and type(facts.text) == "string" then facts.text else reply
	end
	source = if source ~= nil then head(source) else nil
	if prev ~= nil and prev.source == source then
		-- The host's facts change on most polls of a working agent, its text
		-- does not.
		text, preview, markdown = prev.text, prev.preview, prev.markdown
	elseif source ~= nil and source ~= "" then
		local plain = simul.clip(simul.plain(source), LIMIT.text)
		if plain ~= "" then
			text = plain
			local prose = simul.clip(simul.plain(source, true), LIMIT.text)
			if prose ~= plain and string.find(prose, "%S") ~= nil then
				preview = prose
			end
			local start = start_of(source, plain)
			markdown = if start ~= plain then start else nil
		end
	end
	local need: string? = nil
	local progress: C.Progress? = nil
	local tool: C.Tool? = nil
	local step: C.Step? = nil
	local dialog: C.Dialog? = nil
	if facts ~= nil then
		-- The classifier copies the quote as written: its markdown marks go, as
		-- they do for the last message.
		local sentence = if facts.reason ~= nil then facts.reason.need else nil
		if type(sentence) == "string" then
			local plain = simul.clip(simul.plain(sentence), LIMIT.need)
			need = if plain ~= "" then plain else nil
		end
		if facts.progress ~= nil then
			progress = cut_progress(facts.progress)
		end
		if facts.tool ~= nil then
			local cut: C.Tool = { name = simul.clip(facts.tool.name, LIMIT.tool), target = clip_opt(facts.tool.target, LIMIT.tool), more = facts.tool.more }
			tool = cut
		end
		if facts.step ~= nil then
			local s = facts.step
			local waits: C.Waits? = nil
			if s.waits ~= nil then
				local w: C.Waits = { subagents = {}, jobs = {}, reply = s.waits.reply,
					more_agents = s.waits.more_agents, more_jobs = s.waits.more_jobs, agents_plus = s.waits.agents_plus, jobs_plus = s.waits.jobs_plus }
				for _, sub in s.waits.subagents do
					table.insert(w.subagents, { name = simul.clip(sub.name, LIMIT.tool), state = sub.state, doing = clip_opt(sub.doing, LIMIT.step) })
				end
				for _, job in s.waits.jobs do
					table.insert(w.jobs, { name = clip_opt(job.name, LIMIT.tool), status = job.status, caption = clip_opt(job.caption, LIMIT.step) })
				end
				waits = w
			end
			step = { lead = clip_opt(s.lead, LIMIT.step), since = s.since, fails = s.fails, files = s.files, tests = s.tests, waits = waits }
		end
		if facts.dialog ~= nil then
			dialog = cut_dialog(facts.dialog)
		end
	end
	-- A turn you interrupted, or one that failed, often ends with no text:
	-- the open card says why. A prompt after it starts a new turn, which the
	-- old stop never labels. Like the turn's text and reason, the mark can
	-- belong to the turn before until the host reads a newer one (of_spell's
	-- TURN_SLACK).
	local interrupted: number? = nil
	local failed: number? = nil
	local failure: string? = nil
	local written = if facts ~= nil then facts.turn_at else nil
	if facts ~= nil and of_spell(agent, facts) then
		if facts.stop == "aborted" then
			interrupted = written
		elseif facts.stop == "error" then
			failed = written
			failure = clip_opt(facts.error, LIMIT.failure)
		end
	end
	return {
		name = agent.name,
		project = agent.project,
		message = message,
		source = source,
		program = agent.program,
		since = agent.since,
		facts = facts,
		stamp = builds,
		title = simul.clip(head(title), LIMIT.title),
		project_cut = simul.clip(head(agent.project), LIMIT.project),
		text = text,
		preview = preview,
		markdown = markdown,
		need = need,
		progress = progress,
		tool = tool,
		step = step,
		dialog = dialog,
		interrupted = interrupted,
		failed = failed,
		failure = failure,
	}
end

-- A held agent's strings: its title and project, and no text.
local function bare(agent: simul.Agent, facts: C.TurnFacts?): Derived
	return {
		name = agent.name,
		project = agent.project,
		since = agent.since,
		facts = facts,
		stamp = builds,
		title = simul.clip(head(agent.name), LIMIT.title),
		project_cut = simul.clip(head(agent.project), LIMIT.project),
	}
end

local function lane_of(agent: simul.Agent): C.Lane
	if agent.placed_lane ~= nil then return agent.placed_lane end
	if simul.needs_you(agent) then
		return "needs"
	elseif simul.activity(agent) == "working" then
		return "working"
	end
	return "idle"
end

-- The contract's state; a state newer than this build knows counts as idle.
local function state_of(state: string): C.State
	if state == "working" then
		return "working"
	elseif state == "waiting_input" then
		return "waiting_input"
	elseif state == "exited" then
		return "exited"
	elseif state == "parked" then
		return "parked"
	end
	return "idle"
end

-- The to-dos still open in the last progress, when any.
local function open_todos(facts: C.TurnFacts?): number?
	if facts == nil or facts.progress == nil then
		return nil
	end
	local open = facts.progress.total - facts.progress.done
	return if open > 0 then open else nil
end

-- Why a needs-you agent needs the user. The first that applies: Tern no longer
-- draws it (only a restart brings it back), a restart cut its work off, it waits for input (a dialog when
-- the pane or the transcript shows an open question), its turn failed, it
-- handed work to a partner that never took it, the classified reason of this
-- idle spell's turn, else a plain finished turn. A turn written long before the
-- spell began is an older turn's, and its reason does not apply.
local function reason_of(agent: simul.Agent, facts: C.TurnFacts?, need: string?, live: C.Dialog?, unlinked: boolean?): C.Reason
	if agent.undrawn == true then
		return { kind = "undrawn", source = "signal", open_todos = open_todos(facts) }
	end
	if agent.cut_off ~= nil then
		return { kind = "cut_off", source = "signal", open_todos = open_todos(facts) }
	end
	if agent.state == "waiting_input" then
		local asked = live ~= nil or (facts ~= nil and facts.dialog ~= nil)
		return { kind = if asked then "dialog" else "waiting", source = "signal" }
	end
	local open = open_todos(facts)
	-- A working agent in needs you waits for you to act outside the chat
	-- (simul.mid_turn): its turn has not finished, so no finished turn's
	-- reason applies.
	local request = agent.midturn
	if simul.mid_turn(agent) and request ~= nil then
		return {
			kind = "midturn",
			source = request.source,
			need = request.need,
			open_todos = open,
			requests = request.requests,
			at = request.at,
		}
	end
	-- `result` is missing when no window got the turn's `agent_finished`: its
	-- stop says the same (the guard of `derive`'s "Failed" block).
	if agent.result == "failed" or (facts ~= nil and facts.stop == "error" and of_spell(agent, facts)) then
		return { kind = "failed", source = "signal", open_todos = open }
	elseif agent.link_reason and not unlinked then
		return agent.link_reason
	end
	if facts ~= nil then
		local classified = facts.reason
		if classified ~= nil and of_spell(agent, facts) then
			return {
				kind = classified.kind,
				source = classified.source,
				need = need,
				confidence = classified.confidence,
				open_todos = open,
				requests = classified.requests,
				earlier = classified.earlier,
			}
		end
	end
	return { kind = "finished", source = "signal", open_todos = open }
end

-- Marks each agent that needs the user with the reason kind its card shows
-- (`agent.reason_kind`) and the kind the queue weighs it as (`queue_kind`: a
-- classified request to do or wait counts as an offer), so `simul.attention`
-- can order the agents whose cache does not decide. Runs on every poll, after
-- `simul.place`.
function WModel.mark_reasons(agents: { simul.Agent }, turns: C.Turns?, dialogs: { [number]: C.Dialog }?)
	local panes = if turns ~= nil then turns.panes else nil
	for _, agent in agents do
		if simul.needs_you(agent) then
			local facts = if panes ~= nil then panes[tostring(agent.pane)] else nil
			local reason = reason_of(agent, facts, nil, if dialogs ~= nil then dialogs[agent.pane] else nil)
			agent.reason_kind = reason.kind
			agent.queue_kind = simul.queue_kind(reason)
		else
			agent.reason_kind, agent.queue_kind = nil, nil
		end
	end
end

-- The agents the experimental `auto_dismiss` setting takes out of the queue
-- (0.70.0; user, 2026-11-07: "default stay, experimental dismiss setting";
-- "evidence will decide"): each one that needs you only for a finished turn
-- the classifier read as a report (`done`: it found no request in the agent's
-- text; 0.71.0). The classified turn must be the one that ended this spell: its
-- message (`turn_at`, to the millisecond) was written at least a whole second
-- after the working spell before it was recorded (`from_at`, the whole second
-- of the poll that first saw it working). The turn before it was written
-- before that working spell began, so it never passes; this turn ended after
-- a poll saw it working, so it passes unless it ended within that second. A
-- card may show the reason of a turn written up to TURN_SLACK before the
-- spell, but it acts on none: after a short new turn, the facts may still hold
-- the turn before it until the host reads again. Not a wait for input, a
-- restart's idle, an agent Tern no longer draws, a spell whose working start
-- no window saw, the phrase rules or any other kind. Empty when the setting
-- is off.
-- Evidence (verb study, 2026-11-08, 400 of the user's turns): GLM 5.3 (the
-- default) found no request in 85, 74 and 73 turns over three runs; in 1 of
-- these 232 turns one of two other models marked a request as required, and
-- in none did both or the panel majority. One in 232 cannot rule out a rate
-- up to about 1 in 40. GLM 5.3 Flash's no-request turns held such a request in
-- 3 of 4 runs, and the feed's reply ends alone (no text between tool calls)
-- left 2 blocking turns in 86, so the classifier reads the transcript first.
function WModel.auto_dismissals(agents: { simul.Agent }, turns: C.Turns?, enabled: boolean): { simul.Agent }
	local out: { simul.Agent } = {}
	if not enabled then
		return out
	end
	local panes = if turns ~= nil then turns.panes else nil
	for _, agent in agents do
		local began = agent.from_at
		if
			simul.needs_you(agent)
			and agent.state == "idle"
			and agent.from == "working"
			and began ~= nil
			and agent.restarted ~= true
			and agent.woke ~= true
			and agent.undrawn ~= true
			and simul.finished(agent)
		then
			local facts = if panes ~= nil then panes[tostring(agent.pane)] else nil
			local written = if facts ~= nil then facts.turn_at else nil
			local reason = reason_of(agent, facts, nil, nil)
			if
				written ~= nil
				and written >= began + 1
				and reason.kind == "done"
				and reason.source == "classifier"
			then
				table.insert(out, agent)
			end
		end
	end
	return out
end

local function cache_of(agent: simul.Agent, now: number): C.Cache
	local state = cache.state(agent.cache, now)
	local tone: C.Tone = "unknown"
	if state.state == "warm" then
		tone = "warm"
	elseif state.state == "expiring" then
		tone = "expiring"
	elseif state.state == "cold" then
		tone = "cold"
	end
	local left: number? = state.left
	if left ~= nil then
		left = if tone == "cold" then 0 else math.max(0, left)
	end
	return { tone = tone, left_s = left, deadline = state.deadline, ttl = state.ttl, undo_until = state.undo_until }
end


-- The background rows a list carries, those that need you first, then those
-- that work: titles and projects cut as an agent's are, at most
-- LIMIT.background of them. The second result counts the rest by lane.
local function background_rows(rows: { C.Background }?): ({ C.Background }, { needs: number, working: number, idle: number }?)
	local out: { C.Background } = {}
	local sorted = table.move(rows or {}, 1, #(rows or {}), 1, {})
	table.sort(sorted, function(a: C.Background, b: C.Background): boolean
		if (a.needs == true) ~= (b.needs == true) then
			return a.needs == true
		end
		if a.working ~= b.working then
			return a.working
		end
		if a.window ~= b.window then
			return a.window < b.window
		end
		return a.pane < b.pane
	end)
	local more: { needs: number, working: number, idle: number }? = nil
	for _, row in sorted do
		if #out >= LIMIT.background then
			local rest = more or { needs = 0, working = 0, idle = 0 }
			local lane = if row.needs then "needs" elseif row.working then "working" else "idle"
			rest[lane] += 1
			more = rest
			continue
		end
		table.insert(out, {
			pane = row.pane,
			window = row.window,
			title = simul.clip(row.title, LIMIT.title),
			project = simul.clip(row.project, LIMIT.project),
			cwd = row.cwd,
			file = row.file,
			working = row.working,
			needs = row.needs == true,
			since = row.since,
			stale = row.stale,
		})
	end
	return out, more
end

-- The list (rev is set by the publisher in window.luau).
function WModel.build(input: Input): C.List?
	local now = input.now
	builds += 1
	local pause = input.pause
	local panes = if input.turns ~= nil then input.turns.panes else nil

	local queue_index: { [number]: number } = {}
	for i, agent in input.queue do
		queue_index[agent.pane] = i
	end

	hold_stopped(input)
	local memos: { [number]: Derived } = {}
	for _, agent in input.agents do
		local facts = if panes ~= nil then panes[tostring(agent.pane)] else nil
		if is_held(agent, now) then
			memo[agent.pane] = nil
			memos[agent.pane] = bare(agent, facts)
		else
			local message = if agent.last_message ~= nil then head(agent.last_message) else nil
			local d = memo[agent.pane]
			if d == nil or d.name ~= agent.name or d.project ~= agent.project or d.message ~= message
				or d.program ~= agent.program or d.since ~= agent.since or d.facts ~= facts then
				deriving = agent.pane
				d = derive(agent, facts, message, d)
				deriving = nil
				memo[agent.pane] = d
			end
			d.stamp = builds
			memos[agent.pane] = d
		end
		if pause ~= nil and pause() then
			return nil
		end
	end
	-- A newer build stops the one that waits (`pause`), so this one is the
	-- newest here.
	for pane, d in memo do
		if d.stamp ~= builds then
			memo[pane] = nil
		end
	end
	for pane in held do
		if memos[pane] == nil then
			held[pane] = nil
		end
	end

	local counts = { needs = 0, working = 0, idle = 0 }
	local context_warm, context_hot = 0, 0
	local outdated, restartable = 0, 0
	local no_feed, fed, all_missing = false, false, true
	local oldest_idle: number? = nil
	local named: { [string]: boolean } = {}
	local projects = 0
	local agents: { C.Agent } = {}
	local idle_settings: Idle.Settings? = nil
	for _, agent in input.agents do
		local d = memos[agent.pane]
		local facts = d.facts
		local lane = lane_of(agent)
		local tally: { [string]: number } = counts
		tally[lane] += 1
		local seen = simul.seen(agent)
		local row: C.Agent = {
			pane = agent.pane,
			lane = lane,
			state = state_of(agent.state),
			since = agent.since,
			wait_since = agent.wait_since,
			title = d.title,
			project = d.project_cut,
			cwd = agent.cwd,
			home = agent.home,
			session = agent.session,
			program = agent.program,
			model = agent.model,
			text = d.text,
			preview = d.preview,
			markdown = d.markdown,
			cache = cache_of(agent, now),
			-- A handoff in progress is the card's step: the last turn's to-dos
			-- and call are behind it.
			progress = if agent.handing_off then nil else d.progress,
			tool = if agent.handing_off then nil else d.tool,
			step = if agent.handing_off then { lead = "Handing off the context" } else d.step,
			turn_started = agent.turn_started,
			hands = agent.hands,
			prompt_from = agent.prompt_from,
			prompt_env = agent.prompt_env,
			start_irc = agent.start_irc,
			steers = agent.steers,
			-- The merge of several windows' lists places again (Links.prepare).
			task = agent.task,
			re_question = agent.re_question,
			turn_id = agent.turn_id,
			from_read = agent.from_read,
			omp_session = agent.omp_session,
			listed_at = now,
			exact_session = if agent.omp_session_file ~= nil then require("./move_panes").session_id(agent.omp_session_file) else nil,
			forked_from = agent.forked_from,
			guessed = agent.guessed,
			lineage = agent.lineage,
			reports_to = agent.reports_to,
			cancelled = agent.cancelled,
			prompt_sender = agent.prompt_sender,
			user_prompt_at = agent.user_prompt_at,
			cwd_gone = if input.gone ~= nil and agent.state ~= "exited" and input.gone(agent.pane, agent.cwd) then true else nil,
			other_session = if input.other_session ~= nil and agent.remote == nil and agent.state ~= "parked" then input.other_session(agent) else nil,
			reported = agent.reported,
			reported_to = agent.reported_to,
			queue = queue_index[agent.pane],
			seen = seen,
			dismissed = agent.dismissed == true,
			dismissed_at = if agent.dismissed == true then agent.dismissed_at else nil,
			dismissed_alert = if agent.dismissed == true then agent.dismissed_alert else nil,
			waits = if agent.state == "waiting_input" then agent.waits else nil,
			waits_at = if agent.state == "waiting_input" and agent.waits ~= nil then agent.waits_at else nil, -- not in the row's key: each heartbeat moves it
			auto_dismissed = if agent.dismissed == true and agent.auto_dismissed == true then true else nil,
			snoozed = if agent.dismissed == true and agent.snoozed == true then true else nil,
			snooze_alert = if agent.dismissed == true and agent.snoozed == true then agent.snooze_alert else nil,
			snoozed_at = if agent.dismissed == true and agent.snoozed == true then agent.snoozed_at else nil,
			snooze_group = if agent.dismissed == true and agent.snoozed == true then agent.snooze_group else nil,
			snooze_panes = if agent.dismissed == true and agent.snoozed == true then agent.snooze_panes else nil,
			woke_group = agent.woke_group,
			alert = agent.alert,
			-- Sent as it is from the field, so a longer one is left out, never cut.
			prediction = if agent.prediction ~= nil and (utf8.len(agent.prediction) or math.huge) <= LIMIT.prediction then agent.prediction else nil,
			guesses = if agent.prediction ~= nil and (utf8.len(agent.prediction) or math.huge) <= LIMIT.prediction then agent.guesses else nil,
			rewound = if agent.rewound ~= nil and (utf8.len(agent.rewound) or math.huge) <= LIMIT.rewound then agent.rewound else nil,
			rewound_in = agent.rewound_in,
			rewound_card = if agent.rewound_card == true then true else nil,
			rewound_undo = if agent.rewound_undo == true then true else nil,
			resend_undo = if agent.resend_undo == true then true else nil,
			undrawn = if agent.undrawn == true then true else nil,
			remote = agent.remote,
			sleep = agent.sleep,
			cut_off = agent.cut_off,
			interrupted = d.interrupted,
			failed = d.failed,
			failure = d.failure,
			handing_off = agent.handing_off,
			parked = if agent.parked == true or agent.state == "parked" then true else nil,
			parked_state = agent.parked_state :: C.State?,
			unlisted = agent.unlisted,
		}
		if input.spheres ~= nil then
			row.spheres = input.spheres[agent.pane] or {}
			if input.sphere_locals == nil or input.sphere_locals[agent.pane] == true then row.sphere_local = true end
		end
		-- The final message's whole length, from the feed (quick actions' `long`).
		local feed_last = if facts ~= nil and type(facts.feed) == "table" and type(facts.feed.turn) == "table" then facts.feed.turn.last else nil
		if type(feed_last) == "table" and type(feed_last.final_chars) == "number" and feed_last.final_chars >= 0 then
			row.turn_chars = math.floor(feed_last.final_chars)
		end
		local feed = if facts ~= nil then facts.feed else nil
		row.guess_blocked = agent.guess_blocked
		if agent.program ~= nil and agent.program ~= "omp" then
			row.guess_turn = ""
			row.prediction, row.guesses = nil, nil
		elseif facts ~= nil and not facts.guessed and facts.omp_session ~= nil then
			-- The previous answer stays in turn.last while a new prompt runs.
			if (row.exact_session ~= nil and row.exact_session ~= facts.omp_session)
				or (facts.turn_started ~= nil and (facts.turn_at == nil or facts.turn_started > facts.turn_at))
				or (facts.turn == nil and (facts.cleared ~= nil or (feed ~= nil and feed.tree ~= nil))) then
				row.guess_turn = ""
				row.prediction, row.guesses = nil, nil
			elseif awaiting_answer(agent, facts) then
				-- The window drops the cached composer on a finish. Its
				-- freshly read ghost can stand alone, but a matching first
				-- choice does not prove the feed's other guesses are current.
				row.guesses = nil
			else
				row.guess_turn = facts.turn
			end
		end
		local settings: Idle.Settings? = nil
		if Feed.fresh(feed, now) then
			fed = fed or agent.remote == nil
			row.sphere_policy = feed.sphere_policy
			row.compaction = feed.compaction
			row.restore = feed.restore
			row.session_file = if type(feed.session_file) == "string" then feed.session_file else nil
			local usage = feed.usage or feed.cache
			if type(usage) == "table" and type(usage.provider) == "string" and type(usage.model) == "string" then
				row.model_key = usage.provider .. "/" .. usage.model
			end
			row.current_model = if type(feed.model) == "string" then feed.model else nil
			row.model_images = if type(feed.images) == "boolean" then feed.images else nil
			row.spotlight = if type(feed.spotlight) == "boolean" then feed.spotlight else nil
			row.model_role = if type(feed.model_role) == "string" then feed.model_role else nil
			row.cycle_role = feed.cycle_role
			row.role_overrides = feed.role_overrides
			row.effort = if type(feed.effort) == "string" then feed.effort else nil
			row.effort_configured = if type(feed.effort_configured) == "string" then feed.effort_configured else nil
			row.omp_keys = feed.keys
			row.picks = if feed.pane == agent.pane then feed.picks else nil
			row.bound_at = if feed.pane == agent.pane then feed.bound_at else nil
			row.model_key = row.current_model or row.model_key
			if type(feed.context) == "table" and type(feed.context.tokens) == "number" then row.context_tokens = feed.context.tokens end
			-- The window in tokens (lib/cold.luau prices by it), not the label.
			if type(feed.context) == "table" and type(feed.context.window) == "number" then row.context_window = feed.context.window end
			row.context_thresholds = if type(feed.context) == "table" then C.read_context_thresholds(feed.context.thresholds) else nil
			-- When omp will compact it while idle, if before its cache goes
			-- cold, and with what: by the settings this omp holds and its plan
			-- for this model (FEED.md `idle_compaction`). Settings take the
			-- first feed that carries omp's idle order.
			local cached = row.cache
			settings = Idle.read(feed.idle_compaction)
			local plan = if settings ~= nil then settings.plan else nil
			row.compact_server = if plan ~= nil then plan.server else nil
			-- What omp runs before this agent's next send once its cache is
			-- cold: its own plan's cold step, at or above its threshold
			-- (lib/compact_sheet.luau); none for a model whose cache never
			-- expires. Only an unknown step falls back to the window's
			-- settings and meter: a known "none" stays none.
			row.cold_plan = if settings == nil then nil
				elseif not settings.enabled or settings.threshold <= 0
					or (row.context_tokens ~= nil and row.context_tokens < settings.threshold)
					or (plan ~= nil and (plan.persistent or #plan.cold == 0)) then {}
				elseif plan == nil or row.context_tokens == nil then nil
				else plan.cold
			if agent.remote == nil and (idle_settings == nil or (idle_settings.order == nil and settings ~= nil and settings.order ~= nil)) then
				idle_settings = settings
			end
			if cached ~= nil and cached.deadline ~= nil then
				cached.compacts_at = Idle.at(settings, agent.cache, {
					program = agent.program, state = simul.activity(agent), since = agent.since, tokens = row.context_tokens, model_key = row.model_key,
				})
				local plan = if settings ~= nil then settings.plan else nil
				cached.compacts_with = if cached.compacts_at ~= nil and plan ~= nil then plan.timer[1] else nil
			end
		elseif agent.sleep == "asleep" and facts ~= nil and type(facts.last) == "table" then
			-- Tern stopped its omp: the menu and the compaction sheet show what
			-- the session last ran on, which it resumes with.
			local last = facts.last
			row.current_model, row.model_role, row.cycle_role, row.role_overrides = last.model, last.model_role, last.cycle_role, last.role_overrides
			row.effort, row.effort_configured, row.omp_keys = last.effort, last.effort_configured, last.keys
			row.model_images, row.spotlight = last.images, last.spotlight
			-- A pick wakes it first, and then reads the live feed.
			row.picks = if last.picks == agent.pane then true else nil
			row.context_tokens, row.context_window = last.tokens, last.window
			row.context_thresholds = C.read_context_thresholds(last.thresholds)
			-- The meter too, when this window read none before it slept
			-- (after a reload): a value it holds replaces this below.
			if last.tokens ~= nil and last.window ~= nil and last.window > 0 then
				row.context = math.clamp(last.tokens / last.window, 0, 1)
				row.context_total = Feed.compact(last.window)
			end
			row.compaction, row.compact_server = last.compaction, last.compact_server
			row.model_key = last.model or row.model_key
		end
		if agent.remote ~= nil then
			-- A path on another host opens nothing here.
			row.session_file = nil
		elseif row.parked then
			-- Guard pane actions with Tern's path, but copy the live feed's path when available.
			row.parked_file = agent.omp_session_file
			row.session_file = row.session_file or row.parked_file
		end
		-- The menu's copies need no feed: a hibernated omp has none.
		if agent.remote == nil and row.session_file == nil then row.tern_file = agent.omp_session_file end
		-- The context from before any compaction stays cached until its own
		-- deadline (cache.State `undo_until`), but Simul restores it only behind
		-- omp's idle summary (Cold.summary): only then does the line run on
		-- dashed, its mark where the summary was written. After any other
		-- compaction (a /compact, a threshold one) the card is cold (user,
		-- 2026-11-17: a manual compaction 37 min before cold showed dashes past
		-- the 6 min mark).
		local kept = row.cache
		if kept ~= nil and kept.undo_until ~= nil then
			local summary = Cold.summary(row.compaction)
			local until_at, ttl = kept.undo_until :: number, kept.ttl
			if summary ~= nil and ttl ~= nil and summary.at < until_at and summary.at >= until_at - ttl then
				kept.compacted_at = summary.at
				-- A draft can postpone the write long past the idle timer.
				-- Recover the original timer only with the settings in force at
				-- dismissal and the context from before the summary.
				local mark = agent.snoozed_at or agent.dismissed_at
				local prior = agent.cache
				if mark ~= nil and prior ~= nil and settings ~= nil and (settings.changed_at == nil or settings.changed_at <= mark) then
					local due = Idle.at(settings, { last = prior.last, ttl = ttl, source = prior.source }, {
						program = agent.program, state = simul.activity(agent), since = agent.since, tokens = summary.before, model_key = row.model_key,
					})
					if due ~= nil and due <= summary.at then kept.compacts_at = due end
				end
			else
				kept.undo_until = nil
			end
		end
		-- The dialog the pane shows now beats the transcript's: the card answers it.
		local live = if agent.state == "waiting_input" and input.dialogs ~= nil then input.dialogs[agent.pane] else nil
		if lane == "needs" then
			row.reason = reason_of(agent, facts, d.need, live)
		end
		-- How the turn itself ended: what a message left open is not that.
		row.turn_reason = (if row.reason ~= nil and row.reason ~= agent.link_reason then row.reason else reason_of(agent, facts, nil, nil, true)).kind
		if lane ~= "needs" and row.turn_reason == "awaits" and facts ~= nil then row.reason = facts.reason end
		if agent.state == "waiting_input" then
			row.dialog = live or d.dialog
			-- A prompt without a readable dialog can still have a question in
			-- omp's feed. Never put the previous turn's preview ahead of it.
			if row.dialog == nil and Feed.fresh(feed, now) and feed.state == "waiting-for-input" then
				local wait = feed.wait
				local label = if type(wait) == "table" then wait.label else nil
				-- HTML asks carry their actual questions in the form file.
				-- Until it arrives, prefer this turn's words to the last reply.
				if label == nil or label == "waiting for user input" then
					label = if type(feed.turn) == "table" then feed.turn.say else nil
				end
				if type(label) == "string" and string.find(label, "%S") then
					row.text, row.preview, row.markdown = simul.clip(label, LIMIT.question), nil, nil
				end
			end
		end
		local context = agent.context
		if context ~= nil then
			row.context = math.clamp(context.value, 0, 1)
			row.context_total = if context.total ~= nil then simul.clip(context.total, C.LIMIT.context_total) else nil
			local thresholds = row.context_thresholds
			if thresholds ~= nil and context.value >= thresholds.bad then
				context_hot += 1
			elseif thresholds ~= nil and context.value >= thresholds.warn then
				context_warm += 1
			end
		end
		local launch = agent.launch
		local is_outdated = simul.outdated(agent)
		local can_restart = launch ~= nil and simul.restart_blocker(agent) == nil
		if launch ~= nil and agent.sleep ~= "asleep" then
			row.omp = { version = launch.version, latest = agent.latest, outdated = is_outdated, restartable = if can_restart then true else nil,
				pid = launch.pid, session = if launch.file then Feed.session_id(launch.file) or launch.file else nil,
				stops = if row.state == "idle" or agent.undrawn == true then agent.stops else nil,
				bare = if input.bare ~= nil and input.bare(agent, facts, now) then true else nil,
				unfed = if facts == nil or (facts.feed == nil and (facts.last == nil or (facts.last.pid ~= nil and facts.last.pid ~= launch.pid))) then true else nil }
			if row.omp.bare then
				no_feed = true
				if input.no_extension ~= nil then row.omp.no_extension = input.no_extension(agent) end
				all_missing = all_missing and row.omp.no_extension == true
			end
		end
		if is_outdated and agent.sleep ~= "asleep" then
			outdated += 1
			if row.state == "idle" and can_restart then
				restartable += 1
			end
		end
		if lane == "idle" then
			local age = math.max(0, now - agent.since)
			if oldest_idle == nil or age > oldest_idle then
				oldest_idle = age
			end
		end
		if not named[d.project_cut] then
			named[d.project_cut] = true
			projects += 1
		end
		table.insert(agents, row)
		if pause ~= nil and pause() then
			return nil
		end
	end

	-- The places no agent's project names: cards with no agent line.
	local places: { C.Place } = {}
	for _, place in input.places or {} do
		local name = simul.clip(place.name, LIMIT.project)
		if name ~= "" and not named[name] and #place.cwd <= LIMIT.place_path and #places < LIMIT.places then
			named[name] = true
			projects += 1
			table.insert(places, { name = name, cwd = place.cwd, session = place.session })
		end
	end

	local next_cold: number? = nil
	local head = input.queue[1]
	if head ~= nil then
		local state = cache.state(head.cache, now)
		if (state.state == "warm" or state.state == "expiring") and state.left ~= nil and state.left > 0 then
			next_cold = state.left
		end
	end

	local background, background_more = background_rows(input.background)
	local list: C.List = {
		schema = C.SCHEMA,
		window = input.window,
		gen = input.gen,
		rev = 0,
		at = now,
		agents = agents,
		focus = input.focus,
		focus_spheres_file = if input.focus ~= nil then input.focus_spheres_file else nil,
		focus_home = if input.focus ~= nil then input.focus_home else nil,
		folder_spheres = if input.focus ~= nil then input.folder_spheres else nil,
		facts = {
			counts = counts,
			next_cold_s = next_cold,
			context_warm = context_warm,
			context_hot = context_hot,
			oldest_idle_s = oldest_idle,
			outdated = outdated,
			restartable = restartable,
			has_extension = if fed then true else nil,
			no_extension = if no_feed and not fed and all_missing then true else nil,
			latest = input.latest,
			idle = idle_settings,
			projects = projects,
			others = WModel.others(input.others, input.focus, agents),
		},
		places = places,
		background = background,
		background_more = background_more,
	}
	Links.owed(list, if input.agents[1] then input.agents[1].crew_edges or {} else {})
	Links.project(list, if input.agents[1] then input.agents[1].crew_edges or {} else {}, if input.turns ~= nil then input.turns.sessions else nil)
	return list
end

local function field(value: any): string
	return if value == nil then "" else tostring(value)
end

-- The semantic change key: no ages, no `at`, no `rev`, nothing that moves with
-- the clock alone (`left_s`, `next_cold_s`, `oldest_idle_s`); a new
-- key means a write.
function WModel.key(list: C.List): string
	local lines: { string } = {}
	table.insert(lines, table.concat({ list.window, list.gen }, "\t"))
	if list.focus ~= nil then table.insert(lines, "focus:" .. C.focus_key(list.focus, true)) end
	if list.focus ~= nil then
		table.insert(lines, "spheres-file:" .. (list.focus_spheres_file or "") .. "\0" .. (list.focus_home or ""))
		local dirs = {}
		for cwd in list.folder_spheres or {} do table.insert(dirs, cwd) end
		table.sort(dirs)
		for _, cwd in dirs do table.insert(lines, "folder:" .. cwd .. "\0" .. table.concat((list.folder_spheres :: any)[cwd], ",")) end
	end
	for _, agent in list.agents do
		local thresholds = agent.context_thresholds
		local parts: { string } = {
			field(agent.pane), agent.lane, agent.state, field(agent.sleep), if agent.cut_off ~= nil then agent.cut_off.at .. "\1" .. field(agent.cut_off.turn) .. "\1" .. agent.cut_off.subs else "", field(agent.since), field(agent.wait_since), agent.title,
			agent.project, agent.cwd, field(agent.home), field(agent.session), field(agent.program), field(agent.model), field(agent.text), field(agent.preview), field(agent.markdown),
			field(agent.queue), field(agent.parked), field(agent.parked_file), field(agent.parked_state), field(agent.unlisted), field(agent.seen), field(agent.dismissed), field(agent.dismissed_at), field(agent.dismissed_alert), field(agent.auto_dismissed), field(agent.snoozed), field(agent.snooze_alert), field(agent.snoozed_at), field(agent.snooze_group), field(agent.woke_group), field(agent.alert), field(agent.undrawn), field(agent.interrupted), field(agent.failed), field(agent.failure),
			if agent.context ~= nil then field(simul.percent(agent.context)) else "",
			field(agent.context_total), field(agent.prediction), if agent.guesses ~= nil then table.concat(agent.guesses, "\1") else "", field(agent.rewound), field(agent.rewound_in), field(agent.rewound_card), field(agent.rewound_undo), field(agent.resend_undo), field(agent.window), field(agent.turn_chars),
			field(if thresholds ~= nil then thresholds.warn else nil), field(if thresholds ~= nil then thresholds.bad else nil),
			if agent.remote ~= nil then agent.remote.state .. "\1" .. agent.remote.host .. "\1" .. field(agent.remote.history) else "",
		}
		table.insert(parts, (if agent.guess_turn == nil then "" else ":" .. agent.guess_turn) .. "\1" .. field(agent.guess_blocked))
		table.insert(parts, Cold.compaction_key(agent.compaction))
		table.insert(parts, Cold.restore_key(agent.restore))
		table.insert(parts, table.concat({ field(agent.model_key), field(agent.current_model), field(agent.model_role), field(agent.cycle_role), overrides_key(agent.role_overrides), field(agent.effort), field(agent.effort_configured), field(agent.picks), field(agent.session_file), field(agent.exact_session), field(agent.tern_file), field(agent.context_tokens), field(agent.context_window) }, "\1"))
		if agent.omp_keys ~= nil then
			local keys = agent.omp_keys
			table.insert(parts, "keys:" .. table.concat(keys.model_next, ",") .. "|" .. table.concat(keys.model_prev, ",") .. "|" .. table.concat(keys.thinking, ","))
		end
		if agent.waits ~= nil then table.insert(parts, "waits:" .. table.concat(agent.waits, ",")) end
		if list.focus ~= nil and agent.spheres ~= nil then table.insert(parts, "spheres:" .. table.concat(agent.spheres, ",")) end
		table.insert(parts, "compact:" .. field(agent.compact_server) .. "|" .. field(agent.spotlight) .. "|" .. field(agent.model_images) .. "|" .. (if agent.cold_plan ~= nil then table.concat(agent.cold_plan, ",") else "-"))
		if agent.sphere_local then table.insert(parts, "sphere-local") end
		local policy = agent.sphere_policy
		if policy ~= nil then
			table.insert(parts, "sphere-policy:" .. policy.state .. ":" .. (policy.reason or ""))
			for _, entry in policy.restart or {} do table.insert(parts, entry.item .. "\2" .. table.concat(entry.spheres, ",")) end
		end
		local reason = agent.reason
		if reason ~= nil then
			table.insert(parts, reason.kind)
			table.insert(parts, reason.source)
			table.insert(parts, field(reason.need))
			table.insert(parts, field(reason.confidence))
			table.insert(parts, field(reason.open_todos))
			table.insert(parts, field(reason.at))
			for _, request in reason.requests or {} do
				table.insert(parts, request.kind .. "\2" .. request.quote .. "\2" .. field(request.need))
			end
			if reason.earlier ~= nil then
				table.insert(parts, "\3" .. field(reason.earlier.at))
				for _, request in reason.earlier.requests do
					table.insert(parts, request.kind .. "\2" .. request.quote)
				end
			end
		else
			table.insert(parts, "\1")
		end
		local dialog = agent.dialog
		if dialog ~= nil then
			table.insert(parts, field(C.ask_id(dialog)) .. "\1" .. dialog.question .. "\1" .. table.concat(dialog.options, "\1"))
			local live = dialog.live
			if live ~= nil then
				local picked: { string } = {}
				for i, on in live.picked do
					picked[i] = if on then "1" else "0"
				end
				local answers: { string } = {}
				for _, row in live.answers or {} do
					table.insert(answers, row.k .. "\2" .. row.v)
				end
				local note = live.note
				local fields: { string } = {}
				for _, f in live.fields or {} do
					local marks: { string } = {}
					for i, on in f.picked do
						marks[i] = if on then "1" else "0"
					end
					-- A form option's notes (C.FormField.notes) count: a saved note is a change; so does omp's note on a folded field.
					local notes: { string } = {}
					for i in f.options do
						local text = if f.notes ~= nil then f.notes[tostring(i)] else nil
						table.insert(notes, text or "")
					end
					table.insert(fields, table.concat({ f.label, f.kind, table.concat(f.options, "\4"), table.concat(marks), field(f.other), field(f.own), field(f.other_on), field(f.value), field(f.open), field(f.error), table.concat(notes, "\4"), field(f.more), if f.beyond ~= nil then table.concat(f.beyond, ",") else "", if f.at ~= nil then table.concat(f.at, ",") else "", field(f.partial), field(f.unseen) }, "\2"))
				end
				table.insert(parts, table.concat({
					live.step, field(live.multi), table.concat(picked), field(live.recommended), field(live.other), field(live.own),
					field(live.at), field(live.of), field(live.tab), field(live.submit), field(live.notice), table.concat(answers, "\3"),
					field(live.text), field(live.more), if note ~= nil then note.n .. "\2" .. note.text else "", field(live.note_for),
					field(live.form), table.concat(fields, "\3"),
					field(live.screen), field(live.job), field(live.input), field(live.key),
				}, "\1"))
			else
				table.insert(parts, "")
			end
		else
			table.insert(parts, "")
			table.insert(parts, "")
		end
		local cached = agent.cache
		if cached ~= nil then
			table.insert(parts, table.concat({ cached.tone, field(cached.deadline), field(cached.ttl), field(cached.compacts_at), field(cached.compacts_with), field(cached.undo_until), field(cached.compacted_at) }, "\1"))
		else
			table.insert(parts, "")
		end
		local progress = agent.progress
		if progress ~= nil then
			table.insert(
				parts,
				table.concat({
					field(progress.phase), field(progress.phase_i), field(progress.phase_n), field(progress.done),
					field(progress.total), field(progress.current), field(progress.unavailable),
				}, "\1")
			)
		else
			table.insert(parts, "")
		end
		local tool = agent.tool
		table.insert(parts, if tool ~= nil then tool.name .. "\1" .. field(tool.target) .. "\1" .. tostring(if tool.more ~= nil then #tool.more else 0) else "")
		local step = agent.step
		local waits = if step ~= nil then step.waits else nil
		local waited: { string } = {}
		if waits ~= nil then
			table.insert(waited, field(waits.reply) .. "\2" .. table.concat(waits.from or {}, ","))
			table.insert(waited, table.concat({ field(waits.more_agents), field(waits.more_jobs), field(waits.agents_plus), field(waits.jobs_plus) }, "\2"))
			for _, sub in waits.subagents do table.insert(waited, sub.name .. "\2" .. sub.state .. "\2" .. field(sub.doing)) end
			for _, job in waits.jobs do table.insert(waited, field(job.name) .. "\2" .. job.status .. "\2" .. field(job.caption)) end
		end
		table.insert(parts, if step ~= nil then table.concat({ field(step.lead), field(step.since), field(step.fails), field(step.files), field(step.tests), table.concat(waited, "\3") }, "\1") else "")
		table.insert(parts, table.concat({ field(agent.crew), field(agent.hidden_in_crew), field(agent.own_lane), field(agent.turn_started), field(agent.turn_id), field(agent.from_read), field(agent.turn_reason), field(agent.reported), field(agent.reported_to) }, "\1"))
		local irc = agent.start_irc
		if irc ~= nil then table.insert(parts, table.concat({ "irc", irc.id, irc.from, field(irc.label) }, "\1")) end
		local lineage = agent.lineage
		table.insert(parts, field(agent.released) .. "\1" .. field(agent.bound_at) .. "\1" .. field(agent.unreported) .. "\1" .. field(agent.cwd_gone) .. "\1" .. field(agent.other_session))
		table.insert(parts, field(agent.omp_session) .. "\1" .. field(agent.guessed) .. "\1" .. table.concat(agent.forked_from or {}, ",") .. "\1" .. (if lineage then table.concat({ lineage.parent_session, field(lineage.parent_pane), lineage.reports_to, field(lineage.at), field(agent.reports_to), table.concat(agent.cancelled or {}, ",") }, "\1") else ""))
		for _, hand in agent.hands or {} do table.insert(parts, hand.to .. ":" .. hand.at) end
		local omp = agent.omp
		if omp ~= nil then
			table.insert(parts, table.concat({ field(omp.version), field(omp.latest), field(omp.outdated), field(omp.restartable), field(omp.stops), field(omp.bare), field(omp.unfed), field(omp.no_extension), field(omp.pid), field(omp.session) }, "\1"))
		else
			table.insert(parts, "")
		end
		table.insert(lines, table.concat(parts, "\t"))
	end
	local facts = list.facts
	local others: { string } = {}
	for _, other in facts.others do
		table.insert(others, table.concat({ other.window, field(other.needs), field(other.working), field(other.idle), field(other.bar) }, ","))
		if list.focus ~= nil then
			for _, row in other.focus_agents or {} do table.insert(others, row.lane .. ":" .. table.concat(row.spheres, ",") .. ":" .. field(row.pane) .. ":" .. field(row.up)) end
		end
	end
	table.insert(
		lines,
		table.concat({
			field(facts.counts.needs), field(facts.counts.working), field(facts.counts.idle),
			field(facts.context_warm), field(facts.context_hot), field(facts.outdated), field(facts.restartable), field(facts.has_extension), field(facts.no_extension),
			field(facts.latest), field(facts.projects),
			table.concat(others, ";"),
			if facts.commands ~= nil then "+" .. table.concat(facts.commands, ",") else "-",
			if facts.idle ~= nil then table.concat({ field(facts.idle.enabled), field(facts.idle.threshold), field(facts.idle.timeout_s),
				if facts.idle.order ~= nil then table.concat(facts.idle.order, ",") else "-", if facts.idle.warm ~= nil then table.concat(facts.idle.warm, ",") else "-" }, "\1") else "-",
		}, "\t")
	)
	local places: { string } = {}
	for _, place in list.places or {} do
		table.insert(places, table.concat({ place.name, place.cwd, field(place.session) }, "\1"))
	end
	table.insert(lines, table.concat(places, "\t"))
	-- Background rows: `since` too, as a whole turn can run between two looks.
	local background: { string } = {}
	for _, row in list.background or {} do
		table.insert(background, table.concat({ field(row.pane), row.window, row.title, row.project, row.cwd, row.file, field(row.working), field(row.needs), field(row.stale), field(row.since) }, "\1"))
	end
	local rest = list.background_more
	if rest ~= nil then table.insert(background, table.concat({ "more", rest.needs, rest.working, rest.idle }, "\1")) end
	table.insert(lines, table.concat(background, "\t"))
	for _, crew in list.crews or {} do
		-- An open wait between members can end with no change of theirs.
		local edges: { string } = {}
		for _, e in crew.edges do
			table.insert(edges, table.concat({ field(e.from), field(e.to), field(e.at), field(e.awaits), field(e.id) }, "\1"))
		end
		table.insert(lines, crew.root .. ":" .. table.concat(crew.members, ",") .. ":" .. table.concat(crew.needs, ",") .. ":" .. table.concat(edges, ","))
	end
	return table.concat(lines, "\n")
end

-- The list of one window together with the lists of the others (the
-- `all_windows` setting): every agent in one list, each from another window
-- tagged with that window's name (`Agent.window`), the queue ranked again over
-- all of them (`simul.queue_before`), the lanes counted again, the roster
-- order kept (`simul.state_before`). `remotes` are the other windows' lists as
-- they published them, read and fresh (the caller drops a stale one); an agent
-- listed by two windows stays that of the first. A listed agent always wins
-- over a copy from the host's parked list, even a copy in this window.
-- Places and background rows stay this window's: a place's session is a
-- session of this window. The notes of the merged windows go, since their
-- agents are in the list.
function WModel.merge(own: C.List, remotes: { C.List }, now: number, ledger: any?): C.List
	if #remotes == 0 then
		return own
	end
	local by_pane: { [number]: C.Agent } = {}
	local owner: { [number]: string } = {}
	for _, agent in own.agents do
		by_pane[agent.pane] = agent
	end
	local merged: { [string]: boolean } = {}
	local facts = table.clone(own.facts)
	-- Every merged window's own union of extension, skill and prompt commands
	-- (lib/commands.luau); an agent of another window keeps its own commands.
	local commands: { { string }? } = { own.facts.commands }
	for _, list in remotes do
		merged[list.window] = true
		for _, agent in list.agents do
			local current = by_pane[agent.pane]
			if current == nil or (current.unlisted and not agent.unlisted) then
				by_pane[agent.pane] = agent
				owner[agent.pane] = list.window
			end
		end
		local other = list.facts
		table.insert(commands, other.commands)
		facts.has_extension = facts.has_extension or other.has_extension
	end
	-- The list-wide hint for older readers must not hide a restart in
	-- another profile. Use only the winning bare rows, including unknowns.
	local no_feed, all_missing = false, true
	facts.commands = Commands.join(commands)
	-- Copy and count only the winning rows. Placement and crew projection
	-- below change the copies, never the window lists used by other views.
	local agents: { C.Agent } = {}
	local named: { [string]: boolean } = {}
	for _, place in own.places or {} do named[place.name] = true end
	facts.context_warm, facts.context_hot, facts.outdated, facts.restartable = 0, 0, 0, 0
	facts.projects, facts.oldest_idle_s = 0, nil
	for pane, source in by_pane do
		local a = table.clone(source)
		a.window = owner[pane]
		if a.window ~= nil and own.focus == nil then a.spheres = nil end
		if a.own_lane then a.lane = a.own_lane end
		a.own_lane, a.crew, a.hidden_in_crew, a.queue = nil, nil, nil, nil
		by_pane[pane] = a
		table.insert(agents, a)
		named[a.project] = true
		local thresholds = a.context_thresholds
		if a.context ~= nil and thresholds ~= nil then
			if a.context >= thresholds.bad then facts.context_hot += 1
			elseif a.context >= thresholds.warn then facts.context_warm += 1 end
		end
		if a.omp ~= nil and a.omp.bare then
			no_feed = true
			all_missing = all_missing and a.omp.no_extension == true
		end
		if a.omp ~= nil and a.omp.outdated then
			facts.outdated += 1
			if a.state == "idle" and a.omp.restartable then facts.restartable += 1 end
		end
	end
	facts.no_extension = if no_feed and not facts.has_extension and all_missing then true else nil
	for _ in named do facts.projects += 1 end
	-- A row lacks what its window knew a report by (the turn's `task`, a
	-- hand's receipt): a report that window saw taken stays taken.
	local reported: { [number]: string } = {}
	local reported_to: { [number]: string } = {}
	for pane, a in by_pane do
		reported[pane], reported_to[pane] = a.reported, a.reported_to
	end
	Links.prepare(by_pane, ledger)
	for pane, id in reported do
		local a = by_pane[pane]
		if a.reported == nil then a.reported, a.reported_to = id, reported_to[pane] end
	end
	local edges = Links.reconcile(by_pane, Links.read(ledger), now)
	local placed = Links.place_all(by_pane, now, edges)
	for _, a in agents do
		a.lane = placed[a.pane].lane
		-- A failed turn stays the reason (as `reason_of` ranks it).
		if placed[a.pane].kind and a.turn_reason == "failed" and a.reason == nil then
			-- The sender can leave working when the handoff's grace ends.
			-- It had no needs-you reason in the window that published it.
			a.reason = { kind = "failed", source = "signal" }
		elseif placed[a.pane].kind and not (a.reason ~= nil and a.reason.kind == "failed") then
			local p = placed[a.pane]
			local target = if p.target then by_pane[p.target] else nil
			local name = if target then select(2, simul.title_parts(target.title)) or target.title else "Agent"
			a.reason = { kind = p.kind :: C.ReasonKind, source = "signal", need = if p.kind == "unanswered" then name .. " finished without replying" else name .. " has not started on the message" }
		elseif a.lane ~= "needs" and a.reason ~= nil and (a.reason.kind == "unanswered" or a.reason.kind == "not_taken") then
			-- What its own window could not see it waits for.
			a.reason = nil
		end
	end
	table.sort(agents, function(a: C.Agent, b: C.Agent): boolean
		return simul.state_before(a, b)
	end)

	local Model = require("./model")
	local queued: { { agent: C.Agent, key: simul.QueueKey } } = {}
	for _, agent in agents do
		if agent.lane == "idle" then
			facts.oldest_idle_s = math.max(facts.oldest_idle_s or 0, now - agent.since)
		elseif agent.lane == "needs" then
			local cached = agent.cache
			local _, tone = Model.clock(cached, now)
			local deadline = if cached ~= nil and cached.deadline ~= nil then cached.deadline else math.huge
			if cached ~= nil and cached.tone ~= tone then
				local current = table.clone(cached)
				current.tone = tone
				current.left_s = if cached.deadline ~= nil then math.max(0, cached.deadline - now) else nil
				agent.cache = current
			end
			local kind = simul.queue_kind(agent.reason)
			table.insert(queued, {
				agent = agent,
				key = {
					rank = simul.queue_rank(tone),
					deadline = deadline,
					weight = simul.reason_weight(kind, agent.state),
					since = agent.since,
					pane = agent.pane,
				},
			})
		end
	end
	table.sort(queued, function(a, b)
		return simul.queue_before(a.key, b.key)
	end)
	facts.next_cold_s = nil
	for i, item in queued do
		item.agent.queue = i
	end
	local head = queued[1]
	if head ~= nil and head.key.deadline > now and head.key.deadline < math.huge then
		facts.next_cold_s = head.key.deadline - now
	end
	local others: { C.Other } = {}
	for _, other in own.facts.others do
		if not merged[other.window] then
			table.insert(others, other)
		end
	end
	facts.others = others
	local list: C.List = {
		schema = own.schema,
		window = own.window,
		gen = own.gen,
		rev = own.rev,
		at = own.at,
		focus = own.focus,
		focus_spheres_file = own.focus_spheres_file,
		focus_home = own.focus_home,
		folder_spheres = own.folder_spheres,
		agents = agents,
		facts = facts,
		places = own.places,
		background = own.background,
		background_more = own.background_more,
	}
	-- A window that closed and one that lists the pane again: one row apiece.
	if own.background ~= nil then
		local left: { C.Background } = {}
		for _, row in own.background do
			if not by_pane[row.pane] then table.insert(left, row) end
		end
		list.background = left
	end
	Links.owed(list, edges)
	Links.project(list, edges)
	return list
end

-- Other windows' notes count only panes Tern lists here. The local widget
-- and status line also count the parked cards this window knows by cache.
-- `parked_in_tab`: the host lists one of our live tabs as parked, so
-- another window can already have a copy even when we have no parked card.
function WModel.summary(list: C.List, parked_in_tab: boolean?): (C.Summary, { needs: number, working: number, idle: number })
	local counts = list.facts.counts
	local summary: C.Summary = {
		schema = list.schema, window = list.window, gen = list.gen, at = list.at,
		needs = counts.needs, working = counts.working, idle = counts.idle,
	}
	local copies, parked = false, parked_in_tab == true
	for _, agent in list.agents do
		if agent.unlisted then copies = true
		elseif agent.parked then parked = true end
	end
	if list.focus == nil and not copies and not parked then return summary, counts end

	-- A view can split a crew. Count each member by its own lane and
	-- parent, so a missing lead does not hide its listed workers.
	local view = if list.focus ~= nil then list.focus.view else nil
	local rows: { C.FocusRow } = {}
	local parent = Links.parents(list.agents)
	local local_rows: { C.FocusRow }? = if copies and view ~= nil then {} else nil
	for _, agent in list.agents do
		if agent.unlisted and local_rows == nil then continue end
		local row: C.FocusRow = { spheres = agent.spheres or {}, lane = agent.own_lane or agent.lane, pane = agent.pane, up = parent[agent.pane] }
		if not agent.unlisted then table.insert(rows, row) end
		if local_rows ~= nil then table.insert(local_rows, row) end
	end
	-- Even without Focus, a receiver can already show our parked pane.
	if list.focus ~= nil or parked then summary.focus_agents = rows end
	if list.focus == nil and not copies then return summary, counts end
	summary.needs, summary.working, summary.idle = 0, 0, 0
	C.count_rows(summary, rows, view)
	if local_rows ~= nil then
		counts = { needs = 0, working = 0, idle = 0 }
		C.count_rows(counts, local_rows, view)
	elseif not copies then
		return summary, summary
	end
	return summary, counts
end

-- Never use a remote window's filtered totals under a different local view.
-- A listed parked pane can already be in our lanes as a host-cache copy.
function WModel.others(others: { C.Other }, focus: C.Focus?, agents: { C.Agent }?): { C.Other }
	if #others == 0 then return others end
	local cached: { [number]: boolean }? = nil
	if agents ~= nil then
		for _, agent in agents do
			if agent.unlisted then
				cached = cached or {}
				cached[agent.pane] = true
			end
		end
	end
	if focus == nil and cached == nil then return others end
	local view = if focus ~= nil then focus.view else nil
	local out = {}
	for _, other in others do
		local row = table.clone(other)
		if cached ~= nil and other.focus_agents ~= nil then
			local remaining: { C.FocusRow }? = nil
			for i, member in other.focus_agents do
				if member.pane ~= nil and cached[member.pane] then
					if remaining == nil then remaining = table.move(other.focus_agents, 1, i - 1, 1, {}) end
				elseif remaining ~= nil then
					table.insert(remaining, member)
				end
			end
			if remaining ~= nil then row.focus_agents = remaining end
		end
		if row.focus_agents ~= other.focus_agents or (focus ~= nil and (row.focus_agents ~= nil or view ~= nil)) then
			row.needs, row.working, row.idle = 0, 0, 0
			C.count_rows(row, row.focus_agents or {}, view)
		end
		table.insert(out, row)
	end
	return out
end

return WModel
