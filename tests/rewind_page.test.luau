--!nonstrict
-- Run with: luau tests/rewind_page.test.luau
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local RewindPage = require("../lib/rewind_page")
local C = require("../lib/contracts")

local T = require("./helpers/check")
local check = T.check

-- omp's rewind page as `cx.session:surface` gives it while it is the pane's
-- top surface: rows of `main` (each read whole by its id) and the bar in
-- `dock` with omp's count.
local PICK = { click = "rewind-pick", hold = { { id = "copy-message" }, { id = "rewind-turn" } } }
local function message(id: string, text: string, mark: string?): any
	return { id = id, k = "card", p = { role = "omp.user", actions = PICK, mark = mark }, c = {
		{ id = id .. "/tools", k = "row", p = { role = "omp.user.tools" }, c = {} },
		{ id = id .. "/1", k = "md", p = { text = text } },
	} }
end
local function tool(id: string, name: string, mark: string?): any
	return { id = id, k = "tool", p = { name = name, role = "omp.tool." .. name, actions = PICK, mark = mark } }
end
local function answer(id: string, text: string, mark: string?): any
	return { id = id, k = "col", p = { role = "omp.assistant" }, c = { { id = id .. "/t1", k = "md", p = { text = text, actions = PICK, mark = mark } } } }
end

local function cut(node: any, depth: number): any
	local copy = { id = node.id, k = node.k, p = node.p }
	if depth > 0 and type(node.c) == "table" then
		copy.c = {}
		for _, child in node.c do table.insert(copy.c, cut(child, depth - 1)) end
	end
	return copy
end

local function surface(rows: { any }, role: string?, counter: string?): (any) -> any
	local by: { [string]: any } = {}
	for _, row in rows do by[row.id] = row end
	return function(opts: any): any
		local sf = { id = if role == "omp.session" then "s:1" else "s:3", role = role or "omp.rewind" }
		if opts.root == "main" then
			local kids = {}
			for _, row in rows do
				-- depth 1 gives a row's own props, each level deeper one more
				-- level of its children (as Tern cuts a read).
				table.insert(kids, cut(row, (opts.depth or 0) - 1))
			end
			return { surface = sf, main = { id = "main", k = "col", c = if (opts.depth or 0) >= 1 then kids else nil } }
		elseif opts.root == "dock" then
			return { surface = sf, dock = { id = "dock", k = "row", c = {
				{ id = "dock/0/1", k = "text", p = { spans = { { t = counter or "2/9", s = "dim" } } } },
			} } }
		end
		local row = by[opts.root]
		return if row ~= nil then { surface = sf, main = cut(row, opts.depth or 64) } else nil
	end
end

local function rows(pick: string?): { any }
	local marks: { [string]: string } = {}
	local order = { "main/1", "main/2/t1", "main/3", "main/4", "main/5", "main/6", "main/7/t1", "main/8", "main/9/t1" }
	local after = false
	for _, id in order do
		if id == pick then marks[id] = "pick"; after = true elseif after then marks[id] = "drop" end
	end
	return {
		{ id = "main/0", k = "row", p = { role = "omp.rewind.earlier" } },
		message("main/1", "First", marks["main/1"]),
		answer("main/2", "one", marks["main/2/t1"]),
		message("main/3", "Second", marks["main/3"]),
		tool("main/4", "edit", marks["main/4"]),
		tool("main/5", "bash", marks["main/5"]),
		message("main/6", "Third", marks["main/6"]),
		answer("main/7", "two", marks["main/7/t1"]),
		message("main/8", "Fourth", marks["main/8"]),
		answer("main/9", "three", marks["main/9/t1"]),
	}
end

-- Window: opening and reading omp's page -----------------------------------------------

do
	local _, why = RewindPage.read(surface(rows("main/8"), "omp.session"), 2)
	check("a read before omp's page shows waits for it", why == RewindPage.OPENING)
	local read = RewindPage.read(surface(rows("main/8")), 2)
	check("a read starts at the want-th newest message of yours", read ~= nil and read.rows[1].id == "main/6" and #read.rows == 4)
	check("the messages above it count as earlier", read.users == 4 and read.earlier == 2)
	check("omp's pick, its count and its page id come with the read", read.pick == "main/8" and read.counter == "2/9" and read.sf == "s:3")
	check("omp's unloaded turns show as truncated", read.truncated == true)
	local up = RewindPage.read(surface(rows("main/4")), 1)
	check("a pick above the newest messages pulls the read up to its message", up.rows[1].id == "main/3" and up.pick == "main/4")
	local part = RewindPage.read(surface(rows("main/2/t1")), 1)
	check("a pick on a reply's part finds its row", part.rows[1].id == "main/1" and part.pick == "main/2/t1")
	local budget = RewindPage.NODES
	RewindPage.NODES = 4
	local tight = RewindPage.read(surface(rows("main/8")), 4)
	check("past the node budget omp's pick still comes, and what it left out counts", tight.rows[#tight.rows].id == "main/8"
		and #tight.rows <= 2 and tight.earlier >= 2 and tight.later == 1 and tight.later_users == 0)
	RewindPage.NODES = budget
	-- A long turn after the pick reads only around it (the window's 50 ms).
	local long = rows("main/3")
	for i = 1, 300 do table.insert(long, tool("main/x" .. i, "bash")) end
	local cap = RewindPage.ROWS
	RewindPage.ROWS = 6
	local around = RewindPage.read(surface(long), 4)
	local has_pick = false
	for _, r in around.rows do if r.id == "main/3" then has_pick = true end end
	check("a long turn reads a few rows each way around omp's pick", #around.rows == 6 and around.later > 290
		and has_pick and around.rows[#around.rows].id ~= "main/x300")
	-- Earlier messages reaches past a long turn before the pick.
	local long_before = {}
	for _, r in rows("main/8") do
		table.insert(long_before, r)
		if r.id == "main/6" then
			for i = 1, 40 do table.insert(long_before, tool("main/y" .. i, "bash")) end
		end
	end
	local function first_index(read): number
		for i, r in long_before do if r.id == read.rows[1].id then return i end end
		return 0
	end
	local near = RewindPage.read(surface(long_before), 4)
	local far = RewindPage.read(surface(long_before), 4 + RewindPage.MORE)
	check("Earlier messages reads further back", first_index(far) < first_index(near))
	-- Your messages past the copy count among those a rewind takes out.
	local tail = rows("main/3")
	for i = 1, 30 do table.insert(tail, tool("main/z" .. i, "bash")) end
	table.insert(tail, message("main/zz", "Fifth"))
	local cut = RewindPage.read(surface(tail), 4)
	check("your messages past the copy count", cut.later_users == 3 and cut.later > 30)
	RewindPage.ROWS = cap
end

do
	local sent = {}
	local session = surface({
		message("main/1", "First"), answer("main/2", "one"),
	}, "omp.session")
	local ok = RewindPage.open_overlay(session, function(ev) table.insert(sent, ev) end)
	check("opening uses your newest message's own rewind", ok and sent[1].id == "main/1" and sent[1].act == "rewind-turn" and sent[1].sf == "s:1")
	sent = {}
	-- An answer's card offers the rewind in its hold menu too.
	local rowsc = { { id = "main/5", k = "col", p = { role = "omp.assistant", actions = { hold = { { id = "rewind-turn" } } } } } }
	ok = RewindPage.open_overlay(surface(rowsc, "omp.session"), function(ev) table.insert(sent, ev) end)
	check("a pane with no message of yours opens it from an answer", ok and sent[1].id == "main/5")
	sent = {}
	local none, why = RewindPage.open_overlay(surface({ { id = "main/1", k = "text", p = {} } }, "omp.session"), function(ev) table.insert(sent, ev) end)
	check("a pane that offers no rewind says so", not none and why ~= nil and #sent == 0)
	ok = RewindPage.open_overlay(surface(rows("main/8")), function(ev) table.insert(sent, ev) end)
	check("an open page is not opened again", ok and #sent == 0)
end

-- Window: what a pending ack waits for ------------------------------------------------

do
	local function check_of(kind, before)
		return { kind = kind, pane = 7, at = 1000, ms = 1000000, key = C.rewind_key(3), req = "r1", want = 4, gen = "g", before = before }
	end
	local reads = 0
	local function read() reads += 1; return true, nil end
	local function never() return false end
	local status = RewindPage.poll(surface({}, "omp.session"), check_of("open"), 1005, 1005000, read, never)
	check("an open waits for omp's page", status == nil and reads == 0)
	status = RewindPage.poll(surface({}, "omp.session"), check_of("open"), 1000 + RewindPage.WAIT_S + 1, 0, read, never)
	check("an open that never shows fails once", status == "failed")
	status = RewindPage.poll(surface(rows("main/8")), check_of("open"), 1002, 1002000, read, never)
	check("an open page is read", status == "done" and reads == 1)
	status = RewindPage.poll(surface(rows("main/8")), check_of("do", "main/8"), 1000, 1000200, read, never)
	check("a move waits while omp's pick stands still", status == nil and reads == 1)
	status = RewindPage.poll(surface(rows("main/6")), check_of("do", "main/8"), 1000, 1000200, read, never)
	check("a move reads once omp moved its pick", status == "done" and reads == 2)
	local held = C.rewind_key(44)
	RewindPage.own(held, "g", 7)
	RewindPage.save(surface(rows("main/8")), held, 7, 1, "r0", "g", function() end)
	local light = check_of("do", "main/8")
	light.key = held
	local lstatus, _, moved = RewindPage.poll(surface(rows("main/9/t1")), light, 1000, 1000200, read, never)
	check("a move among the rows the page holds needs no new copy", lstatus == "done" and moved ~= nil and moved.pick == "main/9/t1" and reads == 2)
	local far = RewindPage.poll(surface(rows("main/6")), light, 1000, 1000200, read, never)
	check("a move to a row the page does not hold reads it", far == "done" and reads == 3)
	status = RewindPage.poll(surface(rows("main/8")), check_of("do", "main/8"), 1002, 1000000 + RewindPage.SETTLE_MS + 1, read, never)
	check("a move omp ignored reads after the settle time", status == "done" and reads == 4)
	local _, why = RewindPage.poll(surface({}, "omp.session"), check_of("do", "main/8"), 1000, 1000200, read, never)
	check("a move on a page omp closed fails as closed", why == RewindPage.CLOSED)
	status = RewindPage.poll(surface({}, "omp.session"), check_of("go"), 1001, 1001000, read, function(at) return at == 1000 end)
	check("a rewind is done once the feed tells the branch moved", status == "done")
	status = RewindPage.poll(surface(rows("main/8")), check_of("go"), 1001, 1000500, read, never)
	check("right after Rewind here omp's page may still show", status == nil)
	status, why = RewindPage.poll(surface(rows("main/8")), check_of("go"), 1004, 1000000 + RewindPage.REOPEN_MS + 1, read, never)
	check("omp's page still open long after means no rewind", status == "failed" and why == "omp did not rewind")
	status = RewindPage.poll(surface({}, "omp.session"), check_of("go"), 1000 + RewindPage.WAIT_S + 1, 0, read, never)
	check("no answer at all fails at the deadline", status == "failed")
end

-- Window: the page a roster opened, closed on every way out --------------------------

do
	local store: { [string]: any } = {}
	local function set(k, v) store[k] = v end
	local key = C.rewind_key(41)
	local events = {}
	local page = surface(rows("main/8"))
	local function surface_of() return page end
	local function send(pane, ev) table.insert(events, { pane = pane, ev = ev }) end
	RewindPage.own(key, "g1", 7)
	check("an opened page is wanted", RewindPage.owns(key))
	local ok = RewindPage.save(page, key, 7, 4, "r1", "g1", set)
	check("a read is stored with its block generation and page", ok and store[key].gen == "g1" and store[key].sf == "s:3" and store[key].req == "r1")
	RewindPage.close(key, 7, surface_of, send, set)
	check("closing sends omp's own Cancel to its page", #events == 1 and events[1].ev.act == "cancel" and events[1].ev.sf == "s:3")
	check("closing drops the read", store[key] == nil and not RewindPage.owns(key))
	local again = RewindPage.save(page, key, 7, 4, "r2", "g1", set)
	check("a read after its page closed stores nothing", not again and store[key] == nil)
	-- Another page than the one this roster opened stays open.
	RewindPage.own(key, "g1", 7)
	RewindPage.save(page, key, 7, 4, "r3", "g1", set)
	local other = surface(rows("main/8"))
	local swapped = function(opts) local t = other(opts); t.surface.id = "s:9"; return t end
	events = {}
	RewindPage.close(key, 7, function() return swapped end, send, set)
	check("a page the user opened again in omp's pane stays", #events == 0)
	-- A block that reloaded: its page closes.
	local key2 = C.rewind_key(42)
	local loads = 0
	local closed: number? = nil
	RewindPage.reap(key2, "g2", function() loads += 1; return { gen = "g1", pane = 7, sf = "s:3" } end, function(pane) closed = pane end)
	check("a page whose block has a new generation closes", closed == 7 and loads == 1)
	closed = nil
	local key3 = C.rewind_key(43)
	RewindPage.reap(key3, "g1", function() loads += 1; return { gen = "g1", pane = 7, sf = "s:3" } end, function(pane) closed = pane end)
	RewindPage.reap(key3, "g1", function() loads += 1; return nil end, function(pane) closed = pane end)
	check("the store is read once, and the same block keeps its page", closed == nil and loads == 2)
end

-- Block: the copy -----------------------------------------------------------------------

do
	local section = { id = "main/7/k0", k = "section", p = { role = "omp.thinking", collapsed = true, head = "main/7/k0/head",
		actions = { click = "rewind-pick", hold = { "x" } }, hold = { "y" }, mark = "drop" }, c = {
		{ id = "main/7/k0/head", k = "text", p = { text = "Thought for 2s" } },
		{ id = "main/7/k0/body", k = "md", p = { text = "body" } },
	} }
	local copy = RewindPage.copy(section)
	check("a click goes back to omp as the node's own act", copy.p.actions ~= nil and copy.p.actions.click == "rwp-act=main/7/k0|rewind-pick" and copy.p.hold == nil)
	check("omp's marks stay", copy.p.mark == "drop" and copy.p.collapsed == true)
	check("a prop that names a child by id gets the child", type(copy.p.head) == "table" and copy.p.head.p.text == "Thought for 2s")
	check("that child leaves the children", #copy.c == 1 and copy.c[1].k == "md")
	check("omp's id becomes the copy's key", copy.p.key == "omain/7/k0")
	local dotted = RewindPage.copy({ id = "main/2/a.b", k = "text", p = {} })
	check("a dot in an id cannot split the copy's path", dotted.p.key == "omain/2/a_b")
	local marked = rows("main/8")
	RewindPage.marked(marked, "main/4")
	check("the page marks omp's pick and drops what comes after", marked[5].p.mark == "pick" and marked[6].p.mark == "drop"
		and marked[8].c[1].p.mark == "drop" and marked[4].p.mark == nil and marked[9].p.mark == "drop")
	local takes = RewindPage.takes(rows("main/3"))
	check("a rewind to a message takes it and those after, with omp's steps", takes.messages == 3 and takes.steps == 2 and takes.edits == 1 and takes.user)
	local step = RewindPage.takes(rows("main/5"))
	check("a rewind to a step keeps every message before it, and the step", step.messages == 2 and step.steps == 0 and step.edits == 0 and not step.user)
	local edit = RewindPage.takes(rows("main/4"))
	check("a rewind to an edit keeps that edit", edit.steps == 1 and edit.edits == 0)
	local function ran(id: string, name: string, target: any, status: string?): any
		local node = tool(id, name, "drop")
		node.p.target, node.p.status = target, status
		return node
	end
	local none = RewindPage.takes({ ran("main/1", "write", "agent://FixA", "done"), ran("main/2", "write", { { t = "proc://bash-1/kill" } }, "done") })
	check("a message and a stop are steps that edit no file", none.steps == 2 and none.edits == 0 and not none.unsure)
	for _, name in { "edit", "ast_edit", "write" } do
		local part = RewindPage.takes({ ran("main/1", name, "a.luau", "error") })
		check("a failed " .. name .. " may have landed", part.edits == 0 and part.unsure)
	end
	local live = RewindPage.takes({ ran("main/1", "edit", "a.luau", "running") })
	check("an edit still running is not counted as made, nor ruled out", live.edits == 0 and live.unsure)
end

-- Block: open, move, rewind, cancel --------------------------------------------------

local function agent(state: string?): any
	return { pane = 7, program = "omp", state = state or "idle", title = "Fix the parser", cwd = "/w", since = 1 }
end
local function harness(): (any, { any }, any)
	local ui: any = { drafts = {}, open = 7, view = "agents" }
	local sent: { any } = {}
	local log: any = { closed = 0, field = nil, reveals = {}, notes = {}, texts = {}, store = nil }
	local n = 0
	local hooks = {
		agent = function(pane) return if pane == 7 then log.agent or agent() else nil end,
		draft = function(pane) return ui.drafts[tostring(pane)] end,
		identity = function(a) return { pane = a.pane, state = a.state } end,
		action = function(kind, pane, identity, payload)
			n += 1
			local record = { id = "r" .. n, act = kind, pane = pane, identity = identity, payload = payload }
			table.insert(sent, record)
			return record
		end,
		close = function() log.closed += 1; ui.sheet = nil end,
		reveal = function(path, align) table.insert(log.reveals, { path = path, align = align }) end,
		field = function(a) log.field = a.pane end,
		store = function(key) return if key == C.rewind_key(3) then log.store else nil end,
		roster_pane = 3,
		note = function(url) table.insert(log.notes, url) end,
		render_later = function() end,
		now = function() return 100 end,
		place = function(pane) table.insert(log.reveals, { path = "main.app.body.card" .. pane, align = "start" }) end,
		text = function(what, pane, step)
			if what == "shown" then return not log.unseen end
			table.insert(log.texts, { what = what, pane = pane, step = step })
			return nil
		end,
		fill = function(a, text, linked) log.fill = { pane = a.pane, text = text, linked = linked }; return true end,
		unfill = function(pane, text) log.unfill = { pane = pane, text = text } end,
	}
	log.hooks = hooks
	return ui, sent, log
end
-- omp's own page: the rewind on the card first (`rwp-open`), then its
-- Every step (`rwp-full`); the card's outline read leaves the log.
local function open_page(ui: any, sent: { any }, log: any)
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	table.remove(sent)
	RewindPage.act(ui, "rwp-full", nil, nil, log.hooks)
end
local function stored(req: string, pick: string, want: number): any
	local read = RewindPage.read(surface(rows(pick)), want)
	read.schema, read.at, read.pane, read.req = C.SCHEMA, 1, 7, req
	return read
end

do
	local ui, sent, log = harness()
	open_page(ui, sent, log)
	check("opening asks the window to open omp's page", ui.sheet ~= nil and ui.sheet.kind == "rewind"
		and sent[1].act == "rewind-read" and sent[1].payload.open == true and sent[1].payload.turns == RewindPage.FIRST)
	local ctx = { ui = ui, now = 100, list = { agents = { agent() } } }
	local waiting = RewindPage.takeover(ctx)
	check("the page waits for omp's page, still, with words", Fake.find(waiting, function(nd) return nd.p ~= nil and nd.p.key == "wait" end) ~= nil)
	log.store = stored(sent[1].id, "main/8", 4)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	local page = RewindPage.page(ui.sheet)
	check("the read's rows reach the page", page.data ~= nil and #page.copies == #page.data.rows)
	check("omp's pick opens in sight", log.reveals[1].path == "main.app.body.rwt.scroll.list.omain/8" and log.reveals[1].align == "end")
	local view = RewindPage.takeover(ctx)
	local go = Fake.find(view, function(nd) return nd.p ~= nil and nd.p.key == "go" end)
	check("Rewind here goes with omp's pick", go ~= nil and go.p.actions ~= nil and go.p.actions.click == "rwp-go")
	check("the bar shows omp's own count", string.find(Fake.text(view), "turn 2/9", 1, true) ~= nil)
	check("Earlier messages shows while omp holds more", Fake.find(view, function(nd) return nd.p ~= nil and nd.p.key == "more" end) ~= nil)

	RewindPage.act(ui, "rwp-act", "main/4|rewind-pick", nil, log.hooks)
	RewindPage.sync(ui, log.hooks)
	local prefix = "tern-simul://rewind-note/3/7/" .. sent[1].id .. "/"
	check("a pending move does not resend the old underline", #log.notes == 1 and log.notes[1] == prefix .. "main/8")
	check("a tap goes to omp as its own act", sent[2].act == "rewind-do" and sent[2].payload.op.kind == "act"
		and sent[2].payload.op.id == "main/4" and sent[2].payload.op.act == "rewind-pick")
	local moving = RewindPage.takeover(ctx)
	local still = Fake.find(moving, function(nd) return nd.p ~= nil and nd.p.key == "go" end)
	check("while a move is on its way Rewind here waits", still.p.actions == nil)
	RewindPage.act(ui, "rwp-move", nil, -1, log.hooks)
	check("a second move waits for the first", #sent == 2)
	RewindPage.absorb(ui, sent[2], { status = "done", rewind = { pick = "main/4", counter = "5/9" } }, true, log.hooks)
	local after = RewindPage.page(ui.sheet)
	check("omp's acknowledgement moves the underline to the new pick", #log.notes == 2 and log.notes[2] == prefix .. "main/4")
	check("a move among the rows shown marks omp's new pick there", after.data.pick == "main/4" and after.data.counter == "5/9"
		and after.takes.steps == 1 and log.reveals[#log.reveals].align == "start")
	RewindPage.act(ui, "rwp-move", nil, -1, log.hooks)
	check("↑ picks the message of the step's own turn in Prompts", sent[3].payload.op.kind == "act" and sent[3].payload.op.id == "main/3" and sent[3].payload.op.act == "rewind-pick")
	RewindPage.absorb(ui, sent[3], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-mode", "steps", nil, log.hooks)
	RewindPage.act(ui, "rwp-move", nil, 1, log.hooks)
	check("↓ steps down in Every step (omp's ↓)", sent[4].payload.op.key == "down")
	log.store = stored(sent[4].id, "main/4", 4)
	RewindPage.absorb(ui, sent[4], { status = "done" }, true, log.hooks)

	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("Rewind here names omp's pick and page", sent[5].act == "rewind-to" and sent[5].payload.pick == "main/4" and sent[5].payload.sf == "s:3")
	RewindPage.absorb(ui, sent[5], { status = "failed", detail = RewindPage.MOVED }, true, log.hooks)
	check("a refused rewind says why at the bar and reads omp's page again", ui.sheet.cause ~= nil and sent[6].act == "rewind-read" and sent[6].payload.open == nil)
	log.store = stored(sent[6].id, "main/3", 4)
	RewindPage.absorb(ui, sent[6], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	RewindPage.absorb(ui, sent[7], { status = "done" }, true, log.hooks)
	check("a rewind to a message closes the page and the field takes it", log.closed == 1 and log.field == 7 and ui.sheet == nil)
	RewindPage.sync(ui, log.hooks)
	check("a page that closed itself sends no second cancel", #sent == 7)
end

do
	local ui, sent, log = harness()
	open_page(ui, sent, log)
	log.store = stored(sent[1].id, "main/5", 4)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	RewindPage.absorb(ui, sent[2], { status = "done" }, true, log.hooks)
	check("a rewind to a step gives nothing back to the field", log.closed == 1 and log.field == nil)
end

do
	local ui, sent, log = harness()
	open_page(ui, sent, log)
	RewindPage.act(ui, "rwp-cancel", nil, nil, log.hooks)
	check("Cancel closes omp's page with it, even while it opens", sent[2].act == "rewind-to" and sent[2].payload.cancel == true and ui.sheet == nil)
	RewindPage.sync(ui, log.hooks)
	check("and only once", #sent == 2)

	open_page(ui, sent, log)
	ui.sheet = { kind = "settings" }
	RewindPage.sync(ui, log.hooks)
	check("another sheet in its place closes omp's page", sent[4].act == "rewind-to" and sent[4].payload.cancel == true)
	RewindPage.sync(ui, log.hooks)
	check("once", #sent == 4)
end

do
	local ui, sent, log = harness()
	open_page(ui, sent, log)
	RewindPage.absorb(ui, sent[1], { status = "failed", detail = "omp holds queued messages: let them go first" }, true, log.hooks)
	local view = RewindPage.takeover({ ui = ui, now = 100, list = { agents = { agent() } } })
	check("a refused open says why in the page, with Try again", string.find(Fake.text(view), "queued messages", 1, true) ~= nil
		and Fake.find(view, function(nd) return nd.p ~= nil and nd.p.key == "retry" end) ~= nil)
	RewindPage.act(ui, "rwp-retry", nil, nil, log.hooks)
	check("Try again opens omp's page again", sent[2].act == "rewind-read" and sent[2].payload.open == true)
end

do
	local ui, sent, log = harness()
	log.agent = agent("working")
	open_page(ui, sent, log)
	log.store = stored(sent[1].id, "main/3", 4)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	local text = Fake.text(RewindPage.takeover({ ui = ui, now = 100, list = { agents = { agent("working") } } }))
	check("the bar says what the rewind takes, and that it stops the turn", string.find(text, "Takes out 3 messages of yours and 2 steps", 1, true) ~= nil
		and string.find(text, "Stops the current turn", 1, true) ~= nil and string.find(text, "1 file edit stays on disk", 1, true) ~= nil)
	-- Steps past what the page copied may hold more edits.
	local function later(edits: number): string
		local page = RewindPage.page(ui.sheet :: any)
		page.data.later, page.takes.edits = 2, edits
		return Fake.text(RewindPage.takeover({ ui = ui, now = 100, list = { agents = { agent("working") } } }))
	end
	local some, none = later(1), later(0)
	check("with later steps unread the bar gives no number of edits", string.find(some, "File edits stay on disk", 1, true) ~= nil
		and string.find(some, "1 file edit", 1, true) == nil and string.find(none, "Any file edits stay on disk", 1, true) ~= nil, some .. none)
end

do
	check("a parked agent offers no page", not RewindPage.can({ pane = 1, program = "omp", state = "idle", parked = true } :: any, nil))
	check("an agent of another window offers no page", not RewindPage.can({ pane = 1, program = "omp", state = "idle", window = "w2" } :: any, nil))
	check("a send on its way offers no page", not RewindPage.can(agent(), { state = "sending" } :: any))
	check("an idle omp offers it", RewindPage.can(agent(), nil))
	local function row(state: string): any
		return { state = "draft", flights = { { id = "a", text = "one", state = state, at = 1 } } }
	end
	check("a row that omp holds offers no page, one that will not go does", not RewindPage.can(agent(), row("queued")) and RewindPage.can(agent(), row("not_sent")) and RewindPage.can(agent(), row("failed")))
	check("a hibernated omp offers it", RewindPage.can({ pane = 1, program = "omp", state = "idle", sleep = "asleep" } :: any, nil))
end

-- Review fixes: the commit's own pick, late pages, earlier receipts, layouts.
do
	check("omp's pick is read on its node", RewindPage.picked(surface(rows("main/4")), "main/4") and not RewindPage.picked(surface(rows("main/4")), "main/3"))
	local key = C.rewind_key(51)
	local events = {}
	local page = surface(rows("main/8"))
	local session = surface({}, "omp.session")
	local shown = session
	local function send(pane, ev) table.insert(events, { pane = pane, ev = ev }) end
	RewindPage.own(key, "g1", 70)
	RewindPage.save(page, key, 70, 4, "r1", "g1", function() end)
	-- omp asks about a summary: its page is gone while Simul cancels.
	RewindPage.close(key, 70, function() return shown end, send, function() end, true)
	check("a page closed mid-rewind sends nothing while omp's page is away", #events == 0)
	shown = page
	RewindPage.linger(function() return shown end, send, os.time())
	check("omp's page shown again after it closes too", #events == 1 and events[1].ev.act == "cancel")
	RewindPage.linger(function() return shown end, send, os.time())
	check("once", #events == 1)
	RewindPage.close(key, 70, function() return session end, send, function() end, true)
	RewindPage.settled(70)
	RewindPage.linger(function() return page end, send, os.time())
	check("after the rewind finished, omp's next page is the user's own", #events == 1)
	-- A rewind that went through after its page closed (its branch moved).
	local Rewound = require("../lib/rewound")
	RewindPage.close(key, 71, function() return session end, send, function() end, true)
	Rewound.observe(71, "A", "", os.time() + 1, { from = "a", to = "b", at = os.time() + 1 }, os.time() - 10)
	RewindPage.linger(function() return page end, send, os.time() + 1)
	check("a rewind that went through later ends the watch", #events == 1)
	-- A receipt of an earlier page leaves a newer one alone.
	local key2 = C.rewind_key(52)
	RewindPage.own(key2, "g1", 8)
	RewindPage.save(page, key2, 8, 4, "r2", "g1", function() end)
	check("a page is the one it read", RewindPage.is(key2, "s:3") and not RewindPage.is(key2, "s:2"))
	check("a check of another agent's page is not current", RewindPage.current(key2, 8) and not RewindPage.current(key2, 7))
	-- A store that cannot write fails the read instead of throwing.
	local ok, why = RewindPage.save(page, key2, 8, 4, "r3", "g1", function() error("disk full") end)
	check("a store write that fails fails the read", not ok and why ~= nil and string.find(why, "disk full", 1, true) ~= nil)
	-- A fork's strip changes omp's rows: a move then reads them anew.
	local held = C.rewind_key(53)
	RewindPage.own(held, "g", 7)
	RewindPage.save(surface(rows("main/8")), held, 7, 1, "r0", "g", function() end)
	local forked = rows("main/9/t1")
	table.insert(forked, { id = "main/strip", k = "row", p = { role = "omp.rewind.strip" } })
	local reads = 0
	local status, _, moved = RewindPage.poll(surface(forked), { kind = "do", pane = 7, at = 1000, ms = 1000000, key = held, req = "r1", want = 1, gen = "g", before = "main/8" },
		1000, 1000200, function() reads += 1; return true, nil end, function() return false end)
	check("a move that changed omp's rows reads them anew", status == "done" and moved == nil and reads == 1)
end

do
	-- A pick nested deeper than the row scan (a part in a fork's column).
	local deep = rows(nil)
	table.insert(deep, { id = "main/10", k = "row", p = { role = "omp.rewind.strip" }, c = {
		{ id = "main/10/b1", k = "col", p = { role = "omp.rewind.branch" }, c = {
			{ id = "main/10/b1/r", k = "col", p = { role = "omp.assistant" }, c = {
				{ id = "main/10/b1/r/t1", k = "md", p = { text = "other branch", actions = PICK, mark = "pick" } },
			} },
		} },
	} })
	local read = RewindPage.read(surface(deep), 1)
	check("a nested pick is found in the copied rows", read.pick == "main/10/b1/r/t1")
	-- Far below your newest message (a long turn before the strip).
	local far = rows(nil)
	for i = 1, 80 do table.insert(far, tool("main/x" .. i, "bash")) end
	table.insert(far, deep[#deep])
	local reach = RewindPage.read(surface(far), 4)
	check("a nested pick far from your newest message still comes", reach.pick == "main/10/b1/r/t1" and reach.later == 0)
	-- A page so long that Tern cuts its read of main before the strip: the
	-- strip's own read finds the pick.
	local whole = surface(far)
	local cut_main = function(opts: any): any
		if opts.root == "main" and (opts.depth or 0) > 1 then opts = table.clone(opts); opts.depth = 1 end
		return whole(opts)
	end
	local strip = RewindPage.read(cut_main, 4)
	check("a pick past a cut read of the page comes from its strip", strip.pick == "main/10/b1/r/t1" and strip.later == 0)
	local ui, sent, log = harness()
	open_page(ui, sent, log)
	read.schema, read.at, read.pane, read.req = C.SCHEMA, 1, 7, sent[1].id
	log.store = read
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	check("its reveal goes through each node above it", log.reveals[1].path == "main.app.body.rwt.scroll.list.omain/10.omain/10/b1.omain/10/b1/r.omain/10/b1/r/t1")
end

do
	local ui, sent, log = harness()
	open_page(ui, sent, log)
	log.store = stored(sent[1].id, "main/6", 4)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-move", nil, -1, log.hooks)
	check("from a message ↑ picks the message before", sent[2].payload.op.id == "main/3")
	RewindPage.absorb(ui, sent[2], { status = "done", rewind = { pick = "main/6", counter = "6/9" } }, true, log.hooks)
	RewindPage.act(ui, "rwp-move", nil, 1, log.hooks)
	check("and ↓ the message after", sent[3].payload.op.id == "main/8")
	RewindPage.absorb(ui, sent[3], { status = "done", rewind = { pick = "main/6", counter = "6/9" } }, true, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	RewindPage.absorb(ui, sent[4], { status = "failed", detail = RewindPage.UNKNOWN }, true, log.hooks)
	check("a rewind with no answer stays still, with words, and reads nothing", ui.sheet ~= nil and ui.sheet.cause == RewindPage.UNKNOWN and #sent == 4)
	RewindPage.act(ui, "rwp-cancel", nil, nil, log.hooks)
	check("Cancel after a rewind with no answer asks the window to close omp's page if it shows again", sent[5].payload.cancel == true and sent[5].payload.going == true)
end

-- The read runs in a timer call of its own: the poll waits for its outcome.
do
	local starts, finish = 0, nil
	local function start(done) starts += 1; finish = done end
	local ok = RewindPage.deferred("rq1", start)
	check("a deferred read waits while it runs", ok == nil and starts == 1)
	ok = RewindPage.deferred("rq1", start)
	check("and starts once", ok == nil and starts == 1)
	finish(true, nil)
	ok = RewindPage.deferred("rq1", start)
	check("its outcome comes once it ended", ok == true and starts == 1)
	local status = RewindPage.poll(surface(rows("main/8")), { kind = "open", pane = 7, at = 1000, ms = 1000000, key = C.rewind_key(60), req = "rq2", want = 4, gen = "g" },
		1001, 1001000, function() return nil, nil end, function() return false end)
	check("an open whose read runs still waits", status == nil)
	local open = { kind = "open", pane = 7, at = 1000, ms = 1000000, key = C.rewind_key(60), req = "rq2", want = 4, gen = "g" }
	local after = 1000 + RewindPage.WAIT_S + 1
	local reads = 0
	local first = RewindPage.poll(surface(rows("main/8")), open, after, after * 1000, function()
		reads += 1
		return RewindPage.deferred("rq2", function() end)
	end, function() return false end)
	check("a late first poll starts the read instead of failing", first == nil and reads == 1)
	local late, why = RewindPage.poll(surface(rows("main/8")), open, after, after * 1000, function()
		return RewindPage.deferred("rq2", function() end)
	end, function() return false end)
	check("a read that never ends fails the open in time", late == "failed" and why ~= nil)
	-- A read of a page that was open: its page closing ends it at once.
	local gone, gone_why = RewindPage.poll(surface(rows("main/8"), "omp.session"), { kind = "read", pane = 7, at = 1000, ms = 1000000, key = C.rewind_key(60), req = "rq3", want = 8, gen = "g" },
		1001, 1001000, function() return nil, nil end, function() return false end)
	check("a read whose page closed fails as closed at once", gone == "failed" and gone_why == RewindPage.CLOSED)
	-- An open whose page showed (its read began), then closed: at once too.
	local seen = { kind = "open", pane = 7, at = 1000, ms = 1000000, key = C.rewind_key(60), req = "rq4", want = 4, gen = "g" }
	RewindPage.deferred("rq4", function() end)
	local shut, shut_why = RewindPage.poll(surface(rows("main/8"), "omp.session"), seen, 1002, 1002000,
		function() return nil, nil end, function() return false end)
	check("an open whose page closed after it showed fails as closed at once", shut == "failed" and shut_why == RewindPage.CLOSED)
end

-- The rewind on the card (lib/rewind_card.luau) ------------------------------------

do
	local RC = require("../lib/rewind_card")
	local ui, sent, log = harness()
	ui.open = nil
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	check("card: opening reads the extension's outline on the open card", ui.open == 7 and RC.is(ui.sheet)
		and sent[1].act == "rewind-read" and sent[1].payload.card == true)
	local ctx: any = { ui = ui, now = 100, list = { agents = { agent() } } }
	check("card: no page takes the body's place", RewindPage.takeover(ctx) == nil)
	check("card: a closed card goes to its place in the lane as it opens", #log.reveals == 1 and log.reveals[1].path == "main.app.body.card7")
	local function go_node(): any
		return Fake.find(RC.bar(ui.sheet, agent()), function(nd) return nd.p ~= nil and nd.p.key == "go" end)
	end
	RC.aim(ui.sheet, "u1", true, "u2")
	check("card: Rewind here waits for the outline, which tells omp's newest message", go_node().p.actions == nil
		and RC.trouble(ui.sheet, agent()) == nil)
	log.store = {
		schema = C.SCHEMA, at = 1, pane = 7, req = sent[1].id, gen = "", card = true, last = "u2", users = 2, earlier = 0,
		rows = { { id = "u1", k = "user", text = "fix the bug" }, { id = "a1", k = "answer", text = "Fixed it." }, { id = "u2", k = "user", text = "run the tests", at = 50 } },
	}
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	check("card: then it goes", go_node().p.actions ~= nil and go_node().p.actions.click == "rwp-go")
	RC.aim(ui.sheet, nil, false, "u2")
	check("card: with no place to go to it does not", go_node().p.actions == nil and RC.trouble(ui.sheet, agent()) == nil)
	RC.aim(ui.sheet, nil, false, "u2", true)
	check("card: and says so when there is none", RC.trouble(ui.sheet, agent()).words == "omp cannot go to before this message")
	RC.aim(ui.sheet, nil, false, "u2")
	RC.aim(ui.sheet, nil, false, nil, false, 51)
	check("card: a text with the newest message alone goes to before that one", (ui.sheet :: any).to == "u2" and (ui.sheet :: any).mine == true)
	RC.aim(ui.sheet, nil, false, nil, false, 49, "u1")
	check("card: the next outline entry cannot stand in for the shown id", (ui.sheet :: any).to == nil)
	RC.aim(ui.sheet, nil, false, nil, false, 49, nil, "fix the bug")
	check("card: a different prompt within the clock tolerance cannot take the cut", (ui.sheet :: any).to == nil)
	log.store.rows[1].at = 49
	RC.aim(ui.sheet, nil, false, nil, false, 49)
	check("card: two nearby outline entries without a shown id disable Rewind here", go_node().p.actions == nil)
	RC.aim(ui.sheet, nil, false, nil, false, 49, "u2")
	check("card: the exact newest prompt still works when two entries are close", (ui.sheet :: any).to == "u2")
	RC.aim(ui.sheet, nil, false, nil, false, 90)
	check("card: but not to another one than it shows: omp went back from that already", (ui.sheet :: any).to == nil and go_node().p.actions == nil)
	RC.aim(ui.sheet, "u1", true, "u2")
	RewindPage.act(ui, "rwp-move", nil, -1, log.hooks)
	check("card: the arrows move the cut in the card's text", #log.texts == 1 and log.texts[1].what == "move" and log.texts[1].step == -1)

	local before = #sent
	log.unseen = true
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("card: a cut that the card did not draw yet is not the one it rewinds to", #sent == before and (ui.sheet :: any).going == nil)
	log.unseen = nil
	-- A message came that the text does not show yet: the outline has it.
	RC.aim(ui.sheet, "u1", true, "u1")
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	local go = sent[#sent]
	check("card: Rewind here asks for that entry, while omp's newest message is the newest one that the card shows",
		go.act == "rewind-to" and go.payload.card == true and go.payload.target == "u1" and go.payload.last == "u1")
	RewindPage.act(ui, "rwp-cancel", nil, nil, log.hooks)
	RewindPage.act(ui, "rwp-move", nil, -1, log.hooks)
	check("card: Cancel and the arrows wait while a rewind is on its way", RC.is(ui.sheet) and #log.texts == 1)
	local reads = #sent
	RewindPage.absorb(ui, go, { status = "failed", detail = RC.MOVED }, true, log.hooks)
	local trouble = RC.trouble(ui.sheet, agent())
	check("card: a branch that moved on is said over the buttons, and read again", RC.is(ui.sheet) and trouble ~= nil and trouble.bad
		and string.find(trouble.words, "Not rewound: the session moved on", 1, true) ~= nil and #sent == reads + 1 and sent[#sent].act == "rewind-read"
		and log.texts[#log.texts].what == "again")
	RewindPage.absorb(ui, sent[#sent], { status = "done" }, true, log.hooks)
	RC.aim(ui.sheet, "a1", false, "u2")
	check("card: another place ends that refusal", RC.trouble(ui.sheet, agent()) == nil)
	RC.aim(ui.sheet, "u1", true, "u2")

	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	go = sent[#sent]
	-- The card closes before omp answers: the answer still counts.
	ui.open = nil
	RewindPage.sync(ui, log.hooks)
	local said = RC.mark(ctx, agent())
	check("card: a rewind whose card closed is on its way in the reply field's mark", ui.sheet == nil and said ~= nil
		and said.words == "Rewinding" and not said.bad and not RC.offer(ctx, agent()))
	ui.open = 7
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	log.store.req = sent[#sent].id
	RewindPage.absorb(ui, sent[#sent], { status = "done" }, true, log.hooks)
	RC.aim(ui.sheet, "u2", true, "u2")
	local twice = #sent
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	trouble = RC.trouble(ui.sheet, agent())
	check("card: no second rewind while one is on its way", #sent == twice and trouble ~= nil and string.find(trouble.words, "still on its way", 1, true) ~= nil)
	RewindPage.act(ui, "rwp-cancel", nil, nil, log.hooks)
	RewindPage.absorb(ui, go, { status = "done", rewind = { card = true, gave = "fix the bug", nonce = "n9" } }, true, log.hooks)
	check("card: its message fills the field, linked, and the text goes back to rest", log.field == 7
		and log.fill ~= nil and log.fill.text == "fix the bug" and log.fill.linked == true and log.texts[#log.texts].what == "went")
	check("card: a done rewind leaves the Undo to the reply field", RC.offer(ctx, agent()) and RC.mark(ctx, agent()) == nil)
	RewindPage.act(ui, "rwp-undo", "7", nil, log.hooks)
	local undo = sent[#sent]
	check("card: Undo asks the extension to undo that rewind", undo.act == "rewind-to" and undo.payload.card == true
		and undo.payload.undo == true and undo.payload.of == "n9")
	said = RC.mark(ctx, agent())
	check("card: an Undo on its way is said by the mark, and is not offered twice", said ~= nil and said.words == "Undoing the rewind"
		and not said.bad and not RC.offer(ctx, agent()))
	RewindPage.absorb(ui, undo, { status = "done" }, true, log.hooks)
	check("card: a done Undo takes the untouched copy out and the offer goes", log.unfill ~= nil and log.unfill.text == "fix the bug"
		and not RC.offer(ctx, agent()) and RC.mark(ctx, agent()) == nil and log.texts[#log.texts].what == "undone")
	RC.undos[7] = { at = 100, nonce = "n10", session = "s-old" }
	local other = agent()
	other.omp_session = "s-new"
	check("card: another session in the pane retires the offer", not RC.offer(ctx, other))
	RC.undos[7] = { at = 100, nonce = "n10" }
	local turned = agent()
	turned.turn_started = 200
	check("card: the agent's next turn retires the offer for good", not RC.offer(ctx, turned) and not RC.offer(ctx, agent()))
	RC.undos[7] = { at = 100, nonce = "n11" }
	RewindPage.act(ui, "rwp-undo", "7", nil, log.hooks)
	RewindPage.absorb(ui, sent[#sent], { status = "failed", detail = "the branch moved" }, true, log.hooks)
	said = RC.mark(ctx, agent())
	check("card: a failed Undo says why on a bad mark, with no offer", said ~= nil and said.bad
		and said.words == "Not undone: the branch moved" and not RC.offer(ctx, agent()))
	RewindPage.act(ui, "rwp-undo-drop", "7", nil, log.hooks)
	check("card: a tap on that mark keeps the rewind", RC.mark(ctx, agent()) == nil and not RC.offer(ctx, agent()))

	-- What another sender wrote goes to the entry before it, and nothing comes back.
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	log.store.req = sent[#sent].id
	RewindPage.absorb(ui, sent[#sent], { status = "done" }, true, log.hooks)
	RC.aim(ui.sheet, "a1", false, "u2")
	RewindPage.sync(ui, log.hooks)
	check("card: the underline in omp's pane follows the cut", log.notes[#log.notes] == "tern-simul://rewind-note/3/7/" .. log.store.req .. "/2")
	log.field, log.fill = nil, nil
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	RewindPage.absorb(ui, sent[#sent], { status = "done", rewind = { card = true, nonce = "n12" } }, true, log.hooks)
	check("card: a rewind to before another sender's message leaves the field alone", log.field == nil and log.fill == nil and ui.sheet == nil)
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	ui.open = 9
	RewindPage.sync(ui, log.hooks)
	check("card: a rewind whose card closed closes with it", ui.sheet == nil)
	check("card: switching to another agent clears the old underline", log.notes[#log.notes] == "tern-simul://rewind-note-clear/3/7")
	RC.undos[7] = nil
end

-- A question of the agent came under the open rewind: omp's page cannot open.
do
	local ui, sent, log = harness()
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	log.agent = agent()
	log.agent.state = "waiting_input"
	RewindPage.act(ui, "rwp-full", nil, nil, log.hooks)
	check("card: omp's page that cannot open says so", #sent == 1 and (ui.sheet :: any).cause == "omp's page cannot open now", tostring((ui.sheet :: any).cause))
end

-- The rewind of a pane Tern hibernated: its read wakes the pane.
do
	local RC = require("../lib/rewind_card")
	local ui, sent, log = harness()
	local asleep = agent()
	asleep.sleep = "asleep"
	log.agent = asleep
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	RC.aim(ui.sheet, "u1", true, "u2")
	local wait = RC.trouble(ui.sheet, asleep)
	check("asleep: the button opens the rewind, which says it wakes the agent", RC.is(ui.sheet) and #sent == 1
		and sent[1].act == "rewind-read" and wait ~= nil and wait.wait and wait.words == "Waking the agent")
	RewindPage.act(ui, "rwp-full", nil, nil, log.hooks)
	check("asleep: omp's own page waits for the wake", #sent == 1 and RC.is(ui.sheet))
	log.store = { schema = C.SCHEMA, at = 1, pane = 7, req = sent[1].id, gen = "", card = true, last = "u1", users = 1, earlier = 0,
		rows = { { id = "u1", k = "user", text = "fix it" } } }
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("asleep again under the open rewind: Rewind here wakes it and keeps the cut", sent[2].act == "rewind-read" and (ui.sheet :: any).to == "u1"
		and (RC.trouble(ui.sheet, asleep) :: any).wait)
	RewindPage.absorb(ui, sent[2], { status = "failed", detail = "the agent did not wake: no" }, true, log.hooks)
	wait = RC.trouble(ui.sheet, asleep)
	check("asleep: a refused wake says why", wait ~= nil and wait.bad and string.find(wait.words, "agent did not wake", 1, true) ~= nil)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	log.store.req = sent[3].id
	RewindPage.absorb(ui, sent[3], { status = "done" }, true, log.hooks)
	log.agent = agent()
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("awake: Rewind here goes to that message", sent[4].act == "rewind-to" and sent[4].payload.target == "u1")
	RC.goings[7] = nil

	-- A read that failed: the button reads again.
	do
		local failed, asked, tale = harness()
		RewindPage.act(failed, "rwp-open", "7", nil, tale.hooks)
		RewindPage.absorb(failed, asked[1], { status = "failed", detail = "no outline" }, true, tale.hooks)
		local go = Fake.find(RC.bar(failed.sheet, agent()), function(nd) return nd.p ~= nil and nd.p.key == "go" end)
		check("a failed read says why, and the button reads again", (RC.trouble(failed.sheet, agent()) :: any).words == "no outline" and Fake.act(go) == "rwp-retry")
	end

	local back, saves = false, 0
	local function save() saves += 1; return back, nil end
	local check_of = { req = "w1", key = "k", at = 1000 }
	RC.wakes.k = { req = "w1", finished = false }
	check("wake: nothing is read before Tern took the wake", RC.poll_wake(check_of, 1001, save) == nil and saves == 0)
	RC.wakes.k.finished = true
	check("wake: it waits while omp starts", RC.poll_wake(check_of, 1002, save) == nil and saves == 1)
	back = true
	check("wake: the outline ends it", RC.poll_wake(check_of, 1003, save) == "done")
	RC.wakes.k = { req = "w2", finished = true }
	saves = 0
	check("wake: a read the card asked again never writes over the newer one, also once that one is done",
		RC.poll_wake({ req = "w2", key = "k", at = 1000 }, 1003, save) == "done" and saves == 1
			and RC.poll_wake(check_of, 1003, save) == "failed" and saves == 1)
	back = false
	RC.wakes.k = { req = "w1", finished = true, why = "Session file was moved or deleted" }
	local status, why = RC.poll_wake(check_of, 1004, save)
	check("wake: Tern's refusal ends it with the reason", status == "failed" and string.find(why, "Session file was moved", 1, true) ~= nil)
	check("wake: an omp that never comes back ends it", RC.poll_wake(check_of, 1000 + RC.WAKE_S + 1, save) == "failed")
	-- An outline a killed omp left is not the woken one's; a live omp's is.
	local function wake_with(pid: number?, alive: boolean, at: number): (string?, { string })
		local ran, stored = {}, {}
		local api = {
			getenv = function(name) return if name == "SIMUL_FEED_DIR" then "/feed" else nil end,
			fs = { read = function(file)
				if file == "/feed/s1.json" and pid ~= nil then return "feed" end
				if file == "/feed/s1.outline" then return "outline" end
				error("no file")
			end },
			json = { decode = function(raw)
				if raw == "feed" then return { pid = pid } end
				return if raw == "outline" then { schema = 1, session_id = "s1", rows = {}, at = at } else nil
			end, encode = function() return "{}" end },
			kv = { get = function(k) return stored[k] end, set = function(k, v) stored[k] = v end },
			process = { run = function(argv, _, done) table.insert(ran, argv[1]); done({ status = if alive then 0 else 1 }) end },
		}
		RC.wake(api, "k2", "w9", "s1", function(done) table.insert(ran, "wake"); done(nil) end)
		local since = nil
		local got = RC.poll_wake({ req = "w9", key = "k2", at = os.time() }, os.time(), function(from)
			since = from
			local data = RC.read_outline(api, "s1")
			return data ~= nil and (from == nil or data.at >= from), nil
		end)
		if since ~= nil then
			check("save refuses an outline from before the wake", at >= since or not RC.save(api, 7, "k2", "w9", "g", "s1", since))
		end
		return got, ran
	end
	local old, new = os.time() - 500, os.time() + 1
	local got, ran = wake_with(41, false, old)
	check("wake: a killed omp's outline does not end the wait", got == nil and table.concat(ran, " ") == "/bin/ps wake")
	check("wake: the woken omp's outline does", (wake_with(41, false, new)) == "done")
	check("wake: a live omp's older outline ends it", (wake_with(41, true, old)) == "done")
	got, ran = wake_with(nil, false, new)
	check("wake: with no feed file it asks no process list", got == "done" and table.concat(ran, " ") == "wake")
	check("the session of a pane with no feed is its file's", RC.session_of({ omp_session_file = "/s/2026-12-23T01-02-03-004Z_01a2-b3.jsonl" }) == "01a2-b3"
		and RC.session_of({ omp_session = "s1", omp_session_file = "/s/x_y.jsonl" }) == "s1")
end

-- The outline's rows: the point before a compaction is one of its own, and a row
-- another sender wrote carries its name.
do
	local RC = require("../lib/rewind_card")
	local rows, last = RC.rows({
		{ id = "u1", k = "user", text = "long task" },
		{ id = "a1", k = "answer", text = "Half done." },
		{ id = "k1", k = "compaction", text = "Finish the long task", before = "r1" },
		{ id = "m1", k = "user", text = "All done.", from = "LEAD: x" },
		{ id = "a2", k = "answer", text = "Noted." },
	})
	local ids = {}
	for _, row in rows do table.insert(ids, row.id .. ":" .. row.k .. (if row.from ~= nil then ":" .. row.from else "")) end
	check("rows: a compaction's `before` point comes first, a sender keeps its name", table.concat(ids, " ")
		== "u1:user a1:answer r1:before k1:compaction m1:user:LEAD: x a2:answer" and last == "m1")
	local ui, sent, log = harness()
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	log.store = { schema = C.SCHEMA, at = 1, pane = 7, req = sent[#sent].id, gen = "", card = true, last = last, users = 1, earlier = 0, rows = rows }
	RewindPage.absorb(ui, sent[#sent], { status = "done" }, true, log.hooks)
	RC.aim(ui.sheet, nil, false, nil)
	check("with no conversation yet, a rewind never goes to another sender's message", (ui.sheet :: any).to == nil)
	RC.goings[7] = nil
end

-- The card keeps its lane while its rewind is open (RC.keep_lane) ---------------------

do
	local RC = require("../lib/rewind_card")
	-- A crew of the lead (7) and a worker (8): the crew's card stands in the
	-- crew's lane, the lead's own lane in `own_lane`.
	local function crew_list(lane: string, worker: string): any
		return {
			rev = 4, facts = { counts = { needs = 0, working = 0, idle = 0 } },
			agents = {
				{ pane = 7, lane = lane, own_lane = "idle", crew = 7, state = "idle" },
				{ pane = 8, lane = worker, crew = 7, hidden_in_crew = true, state = if worker == "working" then "working" else "idle" },
			},
			crews = { { root = 7, members = { 7, 8 }, edges = {}, lane = lane, needs = {} } },
		}
	end
	local function solo_list(lane: string, state: string): any
		return { rev = 2, facts = { counts = { needs = 0, working = 0, idle = 0 } }, agents = { { pane = 7, lane = lane, state = state } } }
	end
	local ui: any = { sheet = { kind = "rewind", card = true, pane = 7 } }
	local before, after = crew_list("needs", "needs"), crew_list("working", "working")
	local kept = RC.keep_lane(ui, before, after)
	check("lane: a crew card stays in its lane while its lead's rewind is open, as a worker moves the crew",
		kept ~= nil and kept.crews[1].lane == "needs" and kept.agents[1].lane == "needs" and kept.agents[1].own_lane == "idle"
		and kept.agents[2].lane == "working" and after.crews[1].lane == "working" and after.agents[1].lane == "working")
	check("lane: the lanes count the card where it stays; the rev stays the list's",
		kept ~= nil and kept.facts.counts.needs == 1 and kept.facts.counts.working == 1 and kept.rev == after.rev)
	local counted = crew_list("working", "working")
	counted.facts.in_crews = { needs = 0, working = 0, idle = 1 }
	local recount = RC.keep_lane(ui, before, counted)
	check("lane: the members out of the kept crew's lane count as in crews, the working worker too",
		recount ~= nil and recount.facts.in_crews.working == 1 and recount.facts.in_crews.idle == 1 and recount.facts.in_crews.needs == 0)
	check("lane: a list that moves the card again keeps it there too", kept ~= nil and RC.keep_lane(ui, kept, crew_list("idle", "idle")) ~= nil
		and (RC.keep_lane(ui, kept, crew_list("idle", "idle")) :: any).crews[1].lane == "needs")
	check("lane: a card that did not move is taken as it is", RC.keep_lane(ui, before, crew_list("needs", "working")) == nil)
	ui.sheet.pane = 8
	check("lane: a worker's rewind keeps its crew's card", RC.keep_lane(ui, before, after) ~= nil)
	local broke = solo_list("working", "working")
	table.insert(broke.agents, { pane = 8, lane = "working", state = "working" })
	check("lane: a worker whose crew broke up has a card of its own: that card is not held", RC.keep_lane(ui, before, broke) == nil)
	ui.sheet.pane = 7
	local solo = RC.keep_lane(ui, solo_list("working", "working"), solo_list("needs", "idle"))
	check("lane: a card of its own keeps its lane and takes the agent's news", solo ~= nil and solo.agents[1].lane == "working" and solo.agents[1].state == "idle")
	check("lane: with no rewind open the card moves", RC.keep_lane({ sheet = nil }, before, after) == nil
		and RC.keep_lane({ sheet = { kind = "rewind", pane = 7 } }, before, after) == nil)
end

T.done()
