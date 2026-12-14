--!nonstrict
-- Run with: luau tests/rewind_page.test.luau
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local RewindPage = require("../lib/rewind_page")
local C = require("../lib/contracts")

local T = require("./helpers/check")
local check = T.check

-- omp's transcript as `cx.session:surface` gives it: rows of `main`, each
-- read whole by its id.
local function message(id: string, text: string, pen: boolean?): any
	local tools = {
		{ id = id .. "/tools/copy", k = "icon", p = { actions = { click = "copy-message" } } },
		{ id = id .. "/tools/3", k = "text", p = { role = "omp.user.time", spans = { { t = "09:12 AM" } } } },
	}
	if pen ~= false then
		table.insert(tools, 2, { id = id .. "/tools/edit", k = "icon", p = { actions = { click = "edit-turn" } } })
	end
	return { id = id, k = "card", p = { role = "omp.user", actions = { hold = { "x" } } }, c = {
		{ id = id .. "/tools", k = "row", p = { role = "omp.user.tools" }, c = tools },
		{ id = id .. "/1", k = "md", p = { text = text } },
	} }
end
local function tool(id: string, name: string): any
	return { id = id, k = "tool", p = { name = name, role = "omp.tool." .. name } }
end
local function answer(id: string, text: string): any
	return { id = id, k = "col", p = { role = "omp.assistant" }, c = { { id = id .. "/t1", k = "md", p = { text = text } } } }
end

local function surface(rows: { any }): (any) -> any
	local by: { [string]: any } = {}
	local top: { any } = {}
	for _, row in rows do
		by[row.id] = row
		table.insert(top, { id = row.id, k = row.k, p = row.p })
	end
	return function(opts: any): any
		if opts.root == "main" then
			return { surface = { id = "s:1", role = "omp.session" }, main = { id = "main", k = "col", c = top } }
		end
		local row = by[opts.root]
		return if row ~= nil then { surface = { id = "s:1" }, main = row } else nil
	end
end

local ROWS = {
	message("main/1", "First"),
	answer("main/2", "one"),
	message("main/3", "Second"),
	tool("main/4", "edit"),
	tool("main/5", "bash"),
	-- omp's own message (a synthetic card) belongs to the turn before it.
	{ id = "main/6", k = "card", p = { role = "omp.user.synthetic" }, c = {} },
	answer("main/7", "two"),
	message("main/8", "Third", false),
	answer("main/9", "three"),
}

do
	local read = RewindPage.read(surface(ROWS), 2)
	check("a read takes the newest messages, oldest first", read ~= nil and #read.turns == 2
		and read.turns[1].prompt == "Second" and read.turns[2].prompt == "Third")
	check("the messages it left out count as earlier", read.earlier == 1)
	check("a turn holds the rows up to the next message of yours", #read.turns[1].rows == 4)
	check("a turn counts its steps and file edits", read.turns[1].steps == 2 and read.turns[1].edits == 1)
	check("the pen and time come from omp's message", read.turns[1].pen == "main/3/tools/edit" and read.turns[1].time == "09:12 AM")
	check("a message without a pen has none", read.turns[2].pen == nil)
	check("the surface id goes with the read", read.sf == "s:1")
	local all = RewindPage.read(surface(ROWS), 10)
	check("a read of more than there are takes them all", #all.turns == 3 and all.earlier == 0)
end

do
	local budget = RewindPage.NODES
	RewindPage.NODES = 12
	local read = RewindPage.read(surface(ROWS), 3)
	check("past the node budget the newest message still comes", #read.turns >= 1 and read.turns[#read.turns].prompt == "Third")
	check("the turns the budget left out count as earlier", read.earlier == 3 - #read.turns and #read.turns < 3)
	RewindPage.NODES = budget
end

do
	local none, why = RewindPage.read(surface({ answer("main/1", "hi") }), 3)
	check("a pane with no message of yours reads nothing", none == nil and why == "omp shows no message of yours")
	local bad = RewindPage.read(function() error("gone") end, 3)
	check("a pane that cannot be read reads nothing", bad == nil)
end

do
	local at = surface(ROWS)
	local pen, full, sf = RewindPage.target(at, "main/3/tools/edit", "Second")
	check("the pen of the picked message is pressed", pen == "main/3/tools/edit" and full == "Second" and sf == "s:1")
	check("a message whose words changed is no target", RewindPage.target(at, "main/3/tools/edit", "Other") == nil)
	check("a pen that moved to another message is no target", RewindPage.target(at, "main/1/tools/edit", "Second") == nil)
	local _, _, why = RewindPage.target(at, "main/40/tools/edit", "Second")
	check("a message that left the pane says so", why == "that message is gone from omp's pane")
	local read = RewindPage.read(at, 2)
	local seen = { users = read.users, newest = read.newest, sig = read.sig, last = read.turns[#read.turns].prompt }
	check("the pane the page showed is still the pane", RewindPage.target(at, "main/3/tools/edit", "Second", seen) ~= nil)
	local newer = table.clone(ROWS)
	table.insert(newer, message("main/10", "Fourth"))
	local _, _, moved = RewindPage.target(surface(newer), "main/3/tools/edit", "Second", seen)
	check("a newer message the page did not show refuses the rewind", moved == RewindPage.NEWER)
	-- omp's /tree to another branch with as many messages, the newest in
	-- the same row: its answers are other calls at other times.
	local branch = table.clone(ROWS)
	branch[7] = answer("main/7", "two")
	branch[7].p = { role = "omp.assistant", at = 1797 }
	local _, _, other = RewindPage.target(surface(branch), "main/3/tools/edit", "Second", seen)
	check("another branch with as many messages refuses the rewind", other == RewindPage.NEWER)
	local sibling = table.clone(ROWS)
	sibling[8] = message("main/8", "Third, said otherwise", false)
	local _, _, words = RewindPage.target(surface(sibling), "main/3/tools/edit", "Second", seen)
	check("a sibling branch whose newest message sits in the same row refuses", words == RewindPage.NEWER)
	local late = table.clone(seen)
	late.deadline = 0
	check("the read pane alone does not judge the deadline (the verb does)", RewindPage.target(at, "main/3/tools/edit", "Second", late) ~= nil)
	local later = table.clone(ROWS)
	table.insert(later, tool("main/10", "bash"))
	check("steps after the newest message (a working turn) do not refuse it", RewindPage.target(surface(later), "main/3/tools/edit", "Second", seen) ~= nil)
end

do
	local read = RewindPage.read(surface(ROWS), 2)
	check("a read names how many messages it saw and the newest", read.users == 3 and read.newest == "main/8")
	local budget = RewindPage.NODES
	RewindPage.NODES = 12
	local first = RewindPage.read(surface(ROWS), RewindPage.FIRST)
	local more = RewindPage.read(surface(ROWS), RewindPage.FIRST + RewindPage.MORE)
	check("Earlier messages reaches past what the budget left out", #more.turns > #first.turns)
	RewindPage.NODES = budget
end

do
	local section = { id = "main/7/k0", k = "section", p = { head = "main/7/k0/head", actions = { click = "x" }, collapsed = true }, c = {
		{ id = "main/7/k0/head", k = "text", p = { text = "Thought for 2s" } },
		{ id = "main/7/k0/body", k = "md", p = { text = "body" } },
	} }
	local copy = RewindPage.copy(section)
	check("a copy drops omp's own acts", copy.p.actions == nil and copy.p.collapsed == true)
	check("a prop that names a child by id gets the child", type(copy.p.head) == "table" and copy.p.head.p.text == "Thought for 2s")
	check("that child leaves the children", #copy.c == 1 and copy.c[1].k == "md")
	check("omp's id becomes the copy's key", copy.p.key == "omain/7/k0")
	local dotted = RewindPage.copy({ id = "main/2/a.b", k = "text", p = {} })
	check("a dot in an id cannot split the copy's path", dotted.p.key == "omain/2/a_b")
end

-- The page in the block: open, read, pick, rewind.
local function agent(state: string?): any
	return { pane = 7, program = "omp", state = state or "idle", title = "Fix the parser", cwd = "/w", since = 1 }
end
local function harness(): (any, { any }, any)
	local ui: any = { drafts = {}, open = 7, view = "agents" }
	local sent: { any } = {}
	local log: any = { closed = false, field = nil, reveals = {}, store = nil }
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
		close = function() log.closed = true; ui.sheet = nil end,
		reveal = function(path, align) table.insert(log.reveals, { path = path, align = align }) end,
		field = function(a) log.field = a.pane end,
		store = function(key) return if key == C.rewind_key(3) then log.store else nil end,
		roster_pane = 3,
		render_later = function() end,
		now = function() return 100 end,
	}
	log.hooks = hooks
	return ui, sent, log
end
local function stored(req: string, n: number): any
	local read = RewindPage.read(surface(ROWS), n)
	read.schema, read.at, read.pane, read.req = C.SCHEMA, 1, 7, req
	return read
end

do
	local ui, sent, log = harness()
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	check("opening the page asks the window for the first messages", ui.sheet ~= nil and ui.sheet.kind == "rewind"
		and sent[1].act == "rewind-read" and sent[1].payload.turns == RewindPage.FIRST)
	log.store = stored(sent[1].id, 3)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	local page = RewindPage.page(ui.sheet)
	check("the read's turns reach the page", page.data ~= nil and #page.copies == 3)
	check("the newest message opens in sight", log.reveals[1].path == RewindPage.turn_path(3) and log.reveals[1].align == "end")
	RewindPage.act(ui, "rwp-move", nil, -1, log.hooks)
	check("the first pick upward skips a message omp offers no rewind to", ui.sheet.picked == 2)
	RewindPage.act(ui, "rwp-pick", "3", nil, log.hooks)
	check("a tap on a message with no pen picks nothing", ui.sheet.picked == 2)
	RewindPage.act(ui, "rwp-pick", "2", nil, log.hooks)
	check("a second tap on the pick clears it", ui.sheet.picked == nil)
	RewindPage.act(ui, "rwp-pick", "2", nil, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("Rewind asks omp's pen of the pick", sent[2].act == "rewind-to" and sent[2].payload.pen == "main/3/tools/edit"
		and sent[2].payload.text == "Second" and ui.sheet.going == sent[2].id)
	RewindPage.act(ui, "rwp-pick", "1", nil, log.hooks)
	check("the pick holds while the rewind goes", ui.sheet.picked == 2)
	RewindPage.absorb(ui, sent[2], { status = "done" }, true, log.hooks)
	check("a done rewind closes the page and hands the field the focus", log.closed and log.field == 7)
end

do
	local ui, sent, log = harness()
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	log.store = stored(sent[1].id, 2)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-pick", "1", nil, log.hooks)
	RewindPage.act(ui, "rwp-more", nil, nil, log.hooks)
	check("Earlier messages asks for more", sent[2].act == "rewind-read" and sent[2].payload.turns == RewindPage.FIRST + RewindPage.MORE)
	log.store = stored(sent[2].id, 3)
	RewindPage.absorb(ui, sent[2], { status = "done" }, true, log.hooks)
	check("the pick keeps its message when earlier ones come in above it", ui.sheet.picked == 2)
	check("the place stays at the oldest turn shown before", log.reveals[2].path == RewindPage.turn_path(2) and log.reveals[2].align == "start")
	local stale = { id = "old", act = "rewind-read", pane = 7 }
	log.store = stored("old", 1)
	RewindPage.absorb(ui, stale, { status = "done" }, true, log.hooks)
	check("an older read's ack changes nothing", #RewindPage.page(ui.sheet).data.turns == 3)
	ui.sheet.want = RewindPage.MOST
	local data = RewindPage.page(ui.sheet).data
	data.earlier = 5
	local view = RewindPage.render({ now = 100, list = nil, ui = ui } :: any, ui.sheet, function(_, _, _, _, _, body) return body end)
	local more = Fake.find(view, function(n) return n.p ~= nil and n.p.key == "more" end)
	check("at the most messages a read takes, Earlier messages goes", more == nil)
end

do
	local ui, sent, log = harness()
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	RewindPage.absorb(ui, sent[1], { status = "refused", detail = "only omp can rewind" }, true, log.hooks)
	check("a refused read shows why on the page", ui.sheet.error == "only omp can rewind")
	RewindPage.act(ui, "rwp-retry", nil, nil, log.hooks)
	check("Try again reads once more", sent[2].act == "rewind-read" and ui.sheet.error == nil)
	log.store = stored(sent[2].id, 3)
	RewindPage.absorb(ui, sent[2], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-pick", "1", nil, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("Rewind sends what the page saw of omp's pane", sent[3].payload.users == 3 and sent[3].payload.newest == "main/8"
		and type(sent[3].payload.sig) == "string")
	RewindPage.absorb(ui, sent[3], { status = "refused", detail = RewindPage.NEWER }, true, log.hooks)
	check("a refused rewind stays on the page with why", ui.sheet ~= nil and ui.sheet.going == nil
		and ui.sheet.cause == "Not rewound: " .. RewindPage.NEWER and ui.sheet.picked == 1)
	check("a refused rewind reads omp's pane again", sent[4].act == "rewind-read")
	log.store = stored(sent[4].id, 3)
	RewindPage.absorb(ui, sent[4], { status = "done" }, true, log.hooks)
	check("the cause stays after the page reads again", ui.sheet.cause ~= nil and ui.sheet.picked == 1)
	log.agent = { pane = 7, program = "omp", state = "waiting_input" }
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("an agent that cannot rewind now sends nothing", #sent == 4 and ui.sheet.cause == "the agent cannot rewind now")
end

do
	local ui, sent, log = harness()
	RewindPage.act(ui, "rwp-open", "7", nil, log.hooks)
	log.store = stored(sent[1].id, 3)
	RewindPage.absorb(ui, sent[1], { status = "done" }, true, log.hooks)
	RewindPage.act(ui, "rwp-pick", "1", nil, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("a rewind on its way takes no second one", #sent == 2)
	local now = log.hooks.now
	log.hooks.now = function() return 100 + RewindPage.WAIT_S + 1 end
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("a rewind with no answer in time can go again", #sent == 3)
	log.hooks.now = now
	local action = log.hooks.action
	log.hooks.action = function() return nil end
	ui.sheet.going = nil
	RewindPage.act(ui, "rwp-go", nil, nil, log.hooks)
	check("a rewind Simul cannot queue says so at the button", ui.sheet.cause ~= nil and ui.sheet.going == nil)
	log.hooks.action = action
end

do
	check("an idle omp offers the page", RewindPage.can(agent("idle"), nil))
	check("a working omp offers it too", RewindPage.can(agent("working"), nil))
	check("an omp at a dialog does not", not RewindPage.can(agent("waiting_input"), nil))
	local claude = agent(); claude.program = "claude"
	check("another program does not", not RewindPage.can(claude, nil))
	check("a send on its way blocks it (omp drops its queue)", not RewindPage.can(agent(), { state = "queued" } :: any))
	local elsewhere = agent(); elsewhere.window = "w2"
	check("an agent of another window does not (its window reads its pane)", not RewindPage.can(elsewhere, nil))
end

T.done()
