--!strict
-- The rewind on the agent's open card (0.424.0). The user, of the rewind
-- page that copied omp's whole page (0.410.0): "it works, but it is very
-- slow … a simul version that's lighter (ie without all the tool calls and
-- thinking, etc) could work well"; then, of the light prototype that won
-- (prototype/rewind-light, 2026-12-16): "A with the fixes. but i want it
-- prototyped on the card, not its own full page Ui".
--
-- The rows: your messages and omp's final answer of each turn, from the
-- outline file Simul's omp extension writes beside the feed
-- (`<session>.outline`, omp/simul-feed.ts `outlineOf`). They take the card's
-- text box, with what a rewind takes out on a line at the pick; one row of
-- controls takes the reply area's place (the user, 2026-12-16: "most of this
-- UI is redundant. redesign for a single row"; a Prompts-only view went
-- then too). Simul keeps the pick. Rewind here and Undo ask the
-- extension: a request file beside the feed, then its shortcut (RC.ask);
-- omp's page never opens, and no slash command goes into omp's history. The
-- answer (`<session>.rewound`) carries the message omp gave back, which the
-- card's field takes at once (Reply.fill_rewound). omp's own rewind page,
-- with every step and its forks, stays one tap away (`rwp-full`,
-- lib/rewind_page.luau). While a rewind waits for the window, the window
-- checks it every 100 ms (RC.pending, window.luau Cross.rewind_fast), not at
-- its one-second action step.

local C = require("./contracts")
local U = require("./ui")
local Steps = require("./steps")
local require = require("./once")(function(path: string): any return (require(path)) end)

local RC = {}

-- An answer row's `tail`, `tail_edits`: the steps (and edits) from that
-- answer's own tool calls on, which a rewind to it takes out too; `unsure`
-- (`tail_unsure`): an edit among them may be missing from that number. A
-- compaction gives two rows, both rewind points: `before` (the entry just
-- before it, when no answer row above stands for that) and `compaction`
-- (the compaction itself: omp goes on from its summary); `tokens`: the
-- context it compacted.
export type Row = {
	id: string, k: string, text: string?, more: boolean?, steps: number?, edits: number?, tail: number?, tail_edits: number?, unsure: boolean?, tail_unsure: boolean?, at: number?,
	tokens: number?,
	-- A user row another agent or omp wrote: its sender's name. Nil for yours.
	from: string?,
}
-- `last`: the newest user row (yours or not) the outline holds ("" for none); a
-- rewind runs only while it is still omp's newest (RC.MOVED).
export type Data = {
	schema: number, at: number, pane: number, req: string, gen: string, card: boolean,
	rows: { Row }, users: number, earlier: number, last: string,
}
-- What Rewind here or Undo asks the extension (omp/simul-feed.ts `rewind`):
-- the entry and the card's newest message, or the rewind to undo (`of`, its
-- request's nonce).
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
		table.insert(rows, {
			id = r.id, k = r.k, text = text, more = r.more == true or nil,
			steps = tonumber(r.steps), edits = tonumber(r.edits), tail = tonumber(r.tail), tail_edits = tonumber(r.tail_edits), unsure = r.unsure == true or nil, tail_unsure = r.tail_unsure == true or nil, at = tonumber(r.at),
			tokens = tonumber(r.tokens), from = if type(r.from) == "string" then r.from else nil,
		})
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

-- What the sheet holds (`card` marks it, RC.is): the local pick (an index
-- into the rows; every row but the read's own notes takes one) and the read
-- or rewind in flight.
type X = {
	card: boolean, pick: number?, req: string?, req_at: number?, going: string?, going_at: number?,
	error: string?, error_at: number?, cause: string?, cause_at: number?, identity: C.Identity?, title: string?,
	at_end: boolean?,
}

local datas: { [any]: Data } = setmetatable({}, { __mode = "k" }) :: any

local PICKS = { user = true, answer = true, before = true, compaction = true }

local function pickable(row: Row): boolean
	return PICKS[row.k] == true
end

local function targets(data: Data): { number }
	local out: { number } = {}
	for i, row in data.rows do
		if pickable(row) then table.insert(out, i) end
	end
	return out
end

-- The newest row, the first pick (the user, 2026-12-18: "rewind should
-- start at the most recent message"): omp's last answer, or your message
-- of the turn that works.
local function newest(data: Data): number?
	for i = #data.rows, 1, -1 do
		if pickable(data.rows[i]) then return i end
	end
	return nil
end

-- `others`: messages another agent or omp wrote, which are not yours.
type Takes = { messages: number, others: number, steps: number, edits: number, unsure: boolean }

local function takes_of(data: Data, pick: number): Takes
	local t: Takes = { messages = 0, others = 0, steps = 0, edits = 0, unsure = false }
	local picked = data.rows[pick]
	if picked.k == "answer" then
		t.steps, t.edits, t.unsure = picked.tail or 0, picked.tail_edits or 0, picked.tail_unsure == true
	end
	for i = pick, #data.rows do
		local row = data.rows[i]
		if row.k == "user" then
			if row.from == nil then t.messages += 1 else t.others += 1 end
		elseif row.k == "answer" and i > pick then
			t.steps += row.steps or 0
			t.edits += row.edits or 0
			t.unsure = t.unsure or row.unsure == true
		end
	end
	return t
end

-- Whether a rewind to the pick takes nothing out: omp is there now (the
-- newest answer or compaction, with no step after it) and no turn works,
-- which the rewind would stop. A point before a compaction always takes
-- the compaction out.
local function idle_pick(data: Data, pick: number, agent: C.Agent?): boolean
	if agent ~= nil and agent.state == "working" then return false end
	local t = takes_of(data, pick)
	return t.messages == 0 and t.others == 0 and t.steps == 0 and data.rows[pick].k ~= "before"
end

-- The Undo of a rewind from the card, per pane, from when it went (`at`,
-- epoch s) until the agent's next turn or UNDO_S; `nonce`: that rewind's
-- request, which the extension undoes only while nothing moved since;
-- `fill`: the message it put in the card's field; `going`: the Undo's
-- record; `cause`: why it or the rewind failed.
type Undo = { at: number, nonce: string?, fill: string?, going: string?, cause: string?, cause_at: number? }
RC.undos = {} :: { [number]: Undo }
RC.UNDO_S = 600

-- A Rewind here in flight per pane, kept apart from the sheet: closing the
-- card meanwhile loses neither its Undo nor its message. `user`: it goes to
-- a message of yours, which comes back.
RC.goings = {} :: { [number]: { id: string, user: boolean } }

local function note(bad: boolean, text: string, key: string): any
	return U.div("ar-rw-note" .. (if bad then " is-bad" else ""), { U.text("", U.sentence(text), "t") }, key)
end

local function steps_line(row: Row): any?
	local steps = row.steps or 0
	if steps == 0 then return nil end
	local words = U.plural(steps, "step", "steps")
	if (row.edits or 0) > 0 then words ..= " · " .. U.plural(row.edits :: number, "edit", "edits") end
	return U.div("ar-rwc-steps", { U.icon("wrench"), U.text("", words, "t") }, "s")
end

local function mark_of(i: number, pick: number?): string?
	if pick == nil then return nil end
	if i == pick then return "pick" end
	if i > pick then return "drop" end
	return nil
end

-- One row: your message in omp's own node kind and role, so Tern's omp
-- styles draw it as omp does; another sender's as the card shows its prompt
-- (lib/v_prompt.luau), with the name; omp's answer as Markdown. `cut`, on the
-- picked row: the line where the rewind cuts, over a message of yours (it
-- goes, and comes back to the field) and under an answer (it stays), so
-- the pick's reveal shows it too.
local function outline_row(row: Row, i: number, pick: number?, cut: any?): any
	local mark = mark_of(i, pick)
	local act = { click = "rwp-pick=" .. i }
	if row.k == "user" then
		local kids: { any } = {}
		if cut ~= nil then table.insert(kids, cut) end
		local md, wake = U.node("md", { key = "m", text = row.text or "" }), U.picture_wake(row.text or "")
		if row.from == nil then
			table.insert(kids, U.node("card", { key = "c", role = "omp.user", tone = "user", mark = mark, actions = act }, { md, wake }))
		else
			table.insert(kids, U.el("div", { key = "c", class = "ar-prompt is-agent" .. (if mark then " is-" .. mark else ""), actions = act }, {
				U.div("ar-prompt-b", { md, wake }, "b"),
				U.el("span", { key = "meta", class = "ar-prompt-meta" }, {
					U.el("span", { key = "who", class = "ar-prompt-who", title = row.from, text = row.from }),
				}),
			}))
		end
		return U.div("ar-rwc-item", kids, "r" .. i)
	elseif row.k == "answer" then
		local kids: { any } = {}
		local steps = steps_line(row)
		if steps ~= nil then table.insert(kids, steps) end
		local text = row.text or ""
		if string.find(text, "%S") ~= nil then
			table.insert(kids, U.node("md", { key = "m", text = text .. (if row.more then "\n\n…" else ""), mark = mark, actions = act }))
			local wake = U.picture_wake(text)
			if wake ~= nil then table.insert(kids, wake) end
		else
			table.insert(kids, U.el("button", { key = "m", class = "ar-rwc-bare" .. (if mark then " is-" .. mark else ""), actions = act },
				{ U.text("", "No reply text: keep these steps", "t") }))
		end
		if cut ~= nil then table.insert(kids, cut) end
		return U.div("ar-rwc-item ar-rwc-answer", kids, "r" .. i)
	elseif row.k == "before" then
		-- The point just before a compaction: a quiet line over its band.
		local kids: { any } = {
			U.el("button", { key = "m", class = "ar-rwc-bare ar-rwc-pre" .. (if mark then " is-" .. mark else ""), actions = act },
				{ U.text("", "Before the compaction", "t") }),
		}
		if cut ~= nil then table.insert(kids, cut) end
		return U.div("ar-rwc-item", kids, "r" .. i)
	end
	-- The compaction: a band across the list, its first goal and what it compacted.
	local title = "Compacted" .. (if row.tokens ~= nil and row.tokens >= 1000 then " " .. math.round(row.tokens / 1000) .. "k tokens" else "")
	local kids: { any } = {
		U.el("button", { key = "m", class = "ar-rwc-band" .. (if mark then " is-" .. mark else ""), actions = act }, {
			U.icon("history"),
			U.div("ar-rwc-band-l", {
				U.text("ar-rwc-band-t", title, "t"),
				if row.text ~= nil and row.text ~= "" then U.text("ar-rwc-band-g", row.text, "g") else nil,
			}, "l"),
		}),
	}
	if cut ~= nil then table.insert(kids, cut) end
	return U.div("ar-rwc-item", kids, "r" .. i)
end

-- The line at the pick: what Rewind here takes out, that a working turn
-- stops, and the file edits that stay; the last failure instead.
local function cut_node(x: X, data: Data, agent: C.Agent): any
	if x.req ~= nil and agent.sleep == "asleep" then
		return U.div("ar-rwc-takes", { U.wait_spinner("Waking the agent"), U.text("", "Waking the agent", "t") }, "cut")
	end
	if x.cause ~= nil then
		return U.div("ar-rwc-takes is-bad", { U.text("", U.sentence(x.cause), "t") }, "cut")
	end
	local t = takes_of(data, x.pick :: number)
	local words = if idle_pick(data, x.pick :: number, agent) then "omp is here now: pick an earlier point"
		elseif t.messages == 0 then "Keeps every message of yours"
		elseif t.messages == 1 then "Takes out 1 message of yours"
		else "Takes out " .. t.messages .. " messages of yours"
	if t.others > 0 then words ..= " and takes out " .. U.plural(t.others, "message", "messages") .. " from others" end
	if t.steps > 0 then words ..= " and " .. U.plural(t.steps, "step", "steps") end
	local stay = Steps.edits_stay(t.edits, t.unsure)
	if stay ~= nil then words ..= " · " .. stay end
	local lines: { any } = {}
	if agent.state == "working" then table.insert(lines, U.text("ar-rwc-stop", "Stops the current turn", "s")) end
	local kind = data.rows[x.pick :: number].k
	if kind == "before" then
		table.insert(lines, U.text("", "Takes out the compaction: omp gets the full context back", "c"))
	elseif kind == "compaction" then
		table.insert(lines, U.text("", "Keeps the compaction: omp goes on from its summary", "c"))
	end
	table.insert(lines, U.text("", words, "t"))
	return U.el("div", { key = "cut", class = "ar-rwc-takes", title = "omp keeps a copy; Undo after the rewind goes back" }, {
		U.icon("rewind"), U.div("ar-rwc-lines", lines, "l"),
	})
end

-- The rows' nodes: the wait, the read's error, the earlier messages, the
-- rows with the cut at the pick.
local function list_nodes(x: X, data: Data?, agent: C.Agent): { any }
	local list: { any } = {}
	if data == nil then
		if x.error ~= nil then
			table.insert(list, note(true, x.error, "error"))
			table.insert(list, U.div("ar-rwc-again", {
				U.button("retry", "Try again", "rwp-retry", { class = "ar-rw-more" }),
				if agent.sleep ~= "asleep" then U.button("full", "omp's page", "rwp-full", { class = "ar-rw-more" }) else nil,
			}, "again"))
		else
			local words = if agent.sleep == "asleep" then "Waking the agent" else "Reading the session"
			table.insert(list, U.div("ar-rw-note", { U.wait_spinner(words), U.text("", words, "t") }, "wait"))
		end
		return list
	end
	if data.earlier > 0 then
		table.insert(list, note(false, U.plural(data.earlier, "earlier message", "earlier messages") .. " not shown", "earlier"))
	end
	for i, row in data.rows do
		table.insert(list, outline_row(row, i, x.pick, if i == x.pick then cut_node(x, data, agent) else nil))
	end
	if x.pick == nil and x.cause ~= nil then table.insert(list, note(true, x.cause, "error")) end
	return list
end

-- The one row in the reply area's place: Cancel, ↑ and ↓ to move the pick
-- (no count: the pick's own edge says where it is), omp's own page, and Rewind here (its
-- ⏎ in the key bar: a cap would crowd the row on a narrow lane).
local function bar_node(x: X, data: Data?, agent: C.Agent): any
	local going = x.going ~= nil
	local here = data ~= nil and x.pick ~= nil and idle_pick(data, x.pick :: number, agent)
	local ready = data ~= nil and x.pick ~= nil and x.req == nil and not going and not here
	return U.div("ar-rwc-bar", {
		U.div("ar-rwc-tools", {
			U.ibutton("cancel", "x", "Cancel the rewind", "rwp-cancel", "ar-rwc-round"),
			U.div("ar-rwc-pad", {
				U.ibutton("up", "chev-up", "Earlier", if data ~= nil then "rwp-move=-1" else nil, "ar-rwc-step"),
				U.ibutton("down", "chev", "Later", if data ~= nil then "rwp-move=1" else nil, "ar-rwc-step"),
			}, "pad"),
			U.ibutton("full", "list", "Every step: omp's own rewind page, with its forks", if agent.sleep ~= "asleep" then "rwp-full" else nil, "ar-rwc-round"),
		}, "tools"),
		U.el("button", {
			key = "go",
			class = "ar-btn is-primary ar-rwc-go" .. (if going then " is-flying" elseif not ready then " is-off" else ""),
			title = if going then "Rewinding" elseif here then "omp is here now: pick an earlier point"
				elseif not ready then "Pick a point first" else "Rewind to here",
			actions = if ready then { click = "rwp-go" } else nil,
		}, { U.icon("rewind"), U.text("ar-btn-l", "Rewind here", "l") }),
	}, "rwbar")
end

-- The pane's Undo while it stands: on its way, or until the agent's next turn
-- or UNDO_S. A later turn or the time retires it for good: a later rewind
-- back to an older point would bring an older turn's start back.
local function standing(ctx: C.ViewCtx, agent: C.Agent): Undo?
	local u = RC.undos[agent.pane]
	if u == nil or u.going ~= nil then return u end
	if ctx.now - u.at <= RC.UNDO_S and (agent.turn_started == nil or agent.turn_started < u.at) then return u end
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

-- The agent's open card (lib/v_card.luau `body_parts`). While its rewind is
-- open: its header, the rows as the card's text (its `body` part, which the
-- card puts in its text box) and the bar in the reply area's place.
function RC.card(ctx: C.ViewCtx, agent: C.Agent, kids: { any }): { any }
	local sheet: any = ctx.ui.sheet
	if RC.is(sheet) and sheet.pane == agent.pane then
		local x: X = sheet
		local data = datas[sheet]
		local out: { any } = {}
		for _, child in kids do
			if type(child) == "table" and child.p ~= nil and child.p.key == "main" then table.insert(out, child) end
		end
		-- `ar-rwc-end`: the text box keeps to its end (lib/v_card.luau `text_box`).
		local at_end = data ~= nil and x.at_end == true
		table.insert(out, U.el("div", {
			key = "body",
			class = "ar-card-body ar-rwc" .. (if at_end then " ar-rwc-end" else "") .. (if x.req ~= nil and data ~= nil then " is-moving" else ""),
		}, list_nodes(x, data, agent)))
		table.insert(out, bar_node(x, data, agent))
		return out
	end
	return kids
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

-- A reveal scrolls every scroller the row sits in, the lane too: alone it
-- would leave the pick at the lane's edge, the card pushed down and its bar
-- off the screen (the phone, 2026-12-16). The next frame puts the card back
-- where a tap on it puts it (roster.luau `place`). A move (no `align`) keeps
-- a projects list where you scrolled it.
-- The first read (`align` "end") picks the newest row, at the end of the
-- text box, which keeps to its end until the pick moves (`at_end`,
-- lib/v_card.luau `text_box`): only the card goes to its place. A row
-- reveal there lost to the card's on the phone, whose frames coalesce, and
-- the rewind opened at the oldest row; a `scroll` to the end went out
-- before the rows' layout and stopped short (2026-12-18). Kept to its end,
-- the box opens there on a client that comes back too (the phone app
-- after a force quit draws each box at its top). A drag lets it go (Tern's
-- `scroll` `stick`); what pulled the rows back under a drag was the card
-- moving lanes (RC.keep_lane). Any other reveal ends the hold.
local function reveal(sheet: C.Sheet, x: X, h: any, align: string?)
	local box = if x.pick ~= nil and sheet.pane ~= nil then h.box_path(sheet.pane) else nil
	if box == nil then return end
	if align == "end" then
		x.at_end = true
	else
		x.at_end = nil
		h.reveal(box .. ".r" .. x.pick, align)
	end
	h.place(sheet.pane, align ~= nil)
end

-- Opens the rewind on the agent's card (rwp-open), and the card when it is
-- closed (a crew's picked member is open already: its crew stays open).
function RC.open(ui: any, agent: C.Agent, h: any)
	require("./pop").close_all(ui, true)
	local sheet: C.Sheet = { kind = "rewind", pane = agent.pane, sel = 1, cancel = false }
	local x: X = sheet :: any
	x.card, x.identity, x.title = true, h.identity(agent), agent.title
	ui.sheet = sheet
	if C.open_pane(ui) ~= agent.pane then ui.open = agent.pane end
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
	elseif act == "rwp-pick" then
		local i = tonumber(value)
		if data ~= nil and i ~= nil and data.rows[i] ~= nil and x.going == nil then
			if pickable(data.rows[i]) then
				x.pick, x.cause, x.at_end = i, nil, nil
			end
		end
	elseif act == "rwp-move" then
		local step = n or tonumber(value) or 1
		if data ~= nil and x.going == nil then
			local list = targets(data)
			if #list == 0 then return end
			local at = 0
			for k, i in list do
				if i == x.pick then at = k end
			end
			local k = math.clamp(at + (if step < 0 then -1 else 1), 1, #list)
			if list[k] ~= nil and list[k] ~= x.pick then
				x.pick, x.cause = list[k], nil
				reveal(sheet, x, h, nil)
			end
		end
	elseif act == "rwp-retry" then
		if x.req == nil then read(sheet, x, h) end
	elseif act == "rwp-go" then
		local agent = h.agent(sheet.pane)
		if data == nil or x.pick == nil or x.going ~= nil or x.req ~= nil then return end
		-- Why not: on the line at the pick, brought into sight.
		local function refuse(cause: string)
			x.cause, x.cause_at = cause, h.now()
			reveal(sheet, x, h, nil)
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
		if idle_pick(data, x.pick :: number, agent) then return end
		local row = data.rows[x.pick :: number]
		local record = h.action("rewind-to", sheet.pane, h.identity(agent), { card = true, target = row.id, last = data.last })
		if record ~= nil then
			x.going, x.going_at, x.cause = record.id, h.now(), nil
			RC.goings[sheet.pane :: number] = { id = record.id, user = row.k == "user" }
			h.render_later(require("./rewind_page").WAIT_S * 1000 + 200)
		else
			refuse(STALE)
		end
	end
end

function RC.data(sheet: C.Sheet): Data?
	return datas[sheet]
end

-- The ack of a Rewind here (a `rewind-to` with payload.card), with or
-- without its sheet still open (`sheet`, nil once it closed). Done: the
-- sheet closes, the Undo offer stands for the rewind (the extension's answer
-- in `ack.rewind`: its request's nonce, the message it gave back, or `long`
-- when the window stored that message under the roster's rewind key, and
-- whether a draft in omp's composer stayed), and the message fills the
-- card's field.
-- Refused: an open sheet says why on the line at the pick, brought into
-- sight (and reads the session again when it moved on: that read's reveal
-- brings it), a closed one on the reply field's mark (RC.mark).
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
			if detail == RC.MOVED then read(sheet, x, h) else reveal(sheet, x, h, nil) end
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
	if x ~= nil then h.close() end
	local agent = h.agent(pane)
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
			-- The rows stay: the line at the pick says it.
			x.cause, x.cause_at = why, h.now()
			reveal(sheet, x, h, nil)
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
	local before = datas[sheet]
	local data: Data = stored :: any
	datas[sheet] = data
	-- The pick: the same row when it is still there, else the newest row.
	local keep: number? = nil
	if before ~= nil and x.pick ~= nil then
		local was = before.rows[x.pick :: number]
		for i, row in data.rows do
			if row.id == was.id and row.k == was.k then keep = i end
		end
	end
	x.pick = keep or newest(data)
	x.error = nil
	reveal(sheet, x, h, if before == nil then "end" else "start")
end

-- Whether `sheet` is a card rewind.
function RC.is(sheet: any): boolean
	return type(sheet) == "table" and sheet.kind == "rewind" and sheet.card == true
end

-- The card that draws `pane` in `list` (its crew's root for a crew member,
-- lib/links.luau `project`) and the lane it stands in.
local function card_of(list: C.List, pane: number): (number?, C.Lane?)
	for _, agent in list.agents do
		if agent.pane == pane then
			for _, crew in list.crews or {} do
				if agent.crew ~= nil and crew.root == agent.crew then return crew.root, crew.lane end
			end
			return pane, agent.lane
		end
	end
	return nil, nil
end

-- While a card's rewind is open, its card keeps the lane it stands in in
-- `before` (the list in hand). A card in another lane is another node, and
-- Tern draws its text box anew at its top: a crew card, whose lane follows
-- every member, threw the rows back each time a worker started or stopped
-- (the user, 2026-12-19, of a crew's lead: "scroll attempts bounce back to
-- the anchor"; disbanding the crew ended it). A copy of `list` with the card
-- in its lane from `before` (a crew's root and the crew: the root's own
-- lane stays in `own_lane`), or nil when the card did not move. The roster
-- takes it for each new list (roster.luau `look`) and for the focus's view
-- of it (lib/search.luau `refresh`); the rewind's close lets the card go.
-- The copy keeps the list's rev, so the roster does not read the list again
-- until it changes; it reads it once when the rewind closes (RC.keeps).
function RC.keep_lane(ui: any, before: C.List?, list: C.List?): C.List?
	local sheet = ui.sheet
	if not RC.is(sheet) or before == nil or list == nil or sheet.pane == nil then return nil end
	local was_card, was_lane = card_of(before, sheet.pane)
	local card, lane = card_of(list, sheet.pane)
	if was_card == nil or was_card ~= card or was_lane == nil or was_lane == lane then return nil end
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
	-- The members out of their crew's lane, as lib/links.luau `project`
	-- counts them, against the lane the crew keeps.
	if copy.crews ~= nil and list.facts.in_crews ~= nil then
		local by: { [number]: C.Agent } = {}
		for _, agent in copy.agents do by[agent.pane] = agent end
		local in_crews = { needs = 0, working = 0, idle = 0 }
		for _, crew in copy.crews do
			for _, member in crew.members do
				local agent = by[member]
				local own = if agent ~= nil then agent.own_lane or agent.lane else nil
				if own ~= nil and own ~= crew.lane then (in_crews :: any)[own] += 1 end
			end
		end
		copy.facts.in_crews = in_crews
	end
	return copy
end

-- Whether the card rewind on `pane` is still open, so its card still keeps
-- its lane (RC.keep_lane).
function RC.keeps(ui: any, pane: number): boolean
	return RC.is(ui.sheet) and ui.sheet.pane == pane
end

return RC
