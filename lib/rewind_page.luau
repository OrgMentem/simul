--!strict
-- The rewind page (0.410.0; user, 2026-12-14: "i'd like full response turns,
-- at minimum. can we use Tern's ui/css/tsp?"): a sheet over the roster with
-- the agent's newest turns as omp draws them in its own pane. The window
-- reads omp's transcript through `cx.session:surface` (RewindPage.read) and
-- stores it under Contracts.rewind_key (lib/store.luau); the block copies
-- each node (RewindPage.copy), so Tern's own omp styles draw the copy:
-- tool cards, diffs, thinking, Markdown.
--
-- A tap on a message of yours, or on the reply under it, picks it: the
-- message is outlined, and it and everything after it dims (Tern's `mark`
-- `pick` and `drop`, the marks of omp's own rewind page). The foot says what
-- the rewind takes out of the conversation. Rewind sends omp's own Edit &
-- resend to that message's pen (act `rewind-to`): omp goes back to before
-- the message, keeps the first version as a branch, and puts the message in
-- its composer, which the card's field mirrors (lib/rewound.luau
-- `Rewound.arm`). omp's pane shows its own "Rewound … · Undo" notice.
--
-- Probe: ~/@dev/tern-plugins/mirror-probe (Tern 0.9.54, omp 19.6.0): three
-- turns of 42, 53 and 249 nodes read in 5 to 15 ms; omp's whole session was
-- in its pane (84 rows, 4 messages).

local C = require("./contracts")
local U = require("./ui")
local Rewound = require("./rewound")

local RewindPage = {}

-- Messages of yours a first read takes, and how many more "Earlier
-- messages" adds.
RewindPage.FIRST = 4
RewindPage.MORE = 4
-- The most messages a read takes: the store holds one read whole.
RewindPage.MOST = 40
-- The nodes a first read copies at most (the newest message always comes);
-- each Earlier messages adds as many again, so it reaches past what the last
-- read left out.
RewindPage.NODES = 12000
-- Seconds the page waits for the window's answer to a read or a rewind
-- before it says so (C11: an unknown outcome stays still, with words).
RewindPage.WAIT_S = 20

-- What the window stores: omp's turns, oldest first. `earlier`: messages of
-- yours before the first turn that the read left out.
export type Turn = {
	prompt: string,
	pen: string?,
	time: string?,
	user: any,
	rows: { any },
	steps: number,
	edits: number,
}
-- `users`, `newest` and `sig`: how many messages of yours omp's pane held,
-- the newest one's row, and a fingerprint of every row up to it (ids, roles,
-- times, tool call keys), which Rewind sends back: a pane with newer
-- messages, or on another branch of the session (omp's /tree), refuses, as
-- the page would take out turns you never saw.
-- `last`: the newest message's words (its card has no time or key of its
-- own, so a sibling branch whose newest message sits in the same row shows
-- only there). `deadline`: the epoch s after which the rewind must not run.
export type Seen = { users: number, newest: string, sig: string, last: string?, deadline: number? }
export type Read = { schema: number, at: number, pane: number, req: string, sf: string?, turns: { Turn }, earlier: number, users: number, newest: string, sig: string }

-- Window side --------------------------------------------------------------------------

local EDITS: { [string]: boolean } = { edit = true, write = true, ast_edit = true }

local function each(node: any, fn: (any) -> ())
	local stack = { node }
	while #stack > 0 do
		local n = table.remove(stack)
		if type(n) == "table" then
			fn(n)
			if type(n.c) == "table" then
				for i = #n.c, 1, -1 do
					table.insert(stack, n.c[i])
				end
			end
		end
	end
end

-- A message card of yours (`omp.user`): its text (the first Markdown), its
-- pen (omp's Edit & resend, `actions.click = "edit-turn"`) and its time.
function RewindPage.message(card: any): (string?, string?, string?)
	local text: string?, pen: string?, time: string? = nil, nil, nil
	each(card, function(n: any)
		local p = n.p
		if type(p) ~= "table" then return end
		if n.k == "md" and text == nil and type(p.text) == "string" then
			text = p.text
		elseif type(p.actions) == "table" and p.actions.click == "edit-turn" and type(n.id) == "string" then
			pen = n.id
		elseif p.role == "omp.user.time" and type(p.spans) == "table" and type(p.spans[1]) == "table" then
			time = p.spans[1].t
		end
	end)
	return text, pen, time
end

local function count(node: any): number
	local n = 0
	each(node, function() n += 1 end)
	return n
end

-- omp's tool calls in a turn, and the file edits among them (omp keeps those
-- on disk when it rewinds).
local function steps_of(rows: { any }): (number, number)
	local steps, edits = 0, 0
	for _, row in rows do
		each(row, function(n: any)
			if n.k == "tool" then
				steps += 1
				local name = if type(n.p) == "table" and type(n.p.name) == "string" then string.lower(n.p.name) else ""
				if EDITS[name] then edits += 1 end
			end
		end)
	end
	return steps, edits
end

-- FNV-1a over `text`, as 8 hex digits.
local function hash(text: string): string
	local h = 2166136261
	for i = 1, #text do
		h = bit32.bxor(h, string.byte(text, i))
		h = (h * 16777619) % 4294967296
	end
	return string.format("%08x", h)
end

-- Your messages in omp's transcript rows: their places, the newest's id, and
-- the fingerprint of the rows up to it (Seen).
local function messages(rows: { any }): ({ number }, string?, string)
	local users: { number } = {}
	for i, row in rows do
		if type(row) == "table" and type(row.p) == "table" and row.p.role == "omp.user" and type(row.id) == "string" then
			table.insert(users, i)
		end
	end
	local parts: { string } = {}
	for i = 1, (users[#users] or 0) do
		local row = rows[i]
		local p = if type(row) == "table" and type(row.p) == "table" then row.p else {}
		table.insert(parts, table.concat({ tostring(row and row.id), tostring(p.role), tostring(p.at), tostring(p.key) }, "|"))
	end
	return users, if #users > 0 then rows[users[#users]].id else nil, hash(table.concat(parts, "\n"))
end

-- omp's newest `want` messages of yours and what follows each, from
-- `surface` (a `cx.session:surface` of the agent's pane). The reads go from
-- the newest back, and stop once the budget is spent (NODES for each FIRST
-- messages asked). Nil and why when the pane shows no message of yours or
-- cannot be read.
function RewindPage.read(surface: (opts: any) -> any, want: number): ({ turns: { Turn }, earlier: number, sf: string?, users: number, newest: string, sig: string }?, string?)
	local ok, top = pcall(surface, { as = "table", root = "main", depth = 1, nodes = 5000 })
	if not ok or type(top) ~= "table" or type(top.main) ~= "table" then
		return nil, "its pane cannot be read"
	end
	local rows = if type(top.main.c) == "table" then top.main.c else {}
	local users, newest, sig = messages(rows)
	if #users == 0 or newest == nil then
		return nil, "omp shows no message of yours"
	end
	want = math.min(want, RewindPage.MOST)
	local turns: { Turn } = {}
	local budget = RewindPage.NODES * math.max(1, want / RewindPage.FIRST)
	local first = #users + 1
	for u = #users, math.max(1, #users - want + 1), -1 do
		local from, to = users[u], (users[u + 1] or (#rows + 1)) - 1
		local user: any = nil
		local after: { any } = {}
		local spent = 0
		for i = from, to do
			local id = rows[i].id
			if type(id) == "string" then
				local got_ok, got = pcall(surface, { as = "table", root = id, depth = 64, nodes = 5000 })
				local node = if got_ok and type(got) == "table" then got.main else nil
				if type(node) == "table" then
					spent += count(node)
					if i == from then user = node else table.insert(after, node) end
				end
			end
		end
		if user == nil or (spent > budget and #turns > 0) then
			break
		end
		budget -= spent
		local text, pen, time = RewindPage.message(user)
		local steps, edits = steps_of(after)
		table.insert(turns, 1, { prompt = text or "", pen = pen, time = time, user = user, rows = after, steps = steps, edits = edits })
		first = u
	end
	local sf = if type(top.surface) == "table" and type(top.surface.id) == "string" then top.surface.id else nil
	return { turns = turns, earlier = first - 1, sf = sf, users = #users, newest = newest, sig = sig }, nil
end

-- The pen to press for a rewind to before `text`: the message card the pen
-- `pen` stands in must still be that message (omp's rows move when its
-- transcript changes). Returns the pen, omp's whole text of the message and
-- the surface id, or nil and why. `seen` (the page's read): a pane with a
-- message of yours the page did not show refuses.
RewindPage.NEWER = "omp's pane changed: check it, then rewind"
function RewindPage.target(surface: (opts: any) -> any, pen: string, text: string, seen: Seen?): (string?, string?, string?)
	if seen ~= nil then
		local ok, top = pcall(surface, { as = "table", root = "main", depth = 1, nodes = 5000 })
		local rows = if ok and type(top) == "table" and type(top.main) == "table" and type(top.main.c) == "table" then top.main.c else nil
		if rows == nil then
			return nil, nil, "its pane cannot be read"
		end
		local users, newest, sig = messages(rows)
		if #users ~= seen.users or newest ~= seen.newest or sig ~= seen.sig then
			return nil, nil, RewindPage.NEWER
		end
		if seen.last ~= nil then
			local got_ok, got = pcall(surface, { as = "table", root = newest, depth = 8, nodes = 400 })
			local words = if got_ok and type(got) == "table" and type(got.main) == "table" then RewindPage.message(got.main) else nil
			if words ~= seen.last then
				return nil, nil, RewindPage.NEWER
			end
		end
	end
	local row = string.match(pen, "^(main/[^/]+)/")
	if row == nil then
		return nil, nil, "that message is gone from omp's pane"
	end
	local ok, got = pcall(surface, { as = "table", root = row, depth = 8, nodes = 400 })
	local card = if ok and type(got) == "table" then got.main else nil
	if type(card) ~= "table" or type(card.p) ~= "table" or card.p.role ~= "omp.user" then
		return nil, nil, "that message is gone from omp's pane"
	end
	local shown, found = RewindPage.message(card)
	if found ~= pen or shown == nil or not Rewound.matches(shown, text) then
		return nil, nil, "that message is gone from omp's pane"
	end
	local sf = if type(got.surface) == "table" and type(got.surface.id) == "string" then got.surface.id else nil
	return pen, shown, sf
end

-- Block side ---------------------------------------------------------------------------

-- omp's own acts on its nodes (copy, Edit & resend, its hold menu) mean
-- nothing in the copy: a tap there picks the message instead.
local STRIP: { [string]: boolean } = { actions = true, hold = true, menu = true }

-- One node of omp's surface as a node of the block: omp's id becomes its
-- key (a `.` would split Tern's dot path). A prop that names one of the
-- node's children by id (`section.head`, `card.head` and `end`,
-- `message.avatar`) gets the child itself, which Tern's builder adds and
-- names: the copy's ids are not omp's (probe: the raw id showed as text).
function RewindPage.copy(node: any): any
	local p: { [string]: any } = {}
	if type(node.p) == "table" then
		for k, v in node.p do
			if not STRIP[k] then p[k] = v end
		end
	end
	p.key = "o" .. (string.gsub(tostring(node.id), "%.", "_"))
	local named: { [string]: string } = {}
	for k, v in p do
		if type(v) == "string" and k ~= "key" and string.find(v, "/", 1, true) ~= nil then named[v] = k end
	end
	local kids: { any }? = nil
	local moved = false
	if type(node.c) == "table" then
		local list: { any } = {}
		for _, child in node.c do
			if type(child) == "table" then
				local prop = if type(child.id) == "string" then named[child.id] else nil
				if prop ~= nil then
					p[prop] = RewindPage.copy(child)
					moved = true
				else
					table.insert(list, RewindPage.copy(child))
				end
			end
		end
		kids = list
	end
	if moved then
		return U.builders().node(tostring(node.k), p, kids)
	end
	return U.node(tostring(node.k), p, kids)
end

-- What the block keeps of an open page beside its sheet (never saved: the
-- sheet is, and a reload leaves the page closed; lib/view_state.luau).
export type Page = {
	data: Read?,
	-- The copies of each turn's message and rows, made once per read.
	copies: { { user: any, rows: { any } } }?,
}

local pages: { [any]: Page } = setmetatable({}, { __mode = "k" }) :: any

function RewindPage.page(sheet: C.Sheet): Page
	local page = pages[sheet]
	if page == nil then
		page = {}
		pages[sheet] = page
	end
	return page
end

-- The small fields the sheet itself holds (Route.extra).
type Extra = {
	want: number?,
	req: string?,
	req_at: number?,
	picked: number?,
	going: string?,
	going_at: number?,
	-- Why the read failed (the body says it, with Try again), and why the
	-- last rewind failed (the foot says it, at the button: C17). A shake
	-- plays for each while it is new (`_at`).
	error: string?,
	error_at: number?,
	cause: string?,
	cause_at: number?,
	identity: C.Identity?,
	title: string?,
}

local function extra(sheet: C.Sheet): Extra
	return sheet :: any
end

local PENDING: { [string]: boolean } = { sending = true, queued = true, confirming = true }

-- Whether the agent's card offers the page: an omp at its prompt or
-- working, with no send of the card's on its way or in omp's queue (omp
-- drops its queue when it rewinds), as the prompt's pen (lib/v_prompt.luau).
function RewindPage.can(agent: C.Agent?, draft: C.Draft?): boolean
	-- An agent of another window: only its own window reads its pane.
	if agent == nil or agent.window ~= nil or (agent.program ~= nil and agent.program ~= "omp") or agent.parked
		or (agent.state ~= "idle" and agent.state ~= "working") then
		return false
	end
	return draft == nil or not (PENDING[draft.state] or draft.flights ~= nil or draft.stopping or draft.after_turn
		or (draft.resend ~= nil and draft.resend.going ~= nil))
end

-- What a rewind to turn `i` takes out of the conversation: the messages
-- from it on and the steps after them.
local function band(data: Read, i: number, working: boolean): any
	local messages, steps, edits = 0, 0, 0
	for j = i, #data.turns do
		local turn = data.turns[j]
		messages += 1
		steps += turn.steps
		edits += turn.edits
	end
	local takes = if messages == 1 then "this message" else "this message and " .. U.plural(messages - 1, "later one", "later ones")
	if steps > 0 then takes ..= ", with " .. U.plural(steps, "step", "steps") end
	local rows: { any } = {
		U.div("ar-resend-r", { U.icon("history"), U.text("", "Takes out " .. takes .. "; omp keeps a copy", "t") }, "r1"),
	}
	if working then
		table.insert(rows, U.div("ar-resend-r is-warn", { U.icon("stop"), U.text("", "Stops the current turn", "t") }, "r2"))
	end
	if edits > 0 then
		table.insert(rows, U.div("ar-resend-r", { U.icon("file"), U.text("", U.plural(edits, "file edit stays", "file edits stay") .. " on disk", "t") }, "r3"))
	end
	return U.div("ar-resend ar-rw-band", rows, "band")
end

-- Whether the record begun at `at` waits past WAIT_S.
local function stalled(at: number?, now: number): boolean
	return at ~= nil and now - at > RewindPage.WAIT_S
end

-- The sheet (lib/v_sheets.luau hands in its `panel`).
function RewindPage.render(ctx: C.ViewCtx, sheet: C.Sheet, panel: (any, string, string, string, string, any, any?) -> any): any
	local x = extra(sheet)
	local page = RewindPage.page(sheet)
	local agent = if sheet.pane ~= nil then require("./model").by_pane(if ctx.list ~= nil then ctx.list.agents else nil, sheet.pane) else nil
	local title = if agent ~= nil then agent.title else (x.title or "Agent")
	local data, copies = page.data, page.copies
	local kids: { any } = {}
	if data == nil or copies == nil then
		local why = x.error or (if x.req ~= nil and stalled(x.req_at, ctx.now) then "no answer from omp's pane yet" else nil)
		if why ~= nil then
			table.insert(kids, U.div("ar-rw-note is-bad", { U.fail_glyph(x.error_at ~= nil and ctx.now - x.error_at < 2, x.error_at), U.text("", U.sentence(why), "t") }, "error"))
			table.insert(kids, U.button("retry", "Try again", "rwp-retry"))
		else
			table.insert(kids, U.div("ar-rw-note", { U.wait_spinner("Reading omp's pane"), U.text("", "Reading omp's pane", "t") }, "wait"))
		end
		return panel(ctx, "rewind", "rewind", "Rewind", title, U.div("ar-sheet-b ar-rw-b", kids, "body"), nil)
	end
	-- Earlier messages goes while a larger read can add some: at MOST asked,
	-- another read would bring the same turns.
	if data.earlier > 0 and (x.want or RewindPage.FIRST) < RewindPage.MOST then
		table.insert(kids, U.button("more", "Earlier messages (" .. data.earlier .. ")", "rwp-more", { class = "ar-rw-more" }))
	end
	local picked = x.picked
	for i, turn in data.turns do
		local copy = copies[i]
		local dropped = picked ~= nil and i >= picked
		table.insert(kids, U.el("div", { key = "t" .. i, class = "ar-rw-turn" }, {
			U.el("div", {
				key = "u",
				class = "ar-rw-user" .. (if turn.pen == nil then " is-fixed" else ""),
				mark = if picked == i then "pick" elseif dropped then "drop" else nil,
				title = if turn.pen == nil then "omp offers no rewind to this message" else "Rewind to before this message",
				actions = if turn.pen ~= nil then { click = "rwp-pick=" .. i } else nil,
			}, { copy.user }),
			U.el("div", {
				key = "r",
				class = "ar-rw-rows",
				mark = if dropped then "drop" else nil,
				actions = if turn.pen ~= nil then { click = "rwp-pick=" .. i } else nil,
			}, copy.rows),
		}))
	end
	local foot: { any } = {}
	local turn = if picked ~= nil then data.turns[picked] else nil
	if turn ~= nil then
		table.insert(foot, band(data, picked :: number, agent ~= nil and agent.state == "working"))
	end
	local row: { any } = {}
	-- A rewind whose answer is late: the outcome is unknown, so the button
	-- rests and the words say to look before a second try (C11).
	local late = x.going ~= nil and stalled(x.going_at, ctx.now)
	if x.cause ~= nil then
		table.insert(row, U.div("ar-rw-note is-bad", { U.fail_glyph(x.cause_at ~= nil and ctx.now - x.cause_at < 2, x.cause_at), U.text("", U.sentence(x.cause), "t") }, "error"))
	elseif late then
		table.insert(row, U.div("ar-rw-note", { U.text("", "No answer yet: check omp's pane before you try again", "t") }, "late"))
	end
	local going = x.going ~= nil and not late
	table.insert(row, U.el("button", {
		key = "go",
		class = "ar-btn is-primary ar-rw-go" .. (if going then " is-flying" elseif turn == nil then " is-off" else ""),
		title = if going then "Rewinding" elseif turn == nil then "Pick a message first" else "Rewind to before this message",
		actions = if turn ~= nil and not going then { click = "rwp-go" } else nil,
	}, { U.icon("rewind"), U.text("ar-btn-l", "Rewind", "l"), U.keycap({ keys = { "⏎" } }) }))
	table.insert(foot, U.div("ar-rw-act", row, "act"))
	return panel(ctx, "rewind", "rewind", "Rewind", title, U.div("ar-sheet-b ar-rw-b", kids, "body"), U.div("ar-sheet-f ar-rw-f", foot, "foot"))
end

-- The dot path of turn `i` in the sheet (for a reveal).
function RewindPage.turn_path(i: number): string
	return "layer.scrim.sheet.body.t" .. tostring(i)
end

-- Acts --------------------------------------------------------------------------------

-- What the roster hands in (roster.luau is at Luau's local limit).
export type Hooks = {
	agent: (pane: number?) -> C.Agent?,
	draft: (pane: number) -> C.Draft?,
	identity: (agent: C.Agent) -> C.Identity,
	-- Asks the window (make_action): the record, or nil when it could not go.
	action: (act: C.ActKind, pane: number, identity: C.Identity?, payload: { [string]: any }) -> C.Action?,
	close: () -> (),
	reveal: (path: string, align: string?) -> (),
	-- The card's field takes the focus (the message omp gave back goes there).
	field: (agent: C.Agent) -> (),
	store: (key: string) -> any,
	roster_pane: number,
	render_later: (ms: number) -> (),
	now: () -> number,
}

local function open(ui: any): (C.Sheet?, Extra?)
	local sheet = ui.sheet
	if sheet == nil or sheet.kind ~= "rewind" then return nil, nil end
	return sheet, extra(sheet)
end

local STALE = "Simul is not updating; try again"

local function request(sheet: C.Sheet, x: Extra, want: number, h: Hooks)
	local pane = sheet.pane
	if pane == nil then return end
	local record = h.action("rewind-read", pane, x.identity, { turns = want })
	if record ~= nil then
		x.want, x.req, x.req_at, x.error, x.error_at = want, record.id, h.now(), nil, nil
		h.render_later(RewindPage.WAIT_S * 1000 + 200)
	elseif RewindPage.page(sheet).data ~= nil then
		-- Earlier messages, or a read again: the turns shown stay; the foot
		-- says why nothing came.
		x.cause, x.cause_at = STALE, h.now()
		h.render_later(2100)
	else
		x.error, x.error_at = STALE, h.now()
		h.render_later(2100)
	end
end

-- Moves the pick by `n` messages that have a pen; from no pick, the newest.
local function step(sheet: C.Sheet, x: Extra, n: number, h: Hooks)
	local data = RewindPage.page(sheet).data
	if data == nil then return end
	local i = x.picked or (if n < 0 then #data.turns + 1 else 0)
	repeat
		i += if n < 0 then -1 else 1
	until i < 1 or i > #data.turns or data.turns[i].pen ~= nil
	if i >= 1 and i <= #data.turns then
		x.picked = i
		h.reveal(RewindPage.turn_path(i), "start")
	end
end

-- The page's acts (`rwp-…`). Returns whether it handled `act`.
function RewindPage.act(ui: any, act: string, value: string?, n: number?, h: Hooks): boolean
	if string.sub(act, 1, 4) ~= "rwp-" then return false end
	if act == "rwp-open" then
		local pane = tonumber(value) or C.open_pane(ui)
		local agent = h.agent(pane)
		if agent == nil or not RewindPage.can(agent, h.draft(agent.pane)) then return true end
		require("./pop").close_all(ui, true)
		local sheet: C.Sheet = { kind = "rewind", pane = agent.pane, sel = 1, cancel = false }
		local x = extra(sheet)
		x.identity, x.title = h.identity(agent), agent.title
		ui.sheet = sheet
		request(sheet, x, RewindPage.FIRST, h)
		return true
	end
	local sheet, x = open(ui)
	if sheet == nil or x == nil then return true end
	local busy = x.going ~= nil and not stalled(x.going_at, h.now())
	if act == "rwp-pick" then
		local i = tonumber(value)
		local data = RewindPage.page(sheet).data
		if i ~= nil and data ~= nil and data.turns[i] ~= nil and data.turns[i].pen ~= nil and not busy then
			x.picked = if x.picked == i then nil else i
			x.cause, x.cause_at = nil, nil
		end
	elseif act == "rwp-move" then
		if not busy then step(sheet, x, n or 1, h) end
	elseif act == "rwp-more" then
		request(sheet, x, (x.want or RewindPage.FIRST) + RewindPage.MORE, h)
	elseif act == "rwp-retry" then
		request(sheet, x, x.want or RewindPage.FIRST, h)
	elseif act == "rwp-go" then
		local data = RewindPage.page(sheet).data
		local turn = if data ~= nil and x.picked ~= nil then data.turns[x.picked] else nil
		local agent = h.agent(sheet.pane)
		if data == nil or turn == nil or turn.pen == nil or sheet.pane == nil then return true end
		-- A rewind on its way takes no second one, unless its answer is late.
		if busy then return true end
		if agent == nil or not RewindPage.can(agent, h.draft(agent.pane)) then
			x.cause, x.cause_at = "the agent cannot rewind now", h.now()
			h.render_later(2100)
			return true
		end
		local record = h.action("rewind-to", sheet.pane, h.identity(agent),
			{ pen = turn.pen, text = turn.prompt, users = data.users, newest = data.newest, sig = data.sig,
				last = if #data.turns > 0 then data.turns[#data.turns].prompt else nil })
		if record ~= nil then
			x.going, x.going_at, x.cause, x.cause_at = record.id, h.now(), nil, nil
			h.render_later(RewindPage.WAIT_S * 1000 + 200)
		else
			x.cause, x.cause_at = STALE, h.now()
			h.render_later(2100)
		end
	end
	return true
end

-- An ack of the page's own records. Returns whether it was one (the roster
-- then drops the record once it is final).
function RewindPage.absorb(ui: any, record: C.Action, ack: any, final: boolean, h: Hooks): boolean
	if record.act ~= "rewind-read" and record.act ~= "rewind-to" then return false end
	local sheet, x = open(ui)
	if sheet == nil or x == nil or sheet.pane ~= record.pane then return true end
	local detail = if type(ack.detail) == "string" then ack.detail else nil
	if record.act == "rewind-read" then
		if x.req ~= record.id or not final then return true end
		x.req = nil
		local data = if ack.status == "done" then h.store(C.rewind_key(h.roster_pane)) else nil
		if type(data) == "table" and data.req == record.id and type(data.turns) == "table" then
			local page = RewindPage.page(sheet)
			-- The pick keeps its message when Earlier messages adds turns above it.
			local before = page.data
			local kept = if before ~= nil and x.picked ~= nil and before.turns[x.picked] ~= nil then before.turns[x.picked].pen else nil
			local copies = {}
			for i, turn in data.turns do
				local rows = {}
				for _, row in turn.rows do table.insert(rows, RewindPage.copy(row)) end
				copies[i] = { user = RewindPage.copy(turn.user), rows = rows }
			end
			page.data, page.copies = data, copies
			x.picked = nil
			for i, turn in data.turns do
				if kept ~= nil and turn.pen == kept then x.picked = i end
			end
			x.error, x.error_at = nil, nil
			-- The newest message opens in sight, as omp's own page does; Earlier
			-- keeps the place of the oldest turn that was there before; a read
			-- again after a refused rewind keeps the pick in sight.
			if before == nil then
				h.reveal(RewindPage.turn_path(#data.turns), "end")
			elseif #data.turns > #before.turns then
				h.reveal(RewindPage.turn_path(#data.turns - #before.turns + 1), "start")
			elseif x.picked ~= nil then
				h.reveal(RewindPage.turn_path(x.picked :: number), "start")
			end
		else
			local why = detail or "omp's pane gave nothing back"
			if RewindPage.page(sheet).data ~= nil then
				-- The turns already shown stay; the foot says the read failed.
				x.cause, x.cause_at = "Not read again: " .. why, h.now()
			else
				x.error, x.error_at = why, h.now()
			end
			h.render_later(2100)
		end
		return true
	end
	if x.going ~= record.id or not final then return true end
	x.going, x.going_at = nil, nil
	if ack.status == "done" then
		local agent = h.agent(sheet.pane)
		h.close()
		if agent ~= nil then h.field(agent) end
	else
		-- omp's pane may have moved on (a newer message, another agent state):
		-- the page reads it again, the pick kept by its pen, and says why.
		request(sheet, x, x.want or RewindPage.FIRST, h)
		x.cause, x.cause_at = "Not rewound: " .. (detail or ack.status), h.now()
		h.render_later(2100)
	end
	return true
end

return RewindPage
