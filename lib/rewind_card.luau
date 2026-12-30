--!strict
-- The rewind on the agent's open card: what it asks of omp, and what came back.
--
-- The card's own text shows it (lib/v_history.luau): a press on the button of a
-- message marks that message, and what goes is dim. That view says where omp
-- goes (`RC.aim`), and this one holds the sheet: the read that wakes a pane and
-- tells omp's newest message, Rewind here, and the Undo after it. Rewind here and
-- Undo ask Simul's omp extension: a request file beside the feed, then its
-- shortcut (RC.ask); omp's page never opens, and no slash command goes into
-- omp's history. The answer (`<session>.rewound`) carries the message omp gave
-- back, which the card's field takes at once (Reply.fill_rewound). omp's own
-- rewind page, with every step and its forks, stays one tap away (`rwp-full`,
-- lib/rewind_page.luau). While a rewind waits for the window, the window checks
-- it every 100 ms (RC.pending, window.luau Cross.rewind_fast), not at its
-- one-second action step.

local C = require("./contracts")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local RC = {}

-- A row of the outline: a message (`user`; `from`: the agent that wrote it, nil
-- for yours), an answer of omp's, or a compaction, which gives two: the entry
-- just before it (`before`) and its own.
export type Row = { id: string, k: string, text: string?, from: string?, at: number? }
-- `last`: the newest user row (yours or not) the outline holds ("" for none).
export type Data = {
	schema: number, at: number, pane: number, req: string, gen: string, card: boolean,
	rows: { Row }, users: number, earlier: number, last: string,
}
-- What Rewind here or Undo asks the extension (omp/simul-feed.ts `rewind`):
-- the entry and the newest message that the card shows (`last`: a rewind runs
-- only while it is still omp's newest, RC.MOVED), or the rewind to undo (`of`,
-- its request's nonce).
export type Ask = { target: string?, last: string?, undo: boolean, of: string? }

-- omp/simul-feed.ts OUTLINE_BYTES (512 KiB) with room to spare.
RC.OUTLINE_BYTES = 576 * 1024

-- Window side --------------------------------------------------------------------------

-- The bytes of the extension's rewind shortcut (omp/simul-feed.ts
-- REWIND_CHORD, alt+z), typed into omp's pane.
RC.CHORD = "\27z"
-- How long a rewind waits for the extension's first answer: none means it
-- did not take the shortcut (a dialog open in omp's pane). The extension
-- runs no request older than 4 s (REWIND_FRESH_S, whole seconds), so none
-- runs after this says it did not.
RC.NO_ANSWER_MS = 6000
-- The extension's words for a branch that grew since the card read it
-- (omp/simul-feed.ts REWIND_MOVED): the card reads it again.
RC.MOVED = "the session moved on since the card read it"

-- The path of omp session `session`'s file `ext` beside its feed file
-- (omp/simul-feed.ts SIDE_FILES); nil when the session is not known.
function RC.side(api: any, session: string?, ext: string): string?
	if type(session) ~= "string" or string.match(session, "^[A-Za-z0-9._%-]+$") == nil then return nil end
	local dir = api.getenv("SIMUL_FEED_DIR") or ((api.getenv("HOME") or "") .. "/.omp/run/simul")
	return dir .. "/" .. session .. "." .. ext
end

-- The extension's answer to the rewind `nonce` (`<session>.rewound`), or nil.
function RC.answer(api: any, session: string?, nonce: string?): { [string]: any }?
	local file = RC.side(api, session, "rewound")
	if file == nil or nonce == nil then return nil end
	local ok, raw = pcall(api.fs.read, file, 4 * 1024 * 1024)
	if not ok or type(raw) ~= "string" then return nil end
	local decoded, value = pcall(api.json.decode, raw)
	return if decoded and type(value) == "table" and value.nonce == nonce then value else nil
end

-- Asks the extension to rewind omp session `session` (RC.Ask): the request
-- file, then the shortcut (`run` types it). The request's nonce, or nil and
-- why.
function RC.ask(api: any, session: string?, ask: Ask, run: (bytes: string) -> ()): (string?, string?)
	local file = RC.side(api, session, "rewind")
	if file == nil then return nil, "omp's session is not known yet" end
	local nonce = string.format("%d-%d", os.time(), math.floor(api.now()))
	local body = api.json.encode({
		schema = 1, nonce = nonce, at = os.time(), target = ask.target, last = ask.last,
		undo = if ask.undo then true else nil, of = ask.of,
	})
	local wrote, err = pcall(api.fs.write, file, body)
	if not wrote then return nil, "Simul could not ask omp: " .. tostring(err) end
	local typed, terr = pcall(run, RC.CHORD)
	if not typed then return nil, tostring(terr) end
	return nonce, nil
end

-- The outline file of omp session `session` (omp/simul-feed.ts), decoded;
-- nil and why when it is missing, too big or not for that session.
function RC.read_outline(api: any, session: string?): (Data?, string?)
	local file = RC.side(api, session, "outline")
	if file == nil or session == nil then
		return nil, "omp's session is not known yet"
	end
	local ok, raw = pcall(api.fs.read, file, RC.OUTLINE_BYTES)
	if not ok or type(raw) ~= "string" then
		return nil, RC.NO_OUTLINE
	end
	local decoded, value = pcall(api.json.decode, raw)
	if not decoded or type(value) ~= "table" or value.schema ~= 1 or value.session_id ~= session or type(value.rows) ~= "table" then
		return nil, "omp's outline of this session does not read"
	end
	local rows, last = RC.rows(value.rows)
	return {
		schema = C.SCHEMA, at = tonumber(value.at) or 0, pane = 0, req = "", gen = "", card = true,
		rows = rows, users = tonumber(value.users) or 0, earlier = tonumber(value.earlier) or 0, last = last,
	}, nil
end

-- The omp session of `agent`: the feed's, or, while no feed runs (a pane
-- Tern hibernated, an omp that starts), the id its session file is named by.
function RC.session_of(agent: any): string?
	if agent == nil then return nil end
	if type(agent.omp_session) == "string" then return agent.omp_session end
	return if type(agent.omp_session_file) == "string" then string.match(agent.omp_session_file, "_([%w%-]+)%.jsonl$") else nil
end

-- Reads the outline and stores it under the roster's rewind key `key` for
-- its record `req`; only one written from `since` (epoch s) on, when given.
-- False and why when it cannot.
function RC.save(api: any, pane: number, key: string, req: string, gen: string, session: string?, since: number?): (boolean, string?)
	local data, why = RC.read_outline(api, session)
	if data == nil then return false, why end
	if since ~= nil and data.at < since then return false, RC.NO_OUTLINE end
	data.at, data.pane, data.req, data.gen = os.time(), pane, req, gen
	local stored, err = pcall(require("./store").set, api, key, data)
	if not stored then return false, "Simul could not keep the outline: " .. tostring(err) end
	return true, nil
end

-- A read of a pane Tern hibernated wakes it first. By the roster's rewind
-- key, its newest card read: whether Tern answered the wake, and why it
-- refused. The entry stays once that read is over, so an older read that
-- still waits never writes over it. `since`: an older outline is a dead
-- omp's.
RC.wakes = {} :: { [string]: { req: string, finished: boolean, why: string?, since: number? } }
-- How long the read waits for omp to come back: Tern gives a woken program
-- 30 s to start.
RC.WAKE_S = 45

-- Starts the wake of a read (`run` asks Tern, then calls back). An omp that
-- was killed leaves its files: only when the feed's omp still runs (the
-- pane woke outside Simul since the host's last look) is an outline from
-- before the wake good.
function RC.wake(api: any, key: string, req: string, session: string?, run: (done: (string?) -> ()) -> ())
	local wake: { req: string, finished: boolean, why: string?, since: number? } = { req = req, finished = false }
	RC.wakes[key] = wake
	RC.begin_wake(api, wake, session, run)
end

-- The omp of `session`'s feed while its process runs: its pid and the pane it
-- names, else nothing.
function RC.running(api: any, session: string?, done: (pid: number?, pane: number?) -> ())
	local file = RC.side(api, session, "json")
	local ok, raw = pcall(api.fs.read, file, 1024 * 1024)
	local decoded, feed = pcall(api.json.decode, if ok and type(raw) == "string" then raw else "null")
	local pid = if decoded and type(feed) == "table" then tonumber(feed.pid) else nil
	if pid == nil then return done(nil, nil) end
	api.process.run({ "/bin/ps", "-p", string.format("%d", pid), "-o", "pid=" }, { timeout_ms = 2000 }, function(result: any)
		if result.status == 0 then done(pid, tonumber(feed.pane)) else done(nil, nil) end
	end)
end

-- The same for any record of a wake (lib/hibernate.luau `step`): `omp` is the
-- pid that ran before it, and `ran` when.
function RC.begin_wake(api: any, wake: { finished: boolean?, why: string?, since: number?, omp: number?, ran: number? }, session: string?, run: (done: (string?) -> ()) -> ())
	RC.running(api, session, function(pid: number?)
		wake.omp, wake.ran = pid, os.time()
		wake.since = if pid ~= nil then nil else os.time()
		run(function(why: string?) wake.finished, wake.why = true, why end)
	end)
end

-- One look at a read that waits for the wake. omp's extension removes the
-- outline when its session stops and writes it again once omp runs, so an
-- outline that reads (`save`) means omp is back.
function RC.poll_wake(check: any, now_s: number, save: (since: number?) -> (boolean, string?)): (string?, string?)
	local wake = RC.wakes[check.key]
	-- The card asked again meanwhile: only its newest read writes the key.
	if wake ~= nil and wake.req ~= check.req then return "failed", "the card read it again" end
	if wake ~= nil and wake.why ~= nil then
		return "failed", "the agent did not wake: " .. (wake.why :: string)
	elseif (wake == nil or wake.finished) and save(if wake ~= nil then wake.since else nil) then
		return "done", nil
	elseif now_s - check.at > RC.WAKE_S then
		return "failed", "omp did not come back: open its pane"
	end
	return nil, nil
end

-- The card's rows from an outline's (omp/simul-feed.ts OutlineRow): a
-- compaction with a `before` gives its `before` row first. Also the newest
-- user row among them ("" for none).
function RC.rows(raw: { any }): ({ Row }, string)
	local rows: { Row } = {}
	local last = ""
	for _, r in raw do
		if type(r) ~= "table" or type(r.id) ~= "string" or type(r.k) ~= "string" then continue end
		local text = if type(r.text) == "string" then r.text else nil
		if r.k == "user" then last = r.id end
		if r.k == "compaction" and type(r.before) == "string" then
			table.insert(rows, { id = r.before, k = "before", text = text })
		end
		table.insert(rows, { id = r.id, k = r.k, text = text, from = if type(r.from) == "string" then r.from else nil, at = tonumber(r.at) })
	end
	return rows, last
end

-- Why there is no outline: an omp started before Simul's extension wrote
-- one (it loads at omp's start). The card offers omp's own page then.
RC.NO_OUTLINE = "this omp started before Simul's rewind: open omp's page, or restart omp"

-- Roster panes whose rewind the window checks fast: until when, and when
-- its last step ran (`tern.now()`; window.luau Cross.rewind_fast).
RC.fast_until = {} :: { [number]: { ends: number, step: number } }

-- Whether a roster's acks hold a card rewind that waits: the window then
-- checks them every 100 ms.
function RC.pending(acks: any): boolean
	if type(acks) ~= "table" or type(acks.acks) ~= "table" then return false end
	for _, ack in acks.acks do
		if type(ack) == "table" and ack.status == "confirming" and type(ack.rewind) == "table" and ack.rewind.card == true then
			return true
		end
	end
	return false
end

-- Whether a card rewind went: the extension's answer, which it returns too
-- (its `gave` and `kept`).
function RC.poll_go(api: any, check: any, now_s: number, now_ms: number): (string?, string?, { [string]: any }?)
	local answer = RC.answer(api, check.session, check.nonce)
	if answer ~= nil and answer.busy ~= true then
		if answer.ok == true then return "done", nil, answer end
		return "failed", if type(answer.why) == "string" then answer.why else "omp did not rewind", nil
	elseif answer == nil and now_ms - (check.ms or now_ms) > RC.NO_ANSWER_MS then
		return "failed", "omp did not answer: close the dialog in its pane, or restart omp", nil
	end
	if now_s - check.at > require("./rewind_page").WAIT_S then
		return "failed", require("./rewind_page").UNKNOWN, nil
	end
	return nil, nil, nil
end

-- Block side ---------------------------------------------------------------------------

-- What the sheet holds (`card` marks it, RC.is): the entry of omp's session it
-- goes to (`to`, nil while none is known), whether that is a message of yours,
-- whose text comes back (`mine`), the newest message that the card shows
-- (`last`), whether omp cannot go there (`cannot`), and the read or rewind in
-- flight.
type X = {
	card: boolean, to: string?, mine: boolean?, last: string?, cannot: boolean?, req: string?, req_at: number?, going: string?, going_at: number?,
	error: string?, error_at: number?, cause: string?, cause_at: number?, identity: C.Identity?, title: string?,
}

local datas: { [any]: Data } = setmetatable({}, { __mode = "k" }) :: any

-- The Undo of a rewind from the card, per pane, from when it went (`at`,
-- epoch s) until the agent's next turn or UNDO_S; `nonce`: that rewind's
-- request, which the extension undoes only while nothing moved since;
-- `fill`: the message it put in the card's field; `going`: the Undo's
-- record; `cause`: why it or the rewind failed.
type Undo = { at: number, session: string?, nonce: string?, fill: string?, going: string?, cause: string?, cause_at: number? }
RC.undos = {} :: { [number]: Undo }
RC.UNDO_S = 600

-- A Rewind here in flight per pane, kept apart from the sheet: closing the
-- card meanwhile loses neither its Undo nor its message. `user`: it goes to
-- a message of yours, which comes back.
RC.goings = {} :: { [number]: { id: string, user: boolean } }

-- Where the rewind goes now, by the cut in the card's text, and the newest
-- message in that text. `last` nil: the cut is on your newest message, sent at
-- `at`, which the outline names, as the text does not know it yet. (Another one
-- there: omp went back from it already, and the card is late.) `cannot`: omp has
-- no place to go to for it.
function RC.aim(sheet: any, to: string?, mine: boolean, last: string?, cannot: boolean?, at: number?, id: string?, prompt: string?)
	local x: X = sheet
	local data = datas[sheet]
	if last == nil and data ~= nil then
		local History = require("./history")
		local found: Row? = nil
		for _, row in data.rows do
			if row.k ~= "user" or row.from ~= nil then continue end
			if id ~= nil then
				if row.id == id then found = row; break end
			elseif at ~= nil and History.same(row.at, nil, at) then
				-- Two candidates in the writer's clock tolerance: neither is safe.
				if found ~= nil then found = nil; break end
				found = row
			end
		end
		if found ~= nil and found.id == data.last and (id ~= nil or History.agrees(prompt, found.text)) then
			to, mine = found.id, true
		end
		last = data.last
	end
	if to ~= x.to then
		-- (The first one ends no refusal: there was no cut before it.)
		if x.to ~= nil then x.cause = nil end
		x.to = to
	end
	x.mine, x.last, x.cannot = mine, last, cannot == true
end

-- What the card says in place of what the rewind takes out: it waits for a pane
-- that sleeps, or cannot go.
function RC.trouble(sheet: any, agent: C.Agent): { words: string, bad: boolean, wait: boolean }?
	local x: X = sheet
	if x.req ~= nil and agent.sleep == "asleep" then return { words = "Waking the agent", bad = false, wait = true } end
	local why = x.cause or (if datas[sheet] == nil and x.req == nil then x.error elseif x.cannot then "omp cannot go to before this message" else nil)
	return if why ~= nil then { words = why, bad = true, wait = false } else nil
end

-- The buttons in the reply field's place: out, omp's own page with every step
-- and its forks, and the rewind (its ⏎ in the key bar: a cap would crowd the row
-- on a narrow lane), or the read again after it failed.
function RC.bar(sheet: any, agent: C.Agent): any
	local x: X = sheet
	local data = datas[sheet]
	local going = x.going ~= nil
	local again = data == nil and x.error ~= nil and x.req == nil
	local ready = data ~= nil and x.to ~= nil and x.req == nil and not going
	return U.div("ar-rwc-bar", {
		U.button("cancel", "Cancel", "rwp-cancel", { class = if going then "ar-rwc-quiet" else "ar-rwc-quiet ar-press" }),
		U.button("full", "Every step", if agent.sleep ~= "asleep" then "rwp-full" else nil, { class = if agent.sleep ~= "asleep" then "ar-rwc-quiet ar-press" else "ar-rwc-quiet" }),
		U.el("button", {
			key = "go",
			class = "ar-btn is-primary ar-rwc-go" .. (if going then " is-flying" elseif not ready and not again then " is-off" else " ar-press"),
			title = if again then "Read the session again" elseif going then "Rewinding" elseif not ready then "Reading the session" else "Rewind to before the marked message",
			actions = if again then { click = "rwp-retry" } elseif ready then { click = "rwp-go" } else nil,
		}, { U.icon("rewind"), U.text("ar-btn-l", if again then "Try again" else "Rewind here", "l") }),
	}, "rwbar")
end

-- The pane's Undo while it stands: on its way, or until the agent's next turn,
-- another session (the extension undoes in its own only) or UNDO_S. Those
-- retire it for good: a later rewind back to an older point would bring an
-- older turn's start back.
local function standing(ctx: C.ViewCtx, agent: C.Agent): Undo?
	local u = RC.undos[agent.pane]
	if u == nil or u.going ~= nil then return u end
	local other = u.session ~= nil and agent.omp_session ~= nil and agent.omp_session ~= u.session
	if not other and ctx.now - u.at <= RC.UNDO_S and (agent.turn_started == nil or agent.turn_started < u.at) then return u end
	RC.undos[agent.pane] = nil
	return nil
end

-- What the reply field's mark says of a rewind from the card
-- (lib/composer_mark.luau): one on its way, its Undo on its way, or why
-- either failed (`bad`, from `at`).
function RC.mark(ctx: C.ViewCtx, agent: C.Agent): { words: string, bad: boolean, at: number? }?
	-- A Rewind here whose card closed before omp answered.
	if RC.goings[agent.pane] ~= nil then return { words = "Rewinding", bad = false } end
	local u = standing(ctx, agent)
	if u == nil then return nil end
	if u.going ~= nil then return { words = "Undoing the rewind", bad = false } end
	if u.cause ~= nil then return { words = u.cause, bad = true, at = u.cause_at } end
	return nil
end

-- Whether the reply field offers Undo of a rewind from the card.
function RC.offer(ctx: C.ViewCtx, agent: C.Agent): boolean
	if RC.goings[agent.pane] ~= nil then return false end
	local u = standing(ctx, agent)
	return u ~= nil and u.nonce ~= nil and u.going == nil and u.cause == nil
end

local STALE = "Simul is not updating; try again"

local function read(sheet: C.Sheet, x: X, h: any)
	local pane = sheet.pane
	if pane == nil then return end
	local record = h.action("rewind-read", pane, x.identity, { card = true })
	if record ~= nil then
		x.req, x.req_at, x.error, x.error_at = record.id, h.now(), nil, nil
		h.render_later(require("./rewind_page").WAIT_S * 1000 + 200)
	else
		x.error, x.error_at = STALE, h.now()
		h.render_later(2100)
	end
end

-- Opens the rewind on the agent's card (rwp-open), and the card when it is
-- closed (a crew's picked member is open already: its crew stays open).
function RC.open(ui: any, agent: C.Agent, h: any)
	require("./pop").close_all(ui, true)
	local sheet: C.Sheet = { kind = "rewind", pane = agent.pane, sel = 1, cancel = false }
	local x: X = sheet :: any
	x.card, x.identity, x.title = true, h.identity(agent), agent.title
	ui.sheet = sheet
	if C.open_pane(ui) ~= agent.pane then
		ui.open = agent.pane
		h.place(agent.pane)
	end
	require("./v_history").opening(ui, agent.pane)
	read(sheet, x, h)
end

-- The Undo's acts, with or without a rewind open: `rwp-undo=<pane>` (the
-- reply field's button) and `rwp-undo-drop=<pane>` (a tap on the mark that
-- says why it failed).
function RC.undo_act(act: string, value: string?, h: any)
	local pane = tonumber(value)
	local u = if pane ~= nil then RC.undos[pane] else nil
	if pane == nil or u == nil then return end
	if act == "rwp-undo-drop" then
		RC.undos[pane] = nil
		return
	end
	if u.going ~= nil or u.nonce == nil then return end
	local agent = h.agent(pane)
	-- omp's extension forgets the rewind when the pane hibernates.
	if agent == nil or agent.sleep == "asleep" or not require("./rewind_page").can(agent, h.draft(pane)) then
		u.cause, u.cause_at = "the agent cannot undo now", h.now()
		return
	end
	local record = h.action("rewind-to", pane, h.identity(agent), { card = true, undo = true, of = u.nonce })
	if record ~= nil then
		u.going, u.cause = record.id, nil
		h.render_later(require("./rewind_page").WAIT_S * 1000 + 200)
	else
		u.cause, u.cause_at = STALE, h.now()
	end
end

-- The ack of an Undo (a `rewind-to` with payload.undo).
function RC.absorb_undo(record: C.Action, ack: any, final: boolean, h: any)
	local pane = record.pane
	local u = if pane ~= nil then RC.undos[pane] else nil
	if pane == nil or u == nil or u.going ~= record.id or not final then return end
	if ack.status == "done" then
		RC.undos[pane] = nil
		h.text("undone", pane)
		-- Also with nothing filled: the warning about lost images goes.
		h.unfill(pane, u.fill or "")
	else
		u.going, u.cause, u.cause_at = nil, "Not undone: " .. (if type(ack.detail) == "string" then ack.detail else ack.status), h.now()
	end
end

-- The card rewind's acts (`rwp-…`) on its open sheet; `rwp-full` belongs
-- to lib/rewind_page.luau, which opens omp's page in its place.
function RC.act(sheet: C.Sheet, act: string, value: string?, n: number?, h: any)
	local x: X = sheet :: any
	local data = datas[sheet]
	if act == "rwp-cancel" then
		-- A rewind on its way finishes first: omp may already be moving.
		if x.going == nil then h.close() end
	elseif act == "rwp-move" then
		if x.going == nil then h.text("move", sheet.pane :: number, n or tonumber(value) or 1) end
	elseif act == "rwp-retry" then
		if x.req == nil then read(sheet, x, h) end
	elseif act == "rwp-go" then
		local agent = h.agent(sheet.pane)
		if data == nil or x.to == nil or x.going ~= nil or x.req ~= nil then return end
		-- (`x.to` is from the last draw.)
		if h.text("shown", sheet.pane :: number) == false then return end
		local function refuse(cause: string)
			x.cause, x.cause_at = cause, h.now()
		end
		if agent == nil or not require("./rewind_page").can(agent, h.draft(agent.pane)) then
			refuse("the agent cannot rewind now")
			return
		end
		if RC.goings[sheet.pane :: number] ~= nil then
			refuse("the last rewind is still on its way")
			return
		end
		-- The pane went to sleep under the open rewind: the read wakes it.
		if agent.sleep == "asleep" then
			x.cause = nil
			read(sheet, x, h)
			return
		end
		local record = h.action("rewind-to", sheet.pane, h.identity(agent), { card = true, target = x.to, last = x.last })
		if record ~= nil then
			x.going, x.going_at, x.cause = record.id, h.now(), nil
			RC.goings[sheet.pane :: number] = { id = record.id, user = x.mine == true }
			h.render_later(require("./rewind_page").WAIT_S * 1000 + 200)
		else
			refuse(STALE)
		end
	end
end

function RC.data(sheet: C.Sheet): Data?
	return datas[sheet]
end

-- The outline's row that it goes to, for the mark in omp's own pane
-- (lib/notes.luau).
function RC.pick(sheet: any): number?
	local data = datas[sheet]
	for i, row in if data ~= nil then data.rows else {} do
		if row.id == sheet.to then return i end
	end
	return nil
end

-- The ack of a Rewind here (a `rewind-to` with payload.card), with or
-- without its sheet still open (`sheet`, nil once it closed). Done: the
-- sheet closes, the Undo offer stands for the rewind (the extension's answer
-- in `ack.rewind`: its request's nonce, the message it gave back, or `long`
-- when the window stored that message under the roster's rewind key, and
-- whether a draft in omp's composer stayed), and the message fills the
-- card's field.
-- Refused: an open sheet says why over its buttons (and reads the session again
-- when it moved on), a closed one on the reply field's mark (RC.mark).
function RC.absorb_go(sheet: C.Sheet?, record: C.Action, ack: any, final: boolean, h: any)
	local pane = record.pane
	local going = if pane ~= nil then RC.goings[pane] else nil
	if pane == nil or going == nil or going.id ~= record.id or not final then return end
	RC.goings[pane] = nil
	local x: X? = if sheet ~= nil and (sheet :: any).going == record.id then sheet :: any else nil
	if x ~= nil then x.going, x.going_at = nil, nil end
	local detail = if type(ack.detail) == "string" then ack.detail else nil
	if ack.status ~= "done" then
		local cause = "Not rewound: " .. (detail or ack.status)
		if x ~= nil and sheet ~= nil then
			x.cause, x.cause_at = cause, h.now()
			if detail == RC.MOVED then
				h.text("again", pane)
				read(sheet, x, h)
			end
		else
			RC.undos[pane] = { at = h.now(), cause = cause, cause_at = h.now() }
		end
		return
	end
	local told = if type(ack.rewind) == "table" then ack.rewind else {}
	local gave = if type(told.gave) == "string" then told.gave else nil
	if gave == nil and told.long == true then
		local stored = h.store(C.rewind_key(h.roster_pane))
		gave = if type(stored) == "table" and stored.req == record.id and type(stored.gave) == "string" then stored.gave else nil
	end
	local undo: Undo = { at = h.now(), nonce = if type(told.nonce) == "string" then told.nonce else nil }
	RC.undos[pane] = undo
	h.text("went", pane)
	if x ~= nil then h.close() end
	local agent = h.agent(pane)
	if agent ~= nil then undo.session = agent.omp_session end
	if agent ~= nil and going.user then
		if gave ~= nil and h.fill(agent, gave, told.kept ~= true, told.attached) then undo.fill = gave end
		h.field(agent)
	end
end

-- An ack of the card rewind's read.
function RC.absorb(sheet: C.Sheet, record: C.Action, ack: any, final: boolean, h: any)
	local x: X = sheet :: any
	local detail = if type(ack.detail) == "string" then ack.detail else nil
	if x.req ~= record.id or not final then return end
	x.req = nil
	if ack.status ~= "done" then
		local why = detail or "nothing came back"
		if datas[sheet] ~= nil then
			x.cause, x.cause_at = why, h.now()
		else
			x.error, x.error_at = why, h.now()
		end
		return
	end
	local stored = h.store(C.rewind_key(h.roster_pane))
	if type(stored) ~= "table" or stored.req ~= record.id or type(stored.rows) ~= "table" then
		x.error, x.error_at = "the session's outline did not come back", h.now()
		return
	end
	datas[sheet] = stored :: any
	x.error = nil
end

-- Whether `sheet` is a card rewind.
function RC.is(sheet: any): boolean
	return type(sheet) == "table" and sheet.kind == "rewind" and sheet.card == true
end

-- The card that draws `pane` in `list` (its crew's root for a crew member,
-- lib/links.luau `project`) and the lane it stands in.
local function card_of(list: C.List, pane: number, crew_only: boolean): (number?, C.Lane?)
	for _, agent in list.agents do
		if agent.pane == pane then
			for _, crew in list.crews or {} do
				if agent.crew ~= nil and crew.root == agent.crew then return crew.root, crew.lane end
			end
			if crew_only then return nil, nil end
			return pane, agent.lane
		end
	end
	return nil, nil
end

-- A rewind holds its card. In ordinary scrollback only crews need the
-- hold: another member can move the card without changing the text you
-- read. Your own actions still hand the card on (roster.luau `repair`).
function RC.lane_owner(ui: any, acted: any): number?
	if RC.is(ui.sheet) then return ui.sheet.pane end
	if ui.crew_active == nil then return nil end
	local pane = require("./v_history").crew_reader(ui)
	if pane ~= nil and acted ~= nil and acted[ui.open] ~= nil
		and require("./own_moves").yours(acted, ui.open, ui.lane, tern.now() :: number) then return nil end
	return pane
end

-- A move creates a new text box at the start of the turn. Keep the path
-- in both the roster and its focus view. Keep the revision too: read the
-- list again only when it changes or the reader lets the card go.
function RC.keep_lane(ui: any, before: C.List?, list: C.List?, acted: any?): (C.List?, number?)
	local pane = RC.lane_owner(ui, acted)
	if pane == nil or before == nil or list == nil then return nil, nil end
	local crew_only = not RC.is(ui.sheet)
	local was_card, was_lane = card_of(before, pane, crew_only)
	local card, lane = card_of(list, pane, crew_only)
	if was_card == nil or was_card ~= card or was_lane == nil or was_lane == lane then return nil, nil end
	if crew_only and card ~= ui.open then return nil, nil end
	local copy = table.clone(list)
	copy.agents = table.clone(list.agents)
	for i, agent in copy.agents do
		if agent.pane == card then
			local kept = table.clone(agent)
			kept.lane = was_lane
			copy.agents[i] = kept
		end
	end
	if list.crews ~= nil then
		local crews = table.clone(list.crews)
		for i, crew in crews do
			if crew.root == card then
				local kept = table.clone(crew)
				kept.lane = was_lane
				crews[i] = kept
			end
		end
		copy.crews = crews
	end
	copy.facts = table.clone(list.facts)
	copy.facts.counts = C.lane_counts(copy.agents)
	if list.facts.in_crews ~= nil then
		copy.facts.in_crews = C.in_crews(copy.agents)
	end
	return copy, pane
end

return RC
