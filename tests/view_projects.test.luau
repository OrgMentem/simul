--!strict
-- Run with: luau tests/view_projects.test.luau
-- View 2 (lib/v_projects.luau) through the fake `tern.ui`: project card order
-- (plan 3.3), no strip, a line per agent in its card, the plus and the new
-- agent's line (an input until its send, then `starting`), a card opened in
-- place, the past sessions' lines (the last one, its `older` button, the older
-- ones, a session being resumed), the cards of Tern sessions' projects with no
-- agent, the node paths j/k reveals, the acts and lowercase labels.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Projects = require("../lib/v_projects")
local Route = require("../lib/route")
local U = require("../lib/ui")
local Model = require("../lib/model")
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
	stack = false, all_windows = false, quiet = false,
	quick = C.QUICK,
	steers = C.STEERS,
}

local function ctx_of(list: C.List?, _unused: any?, cursor: number?): C.ViewCtx
	local ui: C.Ui = {
		view = "projects",
		lane = "needs",
		cursor = if cursor ~= nil then { projects = cursor } else {},
		drafts = {},
		starts = {},
		gen = "g",
		counter = 0,
	}
	return { list = list, ui = ui, settings = SETTINGS, now = NOW, detail = nil }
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

-- The masonry column a project card is in, from the tree (Projects.COLUMNS).
local function col_of(root: Fake.Node, i: number): number
	for k = 1, Projects.COLUMNS do
		if Fake.path(root, string.format("main.app.body.projects.c%d.p%d", k, i)) ~= nil then
			return k
		end
	end
	return 0
end

-- The node path of project card `i`, in its column.
local function box_path(root: Fake.Node, i: number): string
	return string.format("main.app.body.projects.c%d.p%d", col_of(root, i), i)
end

local function box_count(root: Fake.Node): number
	local n = 0
	for k = 1, Projects.COLUMNS do
		local column = Fake.path(root, "main.app.body.projects.c" .. k)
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

-- No strip: the view is project cards only, and each needs-you agent is a line in its card.
do
	check("strip: the view has none", Fake.path(sample_root, "main.app.body.projects.needs") == nil and Fake.by_key(sample_root, "needs") == nil)
	local columns = (Fake.path(sample_root, "main.app.body.projects") :: Fake.Node).c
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
	check("strip: the view's children are its columns, and theirs the project cards alone", only_boxes and cards == 6)
	local radar = Fake.path(sample_root, box_path(sample_root, 3)) :: Fake.Node
	local keys = {}
	for _, child in radar.c do
		table.insert(keys, child.p.key)
	end
	check("lines: the head and closed editor, then agents in lane order", table.concat(keys, ",") == "head,new,a104,a105", table.concat(keys, ","))
end

-- The plus: it starts an agent in the project's directory; the unknown project has none.
do
	local unknown_i = box_count(many_root)
	check("plus: the unknown project has none", Fake.path(many_root, box_path(many_root, unknown_i) .. ".head.plus") == nil)
	local first = Fake.path(many_root, box_path(many_root, 1) .. ".head.plus")
	local head1 = Fake.path(many_root, box_path(many_root, 1) .. ".head") :: Fake.Node
	check("plus: a project with a directory has it at the top right of its header", first ~= nil and Fake.act(first) == "new-here=/work/charlie" and head1.c[#head1.c] == first, first and tostring(Fake.act(first)))
	check("plus: it is an icon-only button", first ~= nil and Fake.has_class(first, "is-plus") and first.p.attrs["aria-label"] == "new agent in charlie" and Fake.find(first, function(n)
		return n.k == "icon" and n.p.name == "plus"
	end) ~= nil)
	local with_plus = 0
	for i = 1, box_count(many_root) - 1 do
		if Fake.path(many_root, box_path(many_root, i) .. ".head.plus") ~= nil then
			with_plus += 1
		end
	end
	check("plus: every named project has one", with_plus == 8, tostring(with_plus))
	local closed = Fake.path(many_root, box_path(many_root, 1) .. ".new") :: Fake.Node
	check("plus: the closed editor already exists at the line's path", Fake.has_class(closed, "is-closed") and Fake.by_key(closed, "editor").p.placeholder == "")
	check("an unfolded card: no counts, no care notes, no `+ new`", #Fake.by_class(many_root, "ar-pfold") == 0 and #Fake.by_class(many_root, "ar-pc") == 0 and #Fake.by_class(many_root, "ar-pcare") == 0 and Fake.by_key(many_root, "foot") == nil and Fake.by_key(many_root, "none") == nil and Fake.by_key(many_root, "counts") == nil)
	check("the header folds its card: a plain row (not a button) whose act names the project", head1.k ~= "button" and string.match(Fake.act(head1) or "", "^fold=p:") ~= nil)
end

-- The new agent's line (the plus pressed): an input at the top of the card's
-- lines, and no agent yet; once its message is sent, a `starting` line.
do
	local function with_start(text: string, err: string?): Fake.Node
		local ctx = ctx_of(sample.list)
		ctx.ui.starts["/work/radar-kit"] = {
			cwd = "/work/radar-kit",
			draft = { pane = 0, identity = { pane = 0, cwd = "/work/radar-kit", state = "idle", since = 0 }, buf = { text = text, cursor = #text }, state = "draft", at = NOW },
			error = err,
		}
		ctx.ui.editing_new = "/work/radar-kit"
		return tree(ctx)
	end
	local root = with_start("")
	local radar = Fake.path(root, box_path(root, 3)) :: Fake.Node
	check("new line: first under the header, before the agents", radar.c[2].p.key == "new" and radar.c[3].p.key == "a104")
	local line = Fake.path(root, C.path_new_line(col_of(root, 3), 3)) :: Fake.Node
	local editor = Fake.by_key(line, "editor") :: Fake.Node
	check("new line: the plus icon where a lamp would be and no spinner, as no agent runs yet", Fake.find(line, function(n)
		return n.k == "icon" and n.p.name == "plus"
	end) ~= nil and Fake.find(line, function(n)
		return n.k == "spinner"
	end) == nil)
	check("new line: the input, focused look, with its placeholder", editor.p.placeholder == "first message to the new agent…" and Fake.has_class(editor, "is-active"))
	check("new line: no send button until there is text", Fake.by_key(line, "send") == nil)
	local typed_root = with_start("go on")
	local typed = Fake.path(typed_root, C.path_new_line(col_of(typed_root, 3), 3)) :: Fake.Node
	check("new line: with text the send button, the reply field's, acts send-new", Fake.by_key(typed, "send") ~= nil and Fake.act(Fake.by_key(typed, "send") :: Fake.Node) == "send-new=/work/radar-kit" and (Fake.by_key(typed, "editor") :: Fake.Node).p.text == "go on")
	check("new line: no `not started` before a send", Fake.by_key(typed, "error") == nil)
	local failed_root = with_start("go on", "no such directory")
	local failed = Fake.path(failed_root, C.path_new_line(col_of(failed_root, 3), 3)) :: Fake.Node
	local err = Fake.by_key(failed, "error")
	check(
		"new line: after a send that started nothing, `not started` with the cause as its title, and the text back with its send button",
		err ~= nil and Fake.text(err) == "not started" and err.p.title == "no such directory" and (Fake.by_key(failed, "editor") :: Fake.Node).p.text == "go on" and Fake.by_key(failed, "send") ~= nil
	)
	check("new line: other cards retain their closed fields", Fake.has_class(Fake.by_key(Fake.path(root, box_path(root, 1)) :: Fake.Node, "new"), "is-closed"))

	-- Sent: a `starting` line per message until its agent is listed.
	local ctx = ctx_of(sample.list)
	ctx.ui.starting = {
		["9.g.2"] = { id = "9.g.2", cwd = "/work/radar-kit", text = "\n  fix the tests  \nthen the docs", at = NOW - 1 },
		["9.g.3"] = { id = "9.g.3", cwd = "/work/radar-kit", text = "second one", at = NOW, pane = 9301 },
		["9.g.4"] = { id = "9.g.4", cwd = "/work/elsewhere", text = "not on this card", at = NOW },
	}
	local s_root = tree(ctx)
	local s_box = Fake.path(s_root, box_path(s_root, 3)) :: Fake.Node
	local s1 = Fake.by_key(s_box, "s1") :: Fake.Node
	check("starting: a line per sent message, oldest first, after the header and before the agents", s_box.c[2].p.key == "s1" and s_box.c[3].p.key == "s2" and s_box.c[4].p.key == "new" and Fake.has_class(s_box.c[4], "is-closed") and s_box.c[5].p.key == "a104")
	check(
		"starting: Tern's spinner, the message's first line with text, `starting`, and no input or act",
		Fake.find(s1, function(n)
			return n.k == "spinner"
		end) ~= nil and Fake.has_class(s1, "ar-pres") and Fake.text(s1):find("fix the tests", 1, true) ~= nil and Fake.text(s1):find("then the docs", 1, true) == nil and state_of(s1) == "starting" and Fake.by_key(s1, "editor") == nil and Fake.act(s1) == nil
	)
	check("starting: a message to another directory is not on this card", Fake.text(s_box):find("not on this card", 1, true) == nil)
end

-- The header.
do
	local function header_text(root: Fake.Node, i: number, key: string): string?
		local node = Fake.path(root, box_path(root, i) .. ".head." .. key)
		return if node then node.p.text else nil
	end
	check("deadline: a past one shows nothing (cold is the normal state)", header_text(sample_root, 1, "deadline") == nil, tostring(header_text(sample_root, 1, "deadline")))
	check("deadline: under a minute reads 1m", header_text(sample_root, 2, "deadline") == "cold in 1m", tostring(header_text(sample_root, 2, "deadline")))
	check("deadline: none known shows nothing", header_text(sample_root, 3, "deadline") == nil)
	local in_four = list_of({ needs(1, "alpha", 1, 240) })
	local four_root = tree(ctx_of(in_four))
	check("deadline: cold in 4m", header_text(four_root, 1, "deadline") == "cold in 4m", tostring(header_text(four_root, 1, "deadline")))

	check("header: unknown project is named so", header_text(sample_root, 6, "name") == "unknown project")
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
	check("row: an idle agent has the plain idle lamp", idle ~= nil and #Fake.by_class(idle, "is-idle") == 1)
	-- One older omp pill per card, in its header, for the agents whose cache is
	-- cold (user, 2026-11-01: "I only want version pills on cold cache
	-- agents", then one pill per card); no line has one.
	local OLD = { version = "0.69.0", latest = "0.70.0", outdated = true }
	local OLDER = { version = "0.68.2", latest = "0.70.0", outdated = true }
	local COLD = { tone = "cold", left_s = 0, deadline = NOW - 600, ttl = 300, seen = true }
	local WARM = { tone = "warm", left_s = 200, deadline = NOW + 200, ttl = 300, seen = true }
	local pills = tree(ctx_of(list_of({
		agent(201, "idle", "homebase", { omp = OLD, cache = COLD }),
		agent(202, "idle", "homebase", { omp = OLD, cache = WARM }),
		agent(203, "idle", "homebase", { omp = OLD }),
	})))
	local one = Fake.path(pills, box_path(pills, 1) .. ".head.omp")
	check("header pill: the cold agent's version alone; a tap reviews the project's cold agents", one ~= nil and one.p.text == "0.69.0" and Fake.act(one :: Fake.Node) == "sheet-restart=p:homebase", one and tostring(one.p.text))
	check("header pill: no line has a pill", Fake.by_key(row_at(pills, 1, 201) :: Fake.Node, "omp") == nil and Fake.by_key(row_at(pills, 1, 202) :: Fake.Node, "omp") == nil)
	local mixed = tree(ctx_of(list_of({
		agent(201, "idle", "homebase", { omp = OLD, cache = COLD }),
		agent(204, "fleet", "homebase", { omp = OLDER, cache = COLD }),
	})))
	local two = Fake.path(mixed, box_path(mixed, 1) .. ".head.omp")
	check("header pill: the oldest version and how many", two ~= nil and two.p.text == "0.68.2 · 2", two and tostring(two.p.text))
	local warm_only = tree(ctx_of(list_of({ agent(202, "idle", "homebase", { omp = OLD, cache = WARM }), agent(203, "idle", "homebase", { omp = OLD }) })))
	check("header pill: none while no agent on an older omp has a cold cache", Fake.path(warm_only, box_path(warm_only, 1) .. ".head.omp") == nil)

	-- The mark: the logo's image when the roster made a blob for it, else the
	-- first letter or digit of the name as written; none for the unknown
	-- project, and never a colour dot (user, 2026-11-01).
	local logo_ctx = ctx_of(sample.list)
	logo_ctx.logos = { homebase = "blob-1" }
	local logo_root = tree(logo_ctx)
	local logo_tile = Fake.path(logo_root, box_path(logo_root, i_of("homebase")) .. ".head.tile") :: Fake.Node
	local image = Fake.find(logo_tile, function(n)
		return n.k == "image"
	end)
	check("mark: a project with a logo shows the image of its blob", Fake.has_class(logo_tile, "is-logo") and image ~= nil and image.p.blob == "blob-1")
	local letter = Fake.path(logo_root, box_path(logo_root, i_of("ledger-app")) .. ".head.tile")
	check("mark: a project without one shows the first letter of its name", letter ~= nil and letter.p.text == "l" and not Fake.has_class(letter, "is-logo"))
	local at_root = tree(ctx_of(list_of({ agent(301, "idle", "@pim") })))
	local at_tile = Fake.path(at_root, box_path(at_root, 1) .. ".head.tile")
	check("mark: a leading symbol is skipped", at_tile ~= nil and at_tile.p.text == "p", at_tile and tostring(at_tile.p.text))
	check("mark: the unknown project has none", Fake.path(logo_root, box_path(logo_root, box_count(logo_root)) .. ".head.tile") == nil)
	check("no project header shows a colour dot", #Fake.by_class(sample_root, "ar-dot") == 0)

	local cursor_root = tree(ctx_of(sample.list, nil, 109))
	local marked = Fake.by_class(cursor_root, "is-cursor")
	check("row: ui.cursor.projects marks one row", #marked == 1 and marked[1].p.key == "a109", tostring(#marked))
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
		if string.match(entry.path, "%.projects%.c%d+%.p" .. entry.box .. "%.a") == nil then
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

	-- The cursor on a needs-you agent marks its line like any other.
	local on_needs = tree(ctx_of(sample.list, nil, 101))
	local marked = Fake.by_class(on_needs, "is-cursor")
	check("order: the cursor on a needs-you agent marks its line", #marked == 1 and marked[1].p.key == "a101", tostring(#marked))
end

-- The plan 3.8 states keep the `projects` key.
do
	local loading = tree(ctx_of(nil))
	check("loading: the projects node stays", Fake.path(loading, "main.app.body.projects") ~= nil)
	check("loading: says so", Fake.text(loading) == "loading agents…", Fake.text(loading))
	check("loading: no card or start button", box_count(loading) == 0 and Fake.by_key(loading, "start") == nil)
	check("loading: nothing to move over", #Projects.order(ctx_of(nil)) == 0)

	local empty_ctx = ctx_of(list_of({}))
	local empty = tree(empty_ctx)
	check("no agents: the projects node stays", Fake.path(empty, "main.app.body.projects") ~= nil and box_count(empty) == 0)
	local title = Fake.path(empty, "main.app.body.projects.empty.title")
	check("no agents: the copy", title ~= nil and title.p.text == "no agents run")
	check("no agents: the common inline form owns the launcher", Fake.path(empty, "main.app.body.projects.empty.start") == nil)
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
	ctx.ui.older = {}
	ctx.ui.resumes = {}
	return ctx
end

local past_root = tree(past_ctx())
do
	local names = box_names(past_root)
	local i_ledger = table.find(names, "ledger-app") :: number
	local i_papyrus = table.find(names, "papyrus") :: number
	local i_radar = table.find(names, "radar-kit") :: number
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
	check("past: the older button is on the same line, at its end, and off", older ~= nil and last ~= nil and (last.c or {})[#(last.c or {})] == older and Fake.act(older :: Fake.Node) == "older=/work/ledger-app" and not Fake.has_class(older :: Fake.Node, "is-on"))
	check("past: no older lines while the button is off", Fake.by_key(ledger, "o1") == nil)
	local papyrus = Fake.path(past_root, box_path(past_root, i_papyrus)) :: Fake.Node
	local only = Fake.by_key(papyrus, "past")
	check("past: one past session, no older button", only ~= nil and Fake.by_key(only :: Fake.Node, "older") == nil and state_of(only :: Fake.Node) == "10m")
	local radar = Fake.path(past_root, box_path(past_root, i_radar)) :: Fake.Node
	check("past: a card whose directory has no past session has no last line", Fake.by_key(radar, "past") == nil)
	check("past: a directory no card shows draws nothing", string.find(Fake.text(past_root), "Not shown", 1, true) == nil)
	local unknown_box = Fake.find(past_root, function(n)
		return Fake.has_class(n, "is-unknown")
	end)
	check("past: the unknown project has none", unknown_box ~= nil and Fake.by_key(unknown_box :: Fake.Node, "past") == nil)
	check("past: no past sessions at all, no last line anywhere", #Fake.by_class(sample_root, "ar-ppast") == 0)

	-- The older button on: the older sessions under the last line, each resumable.
	local open_ctx = past_ctx()
	open_ctx.ui.older = { ["/work/ledger-app"] = true }
	local open_root = tree(open_ctx)
	local open_box = Fake.path(open_root, box_path(open_root, i_ledger)) :: Fake.Node
	local okids = open_box.c or {}
	local o1, o2 = okids[#okids - 1], okids[#okids]
	check("older: the older sessions follow the last line, newest first", o1 ~= nil and o2 ~= nil and o1.p.key == "o1" and o2.p.key == "o2" and okids[#okids - 2].p.key == "past")
	check("older: each resumes its own session", Fake.act(o1) == "resume=/s/-work-ledger-app/2.jsonl" and Fake.act(o2) == "resume=/s/-work-ledger-app/1.jsonl" and state_of(o2) == "9d")
	check("older: their lines have no button and no icon, only the slot", Fake.by_key(o1, "older") == nil and Fake.has_class(o1, "is-older") and #Fake.by_class(o1, "ar-picon") == 1 and Fake.find(o1, function(n)
		return n.k == "icon"
	end) == nil)
	check("older: the button is on", Fake.has_class(Fake.by_key(open_box, "older") :: Fake.Node, "is-on"))
	check("older: their paths, for the reveal", Fake.path(open_root, C.path_older(col_of(open_root, i_ledger), i_ledger, 2)) == o2 and Fake.path(open_root, C.path_past(col_of(open_root, i_ledger), i_ledger)) == okids[#okids - 2])

	-- j/k: each card's agents, then its past lines on screen.
	local order = Projects.order(open_ctx)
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
		elseif after_agents then
			files = { "an agent after a past line" }
			break
		end
	end
	check("order: a card's past lines come after its agents, the older ones too while on", table.concat(files, ",") == "/s/-work-ledger-app/3.jsonl,/s/-work-ledger-app/2.jsonl,/s/-work-ledger-app/1.jsonl,/s/-work-papyrus/1.jsonl" or table.concat(files, ",") == "/s/-work-papyrus/1.jsonl,/s/-work-ledger-app/3.jsonl,/s/-work-ledger-app/2.jsonl,/s/-work-ledger-app/1.jsonl", table.concat(files, ","))
	local closed = Projects.order(past_ctx())
	local closed_files = 0
	for _, entry in closed do
		if entry.file ~= nil then
			closed_files += 1
			check("order: a past line's entry has its path and no pane", entry.pane == nil and Fake.path(past_root, entry.path) ~= nil)
		end
	end
	check("order: with the button off, only the last lines", closed_files == 2)

	-- The cursor on a past line marks it, and only it.
	local cursor_ctx = past_ctx()
	cursor_ctx.ui.cursor_file = "/s/-work-ledger-app/3.jsonl"
	local cursor_root = tree(cursor_ctx)
	local marked = Fake.by_class(cursor_root, "is-cursor")
	check("cursor: ui.cursor_file marks the past line", #marked == 1 and marked[1].p.key == "past")
	local Dock = require("../lib/v_dock")
	local summary = Fake.text(Fake.by_key(Dock.render(cursor_ctx) :: Fake.Node, "summary") :: Fake.Node)
	check("dock: the past session under the cursor, and how long ago", string.find(summary, "LEDGER: Split the import job", 1, true) ~= nil and string.find(summary, "3h ago", 1, true) ~= nil, summary)

	-- A session being resumed: a line with a spinner at the top of its card's
	-- lines, until its agent is listed (lib/past.luau keeps it off the last line).
	local resuming = past_ctx()
	resuming.ui.resumes = {
		["/s/-work-ledger-app/9.jsonl"] = { file = "/s/-work-ledger-app/9.jsonl", cwd = "/work/ledger-app", title = "LEDGER: Resume me", id = "1.g.1", at = NOW },
	}
	local res_root = tree(resuming)
	local res_box = Fake.path(res_root, box_path(res_root, i_ledger)) :: Fake.Node
	local first_line = (res_box.c or {})[2]
	check("resume: a resuming line right after the header, with its title and `resuming`", first_line ~= nil and first_line.p.key == "r1" and Fake.has_class(first_line, "ar-pres") and Fake.text(first_line):find("LEDGER: Resume me", 1, true) ~= nil and state_of(first_line) == "resuming")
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
	ctx.ui.older = {}
	ctx.ui.resumes = {}
	place_root = tree(ctx)
	local names = table.concat(box_names(place_root), ",")
	check("places: cards with no agent come after the cards with agents, by name", names == "ledger-app,alpha-tools,zeta-site", names)
	local plus = Fake.path(place_root, box_path(place_root, 3) .. ".head.plus")
	check("places: the header has the plus for a new agent in the place's directory", plus ~= nil and Fake.act(plus) == "new-here=/work/zeta-site")
	local zeta = Fake.path(place_root, box_path(place_root, 3)) :: Fake.Node
	local kids = zeta.c or {}
	check(
		"places: no agent line, then the last closed session with its older button",
		#kids == 3 and kids[3].p.key == "past" and Fake.by_key(kids[3], "older") ~= nil and Fake.text(kids[3]):find("Draw the map tiles", 1, true) ~= nil
	)
	local alpha = Fake.path(place_root, box_path(place_root, 2)) :: Fake.Node
	check("places: with no past session the card has its header and closed editor", #(alpha.c or {}) == 2 and Fake.has_class(Fake.by_key(alpha, "new"), "is-closed"))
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
	check("fold: a folded card keeps its header and closed plus field", Fake.has_class(alpha, "is-folded") and #(alpha.c or {}) == 2 and (alpha.c or {})[1] == head and Fake.has_class(Fake.by_key(alpha, "new"), "is-closed"))
	local said = Fake.text(Fake.by_key(head, "fold"))
	check("fold: its header counts the agents it hides and those that need you", string.find(said, "3 agents", 1, true) ~= nil and string.find(said, "1 needs you", 1, true) ~= nil, said)
	check("fold: the warning colour is the need's alone", #Fake.by_class(head, "ar-pfold-need") == 1 and Fake.text(Fake.by_class(head, "ar-pfold-need")[1]) == "1 needs you")
	check("fold: a tap on the folded header unfolds it; the plus and the deadline stay", Fake.act(head) == "fold=p:alpha" and Fake.by_key(head, "plus") ~= nil and Fake.by_key(head, "deadline") ~= nil)
	check("fold: the folded card's menu has no fold entry (the header click does it)", (function(): boolean
		for _, entry in head.p.actions.menu or {} do
			if type(entry) == "table" and entry.id == "fold=p:alpha" then
				return false
			end
		end
		return true
	end)())
	local beta = Fake.path(fold_root, box_path(fold_root, i_beta)) :: Fake.Node
	check("fold: another card keeps its lines and says no count", not Fake.has_class(beta, "is-folded") and row_at(fold_root, i_beta, 4) ~= nil and Fake.by_key(beta, "fold") == nil)
	local order = Projects.order(ctx)
	check("fold: j/k skip a folded card's lines", #order == 1 and order[1].pane == 4)
	local quiet = list_of({ agent(5, "idle", "gamma") })
	quiet.places = { { name = "zeta", cwd = "/work/zeta", session = 7 } }
	local quiet_ctx = ctx_of(quiet)
	quiet_ctx.ui.folded = { zeta = true, gamma = true }
	local quiet_root = tree(quiet_ctx)
	check("fold: one agent reads `1 agent`; a card with no agent counts nothing", string.find(Fake.text(quiet_root), "1 agent", 1, true) ~= nil and #Fake.by_class(quiet_root, "ar-pfold") == 1)
end

-- Acts and labels over the whole tree.
do
	local ACTS: { [string]: boolean } = {}
	for _, name in {
		"card", "head", "close-card", "lane", "view-agents", "view-projects", "sheet-settings", "sheet-keys", "sheet-restart",
		"sheet-new", "sheet-interrupt", "sheet-close", "jump", "dismiss", "unpark", "reply", "quick", "send",
		"new-here", "send-new", "set", "sheet-confirm", "sheet-cancel", "resume", "older", "fold",
	} do
		ACTS[name] = true
	end
	local bad: { string } = {}
	local seen = 0
	for _, root in { sample_root, many_root, past_root, place_root, fold_root } do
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
	-- title keep their case.
	local classes = { "ar-chip", "ar-pdl", "ar-pstate", "ar-btn-l", "ar-reason-l" }
	local upper: { string } = {}
	local function lower(text: any)
		if type(text) == "string" and string.sub(text, 1, 11) ~= "waiting on " and string.find(text, "%u") ~= nil then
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
	check("labels: lowercase", #upper == 0, table.concat(upper, "; "))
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
	local i_radar, i_ledger = box_of("radar-kit"), box_of("ledger-app")

	local root = tree(open_ctx(105, true))
	local card = row_at(root, i_radar, 105) :: Fake.Node
	check("place: a working agent's line opens as its full card in its project card", Fake.has_class(card, "ar-card") and Fake.has_class(card, "is-open") and Fake.has_class(card, "is-working"))
	local radar = Fake.path(root, box_path(root, i_radar)) :: Fake.Node
	check("place: the card has the line's key and its place; the other line stays a line", Fake.has_class(row_at(root, i_radar, 104) :: Fake.Node, "ar-prow") and #Fake.by_class(radar, "ar-prow") == 1)
	check("place: only that card is open, the view is the projects view", #Fake.by_class(root, "is-open") == 1 and root.p.key == "main")
	check("place: the open working card has its git, stop and close icons", #Fake.by_class(card, "ar-card-x") == 3)
	check("place: its header closes it back to its line (Route.tap)", Fake.act(Fake.by_key(card, "main") :: Fake.Node) == "head=105" and Route.tap(open_ctx(105, true).ui, 105, nil, true) == "close")

	-- A needs-you agent: cache line, header, text box, context line, quick replies, reply field.
	local needs_root = tree(open_ctx(101, true))
	local needs_card = row_at(needs_root, i_ledger, 101) :: Fake.Node
	check("place: a needs-you line opens as the full needs-you card", Fake.has_class(needs_card, "is-needs") and Fake.has_class(needs_card, "is-open") and Fake.by_key(needs_card, "cache") ~= nil and Fake.by_key(needs_card, "quick") ~= nil and Fake.by_key(needs_card, "reply") ~= nil)
	check("place: its reply field is at the card's path, for the focus and the send", Fake.path(needs_root, C.path_project_agent(col_of(needs_root, i_ledger), i_ledger, 101) .. ".reply.editor") ~= nil)
	check("place: the cursor is the open card", Fake.has_class(needs_card, "is-cursor") and #Fake.by_class(needs_root, "is-cursor") == 1)

	-- A card the agents view opened is not open here.
	local from_agents = tree(open_ctx(101, nil))
	check("place: a card the agents view opened shows as a line here", #Fake.by_class(from_agents, "is-open") == 0 and Fake.has_class(row_at(from_agents, i_ledger, 101) :: Fake.Node, "ar-prow"))

	-- The same card in the agents view: still open (ui.open is shared).
	check("place: the open card is the one open card for both views", C.open_pane(open_ctx(105, true).ui) == 105 and C.open_pane(open_ctx(105, nil).ui) == nil)
	check("place: esc closes it in place and the view stays", Route.state(open_ctx(105, true)).open == true and (Route.key(Route.state(open_ctx(105, true)), { name = "escape" }) :: any).act == "close-card")

	-- A card of an agent that is being started is not a line.
	local ctx = open_ctx(105, true)
	check("place: the order's path is the open card's, so the reveal and the focus meet it", (function()
		for _, entry in Projects.order(ctx) do
			if entry.pane == 105 then
				return entry.path == C.path_project_agent(col_of(tree(ctx), i_radar), i_radar, 105)
			end
		end
		return false
	end)())
end

-- The carousel (0.52.0, lib/carousel.luau): the lines of the project card
-- that holds the open card shrink and fade by their distance from it, its
-- agent lines first, then its past session lines; no other card's lines do,
-- and the open card has no rich fill here (that is the agents view's lane).
do
	local Carousel = require("../lib/carousel")
	local names = box_names(past_root)
	local i_ledger = table.find(names, "ledger-app") :: number
	local function drawn(open: number?)
		local ctx = past_ctx(open)
		ctx.ui.older = { ["/work/ledger-app"] = true }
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
			if string.match(key, "^a%d+$") or key == "past" or string.match(key, "^o%d+$") then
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
	check("carousel: the open card's project lines name their distance, past lines after the agents", got == "a101:cs-n0 a103:cs-n1+cs-below past:cs-n2+cs-below o1:cs-n3+cs-below o2:cs-n3+cs-below", got)
	check("carousel: the past lines are seen by their place", state.seen.p1 == 2 and state.seen.p3 == 4 and state.seen.a101 == 0)
	local i_radar = table.find(names, "radar-kit") :: number
	check("carousel: another project card's lines have no distance", string.find(marks(root, i_radar), "cs-", 1, true) == nil, marks(root, i_radar))
	check("carousel: a step between the card's agent lines rolls them", Carousel.step(state, 101, 103, 0))
	check("carousel: a step to another project card's line does not", not Carousel.step(state, 101, 105, 0))
	local tail_ctx = ctx_of(sample.list, nil, 107)
	tail_ctx.ui.open, tail_ctx.ui.open_in_projects = 107, true
	Carousel.decorate(Carousel.new(), tail_ctx, 0)
	check("carousel: no rich fill in the projects view", #Fake.by_class(tree(tail_ctx), "ar-fill") == 0)
end

-- The settings sheet's project logos (user, 2026-11-01: "a path per project
-- in settings"): a row per project, the path or the first letter, an editor
-- while one is edited, and the field's path both ways.
do
	local Sheets = require("../lib/v_sheets")
	local ctx = ctx_of(sample.list)
	ctx.settings = table.clone(SETTINGS)
	ctx.settings.logos = { zeta = "/logos/zeta.png", homebase = "~/logos/home.png" }
	local names = Sheets.logo_names(ctx)
	check("logos: a row per named project with agents and per saved path, by name", table.concat(names, ",") == "browser-kit,homebase,ledger-app,papyrus,radar-kit,zeta", table.concat(names, ","))
	local sheet = Route.sheet("settings")
	ctx.ui.sheet = sheet
	check("logos: the settings sheet's cursor moves over them", Sheets.rows(ctx) == Sheets.LOGO_ROW + #names)
	local layer = Sheets.render(ctx) :: Fake.Node
	local home = Fake.by_key(layer, "row-" .. (Sheets.LOGO_ROW + 2)) :: Fake.Node
	local ledger = Fake.by_key(layer, "row-" .. (Sheets.LOGO_ROW + 3)) :: Fake.Node
	check("logos: a saved path shows on its project's row", string.find(Fake.text(home), "~/logos/home.png", 1, true) ~= nil)
	check("logos: an unset path is already a tappable editor", Fake.by_key(ledger, "editor").p.text == "" and Fake.act(ledger) == nil)
	local extra = Route.extra(sheet)
	sheet.sel, extra.field, extra.logo, extra.edit = Sheets.LOGO_ROW + 2, "logo", "homebase", { text = "~/logos/home.png", cursor = 16 }
	local editing = Sheets.render(ctx) :: Fake.Node
	local path = Sheets.field_path(sheet)
	local field, row = Sheets.parse_focus(path or "")
	check("logos: the edited row holds an editor at the field's path", path == C.path_sheet_row(Sheets.LOGO_ROW + 2) .. ".r.logo.editor" and Fake.by_key(Fake.by_key(editing, "row-" .. (Sheets.LOGO_ROW + 2)) :: Fake.Node, "editor") ~= nil)
	check("logos: a focus on that editor names the logo field and its row", field == "logo" and row == Sheets.LOGO_ROW + 2)
end

-- The launcher is the same editor before and after the inline form opens.
do
	local Sheets = require("../lib/v_sheets")
	local ctx = ctx_of(sample.list)
	local function form_tree()
		return U.div("", { U.div("ar-app", { Sheets.new_form(ctx) }, "app") }, "main")
	end
	local path = "main.app.new.body.prompt.editor"
	local closed = Fake.path(form_tree(), path)
	check("new form: its launcher is a visible editor", closed ~= nil and closed.k == "editor" and closed.p.placeholder == "start an agent…")
	ctx.ui.sheet = Sheets.new_sheet(ctx.list, "/work/ledger-app")
	local open = Fake.path(form_tree(), path)
	check("new form: the prompt keeps the launcher's path", open ~= nil and Sheets.field_path(ctx.ui.sheet) == path and open.p.placeholder == "what should it do?")
	check("new form: it stays out of the layer", Sheets.render(ctx) == nil)
	check("new form: its directory is directly tappable", Fake.path(form_tree(), "main.app.new.body.path.editor") ~= nil)
	local prompt = Fake.path(form_tree(), "main.app.new.body.prompt") :: Fake.Node
	local send = Fake.by_key(prompt, "send") :: Fake.Node
	check("new form: × and start sit in the prompt, and no button row is left", Fake.act(Fake.by_key(prompt, "cancel")) == "sheet-cancel" and Fake.has_class(send, "ar-reply-send") and Fake.by_key(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "foot") == nil)
	check("new form: the start waits for a prompt", Fake.act(send) == nil and Fake.has_class(send, "is-off"))
	require("../lib/textedit").set(Route.extra(ctx.ui.sheet).form.prompt, "tidy the notes")
	send = Fake.path(form_tree(), "main.app.new.body.prompt.send") :: Fake.Node
	check("new form: with a directory and a prompt, the start starts", Fake.act(send) == "sheet-do" and Fake.has_class(send, "is-on"))
	local card = Fake.path(form_tree(), "main.app.new.body.row-1") :: Fake.Node
	check("new form: a project is a card with its mark, name, agent count and directory", Fake.act(card) == "pick=1" and Fake.by_key(card, "tile") ~= nil and Fake.by_key(card, "fold") ~= nil and Fake.by_key(card, "path") ~= nil)
	check("new form: its grab bar closes it as Esc does", Fake.act(Fake.path(form_tree(), "main.app.new.grab") :: Fake.Node) == "sheet-cancel")
	local closed_sheet = ctx.ui.sheet
	ctx.ui.sheet, ctx.ui.leaving = nil, closed_sheet
	local panel = Fake.path(form_tree(), "main.app.new") :: Fake.Node
	local leaving_prompt = Fake.path(form_tree(), "main.app.new.body.prompt") :: Fake.Node
	check("new form: a closed form slides away with its text, no field active", Fake.has_class(panel, "is-leaving") and Fake.path(form_tree(), path).p.text == "tidy the notes" and not Fake.has_class(leaving_prompt, "is-active"))
	ctx.ui.leaving = nil
	check("new form: closing restores the same launcher", Fake.path(form_tree(), path).p.placeholder == "start an agent…" and Fake.has_class(Fake.path(form_tree(), "main.app.new") :: Fake.Node, "is-closed"))
	ctx.ui.sheet = Route.sheet("settings")
	local settings = Sheets.render(ctx)
	local row = Fake.by_key(settings, "row-" .. (#Sheets.SETTINGS + 1))
	check("quick replies: both fields exist before editing", Fake.by_key(Fake.by_key(row, "label"), "editor") ~= nil and Fake.by_key(Fake.by_key(row, "prompt"), "editor") ~= nil and Fake.act(row) == nil)
end

-- Project layers are optional facts, not replacement project cards.
do
	local Layers = require("../lib/layers")
	local ctx = ctx_of(list_of({ agent(1, "idle", "alpha") }))
	local git: C.LayerGit = { b = "main", def = true, d = 0, a = 0, t = NOW - 3600 }
	local rumen: C.LayerRumen = { o = 7, p0 = 1, p1 = 2, n7 = 3 }
	local forge: C.LayerForge = { pr = 4, is = 5 }
	ctx.layers = { git = { ["/work/alpha"] = git }, rumen = { ["/work/alpha"] = rumen }, forge = { ["/work/alpha"] = forge }, repos = {}, have = { rumen = true, forge = true } }
	ctx.ui.layers = { git = true, rumen = true, forge = true, repos = true }
	local function head(): Fake.Node
		local root = tree(ctx)
		return Fake.path(root, box_path(root, 1) .. ".head") :: Fake.Node
	end
	check("layers: a clean default branch renders no git node", Fake.by_key(head(), "git") == nil)
	git.d = 2
	local facts = Fake.by_key(head(), "git") :: Fake.Node
	check("layers: the default branch stays hidden with changed files", Fake.by_key(facts, "br") == nil)
	check("layers: abandoned changes use the warning colour", Fake.by_key(facts, "d").p.text == "●2" and Fake.has_class(Fake.by_key(facts, "d"), "is-warn"))
	check("layers: zero commits to push has no arrow", Fake.by_key(facts, "a") == nil)
	git.def, git.b, git.a = false, "feature/long-name", 3
	facts = Fake.by_key(head(), "git") :: Fake.Node
	check("layers: another branch and commits to push show", Fake.by_key(facts, "br").p.text == git.b and Fake.by_key(facts, "a").p.text == "↑3")
	check("layers: a tap on the git facts opens the folder in the git block, and only the facts", Fake.act(Fake.by_key(facts, "go")) == "git=/work/alpha" and Fake.act(facts) == nil)
	check("layers: the tooltip includes the last commit", string.find(facts.p.title, "last commit 1h ago", 1, true) ~= nil)
	check("layers: no behind arrow renders", string.find(Fake.text(tree(ctx)), "↓", 1, true) == nil)
	ctx.list = list_of({ agent(1, "working", "alpha") })
	check("layers: changed files use normal colour while an agent works", not Fake.has_class(Fake.by_key(Fake.by_key(head(), "git"), "d"), "is-warn"))
	local function labels_of(group: Fake.Node?): string
		if group == nil then return "" end
		local out: { string } = {}
		for _, child in (Fake.by_key(group, "bits") :: Fake.Node).c do table.insert(out, child.p.text) end
		return table.concat(out, "|")
	end
	local line = Fake.by_key(tree(ctx), "work") :: Fake.Node
	check("layers: the line holds rumen, then forge", line.c[1].p.key == "rumen" and line.c[2].p.key == "forge")
	check("layers: rumen order is priority, then open", labels_of(Fake.by_key(line, "rumen")) == "P0 1|P1 2|7 open")
	check("layers: forge shows PRs, then issues", labels_of(Fake.by_key(line, "forge")) == "4 PRs|5 issues")
	check("layers: this week appears only in the tooltip", string.find(line.p.title, "3 opened this week", 1, true) ~= nil and string.find(Fake.text(line), "week", 1, true) == nil)
	for _, n in { 1, 2 } do
		rumen.o, forge.pr, forge.is = n, n, n
		local counted = Fake.by_key(tree(ctx), "work") :: Fake.Node
		local pr = tostring(n) .. (if n == 1 then " PR" else " PRs")
		local issue = tostring(n) .. (if n == 1 then " issue" else " issues")
		check("layers: forge plurals for " .. tostring(n),
			Fake.by_key(counted, "pr").p.text == pr and Fake.by_key(counted, "is").p.text == issue)
		check("layers: tooltip plurals for " .. tostring(n),
			counted.p.title == string.format("%d open %s · 3 opened this week · %d open %s · %d open %s",
				n, if n == 1 then "bead" else "beads",
				n, if n == 1 then "PR" else "PRs", n, if n == 1 then "issue" else "issues"))
	end
	ctx.ui.layers.rumen = nil
	line = Fake.by_key(tree(ctx), "work") :: Fake.Node
	check("layers: forge alone keeps the line without rumen", Fake.by_key(line, "rumen") == nil and Fake.by_key(line, "forge") ~= nil)
	ctx.ui.layers.rumen, ctx.ui.layers.forge = true, nil
	line = Fake.by_key(tree(ctx), "work") :: Fake.Node
	check("layers: rumen alone has no PRs", Fake.by_key(line, "forge") == nil and Fake.by_key(line, "rumen") ~= nil)
	ctx.ui.layers.forge = true
	ctx.layers.have = { rumen = false, forge = true }
	line = Fake.by_key(tree(ctx), "work") :: Fake.Node
	check("layers: a machine without rumen shows no beads, even with the chip saved on", Fake.by_key(line, "rumen") == nil and Fake.by_key(line, "forge") ~= nil)
	local Top = require("../lib/v_top")
	local chips = Top.layers(ctx)
	check("layers: the bar leaves out the rumen chip without rumen", Fake.by_key(chips, "rumen") == nil and Fake.by_key(chips, "forge") ~= nil and Fake.by_key(chips, "git") ~= nil)
	ctx.layers.have = { rumen = false, forge = false }
	chips = Top.layers(ctx)
	check("layers: the bar leaves out forge with no source", Fake.by_key(chips, "forge") == nil and Fake.by_key(chips, "repos") ~= nil)
	ctx.layers.have = { rumen = true, forge = true }
	ctx.ui.folded = { alpha = true }
	check("layers: folded cards keep git and hide the line", Fake.by_key(head(), "git") ~= nil and Fake.by_key(tree(ctx), "work") == nil)
	ctx.ui.folded = nil
	ctx.layers.rumen = {}
	forge.pr, forge.is = 0, 0
	check("layers: no rumen facts and no open PRs or issues means no line", Fake.by_key(tree(ctx), "work") == nil)
	ctx.layers.rumen["/work/alpha"] = { o = 0, p0 = 0, p1 = 0, n7 = 9 }
	check("layers: zero open facts mean no line", Fake.by_key(tree(ctx), "work") == nil)
	ctx.layers.repos = {
		{ n = "alpha", c = "/work/alpha", t = NOW },
		{ n = "fresh", c = "/work/fresh", t = NOW - 60 },
		{ n = "old", c = "/work/old", t = NOW - Layers.RECENT_S - 1 },
	}
	local repos = Fake.by_key(tree(ctx), "repos") :: Fake.Node
	check("repos: card folders stay out", Projects.repo_line_path(ctx, "/work/alpha") == nil)
	check("repos: old repos hide behind the count", Fake.by_key(repos, "more").p.text == "1 more" and Projects.repo_line_path(ctx, "/work/old") == nil)
	local path = Projects.repo_line_path(ctx, "/work/fresh") :: string
	check("repos: the closed plus is already an editor", Fake.path(tree(ctx), path .. ".editor") ~= nil and Projects.repo_cwd_of_path(ctx, path .. ".editor") == "/work/fresh")
	local fresh_row = Fake.find(repos, function(n) return Fake.act(n) == "git=/work/fresh" end)
	check("repos: a tap on a repo's line opens it in the git block; its plus still adds an agent", fresh_row ~= nil and Fake.act(Fake.by_key(fresh_row :: Fake.Node, "plus")) == "new-here=/work/fresh")
	ctx.ui.starts["/work/fresh"] = {
		cwd = "/work/fresh",
		draft = { pane = 0, identity = { pane = 0, cwd = "/work/fresh", state = "idle", since = 0 }, buf = { text = "go", cursor = 2 }, state = "draft", at = NOW },
	}
	ctx.ui.editing_new = "/work/fresh"
	check("repos: the opened editor keeps its path and round trips", Projects.repo_line_path(ctx, "/work/fresh") == path and Projects.repo_cwd_of_path(ctx, path .. ".editor") == "/work/fresh" and Fake.path(tree(ctx), path .. ".editor").p.text == "go")
	check("repos: the shared editor sends to the repo folder", Fake.act(Fake.path(tree(ctx), path .. ".send")) == "send-new=/work/fresh")
	ctx.ui.repos_all = true
	check("repos: expanding shows old repos and fewer", Projects.repo_line_path(ctx, "/work/old") ~= nil and Fake.by_key(Fake.by_key(tree(ctx), "repos"), "more").p.text == "fewer")
	check("repos: expanding keeps existing repo keys", Projects.repo_line_path(ctx, "/work/fresh") == path)
	ctx.ui.search = { text = "alpha", cursor = 5 }
	check("repos: an active search hides the card and its paths", Fake.by_key(tree(ctx), "repos") == nil and Projects.repo_line_path(ctx, "/work/fresh") == nil and Projects.repo_cwd_of_path(ctx, path .. ".editor") == nil)
	ctx.ui.search = nil
	ctx.ui.layers = {}
	check("layers: off chips render no facts", Fake.by_key(head(), "git") == nil and Fake.by_key(tree(ctx), "work") == nil and Fake.by_key(tree(ctx), "repos") == nil)
	ctx.ui.layers = { git = true, rumen = true, forge = true, repos = true }
	ctx.layers = nil
	check("layers: missing layer data renders nothing", Fake.by_key(head(), "git") == nil and Fake.by_key(tree(ctx), "work") == nil and Fake.by_key(tree(ctx), "repos") == nil)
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

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
