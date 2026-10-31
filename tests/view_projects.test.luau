--!strict
-- Run with: luau tests/view_projects.test.luau
-- View 2 (lib/v_projects.luau) through the fake `tern.ui`: box order (plan
-- 3.3), the strip, every agent once in its box, the node paths j/k reveals,
-- muted zero counts, the phone's unfold class, the acts and lowercase labels.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Projects = require("../lib/v_projects")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local NOW: number = sample.now

local SETTINGS: C.Settings = {
	toast_waiting = true,
	toast_finished = true,
	show_idle = true,
	sound = true,
	export = true,
	quick = C.QUICK,
}

local function ctx_of(list: C.List?, unfolded: { [string]: boolean }?, cursor: number?): C.ViewCtx
	local ui: C.Ui = {
		view = "projects",
		lane = "needs",
		cursor = if cursor ~= nil then { projects = cursor } else {},
		drafts = {},
		unfolded = unfolded,
		gen = "g",
		counter = 0,
	}
	return { list = list, ui = ui, settings = SETTINGS, now = NOW, stale = false, detail = nil }
end

-- The roster's tree around the view, so DOT paths resolve from `main`.
local function tree(ctx: C.ViewCtx): Fake.Node
	local body = U.div("ar-body", { Projects.render(ctx) }, "body")
	return U.div("ar-app", { U.div("ar-app", { body }, "app") }, "main")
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
		reason = { kind = "asks", source = "judge" },
		cache = { tone = "warm", left_s = left, deadline = NOW + left, ttl = 300, seen = false },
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

local function box_count(root: Fake.Node): number
	local projects = Fake.path(root, "main.app.body.projects")
	local n = 0
	for _, child in (projects and projects.c) or {} do
		if type(child.p.key) == "string" and string.match(child.p.key, "^p%d+$") ~= nil then
			n += 1
		end
	end
	return n
end

local function box_name(root: Fake.Node, i: number): string?
	local name = Fake.path(root, string.format("main.app.body.projects.p%d.head.name", i))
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
	return Fake.path(root, C.path_project_agent(i, pane))
end

-- The sample list: 5 projects and the unknown one. Needs-you projects come
-- first by earliest deadline (ledger-app's is past, papyrus's 60 s away,
-- radar-kit has no known deadline), then by agent count and name.
local sample_ctx = ctx_of(sample.list)
local sample_root = tree(sample_ctx)
do
	local names = box_names(sample_root)
	check(
		"sample: box order",
		table.concat(names, ",") == "ledger-app,papyrus,radar-kit,browser-kit,homebase,unknown project",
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
		table.concat(names, ",") == "charlie,bravo,alpha,delta,echo,foxtrot,golf,hotel,unknown project",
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
				local want = if a.project == "" then "unknown project" else a.project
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

-- The strip.
do
	local function strip_keys(root: Fake.Node): { string }
		local strip = Fake.path(root, "main.app.body.projects.needs")
		local out = {}
		for _, child in (strip and strip.c) or {} do
			if child.p.key ~= "head" then
				table.insert(out, child.p.key)
			end
		end
		return out
	end
	local want: { string } = {}
	local queued: { C.Agent } = {}
	for _, a in sample.list.agents do
		if a.lane == "needs" then
			table.insert(queued, a)
		end
	end
	table.sort(queued, function(a: C.Agent, b: C.Agent): boolean
		local qa: number = a.queue or 0
		local qb: number = b.queue or 0
		return qa < qb
	end)
	for _, a in queued do
		table.insert(want, "a" .. a.pane)
	end
	check(
		"strip: exactly the needs agents in queue order",
		table.concat(strip_keys(sample_root), ",") == table.concat(want, ","),
		table.concat(strip_keys(sample_root), ",") .. " vs " .. table.concat(want, ",")
	)
	local calm = list_of({ agent(1, "idle", "alpha"), agent(2, "working", "beta") })
	check("strip: hidden when nobody needs the user", Fake.path(tree(ctx_of(calm)), "main.app.body.projects.needs") == nil)
end

-- `+ new`.
do
	local unknown_i = box_count(many_root)
	local unknown_new = Fake.path(many_root, string.format("main.app.body.projects.p%d.foot.new", unknown_i))
	check("unknown project: `+ new` is there and has no act", unknown_new ~= nil and Fake.act(unknown_new) == nil)
	check("unknown project: `+ new` looks off", unknown_new ~= nil and Fake.has_class(unknown_new, "is-off"))
	local mac = Fake.path(many_root, string.format("main.app.body.projects.p%d.foot.mac", unknown_i))
	check("foot: the phone's line, for CSS to show in place of `+ new`", mac ~= nil and mac.p.text == "start agents on the Mac")
	local first_new = Fake.path(many_root, "main.app.body.projects.p1.foot.new")
	check(
		"project: `+ new` opens the sheet with its directory",
		first_new ~= nil and Fake.act(first_new) == "sheet-new=/work/charlie",
		first_new and tostring(Fake.act(first_new))
	)
end

-- The header.
do
	local function header_text(root: Fake.Node, i: number, key: string): string?
		local node = Fake.path(root, string.format("main.app.body.projects.p%d.head.%s", i, key))
		return if node then node.p.text else nil
	end
	check("deadline: past reads cold", header_text(sample_root, 1, "deadline") == "cold", tostring(header_text(sample_root, 1, "deadline")))
	check("deadline: under a minute reads 1m", header_text(sample_root, 2, "deadline") == "cold in 1m", tostring(header_text(sample_root, 2, "deadline")))
	check("deadline: none known shows nothing", header_text(sample_root, 3, "deadline") == nil)
	local in_four = list_of({ needs(1, "alpha", 1, 240) })
	local four_root = tree(ctx_of(in_four))
	check("deadline: cold in 4m", header_text(four_root, 1, "deadline") == "cold in 4m", tostring(header_text(four_root, 1, "deadline")))

	check("header: unknown project is named so", header_text(sample_root, 6, "name") == "unknown project")
end

-- Zero counts are muted; amber only on needs you above zero.
do
	local bad: { string } = {}
	local chips = 0
	for i = 1, box_count(many_root) do
		for _, key in { "c-needs", "c-working", "c-idle", "c-care" } do
			local chip = Fake.path(many_root, string.format("main.app.body.projects.p%d.head.counts.%s", i, key))
			if chip == nil then
				table.insert(bad, string.format("p%d %s missing", i, key))
			else
				chips += 1
				local text = chip.p.text :: string
				local zero = string.sub(text, 1, 2) == "0 "
				if zero ~= Fake.has_class(chip, "is-zero") then
					table.insert(bad, string.format("p%d %s zero tone: %s", i, key, text))
				end
				local amber = Fake.has_class(chip, "is-warn")
				if amber ~= (key == "c-needs" and not zero) then
					table.insert(bad, string.format("p%d %s amber: %s", i, key, text))
				end
			end
		end
	end
	check("counts: four chips per box, zeros muted, amber only for needs you", #bad == 0 and chips == 4 * 9, table.concat(bad, "; "))
	local chip = Fake.path(many_root, "main.app.body.projects.p1.head.counts.c-needs")
	check("counts: the labels", chip ~= nil and chip.p.text == "1 needs you")
end

-- The phone's fold follows ui.unfolded; the header's act toggles it.
do
	local open = tree(ctx_of(many, { ["2"] = true }))
	local p1 = Fake.path(open, "main.app.body.projects.p1")
	local p2 = Fake.path(open, "main.app.body.projects.p2")
	check("unfold: an unfolded box has is-open", p2 ~= nil and Fake.has_class(p2, "is-open"))
	check("unfold: the others do not", p1 ~= nil and not Fake.has_class(p1, "is-open"))
	check("unfold: none by default", Fake.path(many_root, "main.app.body.projects.p2") ~= nil and #Fake.by_class(many_root, "is-open") == 0)
	local head = Fake.path(open, "main.app.body.projects.p2.head")
	check("unfold: the header's act", head ~= nil and Fake.act(head) == "unfold=2", head and tostring(Fake.act(head)))
	local rows_hidden_by_class = true
	for _, node in Fake.all(p1 or open, function(n)
		return Fake.has_class(n, "ar-prow")
	end) do
		if not Fake.has_class(node, "ar-pb") then
			rows_hidden_by_class = false
		end
	end
	check("unfold: every row is a body part the phone can fold", rows_hidden_by_class)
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
	says(104, "radar-kit", "blocked · 2 to-dos open")
	says(105, "radar-kit", "phase 2 of 2 · 6/9")
	says(106, "browser-kit", "3/5")
	says(107, "browser-kit", "waiting on Parse the export files")
	says(108, "homebase", "40m")
	says(109, "homebase", "2d")
	says(110, "papyrus", "parked 2h")
	says(111, "unknown project", "exited 5m")

	-- A loop's ⇄ is not amber: the waiter and a stopped loop get the muted
	-- chip; a real reason keeps the plain (amber) one.
	local waiter = row_at(sample_root, i_of("browser-kit"), 107)
	local waiter_chips = if waiter then Fake.by_class(waiter, "ar-reason") else {}
	check("row: a loop waiter has the muted loop chip only", #waiter_chips == 1 and Fake.has_class(waiter_chips[1], "is-loop"))
	local stopped_list = list_of({
		agent(1, "needs", "alpha", {
			queue = 1,
			reason = { kind = "loop_stopped", source = "signal" },
			cache = { tone = "warm", left_s = 100, deadline = NOW + 100, ttl = 300, seen = false },
		}),
	})
	local stopped_root = tree(ctx_of(stopped_list))
	local stopped = row_at(stopped_root, 1, 1)
	local stopped_chips = if stopped then Fake.by_class(stopped, "ar-reason") else {}
	check(
		"row: a stopped loop has the muted loop chip",
		#stopped_chips == 1 and Fake.has_class(stopped_chips[1], "is-loop") and state_of(stopped :: Fake.Node) == "loop stopped"
	)
	local asking = row_at(sample_root, i_of("ledger-app"), 101)
	local asking_chips = if asking then Fake.by_class(asking, "ar-reason") else {}
	check("row: a real reason is not a loop chip", #asking_chips == 1 and not Fake.has_class(asking_chips[1], "is-loop"))

	local row = row_at(sample_root, i_of("ledger-app"), 101)
	check("row: act opens the card", row ~= nil and Fake.act(row) == "card=101")
	local working = row_at(sample_root, i_of("radar-kit"), 105)
	check("row: a working agent has omp's spinner", working ~= nil and Fake.find(working, function(n)
		return n.k == "spinner"
	end) ~= nil)
	local idle = row_at(sample_root, i_of("homebase"), 108)
	check("row: an idle agent has the project dot", idle ~= nil and #Fake.by_class(idle, "ar-dot") == 1)

	local cursor_root = tree(ctx_of(sample.list, nil, 109))
	local marked = Fake.by_class(cursor_root, "is-cursor")
	check("row: ui.cursor.projects marks one row", #marked == 1 and marked[1].p.key == "a109", tostring(#marked))
end

-- Notes: older omp, parked, exited; no working agent.
do
	local function note(root: Fake.Node, name: string, key: string): string?
		for i, n in box_names(root) do
			if n == name then
				local node = Fake.path(root, string.format("main.app.body.projects.p%d.care.%s", i, key))
				return if node then node.p.text else nil
			end
		end
		return nil
	end
	check("care: older omp", note(sample_root, "homebase", "outdated") == "1 on an older omp", tostring(note(sample_root, "homebase", "outdated")))
	check("care: parked", note(sample_root, "papyrus", "parked") == "1 parked", tostring(note(sample_root, "papyrus", "parked")))
	check("care: exited", note(sample_root, "unknown project", "exited") == "1 exited", tostring(note(sample_root, "unknown project", "exited")))
	check("care: none, no box", note(sample_root, "radar-kit", "outdated") == nil and note(sample_root, "radar-kit", "parked") == nil)

	local function has_none_note(root: Fake.Node, name: string): boolean
		for i, n in box_names(root) do
			if n == name then
				return Fake.path(root, string.format("main.app.body.projects.p%d.none", i)) ~= nil
			end
		end
		return false
	end
	check("no working agent: shown when the project has none", has_none_note(sample_root, "papyrus"))
	check("no working agent: not shown when one works", not has_none_note(sample_root, "browser-kit"))
end

-- Projects.order: each pane once; the strip first; box rows carry their box.
do
	local order = Projects.order(sample_ctx)
	local needs_n = 0
	for _, a in sample.list.agents do
		if a.lane == "needs" then
			needs_n += 1
		end
	end
	local bad: { string } = {}
	local once: { [number]: boolean } = {}
	local last_box = 0
	for k, entry in order do
		local node = Fake.path(sample_root, entry.path)
		if node == nil or node.p.key ~= "a" .. entry.pane then
			table.insert(bad, string.format("%d: %s", entry.pane, entry.path))
		end
		if once[entry.pane] then
			table.insert(bad, string.format("%d is listed twice", entry.pane))
		end
		once[entry.pane] = true
		local in_strip = string.find(entry.path, ".projects.needs.", 1, true) ~= nil
		if in_strip ~= (k <= needs_n) then
			table.insert(bad, string.format("%d is out of reading order", entry.pane))
		end
		if in_strip then
			if entry.box ~= nil then
				table.insert(bad, string.format("%d: a strip entry has a box", entry.pane))
			end
		else
			local box = entry.box
			if box == nil or string.find(entry.path, string.format(".projects.p%d.a", box), 1, true) == nil then
				table.insert(bad, string.format("%d: box %s does not match %s", entry.pane, tostring(box), entry.path))
			elseif box < last_box then
				table.insert(bad, string.format("%d: boxes out of order", entry.pane))
			else
				last_box = box
			end
		end
	end
	check("order: every path resolves, the strip first, boxes in order", #bad == 0, table.concat(bad, "; "))
	check("order: every agent exactly once", #order == #sample.list.agents, tostring(#order))
	local needs_in_boxes = 0
	for _, entry in order do
		local a: C.Agent? = nil
		for _, candidate in sample.list.agents do
			if candidate.pane == entry.pane then
				a = candidate
			end
		end
		if a ~= nil and a.lane == "needs" and entry.box ~= nil then
			needs_in_boxes += 1
		end
	end
	check("order: a needs-you agent only in the strip", needs_in_boxes == 0, tostring(needs_in_boxes))
	check("order: nothing without a list", #Projects.order(ctx_of(nil)) == 0)

	-- The cursor on a needs-you agent belongs to its strip card, not its box row.
	local on_needs = tree(ctx_of(sample.list, nil, 101))
	local in_boxes = 0
	for i = 1, box_count(on_needs) do
		in_boxes += #Fake.by_class(Fake.path(on_needs, "main.app.body.projects.p" .. i), "is-cursor")
	end
	check("order: the cursor on a needs-you agent marks no box row", in_boxes == 0, tostring(in_boxes))
end

-- The plan 3.8 states keep the `projects` key.
do
	local loading = tree(ctx_of(nil))
	check("loading: the projects node stays", Fake.path(loading, "main.app.body.projects") ~= nil)
	check("loading: says so", Fake.text(loading) == "loading agents…", Fake.text(loading))
	check("loading: no strip, box or start button", box_count(loading) == 0 and Fake.by_key(loading, "needs") == nil and Fake.by_key(loading, "start") == nil)
	check("loading: nothing to move over", #Projects.order(ctx_of(nil)) == 0)

	local empty_ctx = ctx_of(list_of({}))
	local empty = tree(empty_ctx)
	check("no agents: the projects node stays", Fake.path(empty, "main.app.body.projects") ~= nil and box_count(empty) == 0)
	local title = Fake.path(empty, "main.app.body.projects.empty.title")
	check("no agents: the copy", title ~= nil and title.p.text == "no agents run")
	local start = Fake.path(empty, "main.app.body.projects.empty.start")
	check("no agents: start one with n, act sheet-new", start ~= nil and Fake.act(start) == "sheet-new" and string.find(Fake.text(start), "start one with", 1, true) ~= nil)
	local cap = if start then Fake.find(start, function(n)
		return n.k == "kbd"
	end) else nil
	local keys: any = if cap ~= nil then cap.p.keys else nil
	check("no agents: the n cap", type(keys) == "table" and keys[1] == "n")
	check("no agents: nothing to move over", #Projects.order(empty_ctx) == 0)
end

-- Acts and labels over the whole tree.
do
	local ACTS: { [string]: boolean } = {}
	for _, name in {
		"card", "close-card", "lane", "view-agents", "view-projects", "sheet-settings", "sheet-keys", "sheet-restart",
		"sheet-new", "sheet-interrupt", "sheet-close", "jump", "dismiss", "unpark", "reply", "quick", "send",
		"refresh", "unfold", "set", "sheet-confirm", "sheet-cancel",
	} do
		ACTS[name] = true
	end
	local bad: { string } = {}
	local seen = 0
	for _, root in { sample_root, many_root } do
		Fake.walk(root, function(node)
			local act = Fake.act(node)
			if act ~= nil then
				seen += 1
				local name = string.match(act, "^([^=]+)") :: string
				if not ACTS[name] then
					table.insert(bad, act)
				end
			end
		end)
	end
	check("acts: every act is in the wave 2 table", #bad == 0 and seen > 0, table.concat(bad, "; "))

	-- Labels are lowercase; agent titles, project names and a loop partner's
	-- title keep their case. The strip's cards belong to the card view.
	local classes = { "ar-chip", "ar-pdl", "ar-pstate", "ar-pnote", "ar-pcare-n", "ar-btn-l", "ar-reason-l" }
	local upper: { string } = {}
	local function lower(text: any)
		if type(text) == "string" and string.sub(text, 1, 11) ~= "waiting on " and string.find(text, "%u") ~= nil then
			table.insert(upper, text)
		end
	end
	for _, root in { sample_root, many_root } do
		local strip_title = Fake.path(root, "main.app.body.projects.needs.head.title")
		lower(if strip_title then strip_title.p.text else nil)
		for i = 1, box_count(root) do
			local box = Fake.path(root, "main.app.body.projects.p" .. i)
			for _, class in classes do
				for _, node in Fake.by_class(box, class) do
					lower(node.p.text)
				end
			end
		end
	end
	check("labels: lowercase", #upper == 0, table.concat(upper, "; "))
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
