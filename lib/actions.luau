--!strict
-- Window-side actions for one roster (wave 2, Actions slice). Reads the block's
-- outbox, checks identity and state again, acts, and writes acks with durable
-- dispatch records (lib/contracts.luau). Acts: jump, dismiss, send
-- (cx.agents:ask; never to waiting_input), interrupt, close (cx.agents:stop),
-- start (cx.agents:start, then cx.layout:move_to_new_tab into the project's
-- session without focus), unpark, restart, full text, settings, refresh.
--
-- The module is pure apart from the callbacks in `Ctx`; it keeps only a little
-- memory per window half (what it already asked, the text of a send that waits
-- for its `ask`, the acks it made). A reload gives a new half and new memory, so
-- nothing here survives it: the dispatch records in the acks do.

local C = require("./contracts")

local Actions = {}

-- The calls that reach agents and panes. The window builds them from the
-- callback's fresh `cx` (cx.agents:ask, transcript, interrupt, stop, start;
-- cx.layout:move_to_new_tab; the listed agent's `delivery_error`), or from
-- fixture.verbs in the fixture. A call that raises returns false and the error.
export type Verbs = {
	ask: (cx: any, pane: number, text: string) -> (boolean, string?),
	transcript: (cx: any, pane: number, last: number) -> { { role: string, text: string } }?,
	interrupt: (cx: any, pane: number) -> (boolean, string?),
	stop: (cx: any, pane: number) -> (boolean, string?),
	start: (cx: any, prompt: string, cwd: string) -> (number?, string?),
	move_to_new_tab: (cx: any, pane: number, session: number?) -> (boolean, string?),
	delivery_error: (cx: any, pane: number) -> string?,
}

export type Ctx = {
	window: string,
	gen: string, -- this window half's OWNER token
	now: number,
	roster_pane: number,
	agents: { any }, -- this poll's radar.Agent rows (after radar.pairs)
	project_sessions: { [string]: number }?, -- cwd -> the session holding most of its agents
	verbs: Verbs,
	-- The window's own 0.13 verbs, which the matching acts call:
	jump: (cx: any, pane: number, session: number?) -> (),
	dismiss: (cx: any, pane: number) -> (),
	restart: (cx: any, panes: { number }) -> (),
	unpark: (cx: any, pane: number) -> boolean,
	settings: (cx: any, name: string, value: any) -> (),
	refresh: (cx: any) -> (),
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
-- twelve fingerprints is about 700. The check runs before the effect, so the
-- effect never happens for an ack the key could not hold.
local ACK_RESERVE = 1536

-- Memory of this window half ----------------------------------------------------

-- Dispatches this half has called `ask` for (by draft id).
local asked: { [string]: boolean } = {}
-- The text of a send between its `sending` ack and its `ask`; the dispatch
-- record holds only a fingerprint.
local pending_text: { [string]: string } = {}
-- The ack made for each record, so a record whose ack did not reach the key (a
-- failed write) gets the same ack again, never a second effect.
local memo: { [string]: C.Ack } = {}

-- Forgets everything, as a reload does.
function Actions.reset()
	asked, pending_text, memo = {}, {}, {}
end

-- Fingerprints -----------------------------------------------------------------

local HASH_HEAD = 2048

-- FNV-1a over the bytes. The multiply by 16777619 (2^24 + 403) is split so every
-- product stays below 2^53.
local function hash(text: string, from: number, to: number): number
	local h = 2166136261
	for i = from, to do
		local x = bit32.bxor(h, string.byte(text, i))
		h = (bit32.lshift(x, 24) + x * 403) % 4294967296
	end
	return h
end

local function trim(text: string): string
	return (string.gsub(string.gsub(text, "^%s+", ""), "%s+$", ""))
end

-- A short fingerprint of a text: its length and a hash. Surrounding whitespace
-- does not count (the transcript may trim what was sent). A long text hashes its
-- first and last 2048 bytes, so the call stays cheap in the window's 50 ms.
function Actions.fingerprint(text: string): string
	local body = trim(text)
	local n = #body
	local h: number
	if n <= 2 * HASH_HEAD then
		h = hash(body, 1, n)
	else
		h = (hash(body, 1, HASH_HEAD) * 31 + hash(body, n - HASH_HEAD + 1, n)) % 4294967296
	end
	return string.format("%d:%08x", n, h)
end

local function user_fingerprints(messages: { Message }): { string }
	local out = {}
	for _, message in messages do
		if message.role == "user" and type(message.text) == "string" then
			table.insert(out, Actions.fingerprint(message.text))
		end
	end
	return out
end

-- Whether the user messages now show `text_fp` as new after `baseline` (lists
-- aligned by their overlap); nil when that cannot be told (no overlap).
function Actions.delivered(baseline: { string }?, users: { string }, text_fp: string): boolean?
	if baseline == nil then
		return nil
	end
	local old, new = #baseline, #users
	-- The old list's tail is the new list's head, as far as the 12-message
	-- window kept it; the longest such overlap is the right one when a text
	-- repeats. An empty old list overlaps with nothing and every message is new.
	local overlap = 0
	if old > 0 then
		local found = false
		for n = math.min(old, new), 1, -1 do
			local same = true
			for i = 1, n do
				if baseline[old - n + i] ~= users[i] then
					same = false
					break
				end
			end
			if same then
				overlap, found = n, true
				break
			end
		end
		if not found then
			return nil
		end
	end
	for i = overlap + 1, new do
		if users[i] == text_fp then
			return true
		end
	end
	return false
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

-- A send goes only to an agent at its prompt.
local NOT_IDLE: { [string]: string } = {
	waiting_input = "answer in its pane",
	working = "the agent is working",
	exited = "the agent has exited",
	parked = "the agent is parked",
}

-- Acks -------------------------------------------------------------------------

local function find_agent(ctx: Ctx, pane: number?): any?
	if pane == nil then
		return nil
	end
	for _, agent in ctx.agents do
		if agent.pane == pane then
			return agent
		end
	end
	return nil
end

local function make_ack(ctx: Ctx, status: C.Status, detail: string?): C.Ack
	return { status = status, gen = ctx.gen, at = ctx.now, detail = detail }
end

local function copy_dispatch(d: C.Dispatch): C.Dispatch
	return {
		draft = d.draft,
		pane = d.pane,
		identity = d.identity,
		text_fp = d.text_fp,
		baseline = d.baseline,
		deadline = d.deadline,
		gen = d.gen,
		state = d.state,
	}
end

-- The acks table to work on: a copy of the valid one, else an empty one. The
-- ack records stay shared until a step replaces one (they are never mutated).
local function working(acks: C.Acks?, ctx: Ctx): C.Acks
	local out: C.Acks = { schema = C.SCHEMA, window = ctx.window, gen = ctx.gen, acks = {} }
	if acks ~= nil and acks.schema == C.SCHEMA and type(acks.acks) == "table" then
		for id, ack in acks.acks do
			out.acks[id] = ack
		end
	end
	return out
end

-- Approximate encoded size: enough to keep the key inside its budget.
local function size(value: any): number
	local kind = type(value)
	if kind == "string" then
		return #value + 2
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
	return total - (size("text") + size(text) + 2), #text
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

-- Splits a message list into the last assistant message's text, cut at the limit.
local function last_assistant(messages: { Message }): (string?, boolean)
	for i = #messages, 1, -1 do
		local message = messages[i]
		if message.role == "assistant" and type(message.text) == "string" and trim(message.text) ~= "" then
			local text = message.text
			local limit = C.LIMIT.full_text
			local chars = utf8.len(text)
			if chars == nil then
				if #text <= limit then
					return text, false
				end
				return string.sub(text, 1, limit), true
			end
			if chars <= limit then
				return text, false
			end
			return string.sub(text, 1, utf8.offset(text, limit + 1) - 1), true
		end
	end
	return nil, false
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
	local agent = find_agent(ctx, record.pane)
	local ok, reason = Actions.identity_ok(agent, identity)
	if not ok then
		return make_ack(ctx, "not_sent", reason)
	end
	local blocked = NOT_IDLE[agent.state]
	if blocked ~= nil then
		return make_ack(ctx, "not_sent", blocked)
	end
	if agent.state ~= "idle" then
		return make_ack(ctx, "not_sent", "the agent changed")
	end

	-- A failed read is nil, never an empty list: nil can prove nothing later.
	local before = ctx.verbs.transcript(cx, record.pane, C.TIME.receipt_last)
	local draft = if payload ~= nil and type(payload.draft) == "string" then payload.draft else record.id
	local dispatch: C.Dispatch = {
		draft = draft,
		pane = record.pane,
		identity = identity,
		text_fp = Actions.fingerprint(text),
		baseline = if before ~= nil then user_fingerprints(before) else nil,
		deadline = ctx.now + C.TIME.receipt_timeout_s,
		gen = ctx.gen,
		state = "sending",
	}
	pending_text[draft] = text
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
		text, was_cut = last_assistant(messages)
	end
	if text == nil then
		return make_ack(ctx, "failed", "unavailable")
	end
	local ack = make_ack(ctx, "done", if was_cut then "cut" else nil)
	ack.text = text
	return ack
end

local function act_start(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local payload = record.payload
	local cwd = if payload ~= nil then payload.cwd else nil
	local prompt = if payload ~= nil then payload.prompt else nil
	if type(cwd) ~= "string" or cwd == "" or type(prompt) ~= "string" or trim(prompt) == "" then
		return make_ack(ctx, "failed", "needs a directory and a prompt")
	end
	local pane, err = ctx.verbs.start(cx, prompt, cwd)
	if pane == nil then
		return make_ack(ctx, "failed", err or "could not start")
	end
	-- `start` opens the tab in the session the user is in; the project's own
	-- session gets it without a switch of his view. A failed move leaves a
	-- started agent, which is still a success.
	local session = if ctx.project_sessions ~= nil then ctx.project_sessions[cwd] else nil
	if session ~= nil then
		ctx.verbs.move_to_new_tab(cx, pane, session)
	end
	return make_ack(ctx, "done", tostring(pane))
end

local function act_guarded(cx: any, record: C.Action, ctx: Ctx, verb: (any, number) -> (boolean, string?)): C.Ack
	local identity = record.identity
	if record.pane == nil or identity == nil or identity.pane ~= record.pane then
		return make_ack(ctx, "refused", "the agent changed")
	end
	local ok, reason = Actions.identity_ok(find_agent(ctx, record.pane), identity)
	if not ok then
		return make_ack(ctx, "refused", reason)
	end
	local worked, err = verb(cx, record.pane)
	return verb_ack(ctx, worked, err)
end

local function act(cx: any, record: C.Action, ctx: Ctx): C.Ack
	local kind = record.act
	local pane = record.pane
	local payload = record.payload
	if kind == "send" then
		return act_send(cx, record, ctx)
	elseif kind == "text" then
		return act_text(cx, record, ctx)
	elseif kind == "start" then
		return act_start(cx, record, ctx)
	elseif kind == "interrupt" then
		return act_guarded(cx, record, ctx, ctx.verbs.interrupt)
	elseif kind == "close" then
		return act_guarded(cx, record, ctx, ctx.verbs.stop)
	elseif kind == "refresh" then
		return call(ctx, function()
			ctx.refresh(cx)
		end)
	elseif kind == "settings" then
		local name = if payload ~= nil then payload.name else nil
		if type(name) ~= "string" then
			return make_ack(ctx, "failed", "no setting named")
		end
		local value = if payload ~= nil then payload.value else nil
		return call(ctx, function()
			ctx.settings(cx, name, value)
		end)
	elseif kind == "restart" then
		local panes = if payload ~= nil then payload.panes else nil
		if type(panes) ~= "table" then
			return make_ack(ctx, "failed", "no panes named")
		end
		return call(ctx, function()
			ctx.restart(cx, panes)
		end)
	elseif pane == nil then
		return make_ack(ctx, "failed", "no pane named")
	elseif kind == "jump" then
		local agent = find_agent(ctx, pane)
		return call(ctx, function()
			ctx.jump(cx, pane :: number, if agent ~= nil then agent.session else nil)
		end)
	elseif kind == "dismiss" then
		return call(ctx, function()
			ctx.dismiss(cx, pane :: number)
		end)
	elseif kind == "unpark" then
		return call(ctx, function()
			return ctx.unpark(cx, pane :: number)
		end, "could not bring it back")
	end
	return make_ack(ctx, "refused", "unknown action")
end

-- Handles the outbox's new records; returns the acks to write and whether they
-- differ from `acks`. A record runs at most once: its ack is remembered, so a
-- record whose ack did not reach the key gets the same ack again, and a
-- dispatched send is never sent again (a reload adopts it read-only).
function Actions.handle(cx: any, outbox: C.Outbox?, acks: C.Acks?, ctx: Ctx): (C.Acks, boolean)
	local out = working(acks, ctx)
	local map = out.acks
	if outbox ~= nil and outbox.schema ~= C.SCHEMA then
		return out, acks ~= nil and stale_header(acks, ctx)
	end
	local records: { C.Action } = if outbox ~= nil then outbox.records else {}
	local live: { [string]: boolean } = {}
	for _, record in records do
		live[record.id] = true
	end

	local changed = acks ~= nil and stale_header(acks, ctx)
	local box_gen = if outbox ~= nil then outbox.gen else ""
	-- The block consumed a final ack once its record left the outbox.
	for id, ack in map do
		if FINAL[ack.status] and not live[id] then
			map[id] = nil
			changed = true
		end
	end
	for id in memo do
		if not live[id] then
			memo[id] = nil
		end
	end
	local drafts: { [string]: boolean } = {}
	for _, ack in map do
		if ack.dispatch ~= nil then
			drafts[ack.dispatch.draft] = true
		end
	end
	for draft in asked do
		if not drafts[draft] then
			asked[draft] = nil
		end
	end

	local count, bytes, texts = usage(map)
	for _, record in records do
		if record.gen ~= box_gen or map[record.id] ~= nil then
			continue
		end
		local remembered = memo[record.id]
		if remembered ~= nil then
			map[record.id] = remembered
			changed = true
			count += 1
			continue
		end
		-- A full key makes new records wait unhandled (in order); the block
		-- keeps them, and they are acked when room comes back.
		if count >= C.LIMIT.ack_records or bytes + ACK_RESERVE > C.LIMIT.ack_bytes then
			break
		end
		if record.act == "text" and texts > 0 then
			break
		end
		local ack: C.Ack
		if ctx.now - record.at > C.TIME.action_expiry_s then
			ack = make_ack(ctx, "refused", "expired")
		else
			ack = act(cx, record, ctx)
		end
		map[record.id] = ack
		memo[record.id] = ack
		changed = true
		count += 1
		local base, text = ack_sizes(ack)
		bytes += base
		if text > 0 then
			texts += 1
		end
	end
	return out, changed
end

-- Calls `ask` for each send this half wrote as `sending` and has not asked yet
-- (run it after the window wrote handle's acks), and moves it to `queued`, or to
-- `failed` with the error. A dispatch from another generation is never asked.
function Actions.dispatch(cx: any, acks: C.Acks, ctx: Ctx): (C.Acks, boolean)
	local out = working(acks, ctx)
	local changed = stale_header(acks, ctx)
	local ids: { string } = {}
	for id, ack in out.acks do
		local d = ack.dispatch
		if d ~= nil and d.state == "sending" and d.gen == ctx.gen and not asked[d.draft] then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	for _, id in ids do
		local ack = out.acks[id]
		local d = copy_dispatch(ack.dispatch :: C.Dispatch)
		-- Remembered before the call: whatever happens next, it is asked once.
		asked[d.draft] = true
		local text = pending_text[d.draft]
		pending_text[d.draft] = nil
		local ok: boolean, err: string?
		if text == nil then
			ok, err = false, "the text is gone"
		else
			ok, err = ctx.verbs.ask(cx, d.pane, text)
		end
		d.state = if ok then "queued" else "failed"
		local replaced: C.Ack = { status = d.state, gen = ctx.gen, at = ctx.now, detail = if ok then nil else (err or "failed"), dispatch = d }
		out.acks[id] = replaced
		memo[id] = nil
		changed = true
	end
	return out, changed
end

-- One receipt step: checks at most one pending dispatch against the transcript
-- (Contracts.TIME.receipt_last messages); returns the acks to write and whether
-- they differ. The dispatch checked longest ago goes first, so one slow receipt
-- never starves the others.
function Actions.tick(cx: any, acks: C.Acks, ctx: Ctx): (C.Acks, boolean)
	local out = working(acks, ctx)
	local changed = stale_header(acks, ctx)
	local pick: string? = nil
	for id, ack in out.acks do
		local d = ack.dispatch
		if d == nil then
			continue
		end
		-- A `sending` dispatch of this half waits for its own `ask`.
		local pending = d.state == "queued" or d.state == "confirming" or (d.state == "sending" and (d.gen ~= ctx.gen or asked[d.draft] == true))
		if pending then
			local best = if pick ~= nil then out.acks[pick] else nil
			if best == nil or ack.at < best.at or (ack.at == best.at and id < (pick :: string)) then
				pick = id
			end
		end
	end
	if pick == nil then
		return out, changed
	end

	local ack = out.acks[pick]
	local d = copy_dispatch(ack.dispatch :: C.Dispatch)
	local messages = ctx.verbs.transcript(cx, d.pane, C.TIME.receipt_last)
	local seen: boolean? = nil
	if messages ~= nil then
		seen = Actions.delivered(d.baseline, user_fingerprints(messages), d.text_fp)
	end
	local detail: string? = nil
	if seen == true then
		d.state = "sent"
	else
		local err = ctx.verbs.delivery_error(cx, d.pane)
		if type(err) == "string" then
			d.state, detail = "not_delivered", err
		elseif ctx.now >= d.deadline then
			d.state = "unconfirmed"
		else
			d.state = "confirming"
		end
	end
	out.acks[pick] = { status = d.state, gen = ctx.gen, at = ctx.now, detail = detail, dispatch = d }
	return out, true
end

return Actions
