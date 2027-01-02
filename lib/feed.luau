--!strict
-- Schema 1 of omp/FEED.md. No runtime work occurs until an injected reader polls.
local C = require("./contracts")
local Steps = require("./steps")
local Subagents = require("./subagents")
local Progress = require("./progress")
local Failure = require("./failure")
local require = require("./once")(function(path: string): any return (require(path)) end)
local Feed = {}

export type Value = { [string]: any }
export type IO = {
	read: (string, number) -> string,
	decode: (string) -> any,
	run: ({ string }, { timeout_ms: number }, (any) -> ()) -> (),
	dir: string,
	list: ((string) -> { string })?,
	load_liveness: (() -> any)?,
	save_liveness: ((any) -> ())?,
}

type Entry = {
	raw: string?, good: Value?, key: string?, writer: string?, -- `raw`: the bytes `good` came from
	attempt: number?, candidate: Value?, active: boolean, generation: number,
	checked: number?, alive_at: number?, live: boolean?,
}

local function number(value: any): boolean
	return type(value) == "number" and value == value and value >= 0 and value < math.huge
end

local function integer(value: any): boolean
	return number(value) and value % 1 == 0
end

local function text(value: any): boolean
	return type(value) == "string"
end

local function optional(value: any, valid: (any) -> boolean): boolean
	return value == nil or valid(value)
end

local function boolean(value: any): boolean
	return type(value) == "boolean"
end

function Feed.message_id(value: any): boolean
	return text(value) and #value <= 64 and string.match(value, "^[A-Za-z0-9_-]+$") ~= nil
end

function Feed.prompt_env(value: any): boolean
	return type(value) == "table" and Feed.message_id(value.id)
		and integer(value.from_pane) and value.from_pane > 0 and text(value.from_title)
		and boolean(value.expects_reply) and optional(value.reply_to, Feed.message_id)
end

function Feed.hand(value: any): boolean
	return type(value) == "table" and integer(value.to) and value.to > 0 and number(value.at)
		and optional(value.id, Feed.message_id) and optional(value.expects_reply, boolean)
		and optional(value.reply_to, Feed.message_id) and optional(value.delivered, boolean)
end

local function array(value: any, maximum: number, valid: (any) -> boolean): boolean
	if type(value) ~= "table" or #value > maximum then return false end
	local count = 0
	for key, item in value do
		if not integer(key) or key < 1 or key > #value or not valid(item) then return false end
		count += 1
	end
	return count == #value
end

-- An edit's other files (`more`).
local function files(value: any): boolean
	return array(value, C.LIMIT.edit_files, function(path: any): boolean return text(path) end)
end

local function tool(value: any): boolean
	return type(value) == "table" and text(value.name) and optional(value.more, files)
		and optional(value.target, text) and optional(value.id, text) and optional(value.full, text)
		and boolean(value.failed) and optional(value.started_at, number) and optional(value.ended_at, number)
end

local function tally(value: any): boolean
	return type(value) == "table" and text(value.name) and value.name ~= ""
		and value.name == string.lower(value.name) and value.name ~= "todo" and value.name ~= "ask"
		and integer(value.n) and value.n > 0
end

local function work(value: any): boolean
	if type(value) ~= "table" or not array(value.kinds, 32, tally)
		or not integer(value.calls) or not integer(value.failed) or not integer(value.thoughts)
		or value.failed > value.calls then return false end
	local seen: { [string]: boolean } = {}
	local calls = 0
	for _, kind in value.kinds do
		if seen[kind.name] then return false end
		seen[kind.name] = true
		calls += kind.n
	end
	return calls == value.calls
end

local function bounded(value: any, maximum: number): boolean
	if not text(value) then return false end
	local length = utf8.len(value)
	return length ~= nil and length <= maximum
end

local function answer(value: any): boolean
	return type(value) == "table" and bounded(value.question, C.LIMIT.question) and bounded(value.answer, C.LIMIT.answer_text)
end

local function stream_item(value: any): boolean
	if type(value) ~= "table" then return false end
	if value.k ~= "text" and value.k ~= "think" and value.k ~= "call" then return false end
	if value.k == "text" and not text(value.text) then return false end
	if value.k == "think" and not bounded(value.title, C.LIMIT.stream_title) then return false end
	if value.k == "call" and (not bounded(value.name, C.LIMIT.tool) or value.name == ""
		or string.lower(value.name) == "todo" or string.lower(value.name) == "ask") then return false end
	return (value.text == nil or bounded(value.text, if value.k == "think" then C.LIMIT.stream_think else C.LIMIT.stream_text))
		and (value.title == nil or bounded(value.title, C.LIMIT.stream_title))
		and optional(value.id, text) and optional(value.name, text)
		and (value.target == nil or bounded(value.target, C.LIMIT.tool))
		and (value.full == nil or bounded(value.full, C.LIMIT.tool_full))
		and (value.out == nil or bounded(value.out, C.LIMIT.call_out))
		and optional(value.failed, boolean) and optional(value.started, number) and optional(value.ended, number)
		and optional(value.bg, text) and optional(value.job_end, number)
		and optional(value.agents, integer)
		and optional(value.more, files) and (value.halt == nil or value.halt == "skipped" or value.halt == "stopped")
end
Feed.stream_item = stream_item

-- What came before a later reply: omp's kinds of hidden message (Contracts.AFTER).
local function kinds(value: any): boolean
	return array(value, C.LIMIT.after_kinds, function(kind: any): boolean
		return bounded(kind, C.LIMIT.after_kind) and kind ~= ""
	end)
end

-- An earlier complete reply of the turn: the end of its text (`tail`, nil when
-- it wrote none or the size guard dropped it) and its whole length.
local function reply(value: any): boolean
	return type(value) == "table" and integer(value.chars)
		and (value.tail == nil or bounded(value.tail, C.LIMIT.reply_tail))
		and (value.after == nil or kinds(value.after)) and optional(value.at, number)
end

local function job(value: any): boolean
	if type(value) ~= "table" or not text(value.id) or value.id == ""
		or not bounded(value.label, C.LIMIT.tool) or not optional(value.kind, text) or not optional(value.agent, text)
		or (value.command ~= nil and not bounded(value.command, C.LIMIT.tool_full))
		or (value.caption ~= nil and not bounded(value.caption, C.LIMIT.call_out))
		or not optional(value.started, number) or not optional(value.ended, number) then return false end
	return value.status == "running" or value.status == "completed" or value.status == "failed" or value.status == "cancelled"
end

-- A slash command omp's catalog lists: its name as omp writes it (no leading
-- slash, at most 64 bytes) and its source ("extension", "skill" or "prompt").
-- At most 200 rows (the writer's own cap).
local function command_name(value: any): boolean
	return text(value) and #value >= 1 and #value <= 64 and string.match(value, "^[%w][%w%-_:%.]*$") ~= nil
end

local function command(value: any): boolean
	return type(value) == "table" and command_name(value.name) and bounded(value.source, 64) and value.source ~= ""
end

local function task(value: any): boolean
	return type(value) == "table" and text(value.content) and text(value.status) and optional(value.blocker, text)
end

local function phase(value: any): boolean
	return type(value) == "table" and text(value.name) and array(value.tasks, 100, task)
end

-- An open `needs_you` request (FEED.md `turn.needs_you`): one line of at
-- most LIMIT.need code points and when omp wrote it.
local function needs_you(value: any): boolean
	return type(value) == "table" and text(value.action) and bounded(value.action, C.LIMIT.need) and number(value.at)
end

local function subagent(value: any): boolean
	if type(value) ~= "table" then return false end
	if value.state ~= "starting" and value.state ~= "running" and value.state ~= "done" then return false end
	if not (optional(value.id, text) and optional(value.job, text) and optional(value.name, text) and optional(value.path, text)
		and optional(value.file, text) and optional(value.agent, text) and optional(value.invocation, text)
		and optional(value.parent_id, text) and optional(value.depth, integer) and optional(value.task, text)
		and optional(value.spawned_at, number) and optional(value.started_at, number)
		and optional(value.ended_at, number) and optional(value.updated_at, number)) then return false end
	local t = value.tool
	return t == nil or (type(t) == "table" and text(t.name) and optional(t.target, text) and optional(t.more, files))
end

-- omp's model roles as a feed carries them (`roles`: role -> selector), or
-- nil for anything else.
function Feed.roles(value: any): { [string]: string }?
	if type(value) ~= "table" then return nil end
	local out: { [string]: string } = {}
	local n = 0
	for role, model in value do
		if type(role) == "string" and type(model) == "string" and string.find(model, "%S") ~= nil and #model <= 200 then
			n += 1
			if n > 16 then return nil end
			out[role] = model
		end
	end
	return out
end

-- omp's Ctrl+P role order as a feed carries it (`cycle`, its `cycleOrder`),
-- or nil for anything else.
function Feed.cycle(value: any): { string }?
	if type(value) ~= "table" or #value == 0 or #value > 16 then return nil end
	local out: { string } = {}
	for _, name in value do
		if type(name) ~= "string" or string.match(name, "^[%w_%-]+$") == nil then return nil end
		table.insert(out, name)
	end
	return out
end

Feed.session_id = require("./move_panes").session_id

-- The open ask's form file (FEED.md §4.10): at most this many bytes.
Feed.ASK_BYTES = 262144

-- The feed's `ask_file` ({ call, bytes, cell }), or nil when it is absent or
-- bad. `cell`: the `eval` cell's call that made the ask, the only call of it
-- the transcript holds.
function Feed.ask_file(raw: any): { call: string, bytes: number, cell: string? }?
	local function call_id(id: any): boolean
		return type(id) == "string" and #id > 0 and #id <= 200 and string.find(id, "%c") == nil
	end
	if type(raw) ~= "table" or not call_id(raw.call) or (raw.cell ~= nil and not call_id(raw.cell))
		or not integer(raw.bytes) or raw.bytes <= 0 or raw.bytes > Feed.ASK_BYTES then return nil end
	return { call = raw.call, bytes = raw.bytes, cell = raw.cell }
end

local function entry_id(id: any): boolean
	return type(id) == "string" and #id <= 256 and string.match(id, "^[%w_%-]+$") ~= nil
end

-- The newest move of the session's active branch (FEED.md `tree`): omp
-- 19.5's rewind, its Undo, /tree. Nil when absent or malformed (additive
-- detail: it never rejects the feed).
function Feed.tree(v: any): { from: string, to: string?, at: number, prompt: string? }?
	if type(v) ~= "table" or not entry_id(v.from) or (v.to ~= nil and not entry_id(v.to))
		or not number(v.at) or (v.prompt ~= nil and not bounded(v.prompt, C.LIMIT.prompt)) then
		return nil
	end
	return { from = v.from, to = v.to, at = v.at, prompt = v.prompt }
end

-- Reject the entire payload rather than letting malformed nested values reach consumers.
local function wait_id(value: any): boolean
	return type(value) == "string" and string.match(value, "^%x+$") ~= nil and #value <= 16
end

function Feed.validate(value: any, path: string): Value?
	if type(value) ~= "table" or value.schema ~= 1 or value.writer ~= "tern-radar-feed" then return nil end
	local id = Feed.session_id(path)
	if id == nil or value.session_id ~= id or value.session_file ~= path then return nil end
	if not (integer(value.pid) and value.pid > 0 and number(value.bound_at)
		and number(value.updated_at) and integer(value.seq) and integer(value.rev)
		and number(value.heartbeat_s) and value.heartbeat_s > 0
		and optional(value.changed_at, number) and optional(value.written_at, number)
		and optional(value.cwd, text) and optional(value.omp_version, text)) then return nil end
	if value.state ~= "working" and value.state ~= "idle" and value.state ~= "waiting-for-input" then return nil end
	if not (number(value.state_since) and boolean(value.compacting) and boolean(value.retrying)) then return nil end
	local wait = value.wait
	if wait ~= nil and (type(wait) ~= "table" or not text(wait.label) or not number(wait.since)
		or (wait.kind ~= "ask" and wait.kind ~= "approval" and wait.kind ~= "plan_review")) then return nil end
	-- Additive: a bad list reads as absent, as from an older writer.
	if wait ~= nil and wait.ids ~= nil and (not array(wait.ids, 8, wait_id) or #wait.ids == 0) then wait.ids = nil end
	local run, step = value.run, value.step
	if type(run) ~= "table" or not boolean(run.will_continue)
		or not optional(run.started_at, number) or not optional(run.ended_at, number) then return nil end
	if type(step) ~= "table" or not optional(step.index, integer)
		or not optional(step.started_at, number) or not optional(step.ended_at, number) then return nil end
	local turn = value.turn
	if type(turn) ~= "table" or not boolean(turn.working) or not optional(turn.started_at, number)
		or not optional(turn.prompt_from, text) or not optional(turn.say, text)
		or not optional(turn.start_env, Feed.prompt_env)
		or not optional(turn.work, work) or not optional(turn.task, Feed.message_id)
		or not optional(turn.re_question, boolean) then return nil end
	if turn.start_irc ~= nil and (C.read_start_irc(turn.start_irc) == nil or turn.start_env ~= nil or turn.started_at == nil) then return nil end
	-- One turn has one author. Without a valid name the card would call the prompt yours.
	if turn.guest ~= nil and (C.read_guest(turn.guest) == nil or turn.start_irc ~= nil or turn.start_env ~= nil or turn.started_at == nil) then return nil end
	if (turn.prompt ~= nil and not bounded(turn.prompt, C.LIMIT.prompt))
		or (turn.answers ~= nil and not array(turn.answers, C.LIMIT.answered, answer))
		or not optional(turn.answers_at, number) or not optional(turn.answers_timed_out, boolean)
		or not optional(turn.answers_cancelled, boolean)
		or (turn.items ~= nil and not array(turn.items, C.LIMIT.stream_items, stream_item))
		or not optional(turn.items_omitted, integer) or not optional(turn.items_whole, boolean) then return nil end
	if turn.prompt_id ~= nil and not entry_id(turn.prompt_id) then turn.prompt_id = nil end
	-- Additive (Simul 0.497.2): a bad place of the answers reads as absent.
	if turn.answers_after ~= nil and not integer(turn.answers_after) then turn.answers_after = nil end
	-- The newest text's time and the open needs_you request are additive
	-- schema-1 detail (Simul 0.413.4): a bad value reads as absent.
	if turn.say_at ~= nil and not number(turn.say_at) then turn.say_at = nil end
	if turn.needs_you ~= nil and not needs_you(turn.needs_you) then turn.needs_you = nil end
	if value.jobs ~= nil and not array(value.jobs, C.LIMIT.jobs, job) then return nil end
	-- The writer's counts beside its cut lists are additive: bad reads as absent.
	if value.subagents_live ~= nil and not integer(value.subagents_live) then value.subagents_live = nil end
	if value.jobs_other ~= nil and not integer(value.jobs_other) then value.jobs_other = nil end
	-- Slash commands are additive schema-1 detail: a bad value reads as absent,
	-- it never rejects the feed (the rest of the payload is still sound).
	if value.commands ~= nil and not array(value.commands, 200, command) then value.commands = nil end
	if value.compaction ~= nil then value.compaction = require("./cold").compaction(value.compaction) end
	if value.restore ~= nil then value.restore = require("./cold").restore(value.restore) end
	value.tree = Feed.tree(value.tree)
	value.sphere_policy = C.read_sphere_policy(value.sphere_policy)
	-- omp's settings, keys and model prices this omp holds (FEED.md §4.9): bad reads as absent.
	value.idle_compaction = require("./idle").read(value.idle_compaction)
	value.roles = Feed.roles(value.roles)
	-- This omp's own selectors where they differ from `roles`.
	value.role_overrides = Feed.roles(value.role_overrides)
	value.cycle = Feed.cycle(value.cycle)
	-- Whether omp takes a pick of a role or an effort without keys (lib/picks.luau).
	value.picks = if type(value.picks) == "table" or value.picks == true then true else nil
	value.keys = if type(value.keys) == "table" then require("./omp_keys").read(value.keys) else nil
	if type(value.models) ~= "table" then value.models = nil end
	if type(value.model) ~= "string" or string.match(value.model, "^[%w%._~/%-]+/[^%s%c]+$") == nil then value.model = nil end
	-- The display role and the raw marker after a primary restore (FEED.md).
	if type(value.model_role) ~= "string" or string.match(value.model_role, "^[%w_%-]+$") == nil or #value.model_role > 40 then value.model_role = nil end
	if value.cycle_role ~= "fallback" then value.cycle_role = nil end
	if type(value.effort) ~= "string" or string.match(value.effort, "^[%w_%-]+$") == nil or #value.effort > 20 then value.effort = nil end
	-- What the session is set to ("auto" or a level).
	if type(value.effort_configured) ~= "string" or string.match(value.effort_configured, "^[%w_%-]+$") == nil or #value.effort_configured > 20 then value.effort_configured = nil end
	if turn.hands ~= nil and not array(turn.hands, 4096, Feed.hand) then return nil end
	if not array(turn.steers, C.LIMIT.steers, Feed.prompt_env) then return nil end
	local last = turn.last
	if last ~= nil then
		if type(last) ~= "table" or not optional(last.id, text) or not number(last.at)
			or not optional(last.text, text) or not optional(last.final_tail, text)
			or not integer(last.final_chars) then return nil end
		if last.stop ~= "stop" and last.stop ~= "length" and last.stop ~= "error" and last.stop ~= "aborted" then return nil end
		if last.after ~= nil and not kinds(last.after) then return nil end
		if last.by_user ~= nil and not boolean(last.by_user) then return nil end
		-- Why a turn failed is additive detail: a bad value reads as absent.
		if last.error ~= nil and (last.stop ~= "error" or not bounded(last.error, C.LIMIT.failure_raw)) then last.error = nil end
	end
	if turn.replies ~= nil and not array(turn.replies, C.LIMIT.replies, reply) then return nil end
	local dialog = value.dialog
	if dialog ~= nil and (type(dialog) ~= "table" or not text(dialog.question)
		or not array(dialog.options, 8, text) or not optional(dialog.more, integer)) then return nil end
	-- The open ask's form file is additive detail: a bad value reads as absent.
	value.ask_file = Feed.ask_file(value.ask_file)
	if not optional(value.tool, tool) or not array(value.tools, 8, tool) or not boolean(value.tools_full_omitted) then return nil end
	local todo = value.todo
	if todo ~= nil then
		if type(todo) ~= "table" or not number(todo.at) or not boolean(todo.phases_omitted)
			or not array(todo.blocked, 8, text) then return nil end
		local p = todo.progress
		if type(p) ~= "table" or not integer(p.done) or not integer(p.total)
			or not optional(p.phase, text) or not optional(p.phase_i, integer)
			or not optional(p.phase_n, integer) or not optional(p.current, text) then return nil end
		if todo.phases ~= nil then
			if not array(todo.phases, 100, phase) then return nil end
			local tasks = 0
			for _, item in todo.phases do tasks += #item.tasks end
			if tasks > 100 then return nil end
		end
	end
	local usage = value.usage
	if usage ~= nil and (type(usage) ~= "table" or not number(usage.at) or not number(usage.total)
		or not optional(usage.provider, text) or not optional(usage.model, text)
		or not optional(usage.input, number) or not optional(usage.output, number)
		or not optional(usage.cache_read, number) or not optional(usage.cache_write, number)
		or not optional(usage.cost, number) or not optional(usage.stop, text)) then return nil end
	local cache = value.cache
	if cache ~= nil then
		if type(cache) ~= "table" or not number(cache.at) or not optional(cache.provider, text)
			or not optional(cache.model, text) then return nil end
		if cache.ttl_measured ~= nil and cache.ttl_measured ~= 300 and cache.ttl_measured ~= 3600 then return nil end
		if cache.ttl_requested ~= nil and cache.ttl_requested ~= 300 and cache.ttl_requested ~= 3600
			and cache.ttl_requested ~= 86400 then return nil end
		if cache.reset ~= nil and cache.reset ~= "compaction" and cache.reset ~= "model" and cache.reset ~= "miss" then return nil end
	end
	local context = value.context
	-- A bad `context` (e.g. a percent over 100 while omp re-counts after a
	-- model switch) reads as absent: the rest of the feed still holds.
	if context ~= nil and (type(context) ~= "table" or not optional(context.tokens, number)
		or not optional(context.window, number) or not optional(context.percent, number)
		or (context.percent ~= nil and context.percent > 100)
		or (context.thresholds ~= nil and C.read_context_thresholds(context.thresholds) == nil)) then
		value.context = nil
		context = nil
	end
	-- 0.395.0 fields: a bad value reads as absent, never rejects the feed.
	if context ~= nil and not number(context.at) then context.at = nil end
	if value.composer ~= nil and (type(value.composer) ~= "table" or not boolean(value.composer.empty)
		or not number(value.composer.at)) then value.composer = nil end
	if not array(value.subagents, 16, subagent) then return nil end
	-- A halted call also says `failed`, for a reader that knows no `halt`.
	for _, item in turn.items or {} do
		if item.halt ~= nil then item.failed = nil end
		-- omp can save a copy of a message, whose entry the writer cannot name:
		-- the block's number is then still right.
		if item.k == "text" then
			if not integer(item.block) or item.block < 1 then
				item.message, item.block = nil, nil
			elseif not entry_id(item.message) then
				item.message = nil
			end
		end
	end
	return value
end

function Feed.identity(value: Value): string
	return tostring(value.pid) .. ":" .. tostring(value.bound_at) .. ":" .. tostring(value.rev)
end

-- A feed is fresh for 1.5 heartbeats: the writer's 60 s heartbeat lands late
-- by a timer's slack and the reader's poll tick, and a boundary at 60 s made a
-- quiet working agent (one long tool call) lose its feed for a tick each
-- minute (user, 2026-11-07: "i still see the history disappear").
Feed.FRESH_S = 90
-- A pid check's answer holds this long; the next check starts at 60 s, so its
-- answer lands before the last one expires.
Feed.LIVE_S = 90

function Feed.fresh(value: any, now: number): boolean
	return type(value) == "table" and number(value.updated_at)
		and value.updated_at <= now + 1 and now - value.updated_at < Feed.FRESH_S
end

local function fingerprint(v: any): boolean
	return text(v) and #v <= 40 and string.match(v, "^%d+:%x+$") ~= nil
end

-- omp's receipt for one submission (FEED.md §4.11): the fingerprint of its
-- text (lib/actions.luau `Actions.fingerprint`), when omp got it, and what
-- became of it: `held` (queued, or about to be taken), `taken` (it is in the
-- conversation), `back` (omp is free and did not take it: it is in omp's
-- composer, or omp refused it) or `refused` (Simul sent it for another
-- session, so omp never got it: lib/send_guard.luau).
-- `via` says how it left `held` (from 0.395.0): `message`, `free`,
-- `composer` or `session`. `loose` is the fingerprint of the text's words alone (FEED.md
-- §4.11; none without words, or from an older writer).
-- `key`: only for an omp on another host, whose times lib/remote_window.luau
-- moves to this machine's: `at` as that omp wrote it. It names the row, as
-- `at` does for a local one, and stays when the clocks' difference moves.
export type Receipt = { fp: string, loose: string?, at: number, key: number?, state: string, done_at: number?, via: string? }
local RECEIPT_STATES: { [string]: boolean } = { held = true, taken = true, back = true, refused = true }
local RECEIPT_VIAS: { [string]: boolean } = { message = true, command = true, free = true, composer = true, session = true }

-- The receipts of a decoded feed file for session `session`, oldest first;
-- nil when the file is not that session's fresh feed or its writer keeps no
-- receipts (an extension from before 0.376.0). A file another pane's omp
-- wrote (two omps on one session: FEED.md `pane`) holds none of `pane`'s:
-- an empty list, so a send waits rather than counting as sent. A malformed
-- row is left out.
function Feed.receipts(value: any, session: string, now: number, pane: number?): { Receipt }?
	if type(value) ~= "table" or value.schema ~= 1 or value.writer ~= "tern-radar-feed"
		or value.session_id ~= session or not Feed.fresh(value, now) then return nil end
	if pane ~= nil and value.pane ~= nil and value.pane ~= pane then return {} end
	local sends = value.sends
	if type(sends) ~= "table" or #sends > 64 then return nil end
	local out: { Receipt } = {}
	for _, row in sends do
		if type(row) == "table" and text(row.fp) and #row.fp <= 40 and string.match(row.fp, "^%d+:%x+$") ~= nil
			and number(row.at) and text(row.state) and RECEIPT_STATES[row.state] and optional(row.done_at, number) then
			table.insert(out, { fp = string.lower(row.fp), at = row.at, key = if number(row.key) then row.key else nil, state = row.state, done_at = row.done_at,
				loose = if fingerprint(row.loose) then string.lower(row.loose) else nil,
				via = if text(row.via) and RECEIPT_VIAS[row.via] then row.via else nil })
		end
	end
	return out
end

-- What omp did with one compaction command it got (FEED.md §4.12), from
-- omp's events: `waiting` (no start yet), `running`, `done`, `cancelled`,
-- `failed` (with omp's `error` where omp gives one) or `not_started` (omp
-- refused it). `fp` and `at` are those of the input's receipt; `asked` is the
-- method the command named, `method` the one omp applied.
export type Compaction = { fp: string, at: number, key: number?, asked: string?, state: string, started_at: number?, done_at: number?, method: string?, error: string? }
local COMPACTION_STATES: { [string]: boolean } = {
	waiting = true, running = true, done = true, cancelled = true, failed = true, not_started = true,
}

-- What omp did with one `/btw <question>` (FEED.md §4.13): `waiting`,
-- `started` (omp made the topic `topic`) or `not_started` (omp refused it).
export type SideRun = { fp: string, at: number, key: number?, state: string, topic: string?, started_at: number?, qfp: string? }
local SIDE_STATES: { [string]: boolean } = { waiting = true, started = true, not_started = true }


-- A method name as omp writes it (`remote`, `snapcompact`, ...); anything
-- else reads as absent rather than reaching a label.
local function method_name(v: any): string?
	return if text(v) and #v <= 32 and string.match(v, "^[%w_%-]+$") ~= nil then string.lower(v) else nil
end

-- The rows `key` of a decoded feed file for session `session`, and when the
-- writer wrote the file (`updated_at`). Nil, nil when the file is not that
-- session's fresh feed; nil and the write time when its writer keeps no such
-- rows (an extension from before 0.395.0). Another pane's omp on the same
-- session holds none of `pane`'s: an empty list.
local function runs(value: any, key: string, session: string, now: number, pane: number?): (any, number?)
	if type(value) ~= "table" or value.schema ~= 1 or value.writer ~= "tern-radar-feed"
		or value.session_id ~= session or not Feed.fresh(value, now) then return nil, nil end
	local written: number = value.updated_at
	if pane ~= nil and value.pane ~= nil and value.pane ~= pane then return {}, written end
	local rows = value[key]
	if rows == nil then return nil, written end
	if type(rows) ~= "table" or #rows > 16 then return {}, written end
	return rows, written
end

-- The compaction runs of a decoded feed file, oldest first (return rules:
-- `runs`). A malformed row is left out. The third value is true when the
-- rows come from a 0.391.0 writer's `handoffs` list (handoff-only), else nil.
function Feed.compactions(value: any, session: string, now: number, pane: number?): ({ Compaction }?, number?, boolean?)
	local rows, written = runs(value, "compactions", session, now, pane)
	-- A 0.391.0 writer (still running until its omp restarts) wrote only
	-- `handoffs` rows `{ fp, at, state, started_at?, done_at?, error? }` with
	-- the same states: read them as compactions asked as `handoff`, so a
	-- handoff to that omp keeps its refusal and outcome.
	local legacy = false
	if rows == nil and written ~= nil and type(value.handoffs) == "table" then
		rows = if #value.handoffs > 16 then {} else value.handoffs
		legacy = true
	end
	if rows == nil then return nil, written end
	local out: { Compaction } = {}
	for _, row in rows do
		if type(row) == "table" and fingerprint(row.fp) and number(row.at) and text(row.state)
			and COMPACTION_STATES[row.state] and optional(row.started_at, number) and optional(row.done_at, number) then
			local why = if text(row.error) and row.error ~= "" then row.error else nil
			table.insert(out, { fp = string.lower(row.fp), at = row.at, key = if number(row.key) then row.key else nil,
				asked = if legacy then "handoff" else method_name(row.asked), state = row.state,
				started_at = row.started_at, done_at = row.done_at, method = if legacy then nil else method_name(row.method),
				error = if why ~= nil then Progress.clip(why, 300) else nil })
		end
	end
	return out, written, if legacy then true else nil
end

-- The side-question runs of a decoded feed file, oldest first (return
-- rules: `runs`). A malformed row is left out; a bad topic reads as absent.
function Feed.side_runs(value: any, session: string, now: number, pane: number?): ({ SideRun }?, number?)
	local rows, written = runs(value, "side_runs", session, now, pane)
	if rows == nil then return nil, written end
	local out: { SideRun } = {}
	for _, row in rows do
		if type(row) == "table" and fingerprint(row.fp) and number(row.at) and text(row.state)
			and SIDE_STATES[row.state] and optional(row.started_at, number) then
			local topic = if text(row.topic) and row.topic ~= "" and #row.topic <= 200 then row.topic else nil
			table.insert(out, { fp = string.lower(row.fp), at = row.at, key = if number(row.key) then row.key else nil, state = row.state, topic = topic, started_at = row.started_at,
				qfp = if fingerprint(row.qfp) then string.lower(row.qfp) else nil })
		end
	end
	return out, written
end

-- The live model and run start of session `session`'s fresh feed (gates as
-- `Feed.receipts`); nil otherwise, and nil for another pane's omp on the
-- same session. `model`, `role` and `effort` (the feed's `effort_configured`)
-- are validated as `Feed.validate` does.
function Feed.live_facts(value: any, session: string, now: number, pane: number): { model: string?, run_started: number?, effort: string?, role: string?, cycle_role: string?, idle_summary: boolean, picks: boolean }?
	if type(value) ~= "table" or value.schema ~= 1 or value.writer ~= "tern-radar-feed"
		or value.session_id ~= session or not Feed.fresh(value, now) then return nil end
	if value.pane ~= nil and value.pane ~= pane then return nil end
	local model = value.model
	if type(model) ~= "string" or string.match(model, "^[%w%._~/%-]+/[^%s%c]+$") == nil then model = nil end
	local effort = value.effort_configured
	if type(effort) ~= "string" or string.match(effort, "^[%w_%-]+$") == nil or #effort > 20 then effort = nil end
	local role = value.model_role
	if type(role) ~= "string" or string.match(role, "^[%w_%-]+$") == nil or #role > 40 then role = nil end
	local run = value.run
	return { model = model, run_started = if type(run) == "table" and number(run.started_at) then run.started_at else nil, effort = effort,
		role = role, cycle_role = if value.cycle_role == "fallback" then "fallback" else nil,
		idle_summary = type(value.compaction) == "table" and value.compaction.reason == "idle", picks = value.pane == pane and type(value.picks) == "table" }
end

-- `agent` of the list on the model, role and level of its omp's feed file now:
-- the list has a change some seconds later. Itself when the file cannot tell.
-- `bound_at` says which omp that is. Then whether the file has a compaction
-- that omp made while idle.
-- `woken`: when Simul asked Tern to wake the pane (epoch s). The list shows
-- the agent asleep, or with no model, for some seconds after its omp is back.
-- That omp counts once it bound the session since then: a file that the omp
-- before the sleep left does not. Only one that takes picks: keys need a pane
-- that has drawn, which the window and the list say.
function Feed.live(api: any, agent: any, now: number, woken: number?): (any, boolean)
	if agent == nil then return agent, false end
	local behind = agent.current_model == nil or agent.sleep == "asleep"
	local session = agent.omp_session or (if behind and woken ~= nil then agent.exact_session else nil)
	if session == nil or (behind and woken == nil) then return agent, false end
	local value = Feed.read_file(api, session)
	local live = Feed.live_facts(value, session, now, agent.pane)
	if live == nil or live.model == nil then return agent, false end
	if behind and not (live.picks and number(value.bound_at) and value.bound_at >= (woken :: number)) then return agent, false end
	local out = table.clone(agent)
	if behind then out.sleep, out.omp_session = nil, session end
	out.role_overrides, out.bound_at = Feed.roles(value.role_overrides), value.bound_at
	out.current_model, out.model_role, out.cycle_role, out.effort_configured = live.model, live.role, live.cycle_role, live.effort
	out.picks = if live.picks then true else nil
	return out, live.idle_summary
end

-- Whether omp's composer is empty (FEED.md §4.14): true when it holds no
-- text, false when it does, nil when unknown (a stale feed, a writer before
-- 0.395.0, omp's editor method missing, or a malformed value).
function Feed.composer(value: any, now: number): boolean?
	if not Feed.fresh(value, now) then return nil end
	local c = value.composer
	if type(c) ~= "table" or not boolean(c.empty) or not number(c.at) then return nil end
	return c.empty
end

-- What an end of this omp stops, as the restart review says it: its running
-- background jobs and subagents (FEED.md §4.6, §4.7), each by name, so a
-- change of one changes the words (window.luau `Cross.new_work` compares them).
-- A `task` job has the name of the subagent it runs and counts only without
-- that subagent's row. nil for none, or when unknown (a stale feed, or one that
-- another pane's omp on the same session wrote). Unsent text is not named: omp
-- saves it on SIGTERM and `--resume` gives it back (proven with omp 19.8.11).
function Feed.stops(value: any, now: number, pane: number?): string?
	if not Feed.fresh(value, now) or (pane ~= nil and value.pane ~= nil and value.pane ~= pane) then return nil end
	local jobs: { string }, subs: { string } = {}, {}
	local live = {}
	for _, row in value.subagents or {} do
		if row.state ~= "done" then
			table.insert(live, row)
			table.insert(subs, row.name or "subagent")
		end
	end
	-- The writer cuts long lists (omp/FEED.md §4.6, §4.7): what it left out is
	-- counted, and a list with no count may have had more.
	local cut = Subagents.cut(value)
	local maybe = cut.maybe == true
	local running = 0
	for _, row in value.jobs or {} do
		if row.status == "running" then
			running += 1
			if row.kind ~= "task" then
				table.insert(jobs, row.label)
			elseif Subagents.of(live, row) == nil then
				table.insert(subs, row.label)
			end
		end
	end
	maybe = maybe or (cut.other == nil and running >= C.LIMIT.jobs)
	local more_jobs = math.max(0, (cut.other or 0) - #jobs)
	local more_subs = math.max(0, (cut.live or 0) - #subs)
	local total = #jobs + #subs + more_jobs + more_subs
	if total == 0 then return nil end
	local parts: { string } = {}
	for _, part in { { "background job", #jobs + more_jobs }, { "subagent", #subs + more_subs } } :: { any } do
		local n = part[2]
		if n > 0 then
			table.insert(parts, (if total == 1 then "" else n .. " ") .. part[1] .. (if n == 1 then "" else "s"))
		end
	end
	return "Its " .. table.concat(parts, " and ") .. (if total == 1 then " stops: " else " stop: ")
		.. table.concat(table.move(subs, 1, #subs, #jobs + 1, table.clone(jobs)), ", ") 
		.. (if maybe then ", and maybe more" elseif more_jobs + more_subs > 0 then ", and " .. (more_jobs + more_subs) .. " more" else "")
end

-- What closing the pane of an omp that Tern shows idle ends: its open wait
-- for you, and what `Feed.stops` names; nil for nothing, or when unknown.
function Feed.ends(value: any, now: number, pane: number?): string?
	if type(value) ~= "table" then return nil end
	local work = Feed.stops(value, now, pane)
	if value.state == "waiting-for-input" and Feed.fresh(value, now) and (pane == nil or value.pane == nil or value.pane == pane) then
		return "Its question closes" .. (if work ~= nil then ". " .. work else "")
	end
	return work
end

-- omp's guesses at your next message (FEED.md §4.15), most likely first,
-- while omp's composer shows the first as its ghost (`ghost`, display text
-- from its screen): the ghost says omp still offers them, as the feed can lag
-- omp by its 2-second watch. Nil for one guess (the ghost is all there is),
-- for a stale or older feed, and when the first guess is not the ghost.
function Feed.guesses(value: any, now: number, ghost: string?): { string }?
	if ghost == nil or not Feed.fresh(value, now) then return nil end
	local p = value.prediction
	if type(p) ~= "table" or not array(p.choices, C.LIMIT.guesses, function(v: any): boolean
		return bounded(v, C.LIMIT.guess) and v ~= ""
	end) or #p.choices < 2 then
		return nil
	end
	local function plain(s: string): string
		return (string.gsub(string.gsub(s, "%s+", " "), "^ ?(.-) ?$", "%1"))
	end
	if plain(p.choices[1]) ~= plain(ghost) then return nil end
	-- The first as omp's composer shows it: the field's guess is the ghost.
	-- Copied by index: Tern's decoded arrays refuse table.clone.
	local out = { ghost }
	for i = 2, #p.choices do
		out[i] = p.choices[i]
	end
	return out
end

-- The folder of omp's status files on this machine (FEED.md §1).
function Feed.dir(api: any): string
	return api.getenv("SIMUL_FEED_DIR") or ((api.getenv("HOME") or "") .. "/.omp/run/simul")
end

-- The decoded feed file of session `session` (FEED.md §1), read through
-- `api` (`tern`: getenv, fs, json); nil when the id is not a file name, or
-- the file is missing or does not decode. Validation is the caller's.
function Feed.read_file(api: any, session: string): any?
	if string.match(session, "^[A-Za-z0-9._%-]+$") == nil then
		return nil
	end
	local ok, raw = pcall(api.fs.read, Feed.dir(api) .. "/" .. session .. ".json", 65536)
	if not ok or type(raw) ~= "string" then
		return nil
	end
	local decoded, value = pcall(api.json.decode, raw)
	return if decoded then value else nil
end

-- What the feed of `session` says about the turn of the omp in pane `pane`:
-- "idle" once omp ended it, "working" until then (also while it waits for
-- you), "gone" with no file; nil when the file cannot tell (stale, or another
-- pane's).
function Feed.turn(api: any, session: string, pane: number, now: number): string?
	local value = Feed.read_file(api, session)
	if value == nil then return "gone" end
	if type(value) ~= "table" or value.schema ~= 1 or value.writer ~= "tern-radar-feed" or value.session_id ~= session
		or not Feed.fresh(value, now) or (value.pane ~= nil and value.pane ~= pane) then
		return nil
	end
	return if value.state == "idle" then "idle" else "working"
end

-- What an agent waits for now, from its fresh feed (FEED.md `wait.ids`): the id
-- of each question, approval and plan review that is open; nil unknown.
function Feed.waits(facts: any, now: number): { string }?
	local value = if type(facts) == "table" then facts.feed else nil
	if not Feed.fresh(value, now) or value.state ~= "waiting-for-input" or type(value.wait) ~= "table" then return nil end
	return value.wait.ids
end

function Feed.obs(value: Value): any
	local cache = value.cache
	if not cache then return nil end
	-- The feed's compaction reset hides a later model switch, and the cache is
	-- per model: the context from before the compaction is not cached there.
	local reset = cache.reset
	if reset == "compaction" and value.model ~= nil and cache.model ~= nil and value.model ~= cache.model
		and value.model ~= (cache.provider or "") .. "/" .. (cache.model or "") then
		reset = "model"
	end
	return { at = cache.at, ttl = cache.ttl_measured, provider = cache.provider, model = cache.model, reset = reset }
end

-- A to-do list every task of which closed before this turn's prompt belongs
-- to an earlier turn (Progress.closed).
function Feed.stale_todo(value: Value): boolean
	local todo, started = value.todo, value.turn.started_at
	return todo ~= nil and started ~= nil and type(todo.at) == "number" and todo.at < started and Progress.closed(todo.progress)
end

function Feed.facts(value: Value, now: number, previous: C.TurnFacts?): C.TurnFacts
	local last = value.turn.last
	local todo = if value.todo ~= nil and not Feed.stale_todo(value) then value.todo else nil
	local step, current = Steps.feed(value)
	-- A steer never replaces the envelope that began the turn.
	local steers = value.turn.steers
	local start_irc = C.read_start_irc(value.turn.start_irc)
	-- An idle session with no turn holds the mark until a reply has text.
	local cleared: string? = nil
	if (last == nil or last.text == nil) and ((value.turn.started_at == nil and value.state == "idle")
		or (previous ~= nil and previous.cleared ~= nil and previous.omp_session == value.session_id)) then
		cleared = value.turn.say or ""
	end
	local facts: C.TurnFacts = {
		at = now, turn = if last then last.id else nil, turn_at = if last then last.at else nil,
		-- Only the user's abort and a failure give a stop (FEED.md
		-- `turn.last.by_user`, `turn.last.error`): omp's own aborts, an older
		-- writer's and every other stop give none.
		text = if last then last.text else nil,
		cleared = cleared,
		stop = if last ~= nil and last.stop == "aborted" and last.by_user == true then "aborted"
			elseif last ~= nil and last.stop == "error" then "error" else nil,
		error = if last ~= nil and last.stop == "error" then Failure.text(last.error) else nil,
		progress = if todo then todo.progress else nil,
		tool = current, step = step, handoffs = value.turn.hands, turn_started = value.turn.started_at,
		prompt_from = value.turn.prompt_from, start_irc = start_irc,
		prompt_env = value.turn.start_env,
		steers = if #steers > 0 then steers else nil, dialog = value.dialog, feed = value,
		omp_session = value.session_id, forked_from = C.read_forked_from(value.forked_from), lineage = C.read_lineage(value.lineage), task = value.turn.task,
		re_question = value.turn.re_question,
	}
	if value.turn.hands == nil and previous and previous.turn_started == facts.turn_started then
		facts.handoffs = previous.handoffs
	end
	if previous and facts.turn == previous.turn then facts.reason = previous.reason end
	-- The words a transcript read found for this failure (host.luau, after a
	-- detail read) stay while the feed has none.
	if facts.stop == "error" and facts.error == nil and previous and previous.stop == "error"
		and previous.turn_at == facts.turn_at then
		facts.error = previous.error
	end
	return facts
end

-- The last `/clear` on this branch, even after a new turn started. A guessed
-- match or a boundary later than the turn cannot retire another pane's work.
function Feed.reset_at(facts: C.TurnFacts): number?
	local value = facts.feed
	if facts.guessed or value == nil or facts.omp_session == nil or value.session_id ~= facts.omp_session then return nil end
	local at = value.reset_at
	return if number(at) and at <= (facts.turn_started or facts.at + 1) then at else nil
end

-- When the host read in the feed that `/clear` emptied the conversation and
-- nothing followed, else nil. A rewind to the first message leaves it empty
-- too, but Undo brings its turn back (`tree`), and a turn that failed can have
-- an end before it has an id. A transcript alone does not say as much: it can
-- be read up to the middle of what followed.
function Feed.cleared_at(facts: C.TurnFacts): number?
	local value = facts.feed
	return if value ~= nil and value.tree == nil and facts.cleared ~= nil
		and facts.turn == nil and facts.turn_at == nil and facts.turn_started == nil then facts.at else nil
end

-- What the session ran on, kept when its feed ends (C.TurnFacts.last).
function Feed.last(value: any): C.LastRun
	local context = if type(value.context) == "table" then value.context else {}
	local settings = require("./idle").read(value.idle_compaction)
	local plan = if settings ~= nil then settings.plan else nil
	return {
		model = value.model, model_role = value.model_role, cycle_role = value.cycle_role, role_overrides = value.role_overrides,
		effort = value.effort, effort_configured = value.effort_configured, keys = value.keys,
		tokens = if number(context.tokens) then context.tokens else nil, window = if number(context.window) then context.window else nil,
		images = value.images, spotlight = value.spotlight,
		compaction = value.compaction, compact_server = if plan ~= nil then plan.server else nil,
		thresholds = C.read_context_thresholds(context.thresholds),
		picks = if value.picks == true then value.pane else nil, pid = value.pid,
	}
end

-- `facts` once their feed ended, in a pane that runs `session` now. They stand
-- until a transcript read replaces them. None is read for a remote agent, so
-- what it waited for goes at once: its star would stand still for good.
function Feed.ended(facts: C.TurnFacts, session: string?, remote: boolean): C.TurnFacts
	local out: C.TurnFacts = require("./kv").shallow(facts)
	if facts.feed ~= nil and facts.omp_session == session then out.last = Feed.last(facts.feed) end
	out.feed = nil
	if remote and out.step ~= nil and out.step.waits ~= nil then out.tool, out.step = nil, nil end
	return out
end

-- The facts as they are stored for a pane whose link is `path`, found `via`:
-- marked `guessed` when only the pane's folder matched it, and without `last`
-- when the transcript is another session's (until its first read, the pane
-- still has the old one's facts).
function Feed.kept(facts: C.TurnFacts, path: string?, via: string?): C.TurnFacts
	local out = facts
	if (via == "cwd" or via == "ambiguous") and out.guessed ~= true then
		out = table.clone(out)
		out.guessed = true
	end
	if out.last == nil or path == nil then return out end
	local session = Feed.session_id(path)
	if session == nil or session == out.omp_session then return out end
	out = table.clone(out)
	out.last = nil
	return out
end

-- A token count the way omp writes its context window (pi-utils formatNumber):
-- "999", "1.5K", "200K", "1M", "1.5M". The feed sends the bare number
-- (1000000), which ran wide on the context line (user, 2026-11-06: "the
-- total size should be fewer chars, ie 1M"). Unlike formatNumber, a count
-- that would round to 1000 of one unit reads in the next: 999,600 is 1M,
-- not 1000K.
function Feed.compact(n: number): string
	local function trim1(x: number): string
		local s = string.format("%.1f", x)
		return if string.sub(s, -2) == ".0" then string.sub(s, 1, -3) else s
	end
	if n < 999.5 then return tostring(math.floor(n + 0.5)) end
	if n < 1e4 then return trim1(n / 1e3) .. "K" end
	if n < 999.5e3 then return tostring(math.floor(n / 1e3 + 0.5)) .. "K" end
	if n < 1e7 then return trim1(n / 1e6) .. "M" end
	if n < 999.5e6 then return tostring(math.floor(n / 1e6 + 0.5)) .. "M" end
	return trim1(n / 1e9) .. "B"
end

-- `window` is omp's raw window; `polled` says the writer polls usage
-- (`context.at`, 0.395.0), so a `/shake` reaches it without an event.
function Feed.context(value: any, now: number): { value: number, label: string?, total: string?, thresholds: C.ContextThresholds?, window: number?, polled: boolean }?
	if not Feed.fresh(value, now) or type(value.context) ~= "table" then return nil end
	local context = value.context
	if not number(context.percent) then return nil end
	return { value = math.clamp(context.percent / 100, 0, 1),
		label = if number(context.tokens) then tostring(context.tokens) else nil,
		total = if number(context.window) and context.window > 0 then Feed.compact(context.window) else nil,
		thresholds = C.read_context_thresholds(context.thresholds),
		window = if number(context.window) then context.window else nil, polled = number(context.at) }
end

function Feed.state(value: any, reported: string?, now: number): string
	if reported ~= nil and reported ~= "" and reported ~= "unknown" and reported ~= "unreported" then return reported end
	if Feed.fresh(value, now) then
		if value.state == "waiting-for-input" then return "waiting_input" end
		if value.state == "working" or value.state == "idle" then return value.state end
	end
	return reported or "unknown"
end

-- When the feed's state began, if the feed is fresh and reports `state`: a
-- dialog it does not name leaves it `working` while Tern says `waiting_input`,
-- and its time then is the turn's, not the question's.
function Feed.state_since(value: any, state: string, now: number): number?
	return if Feed.state(value, nil, now) == state and number(value.state_since) then value.state_since else nil
end

-- Tern's `working` that omp never began. Tern lists an agent as working from
-- the moment it hands omp a prompt until omp ends a turn, so a prompt omp
-- refuses before any turn starts leaves the agent working in Tern's list for
-- good (the user's live Tern, 2026-11-14: omp's OAuth refresh got a 403 at
-- 16:12:03 and the pane showed `No API key found for anthropic`; Tern 0.9.20
-- still listed it as working two hours later, its tab not busy, and the
-- card sat in the working lane on the last turn's text). omp's feed writes
-- `working` the moment a turn starts. A fresh feed that has said idle since
-- before Tern's working began, and was written again UNSTARTED_S or more
-- after it, shows that no turn started: the agent is idle. A turn that ends
-- and starts again (`state_since` after the start) and a compaction or retry
-- keep Tern's word. The start is when this VM first saw the working, so after
-- a reload the correction waits for the feed's next write. A corrected idle
-- is stored as `unstarted` (`simul.track`): a new VM (a move, a reload, a
-- reopened window) that gets that spell as `stored` keeps it while the feed
-- has been idle since before it, so a dismissal of it stays.
--
-- Tern still lists the agent as working, and an `ask` to a pane that Tern
-- holds a prompt for is refused (Tern 0.9.10, docs/guide/replying.md: steer and follow-up), so
-- a reply to it goes through omp's composer (`Feed.unstarted`,
-- lib/actions.luau).
Feed.UNSTARTED_S = 30
type Spell = { from: number, unstarted: boolean }
local spells: { [number]: Spell } = {}
-- The panes whose omp refused a prompt meant for another session
-- (lib/send_guard.luau): Tern waits for a turn that never comes.
local refusals: { [number]: number } = {}

function Feed.refused(pane: number, at: number)
	refusals[pane] = math.max(refusals[pane] or 0, at)
end

function Feed.settle(pane: number, value: any, reported: string?, now: number, stored: { state: string, at: number, unstarted: boolean? }?): string
	if reported ~= "working" then
		spells[pane], refusals[pane] = nil, nil
		return Feed.state(value, reported, now)
	end
	local fresh = Feed.fresh(value, now)
	-- The receipt can precede the host's first look at the new session. A
	-- heartbeat of the old working spell is not a new turn. A run can also
	-- start and finish between two looks.
	local refused = refusals[pane]
	if refused ~= nil and fresh and ((value.state ~= "idle" and number(value.state_since) and value.state_since > refused)
		or (type(value.run) == "table" and number(value.run.started_at) and value.run.started_at > refused)) then
		refusals[pane] = nil
	end
	local spell = spells[pane]
	if spell == nil then
		spell = { from = now, unstarted = false }
		spells[pane] = spell
	end
	if stored ~= nil and stored.state == "idle" and stored.unstarted and fresh
		and number(value.state_since) and value.state_since <= stored.at then
		spell.from = math.min(spell.from, value.state_since)
	end
	spell.unstarted = fresh and value.state == "idle" and not value.compacting and not value.retrying
		and (refusals[pane] ~= nil
			or number(value.state_since) and value.state_since <= spell.from and value.updated_at >= spell.from + Feed.UNSTARTED_S)
	return if spell.unstarted then "idle" else "working"
end

-- Whether the last `Feed.settle` of the pane read Tern's `working` as a
-- prompt omp never began.
function Feed.unstarted(pane: number): boolean
	local spell = spells[pane]
	return spell ~= nil and spell.unstarted
end

-- omp's model roles, keybindings and role order on this machine, from the
-- published facts by pane: each from the most recently started omp that
-- carries it (its `bound_at`, then its session id), never the most recently
-- written: two omps that read different keybindings at their starts would
-- take turns otherwise. An omp on another host (`remote`, lib/remote_feed.luau)
-- has that host's settings and does not count.
function Feed.machine_settings(panes: { [any]: any }, now: number): (any, any, any)
	local roles: any, keys: any, cycle: any = nil, nil, nil
	local roles_rank, keys_rank, cycle_rank = "", "", ""
	for _, facts in panes do
		local feed = facts.feed
		if Feed.fresh(feed, now) and type(feed.bound_at) == "number" and feed.remote ~= true then
			local rank = string.format("%020.3f", feed.bound_at) .. tostring(feed.session_id)
			if feed.roles ~= nil and rank > roles_rank then roles, roles_rank = feed.roles, rank end
			if feed.keys ~= nil and rank > keys_rank then keys, keys_rank = feed.keys, rank end
			if feed.cycle ~= nil and rank > cycle_rank then cycle, cycle_rank = feed.cycle, rank end
		end
	end
	return roles, keys, cycle
end

function Feed.new(io: IO)
	local entries: { [string]: Entry } = {}
	local reader = {}
	local restored, restore_ok = false, true
	local clock = 0

	local function restore(now: number)
		if restored then return end
		restored = true
		if io.load_liveness == nil and io.save_liveness == nil then return end
		if io.load_liveness == nil or io.save_liveness == nil then restore_ok = false; return end
		local ok, record = pcall(io.load_liveness)
		if not ok then restore_ok = false; return end
		if record == nil then return end
		if type(record) ~= "table" or record.schema ~= 1 or type(record.sessions) ~= "table" then
			restore_ok = false
			return
		end
		local count = 0
		for _ in record.sessions do
			count += 1
			if count > 1024 then restore_ok = false; return end
		end
		for path, saved in record.sessions do
			if type(path) ~= "string" or #path > 4096 or Feed.session_id(path) == nil
				or type(saved) ~= "table" or type(saved.writer) ~= "string" or #saved.writer > 80
				or not number(saved.checked) or saved.checked > now + 1 or now - saved.checked >= 60 then continue end
			local pidText, boundText = string.match(saved.writer, "^(%d+):([%d%.]+)$")
			local pid, bound = tonumber(pidText), tonumber(boundText)
			if not integer(pid) or pid == 0 or not number(bound) or bound > saved.checked + 1
				or saved.writer ~= tostring(pid) .. ":" .. tostring(bound) then continue end
			if saved.live ~= nil or saved.alive_at ~= nil then
				if not boolean(saved.live) or saved.alive_at ~= saved.checked then continue end
			end
			-- Restore only the validated fields, never a past reader's active state.
			entries[path] = { writer = saved.writer, checked = saved.checked,
				live = saved.live, alive_at = saved.alive_at, active = false, generation = 0 }
		end
	end

	local function checkpoint(): boolean
		if io.save_liveness == nil then return true end
		local sessions, count = {}, 0
		for path, entry in entries do
			if entry.checked == nil or clock - entry.checked >= 60 then continue end
			count += 1
			if count > 1024 or #path > 4096 then return false end
			-- An answer older than this attempt stays in memory only: a restore
			-- accepts an answer from its own check.
			local own = entry.alive_at ~= nil and entry.alive_at == entry.checked
			sessions[path] = { writer = entry.writer, checked = entry.checked,
				live = if own then entry.live else nil, alive_at = if own then entry.alive_at else nil }
		end
		local ok = pcall(io.save_liveness, { schema = 1, sessions = sessions })
		return ok
	end

	local function load(path: string, now: number): Entry
		local entry = entries[path]
		if not entry then
			entry = { active = false, generation = 0 } :: Entry
			entries[path] = entry
		end
		if entry.attempt == now then return entry end
		entry.attempt, entry.candidate = now, nil
		local id = Feed.session_id(path)
		if not id then return entry end
		local ok, raw = pcall(io.read, io.dir .. "/" .. id .. ".json", 65536)
		if not ok or type(raw) ~= "string" or #raw > 65536 then return entry end
		-- An idle omp writes about once a minute: the same bytes hold the value
		-- they held at the last read (no reader changes it), only older now.
		local value: Value? = if raw == entry.raw then entry.good else nil
		if value == nil then
			local decoded, parsed = pcall(io.decode, raw)
			if not decoded then return entry end
			value = Feed.validate(parsed, path)
		end
		if not value or value.updated_at > now + 1 or now - value.updated_at > 120 then return entry end
		local old = entry.good
		if old then
			if value.pid == old.pid and value.bound_at == old.bound_at then
				if value.rev < old.rev or value.seq < old.seq or value.updated_at < old.updated_at then return entry end
			elseif value.bound_at <= old.bound_at
				and (value.pid == old.pid or value.updated_at - old.updated_at < Feed.FRESH_S) then
				-- An older writer of the same session (two panes) returns only
				-- once the newer one is silent.
				return entry
			end
		end
		local writer = tostring(value.pid) .. ":" .. tostring(value.bound_at)
		if old == nil and entry.writer ~= nil and entry.writer ~= writer then
			local _, boundText = string.match(entry.writer, "^(%d+):([%d%.]+)$")
			local bound = tonumber(boundText)
			if bound ~= nil and value.bound_at <= bound and value.updated_at - (entry.checked or now) < Feed.FRESH_S then return entry end
		end
		if entry.writer ~= writer then
			entry.writer = writer
			entry.generation += 1
			-- Another process: checked at the next poll, not a minute after the
			-- last one's check. A pane that wakes shows its feed at once.
			entry.live, entry.alive_at, entry.checked = nil, nil, nil
		end
		if raw ~= entry.raw then entry.raw, entry.good, entry.key = raw, value, Feed.identity(value) end
		entry.candidate = value
		return entry
	end

	-- How many sessions the reader holds an entry for (the tests read it).
	function reader:count(): number
		local count = 0
		for _ in entries do count += 1 end
		return count
	end

	function reader:alive(path: string, now: number): boolean?
		local entry = entries[path]
		if not entry or not entry.active or entry.alive_at == nil or now - entry.alive_at >= Feed.LIVE_S then return nil end
		return entry.live
	end

	-- The html of ask call `call` of the session whose transcript is `path`,
	-- from its form file (FEED.md §4.10); nil when the file is missing, holds
	-- another call, or does not read.
	function reader:ask(path: string, call: string): string?
		local id = Feed.session_id(path)
		if id == nil then return nil end
		local ok, raw = pcall(io.read, io.dir .. "/" .. id .. ".ask", Feed.ASK_BYTES)
		if not ok or type(raw) ~= "string" then return nil end
		local decoded, value = pcall(io.decode, raw)
		if not decoded or type(value) ~= "table" or value.schema ~= 1 or value.session_id ~= id
			or value.call ~= call or type(value.html) ~= "string" then return nil end
		return value.html
	end

	-- The session file that the omp of `pane` writes now, when it changed its
	-- session (`/new`, `/resume`, a branch) and Tern still names `path`: omp
	-- wrote the new session's feed and then removed that of `path` (FEED.md §1).
	-- Nil when the feed of `path` is there, or no feed takes its place. The
	-- process is the one that was alive a moment ago, so its answer goes along.
	function reader:successor(path: string, pane: number, now: number): string?
		local old = entries[path]
		local id = Feed.session_id(path)
		if io.list == nil or id == nil or old == nil or old.good == nil or old.live ~= true then return nil end
		local there, held = pcall(io.read, io.dir .. "/" .. id .. ".json", 65536)
		if there and type(held) == "string" then return nil end
		local ok, names = pcall(io.list, io.dir)
		if not ok or type(names) ~= "table" then return nil end
		local best: Value? = nil
		for _, name in names do
			if type(name) ~= "string" or string.match(name, "^[^%.].*%.json$") == nil then continue end
			local read, raw = pcall(io.read, io.dir .. "/" .. name, 65536)
			-- Decoded only when it names the process: a folder can hold many.
			if not read or type(raw) ~= "string" or string.find(raw, string.format("\"pid\":%d[^%%d]", old.good.pid)) == nil then continue end
			local decoded, parsed = pcall(io.decode, raw)
			local file = if decoded and type(parsed) == "table" then parsed.session_file else nil
			local value = if type(file) == "string" then Feed.validate(parsed, file) else nil
			if value ~= nil and value.pid == old.good.pid and value.pane == pane and value.session_file ~= path
				and Feed.fresh(value, now) and (best == nil or value.updated_at > best.updated_at) then
				best = value
			end
		end
		if best == nil then return nil end
		local to = best.session_file
		local entry = load(to, now)
		if entry.candidate == nil then return nil end
		entry.active, entry.live, entry.alive_at, entry.checked = true, old.live, old.alive_at, old.checked
		return to
	end

	function reader:read(path: string, now: number): (Value?, string?)
		local entry = load(path, now)
		if entry.candidate and Feed.fresh(entry.candidate, now) and self:alive(path, now) == true then
			return entry.candidate, entry.key
		end
		return nil, nil
	end

	-- `ready`: whether a look at the process of `path` can answer now (nil: any
	-- can); one that cannot must not use up the minute until the next.
	function reader:poll(paths: { string }, now: number, ready: ((path: string) -> boolean)?)
		clock = now
		restore(now)
		local present: { [string]: boolean } = {}
		local pending: { { entry: Entry, generation: number, pid: number } } = {}
		local pids, seen = {}, {}
		for _, path in paths do
			if present[path] then continue end
			present[path] = true
			local entry = load(path, now)
			entry.active = true
			if not restore_ok or not entry.candidate or (entry.checked ~= nil and now - entry.checked < 60) then continue end
			if ready ~= nil and not ready(path) then continue end
			-- The last answer holds while this check runs (Feed.LIVE_S).
			entry.checked = now
			local pid = entry.candidate.pid
			table.insert(pending, { entry = entry, generation = entry.generation, pid = pid })
			if not seen[pid] then
				seen[pid] = true
				table.insert(pids, tostring(pid))
			end
		end
		for path, entry in entries do
			if present[path] then continue end
			if entry.active then
				entry.active = false
				entry.generation += 1
				entry.live, entry.alive_at = nil, nil
			end
			-- A session this poll no longer lists keeps its entry only for the checkpoint
			-- window (its cadence survives a quick return); then it drops, with its payload.
			if entry.checked == nil or now - entry.checked >= 60 then entries[path] = nil end
		end
		if #pids == 0 then return end
		-- Persist the attempt before spawning, including attempts that later fail.
		if not checkpoint() then return end
		pcall(io.run, { "/bin/ps", "-p", table.concat(pids, ","), "-o", "pid=" }, { timeout_ms = 2000 }, function(result)
			-- ps exits 1 when no requested process exists. Other failures prove nothing.
			if type(result) ~= "table" or result.timed_out == true or type(result.stdout) ~= "string"
				or (result.status ~= 0 and result.status ~= 1) then return end
			local live: { [number]: boolean } = {}
			for token in string.gmatch(result.stdout, "%S+") do
				local pid = tonumber(token)
				if not pid or not integer(pid) or not seen[pid] then return end
				live[pid] = true
			end
			if result.status == 1 and (next(live) ~= nil or result.stderr ~= "") then return end
			local changed = false
			for _, item in pending do
				local entry = item.entry
				if entry.active and entry.generation == item.generation and entry.checked == now
					and (entry.live ~= (live[item.pid] == true) or entry.alive_at ~= now) then
					entry.live, entry.alive_at = live[item.pid] == true, now
					changed = true
				end
			end
			if changed and not checkpoint() then
				for _, item in pending do
					local entry = item.entry
					if entry.generation == item.generation and entry.checked == now then
						entry.live, entry.alive_at = nil, nil
					end
				end
			end
		end)
	end

	return reader
end

return Feed
