--!strict
-- Run with: luau tests/view_projects.test.luau
-- View 2 (lib/v_projects.luau) through the fake `tern.ui`: project card order
-- (plan 3.3), no strip, a line per agent in its card, the plus and its hidden
-- editor overlay, a card opened in
-- place, the past sessions' last line (with its `N older ›` button, which
-- opens the session explorer), a session being resumed), the cards of Tern
-- sessions' projects with no agent, the node paths j/k reveals, the acts and
-- lowercase labels.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Projects = require("../lib/v_projects")
local Model = require("../lib/model")
local Mark = require("../lib/project_mark")
local Route = require("../lib/route")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local NOW: number = sample.now

local SETTINGS: C.Settings = {
	sound = true,
	all_windows = false,
	actions = C.default_actions(),
}

-- Agents' new-agent button in the header, its agent lines and its
-- last-session line (its own default is the dots alone, checked apart).
local function classic(): any
	return { agents = { head = { "new" }, row = { "-lines", "session" } } }
end
local function ctx_of(list: C.List?, _unused: any?, cursor: number?): C.ViewCtx
	local ui: C.Ui = {
		view = "projects",
		lane = "needs",
		cursor = if cursor ~= nil then { projects = cursor } else {},
		drafts = {},
		gen = "g",
		counter = 0,
		layer_views = classic(),
	}
	return { list = list, ui = ui, settings = SETTINGS, now = NOW, detail = nil }
end

-- The roster's tree around the view, so DOT paths resolve from `main`. Every
-- tree must be one Tern would draw: no node with two children of one key.
local function tree(ctx: C.ViewCtx): Fake.Node
	local body = U.div("ar-body", { Projects.render(ctx) }, "body")
	local root = U.div("ar-app", { U.div("ar-app", { body }, "app") }, "main")
	local duplicate = Fake.duplicate_key(root)
	if duplicate ~= nil then
		error("a view Tern would refuse: " .. duplicate, 2)
	end
	return root
end

local function agent(pane: number, lane: C.Lane, project: string, extra: { [string]: any }?): C.Agent
	local a: C.Agent = {
		pane = pane,
		lane = lane,
		state = if lane == "working" then "working" else "idle",
		since = NOW - 600,
		title = "agent " .. pane,
		project = project,
		cwd = if project == "" then "" else "/work/" .. project,
		seen = false,
		dismissed = false,
		alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

local function needs(pane: number, project: string, queue: number, left: number): C.Agent
	return agent(pane, "needs", project, {
		queue = queue,
		reason = { kind = "asks", source = "classifier" },
		cache = { tone = "warm", left_s = left, deadline = NOW + left, ttl = 300 },
	})
end

local function list_of(agents: { C.Agent }): C.List
	local facts = table.clone(sample.list.facts)
	return {
		schema = 2,
		window = "main",
		gen = "g",
		rev = 1,
		at = NOW,
		agents = agents,
		facts = facts,
	}
end

-- The masonry column a project card is in, from the tree (Projects.COLUMNS).
local function col_of(root: Fake.Node, i: number): number
	for k = 1, Projects.COLUMNS do
		if Fake.path(root, string.format("main.app.body.projects.inner.c%d.p%d", k, i)) ~= nil then
			return k
		end
	end
	return 0
end

-- The node path of project card `i`, in its column.
local function box_path(root: Fake.Node, i: number): string
	return string.format("main.app.body.projects.inner.c%d.p%d", col_of(root, i), i)
end

local function box_count(root: Fake.Node): number
	local n = 0
	for k = 1, Projects.COLUMNS do
		local column = Fake.path(root, "main.app.body.projects.inner.c" .. k)
		for _, child in (column and column.c) or {} do
			if type(child.p.key) == "string" and string.match(child.p.key, "^p%d+$") ~= nil then
				n += 1
			end
		end
	end
	return n
end

local function box_name(root: Fake.Node, i: number): string?
	local name = Fake.path(root, box_path(root, i) .. ".head.name")
	return if name then name.p.text else nil
end

local function box_names(root: Fake.Node): { string }
	local out = {}
	for i = 1, box_count(root) do
		table.insert(out, box_name(root, i) or "?")
	end
	return out
end

-- The text of a row's state: the reason label or the state span.
local function state_of(row: Fake.Node): string?
	local node = Fake.find(row, function(n)
		return Fake.has_class(n, "ar-pstate") or Fake.has_class(n, "ar-reason-l")
	end)
	return if node then node.p.text else nil
end

local function row_at(root: Fake.Node, i: number, pane: number): Fake.Node?
	return Fake.path(root, C.path_project_agent(col_of(root, i), i, pane))
end

-- The sample list: 5 projects. Needs-you projects come
-- first by earliest deadline (ledger-app's is past, papyrus's 60 s away,
-- raven-kit has no known deadline), then by agent count and name.
local sample_ctx = ctx_of(sample.list)
local sample_root = tree(sample_ctx)
do
	local names = box_names(sample_root)
	check(
		"sample: box order",
		table.concat(names, ",") == "ledger-app,papyrus,raven-kit,browser-kit,homebase",
		table.concat(names, ",")
	)
end

-- Plan 3.3's order on 8 projects and the unknown one.
local many = list_of({
	needs(1, "alpha", 3, 500),
	needs(2, "bravo", 2, 100),
	needs(3, "charlie", 1, 100),
	agent(4, "idle", "charlie"),
	agent(5, "idle", "delta"),
	agent(6, "idle", "delta"),
	agent(7, "idle", "delta"),
	agent(8, "idle", "echo"),
	agent(9, "idle", "echo"),
	agent(10, "idle", "foxtrot"),
	agent(11, "idle", "foxtrot"),
	agent(12, "idle", "golf"),
	agent(13, "working", "hotel"),
	needs(14, "", 4, 10),
})
local many_ctx = ctx_of(many)
local many_root = tree(many_ctx)
do
	local names = box_names(many_root)
	check(
		"order: needs you by deadline, then count, then name; unknown last",
		table.concat(names, ",") == "charlie,bravo,alpha,delta,echo,foxtrot,golf,hotel,Unknown project",
		table.concat(names, ",")
	)
	check("order: eight projects and the unknown one", #names == 9, tostring(#names))
end

-- Every agent once in its own box, and its path resolves.
local function appears_once(root: Fake.Node, list: C.List, label: string)
	local names = box_names(root)
	local bad: { string } = {}
	for _, a in list.agents do
		local hits = 0
		for i, name in names do
			local row = row_at(root, i, a.pane)
			if row ~= nil then
				hits += 1
				local want = if a.project == "" then "Unknown project" else a.project
				if name ~= want then
					table.insert(bad, string.format("%d in %s", a.pane, name))
				end
			end
		end
		if hits ~= 1 then
			table.insert(bad, string.format("%d appears %d times", a.pane, hits))
		end
	end
	check(label, #bad == 0, table.concat(bad, "; "))
end
appears_once(sample_root, sample.list, "sample: every agent once in its box")
appears_once(many_root, many, "many: every agent once in its box")

-- No needs strip: each needs-you agent is a line in its project card.
do
	check("strip: the view has none", Fake.path(sample_root, "main.app.body.projects.needs") == nil and Fake.by_key(sample_root, "needs") == nil)
	local columns = table.clone((Fake.path(sample_root, "main.app.body.projects.inner") :: Fake.Node).c)
	local head = table.remove(columns, 1)
	check("the sort chip heads the project columns", head ~= nil and head.p.key == "grid-sort")
	table.remove(columns) -- the scroll backdrop follows the three columns
	local only_boxes, cards = #columns == Projects.COLUMNS, 0
	for k, column in columns do
		if column.p.key ~= "c" .. k then
			only_boxes = false
		end
		for _, child in column.c do
			cards += 1
			if string.match(child.p.key :: string, "^p%d+$") == nil then
				only_boxes = false
			end
		end
	end
	check("only project cards follow in the grid columns", only_boxes and cards == 5)
	local raven = Fake.path(sample_root, box_path(sample_root, 3)) :: Fake.Node
	local keys = {}
	for _, child in raven.c do
		table.insert(keys, child.p.key)
	end
	check("lines: the head and folder-keyed editor, then agents in lane order", table.concat(keys, ",") == "head,keep-new-here=%2Fwork%2Fraven-kit,a104,a105", table.concat(keys, ","))
end

-- The plus opens the form in the project's directory; the unknown project has none.
do
	local unknown_i = box_count(many_root)
	check("plus: the unknown project has none", Fake.path(many_root, box_path(many_root, unknown_i) .. ".head.plus") == nil)
	local first = Fake.path(many_root, box_path(many_root, 1) .. ".head.plus")
	local head1 = Fake.path(many_root, box_path(many_root, 1) .. ".head") :: Fake.Node
	check("plus: a project with a directory has it at the top right of its header", first ~= nil and Fake.act(first) == "new-here=/work/charlie" and head1.c[#head1.c] == first, first and tostring(Fake.act(first)))
	check("plus: it is an icon-only button", first ~= nil and Fake.has_class(first, "is-plus") and first.p.attrs["aria-label"] == "New agent in charlie" and Fake.find(first, function(n)
		return n.k == "icon" and n.p.name == "plus"
	end) ~= nil)
	local with_plus = 0
	for i = 1, box_count(many_root) - 1 do
		if Fake.path(many_root, box_path(many_root, i) .. ".head.plus") ~= nil then
			with_plus += 1
		end
	end
	check("plus: every named project has one", with_plus == 8, tostring(with_plus))
	local closed = Fake.path(many_root, box_path(many_root, 1) .. ".keep-new-here=%2Fwork%2Fcharlie") :: Fake.Node
	check("plus: the closed editor already exists at the stable path", Fake.has_class(closed, "is-closed") and Fake.by_key(closed, "editor").p.placeholder == "")
	check("an unfolded card: no counts and no `+ new`", #Fake.by_class(many_root, "ar-pc") == 0 and Fake.by_key(many_root, "foot") == nil and Fake.by_key(many_root, "none") == nil and Fake.by_key(many_root, "counts") == nil)
	check("the header folds its card: a plain row (not a button) whose act names the project", head1.k ~= "button" and string.match(Fake.act(head1) or "", "^fold=p:") ~= nil)
end

-- Agents shows its dots alone by default: no plus and no lines; its sheet
-- can put the plus in the header or as a line after the agent lines.
do
	local function keys_of(node: Fake.Node): string
		local keys = {}
		for _, child in node.c or {} do table.insert(keys, child.p.key) end
		return table.concat(keys, ",")
	end
	local ctx = ctx_of(sample.list)
	ctx.ui.layer_views = nil
	local root = tree(ctx)
	local raven = Fake.path(root, box_path(root, 3)) :: Fake.Node
	check("default: the card is its header, with the dots and no plus", keys_of(raven) == "head" and Fake.by_key(raven, "plus") == nil
		and #Fake.by_class(raven, "ar-pdot") == 2 and not Projects.has_plus(ctx, "/work/raven-kit"), keys_of(raven))
	ctx.ui.layer_views = { agents = { head = { "-none" }, row = { "-lines" } } }
	root = tree(ctx)
	raven = Fake.path(root, box_path(root, 3)) :: Fake.Node
	check("plus: out of the header, no tap field and no dots", keys_of(raven) == "head,a104,a105" and #Fake.by_class(root, "ar-pnew") == 0
		and #Fake.by_class(root, "ar-pnewline") == 0 and #Fake.by_class(root, "ar-pdots") == 0 and not Projects.has_plus(ctx, "/work/raven-kit"), keys_of(raven))
	ctx.ui.layer_views = { agents = { head = { "-none" }, row = { "-lines", "new" } } }
	root = tree(ctx)
	raven = Fake.path(root, box_path(root, 3)) :: Fake.Node
	local line = Fake.by_key(raven, "new")
	check("new agent line: last after the agent lines, with no plus in the header", keys_of(raven) == "head,a104,a105,new" and Fake.by_key(raven, "plus") == nil, keys_of(raven))
	check("new agent line: its tap field opens the form in the project's folder", line ~= nil and Fake.by_key(line, "keep-new-here=%2Fwork%2Fraven-kit") ~= nil and Projects.has_plus(ctx, "/work/raven-kit"))
	ctx.ui.layer_views = { agents = { head = { "-none" }, row = { "new" } } }
	root = tree(ctx)
	raven = Fake.path(root, box_path(root, 3)) :: Fake.Node
	local stops = 0
	for _, entry in Projects.order(ctx) do
		if entry.pane == 104 or entry.pane == 105 then stops += 1 end
	end
	check("new agent line: without agent lines the card keeps only the line, and j/k skips the agents", keys_of(raven) == "head,new" and stops == 0, keys_of(raven))
end

-- Agents' dots: one per agent under the name, inside the header, needs you
-- first, then working, idle and parked; past MAX_DOTS a count.
do
	local agents = {
		agent(1, "idle", "dots"), agent(2, "working", "dots"), needs(3, "dots", 1, 120),
		agent(4, "idle", "dots", { state = "parked" }), agent(5, "working", "dots"),
	}
	local ctx = ctx_of(list_of(agents))
	ctx.ui.layer_views = nil
	local root = tree(ctx)
	local col = Fake.path(root, box_path(root, 1) .. ".head.namecol") :: Fake.Node
	local dots = if col ~= nil then Fake.by_key(col, "dots") else nil
	local states: { string } = {}
	for _, dot in (if dots ~= nil then dots.c else nil) or {} do
		table.insert(states, (string.match(dot.p.class, "is%-(%a+)$")) or "?")
	end
	check("dots: under the name, needs you, working, idle, parked", col ~= nil and Fake.by_key(col, "name") ~= nil
		and table.concat(states, ",") == "needs,working,working,idle,parked", table.concat(states, ","))
	check("dots: the counts are their label, and the header has no count text", dots ~= nil and dots.p.title == "1 needs you · 2 working · 1 idle · 1 parked"
		and Fake.by_key(root, "preview") == nil, if dots ~= nil then dots.p.title else "")
	-- Idle out of the header: its agents and the parked one leave the dots.
	ctx.ui.layer_views = { agents = { head = { "needs", "working" } } }
	root = tree(ctx)
	local lanes = Fake.by_key(Fake.path(root, box_path(root, 1)) :: Fake.Node, "dots") :: Fake.Node
	check("dots: only the lanes in the header", #Fake.by_class(lanes, "ar-pdot") == 3 and #Fake.by_class(lanes, "is-idle") == 0 and #Fake.by_class(lanes, "is-parked") == 0)
	-- Cards by layer: the Agents card's line draws the same dots, not counts.
	ctx.ui.layer_views, ctx.ui.pivot = nil, "layer"
	local line = Fake.by_class(assert(Fake.by_key(tree(ctx), "l-agents")), "ar-lline")[1]
	local by_layer = if line ~= nil then Fake.by_key(line, "dots") else nil
	check("dots: cards by layer draw the lanes as dots, parked with idle", by_layer ~= nil and #Fake.by_class(by_layer, "ar-pdot") == 5
		and #Fake.by_class(by_layer, "is-idle") == 2 and by_layer.p.title == "1 needs you · 2 working · 2 idle"
		and Fake.find(line, function(n) return n.p ~= nil and n.p.text == "2 working" end) == nil)
	-- A done agent is in needs you, but its dot is its own, in both views.
	local with_done = table.clone(agents)
	table.insert(with_done, agent(6, "needs", "dots", { queue = 2, reason = { kind = "done", source = "classifier" } }))
	local mixed = ctx_of(list_of(with_done))
	for _, pivot in { "project", "layer" } do
		mixed.ui.layer_views, mixed.ui.pivot = nil, if pivot == "layer" then "layer" else nil
		local whole = tree(mixed)
		local from = if pivot == "layer" then Fake.by_class(assert(Fake.by_key(whole, "l-agents")), "ar-lline")[1] else Fake.path(whole, box_path(whole, 1))
		local shown = Fake.by_key(from :: Fake.Node, "dots") :: Fake.Node
		local said = {}
		for _, d in shown.c do table.insert(said, string.match(d.p.class, "is%-(%a+)$") or "?") end
		check("dots: done after needs you, cards by " .. pivot, string.find(table.concat(said, ","), "^needs,done,working,working,idle") ~= nil and #said == 6
			and string.find(shown.p.title, "1 needs you · 1 done · 2 working", 1, true) == 1, table.concat(said, ",") .. " " .. shown.p.title)
	end
	mixed.ui.layer_views, mixed.ui.pivot = { agents = { head = { "working" } } }, nil
	local hidden = tree(mixed)
	check("dots: done goes with needs you out of the header", #Fake.by_class(Fake.by_key(Fake.path(hidden, box_path(hidden, 1)) :: Fake.Node, "dots") :: Fake.Node, "ar-pdot") == 2)
	ctx.ui.pivot = nil
	-- A lane's row box: a line for each agent in that lane, parked with idle.
	local function line_keys(): string
		local keys = {}
		for _, child in (Fake.path(tree(ctx), box_path(tree(ctx), 1)) :: Fake.Node).c do
			if string.match(child.p.key, "^a%d+$") then table.insert(keys, child.p.key) end
		end
		return table.concat(keys, ",")
	end
	ctx.ui.layer_views = { agents = { row = { "needs" } } }
	check("lines: only the lane in the row", line_keys() == "a3", line_keys())
	ctx.ui.layer_views = { agents = { row = { "idle" } } }
	check("lines: idle takes the parked agent too", line_keys() == "a1,a4", line_keys())
	-- One in a `wait` call is a ring in both card kinds and says so in its
	-- line; a parked one that works keeps its own ring.
	local waits = ctx_of(list_of({ agent(1, "working", "dots"),
		agent(2, "working", "dots", { tool = { name = "wait" }, step = { waits = { subagents = {}, jobs = {} } } }),
		agent(4, "working", "dots", { state = "parked", parked_state = "working" }) }))
	waits.ui.layer_views = { agents = { row = { "working", "idle" } } }
	local waiter, parked = Fake.by_key(tree(waits), "a2") :: Fake.Node, Fake.by_key(tree(waits), "a4") :: Fake.Node
	check("lines: an agent that only waits says so, beside a still star", Fake.by_class(waiter, "ar-pstate")[1].p.text == "Waiting" and #Fake.by_class(waiter, "ar-still") == 1)
	check("lines: a parked agent that works keeps the parked ring", #Fake.by_class(parked, "ar-still") == 0 and #Fake.by_class(parked, "is-parked") == 1)
	waits.ui.layer_views, waits.ui.pivot = nil, "layer"
	local ring = Fake.by_key(Fake.by_class(assert(Fake.by_key(tree(waits), "l-agents")), "ar-lline")[1], "dots") :: Fake.Node
	check("dots: cards by layer draw a ring for one that only waits", #Fake.by_class(ring, "is-waits") == 1 and #Fake.by_class(ring, "is-working") == 2
		and ring.p.title == "2 working · 1 waiting", ring.p.title)
	local fact = require("../lib/layer_sources").list(nil)[1].answer({ lanes = { ["/w"] = { needs = 2, done = 1, working = 2, waits = 1, idle = 1 } },
		past = {}, carded = function() return true end, now = 0, recent_s = 0, short_age = function() return "" end } :: any).dirs["/w"]
	check("dots: the line's tooltip counts as the dots do", fact.title == "1 needs you · 1 done · 1 working · 1 waiting · 1 idle", fact.title)
	for i = 6, 15 do table.insert(agents, agent(i, "idle", "dots")) end
	local more = ctx_of(list_of(agents))
	more.ui.layer_views = nil
	root = tree(more)
	local many = Fake.by_key(Fake.path(root, box_path(root, 1)) :: Fake.Node, "dots") :: Fake.Node
	check("dots: 12 dots, then the rest as a count", #Fake.by_class(many, "ar-pdot") == 12 and Fake.text(Fake.by_key(many, "more") :: Fake.Node) == "+3")
end

-- The plus overlay never becomes an inline composer, including with a form open.
do
	local ctx = ctx_of(sample.list)
	local path = box_path(tree(ctx), 3) .. ".keep-new-here=%2Fwork%2Fraven-kit"
	for _, step in { 1, 2 } do
		local sheet = Route.sheet("new")
		local extra = Route.extra(sheet) :: any
		extra.step = step
		extra.filter = { text = "", cursor = 0 }
		extra.form = { cwd = "/work/raven-kit", prompt = { text = "go on", cursor = 5 } }
		ctx.ui.sheet = sheet
		local root = tree(ctx)
		local overlay = Fake.path(root, path) :: Fake.Node
		local editor = Fake.path(root, path .. ".editor") :: Fake.Node
		check("plus: step " .. tostring(step) .. " keeps only the closed editor", Fake.has_class(overlay, "is-closed") and overlay.c ~= nil and #overlay.c == 1 and editor.p.text == "" and editor.p.placeholder == "" and not Fake.has_class(editor, "is-active"))
		check("plus: the card keeps its button while the form is open", Fake.act(Fake.path(root, box_path(root, 3) .. ".head.plus") :: Fake.Node) == "new-here=/work/raven-kit")
		check("plus: no pending line without a resume", #Fake.by_class(root, "ar-pres") == 0)
	end
end

-- The header.
do
	local function header_text(root: Fake.Node, i: number, key: string): string?
		local node = Fake.path(root, box_path(root, i) .. ".head." .. key)
		return if node then node.p.text else nil
	end
	check("header: no cache deadline (layers choose the header's facts)", header_text(sample_root, 2, "deadline") == nil)

	check("header: unknown project is named so", header_text(many_root, box_count(many_root), "name") == "Unknown project")
end

-- Rows: what each state says.
do
	local function i_of(name: string): number
		for i, n in box_names(sample_root) do
			if n == name then
				return i
			end
		end
		return 0
	end
	local function says(pane: number, project: string, want: string)
		local row = row_at(sample_root, i_of(project), pane)
		local got = if row then state_of(row) else nil
		check(string.format("row %d says %q", pane, want), got == want, tostring(got))
	end
	says(101, "ledger-app", "asks")
	says(104, "raven-kit", "blocked · 2 to-dos open")
	says(105, "raven-kit", "Phase 2 of 2 · 6/9")
	says(106, "browser-kit", "3/5")
	says(107, "browser-kit", "awaits")
	says(108, "homebase", "40m")
	says(109, "homebase", "2d")
	says(110, "papyrus", "Parked 2h")

	-- An awaiting crew member says whom it waits on in a muted chip, not "working"
	-- (it is idle); unanswered work keeps the warning colour.
	local waiter = row_at(sample_root, i_of("browser-kit"), 107)
	local waiter_chips = if waiter then Fake.by_class(waiter, "ar-reason") else {}
	check("row: an awaiting crew member has a muted reason chip", #waiter_chips == 1 and Fake.has_class(waiter_chips[1], "is-t-mute"))
	local stopped_list = list_of({
		agent(1, "needs", "alpha", {
			queue = 1,
			reason = { kind = "unanswered", source = "signal" },
			cache = { tone = "warm", left_s = 100, deadline = NOW + 100, ttl = 300 },
		}),
	})
	local stopped_root = tree(ctx_of(stopped_list))
	local stopped = row_at(stopped_root, 1, 1)
	local stopped_chips = if stopped then Fake.by_class(stopped, "ar-reason") else {}
	check(
		"row: unanswered work has a chip with its own glyph (a message state is muted in the signal palette)",
		#stopped_chips == 1 and Fake.has_class(stopped_chips[1], "is-t-mute") and state_of(stopped :: Fake.Node) == "unanswered"
	)
	local asking = row_at(sample_root, i_of("ledger-app"), 101)
	local asking_chips = if asking then Fake.by_class(asking, "ar-reason") else {}
	check("row: an ask has an attention chip", #asking_chips == 1 and Fake.has_class(asking_chips[1], "is-t-you"))

	-- The palette setting colours the glyph (lib/palette.luau): the same ask in the three palettes.
	for palette, want in { signal = "is-t-you", multicolour = "is-t-ask", mono = "is-t-mute" } do
		local pctx = ctx_of(sample.list)
		pctx.settings = table.clone(SETTINGS)
		pctx.settings.palette = palette
		local prow = row_at(tree(pctx), i_of("ledger-app"), 101)
		local pchips = if prow then Fake.by_class(prow, "ar-reason") else {}
		check("row: the ask's glyph is " .. want .. " in the " .. palette .. " palette", #pchips == 1 and Fake.has_class(pchips[1], want))
		-- 103 failed: stuck in every palette.
		local frow = row_at(tree(pctx), i_of("ledger-app"), 103)
		local fchips = if frow then Fake.by_class(frow, "ar-reason") else {}
		check("row: a failed agent's glyph is stuck in the " .. palette .. " palette", #fchips == 1 and Fake.has_class(fchips[1], "is-t-stuck"))
	end

	local row = row_at(sample_root, i_of("ledger-app"), 101)
	check("row: act opens the card", row ~= nil and Fake.act(row) == "card=101")
	local working = row_at(sample_root, i_of("raven-kit"), 105)
	check("row: a working agent has omp's spinner", working ~= nil and Fake.find(working, function(n)
		return n.k == "spinner"
	end) ~= nil)
	local idle = row_at(sample_root, i_of("homebase"), 108)
	check("row: an idle agent has the plain idle lamp", idle ~= nil and #Fake.by_class(idle, "is-idle") == 1)

	-- Older settings can have a saved PNG path but no explicit mark kind.
	local logo_ctx = ctx_of(sample.list)
	logo_ctx.settings.logos = { homebase = "~/logos/homebase.png" }
	logo_ctx.logos = { homebase = "blob-1" }
	local logo_root = tree(logo_ctx)
	local logo_tile = Fake.path(logo_root, box_path(logo_root, i_of("homebase")) .. ".head.tile") :: Fake.Node
	local image = Fake.find(logo_tile, function(n)
		return n.k == "image"
	end)
	check("mark: a project with a logo shows the image of its blob", Fake.has_class(logo_tile, "is-logo") and image ~= nil and image.p.blob == "blob-1")
	local letter = Fake.path(logo_root, box_path(logo_root, i_of("ledger-app")) .. ".head.tile")
	check("mark: a project without one shows the first letter of its name", letter ~= nil and Fake.text(letter) == "l" and not Fake.has_class(letter, "is-logo"))
	local at_root = tree(ctx_of(list_of({ agent(301, "idle", "@pim") })))
	local at_tile = Fake.path(at_root, box_path(at_root, 1) .. ".head.tile")
	check("mark: a leading symbol is skipped", at_tile ~= nil and Fake.text(at_tile) == "p")
	check("mark: the unknown project has none", Fake.path(many_root, box_path(many_root, box_count(many_root)) .. ".head.tile") == nil)
	check("no project header shows a colour dot", #Fake.by_class(sample_root, "ar-dot") == 0)

	local cursor_ctx = ctx_of(sample.list, nil, 109)
	check("row: the cursor marks no row before a key showed it", #Fake.by_class(tree(cursor_ctx), "is-cursor") == 0)
	cursor_ctx.ui.cursor_keys = true
	local cursor_root = tree(cursor_ctx)
	local marked = Fake.by_class(cursor_root, "is-cursor")
	check("row: ui.cursor.projects marks one row", #marked == 1 and marked[1].p.key == "a109", tostring(#marked))
end

-- Resolve the mark against the canonical project key, never its display name.
do
	local ctx = ctx_of(list_of({ agent(301, "idle", "sample") }))
	ctx.settings = table.clone(SETTINGS)
	ctx.settings.display_names = { sample = "Élan" }
	ctx.settings.logos = { sample = "/marks/logo.png" }
	ctx.settings.colors = { sample = 7 }
	ctx.logos = { sample = "cached" }
	local kinds = { sample = "initial" }
	ctx.settings.mark_kinds = kinds
	local function tile(): Fake.Node
		local root = tree(ctx)
		return assert(Fake.path(root, box_path(root, 1) .. ".head.tile"))
	end
	local initial = tile()
	check("mark: the chosen initial ignores the cached PNG and uses the display name", Fake.text(initial) == "É" and not Fake.has_class(initial, "is-logo"))
	check("mark: a renamed tile still opens the canonical project", Fake.act(initial) == "page-open=sample")
	kinds.sample = "icon"
	local emblem = { sample = "star" }
	ctx.settings.mark_icons = emblem
	local icon = tile()
	local star = Fake.find(icon, function(n) return n.k == "icon" and n.p.name == "star" end)
	check("mark: the chosen icon ignores the cached PNG", Fake.has_class(icon, "is-symbol") and star ~= nil and not Fake.has_class(icon, "is-logo"))
	local root = tree(ctx)
	check("mark: the icon keeps the saved colour", Fake.has_class(assert(Fake.path(root, box_path(root, 1))), "is-c7"))
	for _, id in { "folder", "terminal", "globe", "smartphone", "server", "database", "cube", "book", "pen", "wrench", "flask", "star" } do
		emblem.sample = id
		local node = U.tile("sample", ctx.logos, nil, ctx.settings)
		local ok = if id == "book" or id == "flask" then #Fake.by_class(node, "ar-mark-" .. id) == 1
			else Fake.find(node, function(n) return n.k == "icon" and n.p.name == id end) ~= nil
		check("mark: the catalog draws " .. id, Mark.valid_icon(id) and ok)
	end
	emblem.sample = "unknown"
	check("mark: an invalid icon falls back to the folder", not Mark.valid_icon(emblem.sample) and Fake.find(tile(), function(n) return n.k == "icon" and n.p.name == "folder" end) ~= nil)
	kinds.sample = "file"
	local image = Fake.find(tile(), function(n) return n.k == "image" end)
	check("mark: File uses the real PNG blob", image ~= nil and image.p.blob == "cached")
	ctx.logos = nil
	local missing = tile()
	check("mark: a missing PNG shows a neutral file indicator, not the inactive icon or initial",
		Fake.has_class(missing, "is-logo") and Fake.has_class(missing, "is-missing") and Fake.text(missing) == ""
		and Fake.find(missing, function(n) return n.k == "icon" and n.p.name == "image" end) ~= nil)
	ctx.settings.mark_kinds = nil
	check("mark: a saved path with no kind still selects File when the PNG is missing", Fake.has_class(tile(), "is-missing"))
end

-- A card's lines by lane, also a crew's: its lead's row is a copy with the
-- lead's own lane (Model.projects), and its members are in no lane.
do
	local function one(pane: number, lane: C.Lane, extra: any?): any
		local a: any = { pane = pane, lane = lane, state = if lane == "working" then "working" else "idle", since = sample.now - 600,
			title = "agent " .. pane, project = "p", cwd = "/work/p", seen = false, dismissed = false, alert = false }
		for k, v in extra or {} do a[k] = v end
		return a
	end
	local list: any = { places = {}, agents = { one(4, "idle"), one(3, "working"), one(5, "idle", { crew = 1, hidden_in_crew = true }),
		one(2, "working", { crew = 1, hidden_in_crew = true }), one(1, "needs", { queue = 1, own_lane = "needs", crew = 1 }) },
		crews = { { root = 1, members = { 1, 2, 5 }, needs = { 1 }, lane = "needs", edges = {}, queue = 1 } } }
	local panes = {}
	for _, entry in Projects.order(ctx_of(list)) do table.insert(panes, tostring(entry.pane)) end
	check("order: a crew's lead that needs you comes first and its members with their lanes", table.concat(panes, " ") == "1 3 2 4 5", table.concat(panes, " "))
end

-- Projects.order: each pane once, in the cards' reading order.
do
	local order = Projects.order(sample_ctx)
	local bad: { string } = {}
	local once: { [number]: boolean } = {}
	local last_box = 0
	for _, entry in order do
		local node = Fake.path(sample_root, entry.path)
		if node == nil or node.p.key ~= "a" .. entry.pane then
			table.insert(bad, string.format("%d: %s", entry.pane, entry.path))
		end
		if once[entry.pane] then
			table.insert(bad, string.format("%d is listed twice", entry.pane))
		end
		once[entry.pane] = true
		if string.match(entry.path, "%.projects%.inner%.c%d+%.p" .. entry.box .. "%.a") == nil then
			table.insert(bad, string.format("%d: box %d does not match %s", entry.pane, entry.box, entry.path))
		elseif entry.box < last_box then
			table.insert(bad, string.format("%d: boxes out of order", entry.pane))
		else
			last_box = entry.box
		end
	end
	check("order: every path resolves and the cards are in order", #bad == 0, table.concat(bad, "; "))
	check("order: every agent exactly once, needs you ones too", #order == #sample.list.agents and once[101] == true and once[102] == true, tostring(#order))
	check("order: nothing without a list", #Projects.order(ctx_of(nil)) == 0)
	-- A close waiting for its undo time (ctx.held): its line and its place in
	-- j/k's order go, the others stay.
	local held_ctx = ctx_of(sample.list)
	held_ctx.held = { [101] = { title = "x", gen = 1 } }
	local held_order = Projects.order(held_ctx)
	local listed = false
	for _, entry in held_order do
		if entry.pane == 101 then listed = true end
	end
	local held_root = tree(held_ctx)
	check("held: the line leaves the card and j/k's order", not listed and #held_order == #sample.list.agents - 1
		and Fake.find(held_root, function(n) return n.p ~= nil and n.p.key == "a101" end) == nil
		and Fake.find(held_root, function(n) return n.p ~= nil and n.p.key == "a102" end) ~= nil)

	-- The cursor on a needs-you agent marks its line like any other.
	local needs_ctx = ctx_of(sample.list, nil, 101)
	needs_ctx.ui.cursor_keys = true
	local on_needs = tree(needs_ctx)
	local marked = Fake.by_class(on_needs, "is-cursor")
	check("order: the cursor on a needs-you agent marks its line", #marked == 1 and marked[1].p.key == "a101", tostring(#marked))
end

-- The plan 3.8 states keep the `projects` key.
do
	local loading = tree(ctx_of(nil))
	check("loading: the projects node stays", Fake.path(loading, "main.app.body.projects") ~= nil)
	check("loading: says so", Fake.text(loading) == "Loading agents…", Fake.text(loading))
	check("loading: no card or start button", box_count(loading) == 0 and Fake.by_key(loading, "start") == nil)
	check("loading: nothing to move over", #Projects.order(ctx_of(nil)) == 0)

	local empty_ctx = ctx_of(list_of({}))
	local empty = tree(empty_ctx)
	check("no agents: the projects node stays", Fake.path(empty, "main.app.body.projects") ~= nil and box_count(empty) == 0)
	local title = Fake.path(empty, "main.app.body.projects.inner.empty.title")
	check("no agents: the copy", title ~= nil and title.p.text == "No agents run")
	local hidden_ctx = ctx_of(list_of({}))
	hidden_ctx.focus_counts = { hidden = 3 }
	local hidden = Fake.text(tree(hidden_ctx))
	check("agents outside the shown spheres are hidden, not absent", string.find(hidden, "No agents run", 1, true) == nil and string.find(hidden, "3 agents are hidden", 1, true) ~= nil, hidden)
	check("no agents: the common inline form owns the launcher", Fake.path(empty, "main.app.body.projects.inner.empty.start") == nil)
	check("no agents: nothing to move over", #Projects.order(empty_ctx) == 0)
end

-- The past sessions (0.22; the user: "the last line of each card show the last
-- closed session ... and a button (same line) to open older sessions").
local PAST: { [string]: { C.PastSession } } = {
	["/work/ledger-app"] = {
		{ file = "/s/-work-ledger-app/3.jsonl", title = "LEDGER: Split the import job", at = NOW - 3 * 3600 },
		{ file = "/s/-work-ledger-app/2.jsonl", title = "Audit the ledger tables", at = NOW - 2 * 86400 },
		{ file = "/s/-work-ledger-app/1.jsonl", title = "Rename the CSV columns", at = NOW - 9 * 86400 },
	},
	["/work/papyrus"] = {
		{ file = "/s/-work-papyrus/1.jsonl", title = "Check the PDF fonts", at = NOW - 600 },
	},
	-- A directory no card shows.
	["/work/elsewhere"] = {
		{ file = "/s/-work-elsewhere/1.jsonl", title = "Not shown", at = NOW - 60 },
	},
}

local function past_ctx(cursor: number?): C.ViewCtx
	local ctx = ctx_of(sample.list, nil, cursor)
	ctx.past = PAST
	ctx.summaries = {}
	ctx.ui.resumes = {}
	return ctx
end

local past_root = tree(past_ctx())
do
	local names = box_names(past_root)
	local i_ledger = table.find(names, "ledger-app") :: number
	local i_papyrus = table.find(names, "papyrus") :: number
	local i_raven = table.find(names, "raven-kit") :: number
	local ledger = Fake.path(past_root, box_path(past_root, i_ledger)) :: Fake.Node
	local kids = ledger.c or {}
	local last = kids[#kids]
	check("past: the last line of a card is its newest past session", last ~= nil and last.p.key == "past" and Fake.has_class(last, "ar-ppast") and Fake.text(last):find("LEDGER: Split the import job", 1, true) ~= nil)
	check("past: it resumes that session on a tap, as a button", last ~= nil and last.p.tag == "button" and Fake.act(last) == "resume=/s/-work-ledger-app/3.jsonl")
	check("past: it shows how long ago the session was last written", last ~= nil and state_of(last) == "3h")
	check("past: the history icon where a lamp would be, and no lamp", last ~= nil and Fake.find(last, function(n)
		return n.k == "icon" and n.p.name == "history"
	end) ~= nil and #Fake.by_class(last, "ar-lamp") == 0)
	local older = if last ~= nil then Fake.by_key(last, "older") else nil
	check("past: the `N older ›` button is on the same line, at its end, and opens the explorer", older ~= nil and last ~= nil and (last.c or {})[#(last.c or {})] == older and Fake.act(older :: Fake.Node) == "older=/work/ledger-app")
	check("past: the button counts the sessions before the last one and ends in a chevron", older ~= nil and Fake.text(older :: Fake.Node) == "2 older" and Fake.find(older :: Fake.Node, function(n)
		return n.k == "icon" and n.p.name == "chev-r"
	end) ~= nil)
	check("past: the older sessions are not lines of the card (the explorer lists them)", Fake.by_key(ledger, "o1") == nil and string.find(Fake.text(ledger), "Audit the ledger tables", 1, true) == nil)
	local papyrus = Fake.path(past_root, box_path(past_root, i_papyrus)) :: Fake.Node
	local only = Fake.by_key(papyrus, "past")
	check("past: one past session, no older button", only ~= nil and Fake.by_key(only :: Fake.Node, "older") == nil and state_of(only :: Fake.Node) == "10m")
	local raven = Fake.path(past_root, box_path(past_root, i_raven)) :: Fake.Node
	check("past: a card whose directory has no past session has no last line", Fake.by_key(raven, "past") == nil)
	check("past: a directory no card shows draws nothing", string.find(Fake.text(past_root), "Not shown", 1, true) == nil)
	local unknown_ctx = ctx_of(list_of({ agent(501, "idle", "") }))
	unknown_ctx.past = PAST
	local unknown_box = Fake.find(tree(unknown_ctx), function(n)
		return Fake.has_class(n, "is-unknown")
	end)
	check("past: the unknown project has none", unknown_box ~= nil and Fake.by_key(unknown_box :: Fake.Node, "past") == nil)
	check("past: no past sessions at all, no last line anywhere", #Fake.by_class(sample_root, "ar-ppast") == 0)
	check("past: the last line's path, for the reveal", last ~= nil and Fake.path(past_root, C.path_past(col_of(past_root, i_ledger), i_ledger)) == last)
	-- The last line is Agents' `session` row entry: out of the row, no last
	-- line and no j/k stop; with the new-agent line, it comes after that.
	local no_session = past_ctx()
	no_session.ui.layer_views = { agents = { row = { "-lines" } } }
	local no_session_root = tree(no_session)
	local no_files = 0
	for _, entry in Projects.order(no_session) do
		if entry.file ~= nil then no_files += 1 end
	end
	check("past: Agents' row without the last-session line draws none, and agent lines stay", #Fake.by_class(no_session_root, "ar-ppast") == 0 and no_files == 0 and #Fake.by_class(no_session_root, "ar-lamp") > 0)
	local with_new = past_ctx()
	with_new.ui.layer_views = { agents = { row = { "-lines", "new", "session" } } }
	local new_kids = (Fake.path(tree(with_new), box_path(past_root, i_ledger)) :: Fake.Node).c or {}
	check("past: the last-session line comes after the new-agent line", #new_kids >= 2 and new_kids[#new_kids].p.key == "past" and new_kids[#new_kids - 1].p.key == "new")

	-- j/k: each card's agents, then its last line.
	local order = Projects.order(past_ctx())
	local files: { string } = {}
	local after_agents = true
	local box_now = 0
	for _, entry in order do
		if entry.box ~= box_now then
			box_now, after_agents = entry.box, false
		end
		if entry.file ~= nil then
			table.insert(files, entry.file)
			after_agents = true
			check("order: a past line's entry has its path and no pane", entry.pane == nil and Fake.path(past_root, entry.path) ~= nil)
		elseif after_agents then
			files = { "an agent after a past line" }
			break
		end
	end
	check("order: a card's last line comes after its agents, and only the last lines", table.concat(files, ",") == "/s/-work-ledger-app/3.jsonl,/s/-work-papyrus/1.jsonl" or table.concat(files, ",") == "/s/-work-papyrus/1.jsonl,/s/-work-ledger-app/3.jsonl", table.concat(files, ","))

	-- The cursor on a past line marks it, and only it.
	local cursor_ctx = past_ctx()
	cursor_ctx.ui.cursor_file = "/s/-work-ledger-app/3.jsonl"
	cursor_ctx.ui.cursor_keys = true
	local cursor_root = tree(cursor_ctx)
	local marked = Fake.by_class(cursor_root, "is-cursor")
	check("cursor: ui.cursor_file marks the past line", #marked == 1 and marked[1].p.key == "past")
	-- The dock names no session or agent: the card shows it (user, 2026-11-06).
	local Dock = require("../lib/v_dock")
	local dock = Dock.render(cursor_ctx) :: Fake.Node
	check("dock: no summary of the line under the cursor", Fake.by_key(dock, "summary") == nil and string.find(Fake.text(dock), "LEDGER: Split the import job", 1, true) == nil, Fake.text(dock))

	-- A session being resumed: a line with a spinner at the top of its card's
	-- lines, until its agent is listed (lib/past.luau keeps it off the last line).
	local resuming = past_ctx()
	resuming.ui.resumes = {
		["/s/-work-ledger-app/9.jsonl"] = { file = "/s/-work-ledger-app/9.jsonl", cwd = "/work/ledger-app", title = "LEDGER: Resume me", id = "1.g.1", at = NOW },
	}
	local res_root = tree(resuming)
	local res_box = Fake.path(res_root, box_path(res_root, i_ledger)) :: Fake.Node
	local first_line = (res_box.c or {})[2]
	check("resume: the waiting line follows the header and shows only the session title", first_line ~= nil and first_line.p.key == "r1" and Fake.has_class(first_line, "ar-pres") and Fake.text(first_line) == "LEDGER: Resume me")
	check("resume: it has Tern's spinner and no act", first_line ~= nil and Fake.find(first_line, function(n)
		return n.k == "spinner"
	end) ~= nil and Fake.act(first_line) == nil)
	check("resume: another card has no resuming line", Fake.by_key(Fake.path(res_root, box_path(res_root, i_papyrus)) :: Fake.Node, "r1") == nil)
end

-- Cards with no agent: the projects of Tern sessions (lib/places.luau) that no
-- agent's project names (0.23.0).
local place_root: Fake.Node
do
	local list = list_of({ agent(1, "idle", "ledger-app") })
	list.places = {
		{ name = "zeta-site", cwd = "/work/zeta-site", session = 6 },
		{ name = "alpha-tools", cwd = "/work/alpha-tools", session = 7 },
	}
	local ctx = ctx_of(list)
	ctx.past = {
		["/work/zeta-site"] = {
			{ file = "/s/-work-zeta-site/2.jsonl", title = "Draw the map tiles", at = NOW - 7200 },
			{ file = "/s/-work-zeta-site/1.jsonl", title = "Pick a geocoder", at = NOW - 86400 },
		},
	}
	ctx.ui.resumes = {}
	place_root = tree(ctx)
	local names = table.concat(box_names(place_root), ",")
	check("places: cards with no agent come after the cards with agents, by name", names == "ledger-app,alpha-tools,zeta-site", names)
	local plus = Fake.path(place_root, box_path(place_root, 3) .. ".head.plus")
	check("places: the header has the plus for a new agent in the place's directory", plus ~= nil and Fake.act(plus) == "new-here=/work/zeta-site")
	local zeta = Fake.path(place_root, box_path(place_root, 3)) :: Fake.Node
	local kids = zeta.c or {}
	check(
		"places: no agent line, then the last closed session with its `N older ›` button",
		#kids == 3 and kids[3].p.key == "past" and Fake.by_key(kids[3], "older") ~= nil and Fake.text(kids[3]):find("Draw the map tiles", 1, true) ~= nil
	)
	local alpha = Fake.path(place_root, box_path(place_root, 2)) :: Fake.Node
	check("places: with no past session the card has its header and closed editor", #(alpha.c or {}) == 2 and Fake.has_class(Fake.by_class(alpha, "ar-pnew")[1], "is-closed"))
	local order = Projects.order(ctx)
	check("places: j/k reach a place's past line", #order == 2 and order[1].pane == 1 and order[2].file == "/s/-work-zeta-site/2.jsonl")
	local alone = list_of({})
	alone.places = list.places
	local alone_root = tree(ctx_of(alone))
	local alone_names = table.concat(box_names(alone_root), ",")
	check("places: with no agent at all the places are cards, not the empty state", alone_names == "alpha-tools,zeta-site" and Fake.by_key(alone_root, "empty") == nil, alone_names)
	check("places: neither agents nor places is the empty state", Fake.by_key(tree(ctx_of(list_of({}))), "empty") ~= nil)
end

-- Folding: a tap on a card's header folds it to the header (user, 2026-11-02:
-- "I'd also like to collapse a project card by tapping its header").
local fold_root: Fake.Node
do
	local list = list_of({
		needs(1, "alpha", 1, 300),
		agent(2, "working", "alpha"),
		agent(3, "idle", "alpha"),
		agent(4, "idle", "beta"),
	})
	local ctx = ctx_of(list, nil, 4)
	ctx.ui.folded = { alpha = true }
	fold_root = tree(ctx)
	local names = box_names(fold_root)
	local i_alpha, i_beta = table.find(names, "alpha") :: number, table.find(names, "beta") :: number
	local alpha = Fake.path(fold_root, box_path(fold_root, i_alpha)) :: Fake.Node
	local head = Fake.by_key(alpha, "head") :: Fake.Node
	check("fold: a folded card keeps its header and closed plus field", Fake.has_class(alpha, "is-folded") and #(alpha.c or {}) == 2 and (alpha.c or {})[1] == head and Fake.has_class(Fake.by_class(alpha, "ar-pnew")[1], "is-closed"))
	-- The folded header is the header the layers' settings make, nothing
	-- added (user, 2026-11-30): the same parts and text as unfolded.
	local open_ctx = ctx_of(list, nil, 4)
	local open_root = tree(open_ctx)
	local open_head = Fake.by_key(Fake.path(open_root, box_path(open_root, table.find(box_names(open_root), "alpha") :: number)) :: Fake.Node, "head") :: Fake.Node
	local function parts(node: Fake.Node): string
		local keys: { string } = {}
		for _, child in node.c or {} do
			if type(child) == "table" and type(child.p) == "table" then table.insert(keys, tostring(child.p.key)) end
		end
		return table.concat(keys, ",")
	end
	check("fold: the folded header has the unfolded header's parts and text", parts(head) == parts(open_head) and Fake.text(head) == Fake.text(open_head), parts(head) .. " | " .. parts(open_head))
	check("fold: the folded header adds no agent count", string.find(Fake.text(head), "3 agents", 1, true) == nil and string.find(Fake.text(head), "needs you", 1, true) == nil, Fake.text(head))
	check("fold: a tap on the folded header unfolds it; the plus stays", Fake.act(head) == "fold=p:alpha" and Fake.by_key(head, "plus") ~= nil)
	check("fold: the folded card's menu has no fold entry (the header click does it)", (function(): boolean
		for _, entry in head.p.actions.menu or {} do
			if type(entry) == "table" and entry.id == "fold=p:alpha" then
				return false
			end
		end
		return true
	end)())
	local beta = Fake.path(fold_root, box_path(fold_root, i_beta)) :: Fake.Node
	check("fold: another card keeps its lines", not Fake.has_class(beta, "is-folded") and row_at(fold_root, i_beta, 4) ~= nil)
	local order = Projects.order(ctx)
	check("fold: j/k skip a folded card's lines", #order == 1 and order[1].pane == 4)
end

-- Labels over the whole tree.
do
	-- Labels use sentence case; literal ages, agent titles and project names keep their case.
	local classes = { "ar-chip", "ar-pstate", "ar-btn-l", "ar-reason-l" }
	local upper: { string } = {}
	-- Kit C9 exception: a reason state (the classifier's word) stays lowercase.
	local STATES = { asks = true, offers = true, failed = true, dialog = true, blocked = true, awaits = true, waiting = true, done = true, unsure = true, finished = true, unanswered = true }
	local function lower(text: any)
		if type(text) == "string" and string.match(text, "^[a-z]") ~= nil and text ~= "now" and not string.match(text, "^omp[%s']") and not STATES[string.match(text, "^[a-z]+")] then
			table.insert(upper, text)
		end
	end
	for _, root in { sample_root, many_root, past_root, place_root } do
		for i = 1, box_count(root) do
			local box = Fake.path(root, box_path(root, i))
			for _, class in classes do
				for _, node in Fake.by_class(box, class) do
					lower(node.p.text)
				end
			end
		end
	end
	check("labels: sentence case", #upper == 0, table.concat(upper, "; "))
end

-- A card opened in place (0.20.0): the line becomes the full card inside its
-- project card and the view stays projects.
do
	local function open_ctx(pane: number?, projects: boolean?): C.ViewCtx
		local ctx = ctx_of(sample.list, nil, pane)
		ctx.ui.open = pane
		ctx.ui.open_in_projects = projects
		return ctx
	end
	local names = box_names(sample_root)
	local function box_of(project: string): number
		return table.find(names, project) :: number
	end
	local i_raven, i_ledger = box_of("raven-kit"), box_of("ledger-app")

	local root = tree(open_ctx(105, true))
	local card = row_at(root, i_raven, 105) :: Fake.Node
	check("place: a working agent's line opens as its full card in its project card", Fake.has_class(card, "ar-card") and Fake.has_class(card, "is-open") and Fake.has_class(card, "is-working"))
	local raven = Fake.path(root, box_path(root, i_raven)) :: Fake.Node
	check("place: the card has the line's key and its place; the other line stays a line", Fake.has_class(row_at(root, i_raven, 104) :: Fake.Node, "ar-prow") and #Fake.by_class(raven, "ar-prow") == 1)
	check("place: only that card is open, the view is the projects view", #Fake.by_class(root, "is-open") == 1 and root.p.key == "main")
	check("place: the open working card has its close icon (the git block is in its menu, 0.79.0), its stop in the reply field", #Fake.by_class(card, "ar-card-x") == 1 and #Fake.by_class(Fake.by_key(card, "reply") :: Fake.Node, "ar-reply-stop") == 1)
	check("place: its header closes it back to its line (Route.tap)", Fake.act(Fake.by_key(card, "main") :: Fake.Node) == "head=105" and Route.tap(open_ctx(105, true).ui, 105, nil, true) == "close")

	-- A needs-you agent: cache line, header, text box, context line, quick replies, reply field.
	local needs_root = tree(open_ctx(101, true))
	local needs_card = row_at(needs_root, i_ledger, 101) :: Fake.Node
	check("place: a needs-you line opens as the full needs-you card", Fake.has_class(needs_card, "is-needs") and Fake.has_class(needs_card, "is-open") and Fake.by_key(needs_card, "cache") ~= nil and Fake.by_key(needs_card, "quick") ~= nil and Fake.by_key(needs_card, "reply") ~= nil)
	check("place: its reply field is at the card's path, for the focus and the send", Fake.path(needs_root, C.path_project_agent(col_of(needs_root, i_ledger), i_ledger, 101) .. ".reply.editor") ~= nil)
	check("place: the cursor is the open card", Fake.has_class(needs_card, "is-cursor") and #Fake.by_class(needs_root, "is-cursor") == 1)
	local needs_lamps = Fake.by_class(Fake.by_key(needs_card, "head") :: Fake.Node, "ar-lamp")
	check("place: its header leads with the needs lamp, as its line does (0.267.0)", #needs_lamps == 1 and Fake.has_class(needs_lamps[1], "is-needs"))

	-- A warm idle agent opened here has its cache line as its top edge, as in
	-- the idle lane (0.265.0; before, only the lane drew it).
	local warm_idle = ctx_of(list_of({ agent(301, "idle", "sample", {
		cache = { tone = "warm", left_s = 1800, deadline = NOW + 1800, ttl = 3600 },
	}) }), nil, 301)
	warm_idle.ui.open, warm_idle.ui.open_in_projects = 301, true
	local idle_root = tree(warm_idle)
	local idle_card = row_at(idle_root, 1, 301)
	check("place: a warm idle card opened here has its cache line first", idle_card ~= nil and Fake.has_class(idle_card, "is-open")
		and (idle_card.c :: { Fake.Node })[1].p.key == "cache" and Fake.has_class(idle_card, "has-cache")
		and Fake.by_key((idle_card.c :: { Fake.Node })[1], "line").p.label == "30m")

	-- A card the agents view opened is not open here.
	local from_agents = tree(open_ctx(101, nil))
	check("place: a card the agents view opened shows as a line here", #Fake.by_class(from_agents, "is-open") == 0 and Fake.has_class(row_at(from_agents, i_ledger, 101) :: Fake.Node, "ar-prow"))

	-- The same card in the agents view: still open (ui.open is shared).
	check("place: the open card is the one open card for both views", C.open_pane(open_ctx(105, true).ui) == 105 and C.open_pane(open_ctx(105, nil).ui) == nil)
	check("place: esc closes it in place and the view stays", Route.state(open_ctx(105, true)).open == true and (Route.key(Route.state(open_ctx(105, true)), { name = "escape" }) :: any).act == "close-card")

	-- The open card and its order entry share a reveal path.
	local ctx = open_ctx(105, true)
	check("place: the order's path is the open card's, so the reveal and the focus meet it", (function()
		for _, entry in Projects.order(ctx) do
			if entry.pane == 105 then
				return entry.path == C.path_project_agent(col_of(tree(ctx), i_raven), i_raven, 105)
			end
		end
		return false
	end)())
end

-- The carousel (0.52.0, lib/carousel.luau): the lines of the project card
-- that holds the open card shrink and fade by their distance from it, its
-- agent lines first, then its last line; no other card's lines do, and the
-- open card has no rich fill here (that is the agents view's lane).
do
	local Carousel = require("../lib/carousel")
	local names = box_names(past_root)
	local i_ledger = table.find(names, "ledger-app") :: number
	local function drawn(open: number?)
		local ctx = past_ctx(open)
		ctx.ui.open, ctx.ui.open_in_projects = open, if open ~= nil then true else nil
		local state = Carousel.new()
		Carousel.decorate(state, ctx, 0)
		return tree(ctx), state
	end
	local function marks(root: Fake.Node, i: number): string
		local box = Fake.path(root, box_path(root, i)) :: Fake.Node
		local out = {}
		for _, kid in box.c or {} do
			local key = kid.p.key or ""
			if string.match(key, "^a%d+$") or key == "past" then
				local parts = {}
				for _, class in { "cs-n0", "cs-n1", "cs-n2", "cs-n3", "cs-above", "cs-below" } do
					if Fake.has_class(kid, class) then
						table.insert(parts, class)
					end
				end
				table.insert(out, key .. ":" .. table.concat(parts, "+"))
			end
		end
		return table.concat(out, " ")
	end
	local closed = drawn(nil)
	check("carousel: no open card, no line has a distance", string.find(marks(closed, i_ledger), "cs-", 1, true) == nil, marks(closed, i_ledger))
	local root, state = drawn(101)
	local got = marks(root, i_ledger)
	check("carousel: the open card's project lines name their distance, the last line after the agents", got == "a101:cs-n0 a103:cs-n1+cs-below past:cs-n2+cs-below", got)
	check("carousel: the last line is seen by its place", state.seen.p1 == 2 and state.seen.a101 == 0)
	local i_raven = table.find(names, "raven-kit") :: number
	check("carousel: another project card's lines have no distance", string.find(marks(root, i_raven), "cs-", 1, true) == nil, marks(root, i_raven))
	check("carousel: a step between the card's agent lines rolls them", Carousel.step(state, 101, 103, 0))
	check("carousel: a step to another project card's line does not", not Carousel.step(state, 101, 105, 0))
	local tail_ctx = ctx_of(sample.list, nil, 107)
	tail_ctx.ui.open, tail_ctx.ui.open_in_projects = 107, true
	Carousel.decorate(Carousel.new(), tail_ctx, 0)
	check("carousel: no rich fill in the projects view", #Fake.by_class(tree(tail_ctx), "ar-fill") == 0)
end

-- A project's page (lib/v_page.luau): the sliders icon and the taps on the
-- mark and the name open it; a pin puts the card first, the colour setting
-- changes the card's colour and the primary folder is where the plus starts.
do
	local function with(settings: { [string]: any }): C.ViewCtx
		local ctx = ctx_of(sample.list)
		ctx.settings = table.clone(SETTINGS)
		for k, v in settings do
			(ctx.settings :: any)[k] = v
		end
		Model.colors = ctx.settings.colors or {}
		return ctx
	end
	local ctx = with({})
	local root = tree(ctx)
	local names = box_names(root)
	local at = table.find(names, "raven-kit") :: number
	local head = Fake.path(root, box_path(root, at) .. ".head") :: Fake.Node
	check("page: no settings button; the name opens the page", Fake.by_key(head, "page") == nil)
	check("page: a tap on the mark opens it", Fake.act(Fake.by_key(head, "tile") :: Fake.Node) == "page-open=raven-kit")
	check("page: a tap on the name opens it", Fake.act(Fake.by_key(head, "name") :: Fake.Node) == "page-open=raven-kit")
	check("page: the rest of the header still folds the card", Fake.act(head) == "fold=p:raven-kit")
	local unknown = Fake.path(many_root, box_path(many_root, box_count(many_root)) .. ".head") :: Fake.Node
	check("page: the unknown project has no page", Fake.by_key(unknown, "page") == nil)

	local pinned = with({ pins = { ["ledger-app"] = true, papyrus = true } })
	local pnames = box_names(tree(pinned))
	check("pins: pinned cards come first, in their own order", pnames[1] == names[table.find(names, "ledger-app") :: number] or pnames[1] == "papyrus", table.concat(pnames, ","))
	local rest: { string } = {}
	for _, name in names do
		if name ~= "ledger-app" and name ~= "papyrus" then table.insert(rest, name) end
	end
	local after: { string } = {}
	for i = 3, #pnames do table.insert(after, pnames[i]) end
	check("pins: the others keep their order", table.concat(after, ",") == table.concat(rest, ","), table.concat(after, ","))

	local before = Model.color("raven-kit")
	local recoloured = with({ colors = { ["raven-kit"] = if before == 3 then 4 else 3 } })
	local rroot = tree(recoloured)
	local rbox = Fake.path(rroot, box_path(rroot, table.find(box_names(rroot), "raven-kit") :: number)) :: Fake.Node
	check("colour: a colour from the settings wins over the name's", Fake.has_class(rbox, "is-c" .. (if before == 3 then 4 else 3)) and not Fake.has_class(rbox, "is-c" .. before))

	local plain = with({})
	local plus = Fake.by_key(Fake.path(tree(plain), box_path(tree(plain), table.find(box_names(tree(plain)), "raven-kit") :: number) .. ".head") :: Fake.Node, "plus") :: Fake.Node
	check("primary: with no setting the plus starts in the card's folder", Fake.act(plus) == "new-here=/work/raven-kit")
	local other = with({ primary = { ["raven-kit"] = "/work/raven-kit-2" } })
	local oroot = tree(other)
	local oplus = Fake.by_key(Fake.path(oroot, box_path(oroot, table.find(box_names(oroot), "raven-kit") :: number) .. ".head") :: Fake.Node, "plus") :: Fake.Node
	check("primary: a folder the project does not know is ignored", Fake.act(oplus) == "new-here=/work/raven-kit")
	local known = with({ primary = { ["raven-kit"] = "/work/raven-kit-2" } })
	for _, a in (known.list :: C.List).agents do
		if a.project == "raven-kit" then
			a.home = "/work/raven-kit-2"
			break
		end
	end
	local kroot = tree(known)
	local kplus = Fake.by_key(Fake.path(kroot, box_path(kroot, table.find(box_names(kroot), "raven-kit") :: number) .. ".head") :: Fake.Node, "plus") :: Fake.Node
	check("primary: one of the project's own folders moves the plus there", Fake.act(kplus) == "new-here=/work/raven-kit-2")
	check("primary: the tap field uses the same chosen folder", Fake.by_key(kroot, "keep-new-here=%2Fwork%2Fraven-kit-2") ~= nil and Projects.has_plus(known, "/work/raven-kit-2") and not Projects.has_plus(known, "/work/raven-kit"))
	for _, a in (known.list :: C.List).agents do
		a.home = nil
	end
	Model.colors = {}
end

-- The search, the new project's name and the message share one field path; the search is a one-line input
-- (a wrapped editor would take ↑ and ↓ from the project rows), the message a multi-line editor. Closed,
-- the form is an empty panel with no field: the one row's ＋ opens it.
do
	local Sheets = require("../lib/v_sheets")
	local New = require("../lib/new_agent")
	local NewView = require("../lib/v_new")
	local ctx = ctx_of(sample.list)
	local function form_tree()
		return U.div("", { U.div("ar-app" .. NewView.app_class(ctx), { NewView.form(ctx) }, "app") }, "main")
	end
	local path = "main.app.new.body.prompt.editor"
	check("new form: closed, an empty panel with no field", Fake.has_class(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "is-closed") and Fake.path(form_tree(), "main.app.new.body.prompt") == nil)
	ctx.ui.sheet = New.create(ctx)
	local filter = Fake.path(form_tree(), path)
	check("new form: the search is the form's one field", filter ~= nil and filter.k == "input" and filter.p.placeholder == "Find a project" and string.find(NewView.app_class(ctx), " is-new-step1", 1, true) ~= nil)
	local rail = Fake.path(form_tree(), "main.app.new.body.cols.rail") :: Fake.Node
	local pick = assert(rail.c)[1]
	check("new form: project rows name their directory and carry a tap field", string.match(Fake.act(pick) or "", "^new%-pick=") ~= nil and Fake.by_key(pick, "name") ~= nil and Fake.by_key(Fake.by_class(pick, "ar-naf-tap")[1], "editor") ~= nil)
	local projects = New.projects(ctx)
	check("new form: the projects list newest first", #assert(rail.c) == #projects and string.find(Fake.text(pick), projects[1].name, 1, true) ~= nil)
	do
		local project = projects[1]
		ctx.settings = table.clone(SETTINGS)
		ctx.settings.display_names = { [project.name] = "Friendly name" }
		ctx.settings.mark_kinds = { [project.name] = "icon" }
		ctx.settings.mark_icons = { [project.name] = "flask" }
		local named = assert(assert(Fake.path(form_tree(), "main.app.new.body.cols.rail")).c)[1]
		check("new form: the saved label and mark keep the same folder action", Fake.text(assert(Fake.by_key(named, "name"))) == "Friendly name"
			and #Fake.by_class(named, "ar-mark-flask") == 1 and Fake.act(named) == "new-pick=" .. project.cwd)
		ctx.settings = SETTINGS
	end
	check("new form: step one has no context pane", Fake.path(form_tree(), "main.app.new.body.context") == nil and Fake.path(form_tree(), "main.app.new.body.cols.context") == nil)
	check("new form: no top row and no close button in step one", Fake.path(form_tree(), "main.app.new.body.head") == nil and Fake.by_key(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "cancel") == nil and #Fake.by_class(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "ar-naf-x") == 0)
	local back = Fake.path(form_tree(), "main.app.new.body.prompt.back") :: Fake.Node
	check("new form: back is bottom-left in the foot row and closes the form", Fake.act(back) == "sheet-cancel" and assert((Fake.path(form_tree(), "main.app.new.body.prompt") :: Fake.Node).c)[1].p.key == "back")
	local also = Fake.path(form_tree(), "main.app.new.body.also") :: Fake.Node
	local project_pill, temp_pill = Fake.by_key(also, "mk") :: Fake.Node, Fake.by_key(also, "tmp") :: Fake.Node
	check("new form: new project and temp sit right above the search, each with a keyboard tap field and no click", project_pill ~= nil and temp_pill ~= nil and Fake.act(project_pill) == nil and Fake.act(temp_pill) == nil and Fake.by_key(Fake.by_key(project_pill, "tap"), "editor") ~= nil and Fake.by_key(Fake.by_key(temp_pill, "tap"), "editor") ~= nil and string.find(Fake.text(also), "New project", 1, true) ~= nil and string.find(Fake.text(also), "Temp, no project", 1, true) ~= nil)
	local cards = assert(rail.c)
	check("new form: the first card shows the cursor until a message is typed", Fake.has_class(cards[1], "is-cursor"))
	require("../lib/textedit").set((ctx.ui.sheet :: any).filter, "fix the flaky test")
	check("new form: a message no project matches lists every project and a line says so", Fake.path(form_tree(), "main.app.new.body.carry") ~= nil and string.find(Fake.text(Fake.path(form_tree(), "main.app.new.body.carry") :: Fake.Node), "“fix the flaky test” is no project", 1, true) ~= nil and #assert((Fake.path(form_tree(), "main.app.new.body.cols.rail") :: Fake.Node).c) == #projects)
	check("new form: and no card has the cursor until an arrow chose one", #Fake.by_class(Fake.path(form_tree(), "main.app.new.body.cols.rail") :: Fake.Node, "is-cursor") == 0)
	New.first_arrow(ctx.ui.sheet :: any, ctx)
	check("new form: the first arrow puts the cursor on the newest", Fake.has_class(assert((Fake.path(form_tree(), "main.app.new.body.cols.rail") :: Fake.Node).c)[1], "is-cursor"))
	;(ctx.ui.sheet :: any).nudge, (ctx.ui.sheet :: any).nudge_at = 1, ctx.now
	;(ctx.ui.sheet :: any).moved = nil
	check("new form: a refused ⏎ shakes the line, keyed by the count so each plays", Fake.has_class(Fake.path(form_tree(), "main.app.new.body.carry1") :: Fake.Node, "is-nudge"))
	require("../lib/textedit").set((ctx.ui.sheet :: any).filter, "")
	check("new form: with the search empty the line is gone", Fake.path(form_tree(), "main.app.new.body.carry") == nil and Fake.path(form_tree(), "main.app.new.body.carry1") == nil)
	-- New project: the search becomes the name, over the folder it makes.
	New.begin_name(ctx.ui.sheet :: any, ctx)
	require("../lib/textedit").set((ctx.ui.sheet :: any).filter, "Demo App")
	local naming = Fake.path(form_tree(), "main.app.new.body.prompt") :: Fake.Node
	local next_button = Fake.by_key(naming, "next") :: Fake.Node
	check("new form: naming shows the folder the name makes, under the root", string.find(Fake.text(Fake.path(form_tree(), "main.app.new.body.cols.making") :: Fake.Node), "~/demo-app", 1, true) ~= nil)
	check("new form: the name field has its glass, its next arrow (a tap field) and a back to the list", Fake.has_class(naming, "is-naming") and Fake.path(form_tree(), path).p.placeholder == "Name the new project" and Fake.act(next_button) == nil and Fake.by_key(Fake.by_key(next_button, "tap"), "editor") ~= nil and Fake.act(Fake.by_key(naming, "back") :: Fake.Node) == "new-name-off" and Fake.has_class(next_button, "is-on"))
	check("new form: naming has no pills and no project list", Fake.path(form_tree(), "main.app.new.body.also") == nil and Fake.path(form_tree(), "main.app.new.body.cols.rail") == nil)
	require("../lib/textedit").set((ctx.ui.sheet :: any).filter, "***")
	check("new form: a name that makes no folder leaves the arrow off and the line empty", not Fake.has_class(Fake.by_key(Fake.path(form_tree(), "main.app.new.body.prompt") :: Fake.Node, "next") :: Fake.Node, "is-on") and #Fake.by_class(Fake.path(form_tree(), "main.app.new.body.cols.making") :: Fake.Node, "is-empty") == 1)
	require("../lib/textedit").set((ctx.ui.sheet :: any).filter, "Demo App")
	;(ctx.ui.sheet :: any).root = "/tmp/fixture-root"
	check("new form: the root is the sheet's own (a sandbox's)", string.find(Fake.text(Fake.path(form_tree(), "main.app.new.body.cols.making") :: Fake.Node), "/tmp/fixture-root/demo-app", 1, true) ~= nil)
	New.finish_name(ctx.ui.sheet :: any, "/tmp/fixture-root")
	local head = Fake.path(form_tree(), "main.app.new.body.context.inner.proj") :: Fake.Node
	check("new form: a new project's step two names the folder, tags it new and offers git init", string.find(Fake.text(head), "demo-app", 1, true) ~= nil and string.find(Fake.text(head), "New", 1, true) ~= nil and string.find(Fake.text(head), "/tmp/fixture-root/demo-app", 1, true) ~= nil and Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.git") ~= nil)
	check("new form: a new project's bar has no worktree pill", Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.worktree") == nil and Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.model") ~= nil)
	check("new form: its details say what the start does", string.find(Fake.text(Fake.path(form_tree(), "main.app.new.body.context") :: Fake.Node), "runs git init", 1, true) ~= nil)
	;(ctx.ui.sheet :: any).form.fresh.git = false
	check("new form: with git init off the details say so and the pill is off", string.find(Fake.text(Fake.path(form_tree(), "main.app.new.body.context") :: Fake.Node), "runs git init", 1, true) == nil and not Fake.has_class(Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.git") :: Fake.Node, "is-on"))
	New.back(ctx.ui.sheet :: any, ctx)
	New.end_name(ctx.ui.sheet :: any)
	New.begin_temp(ctx.ui.sheet :: any, ctx, "1109-142507")
	local temp_head = Fake.path(form_tree(), "main.app.new.body.context.inner.proj") :: Fake.Node
	check("new form: temp's bar has no worktree pill", Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.worktree") == nil)
	check("new form: temp's step two is headed temp, tagged no project, with its folder and no git init", string.find(Fake.text(temp_head), "Temp", 1, true) ~= nil and string.find(Fake.text(temp_head), "No project", 1, true) ~= nil and string.find(Fake.text(temp_head), "$TMPDIR/omp-scratch/1109-142507", 1, true) ~= nil and Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.git") == nil)
	New.back(ctx.ui.sheet :: any, ctx)
	local new_sheet = New.create(ctx, "/work/ledger-app", true)
	ctx.ui.sheet = new_sheet
	local open = Fake.path(form_tree(), path)
	check("new form: the prompt keeps the search's path", open ~= nil and open.k == "editor" and Sheets.field_path(new_sheet) == path and string.find(NewView.app_class(ctx), " is-new-step2", 1, true) ~= nil)
	check("new form: it stays out of the layer", Sheets.render(ctx) == nil)
	check("new form: the old directory editor is absent", Fake.path(form_tree(), "main.app.new.body.path.editor") == nil)
	-- Step two: no top row; the project heads its details; back and its tile lead the composer's bar.
	check("new form: step two has no top row and no close button", Fake.path(form_tree(), "main.app.new.body.head") == nil and Fake.by_key(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "cancel") == nil)
	local lead = Fake.path(form_tree(), "main.app.new.body.prompt.bar.back") :: Fake.Node
	check("new form: back leads the composer's bar with the project's tile", Fake.act(lead) == "new-back" and assert((Fake.path(form_tree(), "main.app.new.body.prompt.bar") :: Fake.Node).c)[1].p.key == "back" and Fake.by_key(lead, "mark") ~= nil)
	local proj = Fake.path(form_tree(), "main.app.new.body.context.inner.proj") :: Fake.Node
	check("new form: the project heads its details, nothing there a control", string.find(Fake.text(proj), "ledger-app", 1, true) ~= nil and Fake.by_key(proj, "tap") == nil and #Fake.by_class(proj, "ar-naf-made") == 0)
	check("new form: step two contains project details", Fake.path(form_tree(), "main.app.new.body.context") ~= nil)
	check("new form: a project's step two has no git init pill", Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.git") == nil)
	for _, option in { "worktree", "model", "thinking" } do
		local control = Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts." .. option)
		check("new form: " .. option .. " changes once through its keyboard tap field", control ~= nil and Fake.act(control) == nil and Fake.by_key(Fake.by_key(control, "tap"), "editor") ~= nil)
	end
	do
		local W = require("../lib/new_worktree")
		local answer: any
		local api = {
			getenv = function() return "/home/me" end, runtime = { os = "macos" },
			fs = { exists = function() return false end },
			process = { run = function(_argv, _opts, done) answer = done end },
		}
		local roster = { ui = ctx.ui, cx = { render = function() end } }
		local function worktree() return Fake.path(form_tree(), "main.app.new.body.prompt.bar.opts.worktree") end
		local function unexpected(text: string): () error(text) end
		W.sync(roster, api, unexpected)
		check("new form: no Worktree flash while checking the folder", worktree() == nil)
		answer({ status = 0, stdout = "none\n" })
		check("new form: a plain folder has neither a Worktree control nor its dock hint", worktree() == nil
			and not Route.holds(Route.state(ctx), "sheet:new-worktree"))
		New.option(new_sheet, "worktree")
		check("new form: a requested worktree can still be turned off", Fake.has_class(assert(worktree()), "is-on"))
		New.option(new_sheet, "worktree")
		check("new form: turning it off hides it again", worktree() == nil)
		W.forget(ctx.ui)
		W.sync(roster, api, unexpected)
		answer({ status = 0, stdout = "ok\n" })
		check("new form: a Git checkout offers Worktree and its dock hint", worktree() ~= nil
			and Route.holds(Route.state(ctx), "sheet:new-worktree"))
	end
	-- The start arrow sits in the composer's own bar (0.64.0), not on a line of its own.
	local send = Fake.path(form_tree(), "main.app.new.body.prompt.bar.send") :: Fake.Node
	check("new form: the start waits for a prompt", Fake.act(send) == nil and Fake.has_class(send, "is-off"))
	require("../lib/textedit").set(assert(Route.extra(new_sheet).form).prompt, "tidy the notes")
	send = Fake.path(form_tree(), "main.app.new.body.prompt.bar.send") :: Fake.Node
	check("new form: with a directory and a prompt, the start starts", Fake.act(send) == "sheet-do" and Fake.has_class(send, "is-on"))
	-- A start on its way: the arrow breathes and takes no tap; no `starting…` word anywhere.
	local pending = assert(Route.extra(new_sheet))
	pending.pending = "start-id"
	send = Fake.path(form_tree(), "main.app.new.body.prompt.bar.send") :: Fake.Node
	check("new form: a start on its way breathes the arrow and takes no tap", Fake.has_class(send, "is-flying") and Fake.act(send) == nil and not Fake.has_class(send, "is-off") and Fake.path(form_tree(), "main.app.new.body.state") == nil and not string.find(Fake.text(form_tree()), "starting", 1, true))
	pending.pending, pending.error, pending.error_at = nil, "no such folder", ctx.now
	check("new form: a failed start keeps its cause and shakes its x-circle once", string.find(Fake.text(Fake.path(form_tree(), "main.app.new.body.error") :: Fake.Node), "no such folder", 1, true) ~= nil and #Fake.by_class(Fake.path(form_tree(), "main.app.new.body.error") :: Fake.Node, "is-shake") == 1)
	pending.error_at = ctx.now - 60
	check("new form: an old failure plays nothing", #Fake.by_class(Fake.path(form_tree(), "main.app.new.body.error") :: Fake.Node, "is-shake") == 0)
	pending.error, pending.error_at = nil, nil
	local closed_sheet = ctx.ui.sheet
	ctx.ui.sheet, ctx.ui.leaving = nil, closed_sheet
	local panel = Fake.path(form_tree(), "main.app.new") :: Fake.Node
	local leaving_prompt = Fake.path(form_tree(), "main.app.new.body.prompt") :: Fake.Node
	check("new form: a closed form slides away with its text, no field active", Fake.has_class(panel, "is-leaving") and (Fake.path(form_tree(), path) :: Fake.Node).p.text == "tidy the notes" and not Fake.has_class(leaving_prompt, "is-active"))
	ctx.ui.leaving = nil
	check("new form: closing leaves the empty closed panel", Fake.has_class(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "is-closed") and Fake.path(form_tree(), "main.app.new.body.prompt") == nil)
	ctx.ui.sheet = Route.sheet("settings")
	Sheets.select_page(ctx, 2)
	local settings = Sheets.render(ctx)
	local row = Fake.by_key(settings, "row-" .. (#Sheets.SETTINGS + 1))
	check("quick replies: both fields exist before editing", Fake.by_key(Fake.by_key(row, "label"), "editor") ~= nil and Fake.by_key(Fake.by_key(row, "prompt"), "editor") ~= nil and Fake.act(row) == nil)
end

-- Project layers are optional facts, not replacement project cards.
do
	local ctx = ctx_of(list_of({ agent(1, "idle", "alpha") }))
	local git: C.LayerGit = { b = "main", def = true, d = 0, a = 0, t = NOW - 3600 }
	local facts_alpha: C.LayerFacts = { bits = { { text = "P0 1", tone = "bad" }, { text = "P1 2" }, { text = "7 open", tone = "strong" } }, title = "7 open tickets · 3 opened this week" }
	local tracker: C.LayerProvider = { id = "tracker", label = "Tracker", icon = "list-checks", title = "Open tickets", every = 180, forge = false, dirs = { ["/work/alpha"] = facts_alpha } }
	local forge: C.LayerForge = { pr = 4, is = 5 }
	ctx.layers = { git = { ["/work/alpha"] = git }, forge = { ["/work/alpha"] = forge }, repos = {}, providers = { tracker }, have = { forge = true } }
	ctx.ui.layers = { git = true, tracker = true, forge = true, repos = true }
	local function head(): Fake.Node
		local root = tree(ctx)
		return Fake.path(root, box_path(root, 1) .. ".head") :: Fake.Node
	end
	-- Git's facts put in the header (lib/layer_views.luau): a widget beside
	-- the name; Forge in its row, so the header holds Git's alone.
	local FORGE_ROW = { head = { "-none" }, row = { "pr", "is" } }
	ctx.ui.layer_views = { git = { head = { "branch", "changed", "push" }, row = { "-none" } }, forge = FORGE_ROW }
	local function git_widget(): Fake.Node? return Fake.by_key(head(), "preview-git") end
	check("layers: a clean default branch renders no git widget", git_widget() == nil and Fake.by_key(head(), "preview") == nil)
	git.d = 2
	local facts = git_widget() :: Fake.Node
	check("layers: short git facts stay actionable on the sticky header", Fake.act(Fake.by_key(head(), "preview-git")) == "git=/work/alpha")
	check("layers: the default branch stays hidden with changed files", Fake.by_key(facts, "br") == nil)
	check("layers: abandoned changes use the warning colour", Fake.by_key(Fake.by_key(facts, "d") :: Fake.Node, "n").p.text == "2" and Fake.has_class(Fake.by_key(facts, "d"), "is-warn"))
	check("layers: zero commits to push has no arrow", Fake.by_key(facts, "a") == nil)
	git.def, git.b, git.a = false, "feature/long-name", 3
	facts = git_widget() :: Fake.Node
	check("layers: another branch and commits to push show", Fake.by_key(facts, "br").p.text == git.b and Fake.by_key(Fake.by_key(facts, "a") :: Fake.Node, "n").p.text == "3")
	local preview = Fake.by_key(head(), "preview-git")
	check("layers: the sticky git preview keeps each fact's kind and warning colour",
		Fake.has_class(Fake.by_key(preview, "br"), "is-branch") and not Fake.has_class(Fake.by_key(preview, "br"), "is-warn")
		and Fake.has_class(Fake.by_key(preview, "d"), "is-dirty") and Fake.has_class(Fake.by_key(preview, "d"), "is-warn")
		and Fake.has_class(Fake.by_key(preview, "a"), "is-push"))
	check("layers: a tap on the git widget opens the folder in the git block", Fake.act(facts) == "git=/work/alpha")
	check("layers: the tooltip includes the last commit", string.find(facts.p.title, "last commit 1h ago", 1, true) ~= nil)
	check("layers: no behind arrow renders", string.find(Fake.text(tree(ctx)), "↓", 1, true) == nil)
	ctx.list = list_of({ agent(1, "working", "alpha") })
	check("layers: changed files use normal colour while an agent works", not Fake.has_class(Fake.by_key(git_widget() :: Fake.Node, "d"), "is-warn"))
	-- The layout file's header order (lib/layout.luau) orders the widgets
	-- apart from the layers' order.
	do
		local Layout = require("../lib/layout")
		ctx.ui.layer_views = { git = { head = { "branch", "changed", "push" }, row = { "-none" } }, tracker = { head = { "-own" }, row = { "-none" } }, forge = FORGE_ROW }
		local function widget_ids(): string
			local out: { string } = {}
			for _, w in (Fake.by_key(head(), "preview") :: Fake.Node).c do
				if w.p.key ~= "fact-count" and string.sub(w.p.key, 1, 4) ~= "sep-" then table.insert(out, w.p.key) end
			end
			return table.concat(out, ",")
		end
		check("layout: without a header order the widgets follow the layers' order", widget_ids() == "preview-git,preview-tracker", widget_ids())
		Layout.take(true, { header_order = { "tracker" } })
		check("layout: the header order puts its layers first, the rest after in the layers' order", widget_ids() == "preview-tracker,preview-git", widget_ids())
		Layout.take(false, nil)
		check("layout: no file puts the layers' order back", widget_ids() == "preview-git,preview-tracker", widget_ids())
	end
	ctx.ui.layer_views = classic()
	check("layers: by default git's counts are a header widget, not a row", git_widget() ~= nil and Fake.by_key(tree(ctx), "lr-git") == nil)
	ctx.ui.layer_views.forge = FORGE_ROW
	-- Each git count's row form is its lines: the changed files (a tap opens
	-- one; a deleted one does the row's act), then the commits to push and a
	-- count of the rest; in the header alone, no lines.
	do
		local g = git :: any
		g.f = { { x = ".M", p = "lib/a.luau" }, { x = "D.", p = "old.txt" } }
		g.c = { { h = "abc1234", s = "Fix the build" } }
		g.s = "Fix the build"
		ctx.ui.layer_views = { git = { head = { "branch" }, row = { "changed", "push" } }, forge = FORGE_ROW }
		local block = Fake.by_key(tree(ctx), "lr-git") :: Fake.Node
		local file = Fake.by_key(block, "i-f:lib/a.luau") :: Fake.Node
		local gone = Fake.by_key(block, "i-f:old.txt") :: Fake.Node
		check("git lines: a changed file opens, a deleted one does the row's act",
			file ~= nil and string.match(Fake.act(file) or "", "^layer%-act=git|") ~= nil and Fake.act(Fake.by_key(gone, "b") :: Fake.Node) == "git=/work/alpha")
		check("git lines: the commits to push, then how many more", Fake.by_key(block, "i-c:abc1234") ~= nil
			and Fake.text(Fake.by_key(block, "i-c:more") :: Fake.Node) == "2 more commits")
		local commit = Fake.by_key(block, "i-c:abc1234") :: Fake.Node
		check("git lines: a file's status letter leads its path in Tern's Git colours, a commit's hash its subject, muted",
			(Fake.by_key(file, "l") :: Fake.Node).p.text == "M" and Fake.has_class(Fake.by_key(file, "l"), "is-warn")
				and (Fake.by_key(file, "x") :: Fake.Node).p.text == "lib/a.luau" and Fake.has_class(Fake.by_key(gone, "l"), "is-bad")
				and (Fake.by_key(commit, "l") :: Fake.Node).p.class == "ar-llead" and (Fake.by_key(commit, "l") :: Fake.Node).p.text == "abc1234"
				and (Fake.by_key(commit, "x") :: Fake.Node).p.text == "Fix the build")
		ctx.ui.layer_views = { git = { head = { "changed", "push" }, row = { "-none" } }, forge = FORGE_ROW }
		check("git lines: the header alone draws no lines", Fake.by_key(tree(ctx), "lr-git") == nil and git_widget() ~= nil)
		ctx.ui.layer_views = classic()
		ctx.ui.layer_views.forge = FORGE_ROW
	end
	ctx.ui.layers.git = nil
	-- The facts of a row or a widget, in order: a header widget holds them in
	-- pairs and lines (Projects stacked_bits), a row as they are.
	local function labels_of(group: Fake.Node?): string
		if group == nil then return "" end
		local out: { string } = {}
		local function walk(n: Fake.Node)
			for _, child in n.c or {} do
				if Fake.has_class(child, "ar-lb") then table.insert(out, child.p.text) else walk(child) end
			end
		end
		walk(Fake.by_key(group, "bits") :: Fake.Node)
		return table.concat(out, "|")
	end
	-- A provider and forge are rows of their own until a sheet moves them
	-- (lib/layer_views.luau): every fact, in the layer's order and tone.
	local function row_of(id: string): Fake.Node?
		return Fake.by_key(tree(ctx), "lr-" .. id)
	end
	check("layers: the provider is a row by default, and forge where you put it, with no header line", row_of("tracker") ~= nil and row_of("forge") ~= nil and Fake.by_key(tree(ctx), "work") == nil)
	do
		-- Its rows are j/k stops after the card's agents, each with the act ⏎ does.
		local ids, acts = {}, {}
		for _, entry in Projects.order(ctx) do
			table.insert(ids, entry.file or tostring(entry.pane))
			if entry.file ~= nil then table.insert(acts, entry.act or "-") end
		end
		check("layers: a card's rows are stops after its agents", table.concat(ids, ",") == "1,layer:tracker:/work/alpha,layer:forge:/work/alpha", table.concat(ids, ","))
		check("layers: a row with no act of its own does nothing, tapped or under ⏎", table.concat(acts, ",") == "-,-"
			and Fake.act(row_of("tracker") :: Fake.Node) == nil and Fake.act(row_of("forge") :: Fake.Node) == nil
			and Fake.has_class(row_of("forge") :: Fake.Node, "is-still"), table.concat(acts, ","))
		-- With its repository (Simul's own read), the forge row opens Forge
		-- Queue filtered to it, and each count its page.
		forge.u = "github.com/acme/alpha"
		local row = row_of("forge") :: Fake.Node
		local stop: string? = nil
		for _, entry in Projects.order(ctx) do
			if entry.file == "layer:forge:/work/alpha" then stop = entry.act end
		end
		check("layers: the forge row and ⏎ open Forge Queue filtered to the repository",
			Fake.act(row) == "open-url=tern-forge-queue://queue?repo=acme/alpha" and stop == Fake.act(row) and not Fake.has_class(row, "is-still"), tostring(Fake.act(row)))
		check("layers: each forge count opens its page",
			Fake.act(Fake.by_key(row, "pr") :: Fake.Node) == "open-url=https://github.com/acme/alpha/pulls"
				and Fake.act(Fake.by_key(row, "is") :: Fake.Node) == "open-url=https://github.com/acme/alpha/issues"
				and Fake.has_class(Fake.by_key(row, "pr") :: Fake.Node, "is-link"))
		forge.u = nil
		ctx.ui.cursor_file = "layer:tracker:/work/alpha"
		ctx.ui.cursor_keys = true
		check("layers: the cursor's row draws as the cursor", Fake.has_class(row_of("tracker") :: Fake.Node, "is-cursor") and not Fake.has_class(row_of("forge") :: Fake.Node, "is-cursor"))
		ctx.ui.cursor_file, ctx.ui.cursor_keys = nil, nil
		-- Your order moves the agent lines among the rows, for j/k as on the card.
		ctx.ui.layer_order = { "tracker", "agents", "git", "forge", "repos" }
		ids = {}
		tree(ctx)
		for _, entry in Projects.order(ctx) do table.insert(ids, entry.file or tostring(entry.pane)) end
		check("layers: your order moves the agent lines after an earlier layer's row", table.concat(ids, ",") == "layer:tracker:/work/alpha,1,layer:forge:/work/alpha", table.concat(ids, ","))
		ctx.ui.layer_order = nil
	end
	check("layers: a provider's facts keep its order", labels_of(row_of("tracker")) == "P0 1|P1 2|7 open")
	check("layers: a provider's tone is the fact's class", Fake.has_class((Fake.by_key(row_of("tracker") :: Fake.Node, "bits") :: Fake.Node).c[1], "is-bad"))
	check("layers: forge shows PRs, then issues", labels_of(row_of("forge")) == "4 PRs|5 issues")
	check("layers: the provider's title appears only in the tooltip", (row_of("tracker") :: Fake.Node).p.title == "7 open tickets · 3 opened this week" and string.find(Fake.text(row_of("tracker") :: Fake.Node), "week", 1, true) == nil)
	for _, n in { 1, 2 } do
		forge.pr, forge.is = n, n
		local pr = tostring(n) .. (if n == 1 then " PR" else " PRs")
		local issue = tostring(n) .. (if n == 1 then " issue" else " issues")
		check("layers: forge plurals for " .. tostring(n), labels_of(row_of("forge")) == pr .. "|" .. issue
			and (row_of("forge") :: Fake.Node).p.title == string.format("%d open %s · %d open %s", n, if n == 1 then "PR" else "PRs", n, if n == 1 then "issue" else "issues"))
	end
	facts_alpha.title = nil
	check("layers: with no title the tooltip names the provider and its facts", (row_of("tracker") :: Fake.Node).p.title == "Tracker: P0 1 · P1 2 · 7 open")
	-- Six facts across layers fit without a count or another row.
	ctx.ui.layer_views = { tracker = { head = { "-own" }, row = { "-none" } }, forge = { head = { "pr" }, row = { "pr", "is" } } }
	local widgets = Fake.by_key(head(), "preview") :: Fake.Node
	check("layers: five header facts have no disclosure and no duplicate row",
		Fake.by_key(head(), "fact-count") == nil and Fake.by_key(tree(ctx), "widgets") == nil)
	check("layers: the widgets keep the layers' order, a rule between them", widgets.c[1].p.key == "preview-tracker" and widgets.c[2].p.key == "sep-forge" and Fake.has_class(widgets.c[2], "ar-hsep") and widgets.c[3].p.key == "preview-forge")
	check("layers: a widget shows the facts put in the header", labels_of(widgets.c[1]) == "P0 1|P1 2|7 open" and labels_of(widgets.c[3]) == "2 PRs")
	check("layers: Forge shows no icon in the header; a provider keeps its own", #Fake.by_class(widgets.c[3], "ar-picon") == 0 and #Fake.by_class(widgets.c[1], "ar-picon") == 1)
	-- One fact in the header puts the layer's icon above it, even when the
	-- fact's pair partner is missing (user, 2026-12-01: P1 with no P0).
	tracker.cols = { { id = "p0", label = "P0" }, { id = "p1", label = "P1" } }
	facts_alpha.vals = { p1 = 1 }
	ctx.ui.layer_views.tracker = { head = { "p0", "p1" }, row = { "-none" } }
	local lone = Fake.by_key(head(), "preview-tracker") :: Fake.Node
	local lone_bits = Fake.by_key(lone, "bits") :: Fake.Node
	check("layers: a lone fact beside a missing one has its icon above it, with no empty line",
		Fake.has_class(lone, "is-glyph-top") and #lone_bits.c == 1 and labels_of(lone) == "P1 1" and #Fake.by_class(lone, "ar-hs-pair") == 0, labels_of(lone))
	facts_alpha.vals = { p0 = 2, p1 = 1 }
	check("layers: two facts keep the icon at the left", not Fake.has_class(Fake.by_key(head(), "preview-tracker") :: Fake.Node, "is-glyph-top"))
	tracker.cols, facts_alpha.vals = nil, nil
	ctx.ui.layer_views.tracker = { head = { "-own" }, row = { "-none" } }
	ctx.ui.layer_views.forge.head = { "pr", "is" }
	check("layers: a widget's facts stand in pairs, an odd one alone",
		#(Fake.by_key(Fake.by_key(head(), "preview-tracker") :: Fake.Node, "bits") :: Fake.Node).c == 2
		and labels_of(Fake.by_key(head(), "preview-forge")) == "2 PRs|2 issues" and Fake.by_key(head(), "fact-count") == nil)
	ctx.ui.layers.git = true
	ctx.ui.layer_views.git = { head = { "branch", "changed", "push" }, row = { "-none" } }
	check("layers: the facts past six have a disclosure", Fake.by_key(head(), "fact-count").p.text == "+2"
		and Fake.act(Fake.by_key(head(), "fact-count")) == "header-facts=alpha" and Fake.by_key(tree(ctx), "widgets") == nil)
	Projects.toggle_header_facts(ctx.ui, "alpha")
	check("layers: opening the disclosure adds only the facts past six", labels_of(Fake.by_key(tree(ctx), "w-forge")) == "2 PRs|2 issues" and Fake.by_key(tree(ctx), "w-tracker") == nil)
	Projects.toggle_header_facts(ctx.ui, "alpha")
	check("layers: closing the disclosure removes them", Fake.by_key(tree(ctx), "widgets") == nil)
	ctx.ui.layer_views.git, ctx.ui.layers.git = nil, nil
	ctx.ui.layer_views.forge.head = { "pr" }
	check("layers: an emptied row draws no row; a fact can be in both", row_of("tracker") == nil and labels_of(row_of("forge")) == "2 PRs|2 issues")
	ctx.ui.layer_order = { "agents", "git", "forge", "tracker", "repos" }
	widgets = Fake.by_key(head(), "preview") :: Fake.Node
	check("layers: your order moves the header widgets", widgets.c[1].p.key == "preview-forge" and widgets.c[3].p.key == "preview-tracker")
	ctx.ui.layer_views = { tracker = { place = "off" } }
	local function forge_widget(): Fake.Node? return Fake.by_key(head(), "preview-forge") end
	check("layers: a layer saved off before 0.196.0 shows nothing on project cards", row_of("tracker") == nil and Fake.by_key(head(), "preview-tracker") == nil and forge_widget() ~= nil)
	ctx.ui.layer_views = nil
	ctx.ui.layers.tracker = nil
	check("layers: forge alone keeps its counts without the provider", row_of("tracker") == nil and forge_widget() ~= nil)
	ctx.ui.layers.tracker, ctx.ui.layers.forge = true, nil
	check("layers: a provider alone has no PRs", forge_widget() == nil and row_of("tracker") ~= nil)
	ctx.ui.layers.forge = true
	ctx.layers.providers = {}
	check("layers: a provider that is gone shows nothing, even with its chip saved on", row_of("tracker") == nil and forge_widget() ~= nil)
	local Top = require("../lib/v_top")
	local function names(): string
		local out: { string } = {}
		for _, l in Top.layer_list(ctx) do table.insert(out, l.name) end
		return table.concat(out, ",")
	end
	ctx.ui.layers.git = true
	check("layers: the list leaves out a provider that is gone; layers your order does not name come last", names() == "agents,git,forge,run,health,context", names())
	ctx.layers.providers = { tracker }
	check("layers: the list follows your order; the rest keep theirs", names() == "agents,git,forge,tracker,run,health,context", names())
	ctx.ui.layer_order = nil
	check("layers: agents leads, run after git, a provider after them, before health, context and forge", names() == "agents,git,run,tracker,health,context,forge", names())
	ctx.layers.have = { forge = false }
	check("layers: the list leaves out forge with no source", names() == "agents,git,run,tracker,health,context", names())
	ctx.layers.have = { forge = true }
	ctx.ui.folded = { alpha = true }
	ctx.ui.layer_views = { git = { head = { "branch" } } }
	check("layers: a folded card keeps the branch without a duplicate row", labels_of(git_widget()) == git.b and Fake.act(head()) == "fold=p:alpha" and Fake.by_key(tree(ctx), "widgets") == nil and row_of("tracker") == nil and row_of("git") == nil)
	ctx.ui.folded = nil
	check("layers: unfolding preserves the branch and its git action", Fake.by_key(git_widget(), "br").p.text == git.b and Fake.act(git_widget()) == "git=/work/alpha")
	ctx.ui.folded = { alpha = true }
	ctx.ui.layer_views = { git = { head = { "changed" } } }
	check("layers: a folded card keeps a short widget actionable", Fake.act(Fake.by_key(head(), "preview-git")) == "git=/work/alpha")
	ctx.ui.layer_views = { agents = { head = { "new" } } }
	ctx.ui.folded = nil
	tracker.dirs = {}
	forge.pr, forge.is = 0, 0
	check("layers: no provider facts and no open PRs or issues means no row", row_of("tracker") == nil and row_of("forge") == nil)
	ctx.layers.repos = { { n = "unselected", c = "/work/unselected", t = NOW } }
	ctx.repo_projects = Model.named_repos(ctx.list :: C.List, {
		{ n = "alpha", c = "/work/alpha", t = NOW },
		{ n = "fresh", c = "/work/fresh", t = 0 },
	})
	local folded = tree(ctx)
	local fold = Fake.by_key(folded, "repos-toggle")
	check("repositories without agents start behind their fold", fold ~= nil and Fake.act(fold) == "sph:repos-grid"
		and #Fake.by_class(folded, "ar-pbox") == 1)
	ctx.ui.sph_repos_grid = true
	local root = tree(ctx)
	local card = Fake.by_key(Fake.by_key(root, "g--"), "p2")
	check("chosen repositories use project cards; duplicate and unselected folders add none", #Fake.by_class(root, "ar-pbox") == 2 and Fake.by_key(card, "name").p.text == "fresh")
	check("a repository uses the project header and plus", Fake.act(Fake.by_key(card, "head")) == "fold=p:fresh" and Fake.act(Fake.by_key(card, "plus")) == "new-here=/work/fresh")
	check("the project editor resolves the repository folder", Fake.path(card, "p2.keep-new-here=%2Fwork%2Ffresh.editor") ~= nil and Projects.has_plus(ctx, "/work/fresh"))
	ctx.layers.git["/work/fresh"] = { b = "spike", def = false, d = 1, a = 0, t = NOW - 60 }
	ctx.ui.pivot = "layer"
	ctx.ui.layer_views = { git = { shape = "list" } }
	root = tree(ctx)
	check("a repository's git layer row opens the project page", Fake.find(root, function(n) return Fake.act(n) == "page-open=fresh" end) ~= nil)
	check("the layer pivot has no Repos card", Fake.by_key(root, "l-repos") == nil)
	ctx.ui.pivot, ctx.ui.layer_views = nil, nil
	ctx.ui.layers = {}
	check("layers: off chips render no facts and leave the repository project", Fake.by_key(head(), "widgets") == nil and row_of("tracker") == nil and #Fake.by_class(tree(ctx), "ar-pbox") == 2)
	ctx.ui.layers = { git = true, tracker = true, forge = true, repos = true }
	ctx.layers = nil
	check("layers: missing layer data does not hide projects", Fake.by_key(head(), "widgets") == nil and row_of("tracker") == nil and #Fake.by_class(tree(ctx), "ar-pbox") == 2)
end

-- One layer line per folder, even when two project cards share that folder.
do
	local alpha = needs(101, "alpha", 1, 30)
	local ctx = ctx_of(list_of({ alpha, agent(102, "idle", "middle"), agent(103, "idle", "zulu", { cwd = alpha.cwd }) }))
	ctx.ui.pivot = "layer"
	ctx.ui.layers = { forge = true }
	ctx.ui.layers_off = { agents = true }
	ctx.layers = { git = {}, forge = { ["/work/alpha"] = { pr = 1, is = 0 }, ["/work/middle"] = { pr = 1, is = 0 } }, repos = {}, providers = {}, have = { forge = true } } :: any
	do
		local boxes = { { index = 1, project = { name = "zeta" } }, { index = 2, project = { name = "beta" } } }
		require("../lib/project_sort").apply(boxes, { ui = { vm_sort = "name" }, settings = { display_names = { zeta = "Alpha" } } })
		check("A to Z follows the title that the card shows", boxes[1].project.name == "zeta")
	end
	ctx.ui.vm_sort, ctx.ui.vm_sort_rev = "name", true
	ctx.ui.vm_lines = { forge = { key = "project" } }
	local lines = Fake.by_class(assert(Fake.by_key(tree(ctx), "l-forge")), "ar-lline")
	check("Project order ranks the displayed project, not the first sorted project with its folder",
		#lines == 2 and Fake.act(Fake.by_key(lines[1], "name")) == "page-open=middle" and Fake.act(Fake.by_key(lines[2], "name")) == "page-open=alpha")
	ctx.layers.forge = {}
	ctx.ui.search = { text = "alpha", cursor = 5 }
	ctx.matched_projects = { alpha = { alpha } }
	check("Find matches a project without layer facts", Fake.text(Fake.by_key(tree(ctx), "empty")) == "No layer has facts about these projects")
	ctx.matched_projects = {}
	check("Find matches no project", Fake.text(Fake.by_key(tree(ctx), "empty")) == "No matching projects")
end

-- During a pivot the old table can still be on screen after j changes
-- the cursor. Both stops share one reveal path, but not one menu.
do
	local KeyMenu = require("../lib/key_menu")
	local Shapes = require("../lib/v_layer_shapes")
	local ctx = ctx_of(list_of({ agent(1, "idle", "a"), agent(2, "idle", "a.b") }))
	ctx.ui.pivot, ctx.ui.layers, ctx.ui.layers_off = "layer", { tracker = true }, { agents = true }
	ctx.ui.layer_views = { tracker = { shape = "table" } }
	ctx.layers = { git = {}, forge = {}, repos = {}, have = {}, providers = {
		{ id = "tracker", label = "Tracker", icon = "list-checks", title = "Open tickets", every = 180, forge = false,
			cols = { { id = "n", label = "Count" } }, dirs = {
				["/work/a"] = { bits = {}, vals = { n = 2 } }, ["/work/a.b"] = { bits = {}, vals = { n = 1 } },
			} },
	} } :: any
	local env = getfenv(Shapes.body)
	local previous = env.tern
	env.tern = { ui = { table = function(_, rows, opts)
		return Fake.ui.node("table", { rows = rows, selected = opts.selected })
	end } }
	local order = Projects.order(ctx)
	local function path(): string return order[2].path end
	ctx.ui.cursor_keys, ctx.ui.cursor_file = true, order[1].file
	local old = tree(ctx)
	ctx.ui.cursor_file = order[2].file
	local current = tree(ctx)
	env.tern = previous
	old.p.key, current.p.key = nil, nil -- The region supplies "main".
	KeyMenu.toggle(ctx.ui, path)
	check("a held table cannot offer the previous folder's menu after a step",
		order[1].path == order[2].path and KeyMenu.layer(ctx.ui, old) == nil and not KeyMenu.is_open(ctx.ui))
	KeyMenu.toggle(ctx.ui, path)
	local menu = Fake.by_key(KeyMenu.layer(ctx.ui, current), "menu")
	local native = assert(Fake.find(current, function(n) return n.k == "table" end))
	local cwd = Shapes.row_folder(native.p.rows[2].id)
	local _, act = KeyMenu.key(ctx.ui, { name = "enter" })
	check("a row without a tap still opens its own project by mouse and keyboard",
		order[2].act == nil and cwd ~= nil and order[2].file == Shapes.stop_id("tracker", cwd)
			and menu ~= nil and menu.p.items[1].label == native.p.rows[2].menu[1] and act == "page-at=top:" .. cwd)
end

-- Cards by layer follow the Mac's size: three columns, two in a pane of
-- 1100 px or less, where they stay columns. A phone in landscape that holds
-- the pane while the Mac has three gets its own two, and j/k follow them.
do
	local ctx = ctx_of(list_of({ agent(101, "idle", "alpha") }))
	ctx.ui.pivot = "layer"
	ctx.ui.layers = { git = true }
	ctx.ui.layers_off = { agents = true }
	ctx.ui.layer_views = { git = { shape = "list" } }
	ctx.layers = { git = { ["/work/alpha"] = { b = "topic", def = false, d = 1, a = 0, t = NOW } }, forge = {}, repos = {}, providers = {}, have = {} } :: any
	local function scroller(): Fake.Node
		return assert(Fake.by_key(tree(ctx), "projects"))
	end
	C.note_size(ctx.ui, 200, 50)
	local wide = scroller()
	check("layers: a wide Mac pane has three columns and no phone copy",
		#Fake.by_class(wide, "ar-pcol") == 3 and not Fake.has_class(wide, "is-l2") and Fake.by_key(wide, "ph") == nil)
	C.note_size(ctx.ui, 120, 50)
	local narrow = scroller()
	check("layers: a Mac pane of 1100 px or less keeps two columns", #Fake.by_class(narrow, "ar-pcol") == 2 and Fake.has_class(narrow, "is-l2"))
	C.note_size(ctx.ui, 200, 50)
	C.note_size(ctx.ui, 85, 21, NOW)
	local held = scroller()
	check("layers: a phone in landscape gets its own two columns beside the Mac's three",
		#Fake.by_class(assert(Fake.by_key(held, "mac")), "ar-pcol") == 3 and #Fake.by_class(assert(Fake.by_key(held, "ph")), "ar-pcol") == 2)
	local first = Projects.order(ctx)[1]
	check("layers: j/k follow the phone's columns", first ~= nil and string.find(first.path, ".inner.ph.c1.l-git.", 1, true) ~= nil)
	C.note_size(ctx.ui, 45, 80, NOW)
	check("layers: a phone held upright gets no copy", Fake.by_key(scroller(), "ph") == nil)
end

do
	local function layer_ctx(name: string): C.ViewCtx
		local ctx = ctx_of(list_of({ agent(101, "idle", name) }))
		ctx.projects_projection_rev, ctx.projects_probes_rev = 1, 1
		ctx.ui.pivot = "layer"
		ctx.ui.layers = { git = true }
		ctx.ui.layers_off = { agents = true }
		ctx.ui.layer_views = { git = { shape = "list" } }
		ctx.layers = { git = { ["/work/" .. name] = { b = "topic", def = false, d = 1, a = 0, t = NOW } }, forge = {}, repos = {}, providers = {}, have = {} }
		return ctx
	end
	local a, b = layer_ctx("alpha"), layer_ctx("beta")
	local last = tree(a)
	tree(b)
	local draws = 0
	local ui = table.clone(Fake.ui)
	ui.el = function(...)
		draws += 1
		return Fake.ui.el(...)
	end
	U.use(ui)
	local order = Projects.order(table.clone(a)) -- The key hook builds a new context.
	U.use(Fake.ui)
	check("layer navigation: j/k builds no view nodes", draws == 0, tostring(draws))
	local row = if order[1] ~= nil then Fake.path(last, order[1].path) else nil
	check("layer navigation: each roster keeps the line it drew through another roster's render",
		#order == 1 and order[1].file == "layer:git:/work/alpha" and row ~= nil and Fake.act(row) == "git=/work/alpha")
	local list = a.list :: C.List
	local removed = table.remove(list.agents, 1) :: C.Agent
	list.rev += 1
	check("layer navigation: a new revision on the same list removes its stale stop", #Projects.order(a) == 0)
	table.insert(list.agents, removed)
	list.rev += 1
	U.use(ui)
	local refreshed = Projects.order(a)
	U.use(Fake.ui)
	check("layer navigation: the next revision restores its current stop", #refreshed == 1 and refreshed[1].path == order[1].path)
	check("layer navigation: a cache miss computes new stops without building view nodes", draws == 0, tostring(draws))
	local layers = a.ui.layers :: { [string]: boolean }
	layers.git = false
	check("layer navigation: changing a chip in place invalidates the old stops before a draw", #Projects.order(a) == 0)
	check("layer navigation: computing new stops does not replace the paths of the drawn card",
		require("../lib/v_layer_cards").card_path(a.ui, "git") == "main.app.body.projects.inner.c1.l-git")
	a.list = nil
	tree(a)
	check("layer navigation: a loading render removes the old stops", #Projects.order(a) == 0)
end

do
	local a, b = needs(101, "alpha", 1, 30), needs(102, "beta", 1, 30)
	local ctx = ctx_of(list_of({ a, b }))
	ctx.ui.pivot = "layer"
	tree(ctx)
	check("layer navigation: the standalone fixture starts with both rows", #Projects.order(ctx) == 2)
	local old = ctx.list :: C.List
	local replacement = list_of({ a })
	replacement.gen, replacement.rev, replacement.window = old.gen, old.rev, old.window
	ctx.list = replacement
	local order = Projects.order(ctx)
	check("layer navigation: a standalone replacement list cannot reuse stale stops",
		#order == 1 and order[1].file == "layer:agents:/work/alpha")
end

do
	local previous: { C.Ui } = setmetatable({}, { __mode = "v" }) :: any
	local function draw_health()
		local ctx = ctx_of(list_of({ agent(101, "idle", "health") }))
		ctx.ui.pivot, ctx.ui.layers = "layer", { health = true }
		previous[1] = ctx.ui
		check("layer lifetime: the outgoing roster draws a Health card", Fake.by_key(tree(ctx), "l-health") ~= nil)
	end
	draw_health()
	tree(ctx_of(nil)) -- The replacement roster does not have its list yet.
	-- Forced collection is a CLI extension, not part of the analysis globals.
	local collect = (_G :: any).collectgarbage
	collect("collect")
	check("layer lifetime: drawing a loading roster does not retain the previous Health UI", previous[1] == nil)
end

-- A list card's lines share columns: a project without a fact keeps that
-- fact's column, empty, at the same width, so the next fact stays under its
-- own column.
do
	local ctx = ctx_of(list_of({ agent(101, "idle", "alpha"), agent(102, "idle", "middle") }))
	ctx.ui.pivot = "layer"
	ctx.ui.layers = { forge = true }
	ctx.ui.layers_off = { agents = true }
	ctx.layers = { git = {}, forge = { ["/work/alpha"] = { pr = 2, is = 0 }, ["/work/middle"] = { pr = 13, is = 1 } }, repos = {}, providers = {}, have = { forge = true } } :: any
	local function cols(line: Fake.Node): { string }
		local out: { string } = {}
		for _, s in Fake.by_class(line, "ar-lc-s") do table.insert(out, s.p.class .. "=" .. Fake.text(s)) end
		return out
	end
	local lines = Fake.by_class(assert(Fake.by_key(tree(ctx), "l-forge")), "ar-lline")
	local a, m = cols(lines[1]), cols(lines[2])
	local middle = if string.find(table.concat(a, ","), "13 PRs", 1, true) then a else m
	local alpha = if middle == a then m else a
	check("columns: both lines have the same columns at the same widths",
		#lines == 2 and #a == 2 and #m == 2 and string.match(a[1], "^[^=]*") == string.match(m[1], "^[^=]*")
		and string.match(a[2], "^[^=]*") == string.match(m[2], "^[^=]*"), table.concat(a, ",") .. " | " .. table.concat(m, ","))
	check("columns: a missing fact leaves its column empty", string.match(alpha[1], "=(.*)$") == "2 PRs" and string.match(alpha[2], "=(.*)$") == ""
		and string.match(middle[2], "=(.*)$") == "1 issue", table.concat(alpha, ",") .. " | " .. table.concat(middle, ","))
	check("columns: counts stand on the right", Fake.has_class(Fake.by_class(lines[1], "ar-lc-s")[1], "is-r"))
end

-- A repository can share a basename with an agent's project without sharing its card state.
do
	local list = list_of({ agent(101, "idle", "alpha") })
	local ctx = ctx_of(list)
	ctx.repo_projects = Model.named_repos(list, { { n = "alpha", c = "/side/alpha", t = NOW } })
	local name = "alpha (side)"
	ctx.settings = table.clone(SETTINGS)
	ctx.settings.pins = { [name] = true }
	ctx.ui.folded = { [name] = true }
	ctx.ui.sph_repos_grid = true
	local group = assert(Fake.by_key(tree(ctx), "g--"))
	local original = assert(Fake.by_key(group, "p1"))
	local chosen = assert(Fake.by_key(group, "p2"))
	check("duplicate basename: only the chosen card folds and moves first",
		Fake.has_class(chosen, "is-folded") and Fake.has_class(chosen, "ar-ord-1")
		and not Fake.has_class(original, "is-folded") and Fake.has_class(original, "ar-ord-2"))
	local page = require("../lib/v_page").project(ctx, name)
	check("duplicate basename: the chosen card opens a page for its own folder",
		Fake.act(Fake.by_key(chosen, "name")) == "page-open=" .. name and page ~= nil and page.cwd == "/side/alpha")
	ctx.ui.search = { text = name, cursor = #name }
	local result = assert(require("../lib/search").derive(list, {}, ctx.ui, NOW, nil, nil, nil, ctx.repo_projects))
	check("duplicate basename: the qualified name finds only its own card", result.projects[name] ~= nil and result.projects.alpha == nil)
end

-- An agent of another Tern window (`all_windows`) has its window's tag on its
-- line, one of this window has none.
do
	local ctx = ctx_of(list_of({ agent(201, "idle", "papyrus", { window = "2" }), agent(202, "working", "papyrus"), agent(203, "idle", "papyrus", { window = "main" }) }))
	local root = tree(ctx)
	local lines = Fake.by_class(root, "ar-prow")
	local function tag_of(pane: number): string?
		for _, line in lines do
			if line.p.key == "a" .. pane then
				local tag = Fake.by_key(line, "window")
				return if tag ~= nil then tag.p.text else nil
			end
		end
		return nil
	end
	check("an agent line of another window carries its tag", tag_of(201) == "w2" and tag_of(203) == "main")
	check("an agent line of this window has no tag", tag_of(202) == nil)
end

-- The explorer's detail says so when its read stopped before the last reply.
do
	local Sessions = require("../lib/v_sessions")
	local ctx = past_ctx()
	local sheet = Sessions.open(ctx, "/work/ledger-app")
	local first = PAST["/work/ledger-app"][1].file
	local function detail_text(summary: C.PastSummary): string
		ctx.summaries = { [first] = summary }
		return Fake.text(Fake.path(Sessions.render(ctx, sheet), "sheet.body.d" .. tostring(sheet.sel) .. ".detail") :: Fake.Node)
	end
	local cut_text = detail_text({ prompt = "split it", tail_cut = true })
	check("sessions: a summary whose read stopped before the reply says so beside the prompt", string.find(cut_text, "split it", 1, true) ~= nil and string.find(cut_text, "Last reply", 1, true) ~= nil and string.find(cut_text, "no reply found in the last 4 MB read", 1, true) ~= nil and string.find(cut_text, "resume", 1, true) ~= nil, cut_text)
	local plain_text = detail_text({ prompt = "split it" })
	check("sessions: a summary with no reply and a whole read says nothing of one", string.find(plain_text, "split it", 1, true) ~= nil and string.find(plain_text, "Last reply", 1, true) == nil and string.find(plain_text, "4 MB", 1, true) == nil, plain_text)
	local found_text = detail_text({ prompt = "split it", outcome = "Done", tail_cut = true })
	check("sessions: a found reply is shown, not the notice", string.find(found_text, "Done", 1, true) ~= nil and string.find(found_text, "4 MB", 1, true) == nil, found_text)
end

-- Another host by name: on the card when all its agents run there, else on
-- the lines of those that do.
do
	local nas = { host = "nas", state = "ready" }
	local function hosts(agents: { C.Agent }): (string?, { string })
		local root = tree(ctx_of(list_of(agents)))
		local head = Fake.path(root, box_path(root, 1) .. ".head.host")
		local lines: { string } = {}
		local function walk(node: any, line: string?)
			if type(node) ~= "table" then return end
			local key = if node.p ~= nil then node.p.key else nil
			if type(key) == "string" and string.match(key, "^a%d+$") ~= nil then line = key end
			if key == "host" and line ~= nil then table.insert(lines, line .. " " .. tostring(node.p.text)) end
			for _, child in node.c or {} do walk(child, line) end
		end
		walk(root, nil)
		return if head ~= nil then (head :: any).p.text else nil, lines
	end
	local head, lines = hosts({ agent(1, "working", "plan", { remote = nas }), agent(2, "idle", "plan", { remote = nas }) })
	check("a project on one other host names it once, on its card", head == "nas" and #lines == 0, tostring(head) .. " " .. table.concat(lines, ", "))
	head, lines = hosts({ agent(1, "working", "plan", { remote = nas }), agent(2, "idle", "plan") })
	check("a card with agents of two hosts names it on the remote line", head == nil and table.concat(lines, ", ") == "a1 nas", tostring(head) .. " " .. table.concat(lines, ", "))
	head, lines = hosts({ agent(1, "working", "plan") })
	check("a project of this machine names no host", head == nil and #lines == 0)
end

T.done()
