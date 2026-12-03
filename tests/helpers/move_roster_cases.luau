--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Move = require("../../lib/v_move")
local Page = require("../../lib/v_page")
local Editor = require("../../lib/spheres_editor")
local Reply = require("../../lib/reply")
local Notes = require("../../lib/move_notes")
local Search = require("../../lib/move_search")
local Spheres = require("../../lib/spheres")
local Store = require("../../lib/spheres_file")
local U = require("../../lib/ui")
local sample = require("../samples/model")
local Cases = {}

function Cases.run(R)
	U.use(Fake.ui)
	local from, to = "/work/ledger-app", "/acme/ledger-app"
	local alternate = "/other/ledger-mirror"
	local process = H.tern.process.run
	local real, delayed = {}, {}
	H.tern.process.run = function(argv, opts, cb)
		if argv[#argv] ~= "--folders" then return process(argv, opts, cb) end
		local out = {}
		local hold
		for path in string.gmatch(opts.stdin, "([^%z]+)%z") do
			table.insert(out, real[path] or path)
			if delayed[path] == true then hold = path end
		end
		local deliver = function() cb({ status = 0, stdout = table.concat(out, "\0") .. "\0" }) end
		if hold then delayed[hold] = deliver else deliver() end
	end
	local function flush_paths(after)
		for i = after + 1, #H.timers do
			local timer = H.timers[i]
			if timer.ms == 0 then timer.fn() end
		end
	end
	local function settled(render)
		local after = #H.timers
		local frame = render()
		if #H.timers == after then return frame end
		flush_paths(after)
		return render()
	end
	Editor.view = function()
		return { reg = {
			home = "/test", placements = { [from] = "acme", [alternate] = "acme" }, spheres = { { name = "acme", projects_folder = "/acme" } },
		} }
	end
	local roster = R.init(H.cx, nil)
	R.adopt(roster, sample.list, os.time())
	roster.ui.page = { name = "ledger-app", passing = true }
	local list = {}
	local state = { records = {} }
	local live_offer, live_state = Move.run.offer, Move.run.state
	Move.run.offer = function(offer) offer.agents, offer.exists = list, H.files[to] ~= nil; return offer end
	Move.run.state = function() return state end
	Move.run.open = function(offer)
		state.sheet = { from = offer.from, to = offer.to, owner = offer.owner, project = offer.project,
			phase = "planned", generation = "preview", agents = list }
	end
	local function page() return settled(function() return Page.render(R.ctx(roster)) end) end
	local function has(root, words) assert(string.find(Fake.text(root), words, 1, true), words) end
	local function tap(act, value) R.perform(roster, act, value, nil, nil) end
	local function has_button(root, key, act)
		assert(Fake.act(Fake.by_key(root, key)) == act, tostring(act))
	end
	-- Stagger the cache ages so only the other placement expires.
	local warm = H.clock
	settled(function() return Move.eligible({
		placements = { [alternate] = "acme" }, spheres = {},
	}, alternate) end)
	H.clock += 100
	has(page(), "Its folder is outside the projects folder of acme")
	has_button(page(), "f1", "page-mv-open=" .. to)
	H.files[to] = ""
	has(page(), to .. " already exists")
	has_button(page(), "f1", nil)
	H.files[to] = nil
	list = {{ state = "waiting_input", title = "LEAD: Ask me" }}
	has(page(), "Answer its question first: Ask me")
	has_button(page(), "f1", nil)
	list = {{ state = "idle", title = "LEAD: Fix it", cost = { text = "cold", why = "cache expired" } }}
	has(page(), "Its agent stops and resumes there: Fix it")
	H.clock = warm + Store.PATH_MS
	delayed[alternate] = true
	has_button(page(), "f1", "page-mv-open=" .. to)
	assert(type(delayed[alternate]) == "function", "the other placement is still resolving when the click arrives")
	tap("page-mv-open", to)
	local opened = state.sheet
	assert(opened and opened.from == from and opened.to == to and opened.owner == Move.owner(roster),
		"refreshing the other placement must not drop the click")
	delayed[alternate]()
	delayed[alternate] = nil
	has_button(page(), "f1", "page-mv-open=" .. to)
	tap("page-mv-open", to)
	assert(state.sheet == opened, "a repeat click after resolution must not replace the open sheet")

	state.sheet = nil
	H.clock = warm + Store.PATH_MS + 100
	delayed[from] = true
	assert(not string.find(Fake.text(page()), "Its folder is outside", 1, true),
		"the page cannot show a new offer while its own folder resolves")
	assert(type(delayed[from]) == "function")
	tap("page-mv-open", to)
	assert(state.sheet and state.sheet.from == from and state.sheet.to == to,
		"a click on the prior offer must still open the review during its own refresh")
	delayed[from]()
	delayed[from] = nil
	local function sheet() return Move.sheet(R.ctx(roster), Editor.home, Move.owner(roster)) end
	local reopened = R.init(H.cx, nil)
	R.adopt(reopened, sample.list, os.time())
	assert(reopened.ui.gen ~= roster.ui.gen)
	assert(Move.sheet(R.ctx(reopened), Editor.home, Move.owner(reopened)), "reload keeps this roster's sheet")
	assert(Move.sheet(R.ctx(roster), Editor.home, "other-roster") == nil, "U6: only the owner sees the sheet")
	local confirmed
	Move.run.confirm = function(digest, generation) confirmed = digest .. ":" .. generation end
	Move.act(R.ctx(roster), "move-confirm", "preview:plan", "other-roster")
	assert(not confirmed, "U6: a different roster cannot confirm")
	assert(Fake.by_key(sheet(), "go") and not Fake.act(Fake.by_key(sheet(), "go")), "the spinner state must block confirmation")
	local r = state.sheet
	r.digest = "plan"
	r.runs = {{ id = "serve", label = "Dev server", cwd = from .. "/api" }}
	r.manual = {{ kind = "run-stop", id = "run-stop:serve", run = "serve", file = from .. "/api", todo = "Stop Dev server yourself" }}
	r.plan = { changes = {{ id = "link", kind = "link", path = "/tmp/link" },
		{ id = "wt", kind = "worktree", path = "/work/ledger-test" }},
		manual = {{ id = "venv", kind = "venv", file = "/tmp/.venv", todo = "Make the Python environment .venv again", why = "Old folder" }},
		found = {{ file = "/tmp/config", lines = 2 }}, searched = {
			complete = false, unreadable = {"/test/.viminfo"}, timed_out = {"/test/.config", "/work/other-checkout"},
			incomplete = {"/test/.viminfo", "/test/.config", "/work/other-checkout", "/private/agents"},
		},
		sync = {{ service = "Syncthing", root = "/work", ["end"] = "out", devices = 1 },
			{ service = "Syncthing", root = "/acme", ["end"] = "into", devices = 2, size = 1.4e9 }},
	}
	local preview = sheet()
	has(preview, "Syncthing syncs /work")
	has(preview, "1.4 GB goes to 2 other devices")
	has(preview, "Fix it")
	has(preview, "cold")
	has(preview, "Simul changes")
	has(preview, "Left for you")
	has(preview, "2 lines")
	has(preview, "Simul could not read ~/.viminfo")
	has(preview, "Simul did not finish searching ~/.config and 1 more")
	has(preview, "Simul could not check /private/agents")
	assert(not string.find(Fake.text(preview), "/work/other-checkout", 1, true))
	has_button(Fake.by_key(preview, "info-move-searched"), "i", "info=move-searched")
	tap("info", "move-searched")
	local tip = Fake.by_key(Fake.by_key(sheet(), "info-move-searched"), "pop")
	for _, path in {"~/.viminfo", "~/.config", "/work/other-checkout", "/private/agents"} do has(tip, path) end
	tap("info", "move-searched")
	has(preview, "Stop Dev server yourself")
	has(preview, "Start it again in " .. to .. "/api")
	assert(not string.find(Fake.text(preview), "Simul stops it", 1, true))
	has_button(preview, "go", nil)
	has_button(Fake.by_key(preview, "stop-run-1"), "stop", "move-stop-run=preview:serve")
	local stopped
	Move.run.stop_run = function(generation, id) stopped = generation .. ":" .. id end
	Move.act(R.ctx(roster), "move-stop-run", "preview:serve", "other-roster")
	tap("move-stop-run", "old-generation:serve")
	tap("move-stop-run", "preview:other")
	assert(stopped == nil)
	tap("move-stop-run", "preview:serve")
	assert(stopped == "preview:serve")
	r.manual, r.runs = nil, nil
	has_button(sheet(), "go", "move-confirm=preview:plan")
	r.plan.refuse, r.plan.refuse_at, r.plan.changes_complete = "changes_incomplete", "/test/.config", false
	local refused = sheet()
	has(refused, "Simul could not check every link and worktree in ~/.config, so it cannot move the folder")
	has_button(refused, "go", nil)
	r.plan.refuse, r.plan.refuse_at, r.plan.changes_complete = nil, nil, true
	list[1].state = "working"
	has(page(), "Move folder when it finishes")
	has_button(sheet(), "go", "move-wait=preview:plan")
	state.sheet, state.active, r.phase = nil, r, "waiting"
	state.records = { r }
	local fresh = table.clone(sample.list)
	fresh.places = table.clone(fresh.places or {})
	table.insert(fresh.places, { name = "new-project", cwd = "/work/new-project" })
	fresh.agents = table.clone(fresh.agents)
	fresh.agents[1] = table.clone(fresh.agents[1])
	fresh.agents[1].cache = { tone = "cold" }
	local waiting_roster = R.init(H.cx, nil)
	local refreshed = false
	Move.run.publish_projects = function(owner, paths, _, costs)
		assert(owner == r.owner and table.find(paths, "/work/new-project"), "reload publishes the current project list")
		assert(costs[tostring(fresh.agents[1].pane)].text == "cold", "wait includes current displayed costs")
		refreshed = true
	end
	local function poll_wait()
		Move.poll(waiting_roster, function() end, function() return R.ctx(waiting_roster) end)
	end
	poll_wait()
	assert(not refreshed, "reload cannot replace the wait's snapshot before its list loads")
	R.adopt(waiting_roster, fresh, os.time())
	poll_wait()
	assert(refreshed, "the same pane owns the wait after a reload")
	has(page(), "Its folder moves to " .. to .. " when its agent finishes")
	has_button(page(), "f1", "move-cancel=preview")
	local cancelled
	Move.run.cancel = function(generation) cancelled = generation end
	tap("move-cancel", "preview")
	assert(cancelled == "preview")
	r.id, r.phase, r.marker = "move", "unknown", "/acme/recovery-marker"
	has(page(), "Simul could not verify the folder move")
	has(page(), from .. " → " .. to .. " · " .. r.marker)
	r.phase = "finished"
	r.failed = {{ id = "run-stop:serve", kind = "recovery", file = "Stop Dev server yourself", why = "Simul cannot verify that the run stopped" }}
	has(page(), "Stop Dev server yourself")
	assert(not string.find(Fake.text(page()), "could not restore Stop", 1, true), "U7: the run that did not stop gives the next step")
	r.phase, r.failed = "unknown", nil
	local undos = 0
	local function on_move() undos += 1 end
	Move.poll(roster, on_move)
	r.phase, r.disk = "resuming", { outcome = "success" }
	Move.poll(roster, on_move)
	assert(undos == 0 and Move.page_path(roster.ui.page, from) == from, "U12: disk commit is not the finish transition")
	r.phase, state.active = "finished", nil
	r.failed = {{ id = "link", why = "It changed" }, { id = "wt", why = "The worktree changed" }}
	r.check = Search.merge(r, { found = {}, manual = r.plan.manual, searched = { complete = false,
		unreadable = {"/test/.viminfo", "/test/.kube/config", "/test/bin/start", "/test/.config/private"}, timed_out = {"/tmp"},
		incomplete = {"/tmp", "/test/.viminfo", "/test/.kube/config", "/test/bin/start", "/test/.config/private"},
		coverage = {{ root = "/tmp", complete = false }, { root = "/work", complete = true }} } })
	Move.poll(roster, on_move)
	assert(undos == 1 and Move.page_path(roster.ui.page, from) == to)
	Move.poll(roster, on_move)
	assert(undos == 1, "U12: Undo clears once")
	local after = page()
	has(after, "Simul did not change /tmp/link")
	has(after, "git worktree repair did not change /work/ledger-test")
	has(after, "Simul did not finish searching /tmp")
	assert(not string.find(Fake.text(after), "Simul could not read", 1, true), "unreadable files are not checks")
	assert(not string.find(Fake.text(after), "~/.config/private", 1, true))
	tap("info", "move-searched-move")
	local after_tip = Fake.by_key(Fake.by_key(page(), "info-move-searched-move"), "pop")
	for _, path in {"~/.viminfo", "~/.kube/config", "~/bin/start", "~/.config/private", "/tmp"} do has(after_tip, path) end
	has(after, "Make the Python environment .venv again")
	has(after, "1 file still names " .. from)
	has(after, "Its folder is in the projects folder of acme")
	has(after, to)
	-- Keep the info control even when unreadable files are the only search gap.
	local saved_check, saved_failed = r.check, r.failed
	r.check, r.failed = { searched = {
		complete = false, unreadable = {"/test/.viminfo"}, incomplete = {"/test/.viminfo"},
		skipped = {"Python virtual environments", "node_modules"},
	} }, nil
	tap("info", "move-searched-move")
	local quiet = page()
	assert(not string.find(Fake.text(quiet), "Simul could not read", 1, true))
	has_button(Fake.by_key(quiet, "info-move-searched-move"), "i", "info=move-searched-move")
	tap("info", "move-searched-move")
	local quiet_tip = Fake.by_key(Fake.by_key(page(), "info-move-searched-move"), "pop")
	has(quiet_tip, "~/.viminfo")
	has(quiet_tip, "Skipped: Python virtual environments, node_modules")
	r.check, r.failed = saved_check, saved_failed
	local retried, marked
	Move.run.retry = function(id, change) retried = id .. ":" .. change end
	Move.run.mark_done = function(id, change) marked = id .. ":" .. change end
	tap("page-mv-fix", "move:failed:link:1")
	tap("page-mv-fix", "move:manual:venv:2")
	assert(retried == "move:link" and marked == "move:venv")
	tap("page-mv-fix", "move:failed:wt:2")
	assert(string.find(roster.ui.sheet.form.prompt.text, "git worktree repair did not change /work/ledger-test", 1, true))
	roster.ui.sheet = nil
	roster.ui.page = { name = "ledger-app", passing = true }
	has(page(), "Its folder is outside the projects folder of acme")
	assert(Move.page_path(roster.ui.page, from) == from, "U5: a new page at the former path must stay there")
	state.records = {}
	tap("page-mv-agent", to)
	assert(roster.ui.sheet and roster.ui.sheet.kind == "new", "the agent fix must open the form")
	assert(roster.ui.sheet.form.cwd == "/acme")
	assert(string.find(roster.ui.sheet.form.prompt.text, "Show me the list and wait for my go-ahead.", 1, true))
	roster.ui.sheet = nil
	list = {}
	local ls = table.clone(sample.list)
	ls.places = table.clone(ls.places or {})
	table.insert(ls.places, { name = "ledger-app", cwd = alternate })
	R.adopt(roster, ls, os.time())
	tap("page-move-at", #"ledger-app" .. ":ledger-app" .. alternate)
	assert(Move.target(roster.ui.page) == alternate, "U9: the bulb selects its folder, not the project's primary folder")
	has(page(), alternate .. " · placed by hand")
	tap("page-mv-open", to)
	assert(state.sheet == nil, "U9: an act naming a different folder must not open a sheet")
	tap("page-mv-open", "/acme/ledger-mirror")
	assert(state.sheet and state.sheet.from == alternate)

	-- The board and the page agree on the repository, not the live cwd.
	do
		local saved_view, saved_offer, saved_open, saved_publish = Editor.view, Move.run.offer, Move.run.open, Move.run.publish_projects
		local raw = string.format('{"version":2,"spheres":[{"name":"acme","projects_folder":"/acme"}],"placements":{%q:"acme"}}', from)
		local reg = Spheres.read(raw, "/test")
		Editor.view = function() return { reg = reg, text = raw, exists = true, writable = true } end
		Move.run.offer = live_offer
		Move.run.publish_projects = function() end
		H.values.spheres_tour_seen_v1 = 1
		H.files[from .. "/.git"] = ""
		local worktree = "/work/ledger-linked"
		H.files[worktree .. "/.git"] = "gitdir: " .. from .. "/.git/worktrees/ledger-linked\n"
		H.files[from .. "/.git/worktrees/ledger-linked/commondir"] = "../..\n"
		local outside_git = from .. "/notes"
		local nested_git = from .. "/vendor"
		H.files[nested_git .. "/.git"] = ""
		for _, anchor in { from .. "/docs", worktree .. "/docs", nested_git .. "/test", outside_git } do
			if anchor == outside_git then H.files[from .. "/.git"] = nil end
			local nested = R.init(H.cx, nil)
			local scene = table.clone(sample.list)
			local agent = table.clone(scene.agents[1])
			agent.project, agent.cwd, agent.home, agent.state, agent.title = "ledger-app", anchor, nil, "idle", "Write docs"
			scene.agents, scene.places = { agent }, {}
			R.adopt(nested, scene, os.time())
			local at = function(act, value) R.perform(nested, act, value, nil, nil) end
			local nested_page = function() return settled(function() return Page.render(R.ctx(nested)) end) end
			H.values.folder_move_inventory_v1 = { main = { at = H.clock, agents = { agent } } }
			local planned
			Move.run.open = function(offer) planned = offer end
			assert(Page.project(R.ctx(nested), "ledger-app").cwd == anchor)
			at("page-open", "ledger-app")
			if anchor == nested_git .. "/test" then
				assert(not string.find(Fake.text(nested_page()), "Its folder is outside", 1, true), "a separate nested repository cannot move its ancestor")
				at("sph:open", nil)
				assert(not Fake.by_key(R.render(nested, R.ctx(nested)), "folder-move"))
				continue
			end
			has(nested_page(), "Its folder is outside the projects folder of acme")
			has_button(nested_page(), "f1", "page-mv-open=" .. to)
			if anchor == from .. "/docs" then has(nested_page(), "Its agent stops and resumes there: Write docs") end
			at("page-mv-open", to)
			assert(planned and planned.from == from and table.find(planned.projects, from), "the plan uses the root")
			at("sph:open", nil)
			local board = R.render(nested, R.ctx(nested))
			local bulb = Fake.by_key(board, "folder-move")
			assert(bulb and Fake.act(bulb) == "page-move-at=" .. #"ledger-app" .. ":ledger-app" .. from)
			at("page-move-at", #"ledger-app" .. ":ledger-app" .. from)
			assert(Move.target(nested.ui.page) == from, "Checks accepts the bulb's root even if no agent runs there")
			has_button(nested_page(), "f1", "page-mv-open=" .. to)
		end
		Editor.view, Move.run.offer, Move.run.open, Move.run.publish_projects = saved_view, saved_offer, saved_open, saved_publish
		H.values.folder_move_inventory_v1 = nil
	end

	-- Tern can report a cwd through /private/tmp while the sphere file
	-- expands its projects folder through /tmp, or the other way around.
	do
		local saved_view = Editor.view
		local home = "/tmp/simul-folder-alias"
		local physical = "/private" .. home
		local root = physical .. "/@alpha/kiln"
		H.files[root .. "/.git"] = ""
		local aliased = R.init(H.cx, nil)
		local scene = table.clone(sample.list)
		local agent = table.clone(scene.agents[1])
		agent.project, agent.cwd, agent.home = "kiln-alias", root .. "/docs", nil
		scene.agents, scene.places = { agent }, {}
		R.adopt(aliased, scene, os.time())
		for _, spelling in { home, physical } do
			local reg = Spheres.read([[
				{"version":2,"spheres":[{"name":"alpha","projects_folder":"~/@alpha"}],
				"placements":{"~/@alpha/kiln":"alpha"}}
			]], spelling)
			Editor.view = function() return { reg = reg } end
			aliased.ui.page = { name = "kiln-alias" }
			local check = settled(function() return Page.render(R.ctx(aliased)) end)
			has(check, "Show 1 passing")
			assert(not string.find(Fake.text(check), "Move folder to", 1, true), "an alias must not offer a move inside its own projects folder")
			R.perform(aliased, "page-pass", nil, nil, nil)
			has(Page.render(R.ctx(aliased)), "Its folder is in the projects folder of alpha")
		end
		-- A normal link in the projects folder is not one of the system aliases.
		local link = "/test/kiln-link"
		real[link] = physical .. "/@alpha"
		delayed[link] = true
		local linked_reg = {
			home = "/test", spheres = {{ name = "alpha", projects_folder = link }}, placements = { [root] = "alpha" },
		}
		Editor.view = function() return { reg = linked_reg } end
		aliased.ui.page = { name = "kiln-alias" }
		local function render() return Page.render(R.ctx(aliased)) end
		local function neither(check)
			local words = Fake.text(check)
			assert(not string.find(words, "Show 1 passing", 1, true))
			assert(not string.find(words, "Its folder is outside", 1, true))
		end
		neither(settled(render))
		assert(not Move.eligible(linked_reg, root), "an unresolved home cannot produce a bulb")
		assert(type(delayed[link]) == "function", "the view asks the path cache to resolve the link")
		Move.poll(aliased, function() end)
		delayed[link]()
		assert(Move.poll(aliased, function() end), "the resolver schedules a redraw")
		has(render(), "Show 1 passing")
		R.perform(aliased, "page-pass", nil, nil, nil)
		has(render(), "Its folder is in the projects folder of alpha")
		assert(not Move.eligible(linked_reg, root), "the same physical home cannot produce a bulb")

		local pin, target = "/test/my-kiln", "/acme/kiln"
		real[pin], delayed[pin] = root, true
		Editor.view = function() return { reg = {
			home = "/test", spheres = {{ name = "alpha", projects_folder = "/acme" }}, placements = { [pin] = "alpha" },
		} } end
		aliased.ui.page = { name = "kiln-alias" }
		neither(settled(render))
		assert(type(delayed[pin]) == "function", "the view resolves the placement key even though its spelling differs")
		delayed[pin]()
		has(render(), "Its folder is outside the projects folder of alpha")
		has_button(render(), "f1", "page-mv-open=" .. target)
		local saved_open, planned = Move.run.open, nil
		Move.run.open = function(offer) planned = offer end
		R.perform(aliased, "page-mv-open", target, nil, nil)
		assert(planned and planned.from == home .. "/@alpha/kiln" and planned.to == target,
			"the plan moves the physical checkout using its basename, never the link")
		Move.run.open = saved_open

		-- A project card can also report the link. Its bulb opens Checks
		-- for the physical folder and its ordinary page follows the move.
		H.files[pin .. "/.git"] = ""
		local linked_scene = table.clone(scene)
		linked_scene.agents = { table.clone(agent) }
		linked_scene.agents[1].cwd = pin .. "/docs"
		R.adopt(aliased, linked_scene, os.time())
		R.perform(aliased, "page-move-at", #"kiln-alias" .. ":kiln-alias" .. planned.from, nil, nil)
		assert(Move.target(aliased.ui.page) == planned.from, "the bulb accepts an alias of the known project root")
		aliased.ui.page = { name = "kiln-alias" }
		has_button(render(), "f1", "page-mv-open=" .. target)
		local found = { id = "alias-move", project = "kiln-alias", from = planned.from, to = target,
			phase = "waiting", generation = "alias-wait", agents = {{ state = "working", title = "On it" }} }
		state.records, list = { found }, found.agents
		has(render(), "Its folder moves to " .. target .. " when its agent finishes")
		found.phase, found.disk = "finished", { outcome = "success" }
		Move.poll(aliased, function() end)
		assert(Move.page_path(aliased.ui.page, pin .. "/docs") == target .. "/docs",
			"the page follows the move even when the recorded source uses the physical path")
		state.records, list = {}, {}
		Editor.view = saved_view
	end

	-- The public view reads the plan from kv, where Tern protects decoded
	-- JSON tables, including every array and record nested in the plan.
	do
		local function decoded(v)
			if type(v) ~= "table" then return v end
			local row = {}
			for key, cell in v do row[key] = decoded(cell) end
			return setmetatable(row, { __metatable = "Tern JSON" })
		end
		local fake_state = Move.run.state
		H.values[Move.run.KEY] = { sheet = {
			phase = "planned", owner = Move.owner(roster), generation = "cli", digest = "disk-consent",
			from = from, to = to,
			agents = decoded({ { pane = 33, title = "Write docs", state = "idle" } }),
			plan = decoded({
				version = 1, id = "disk-plan", from = from, to = to, refuse = H.tern.json.null, sync = {},
				changes = {
					{ id = "omp", kind = "omp_mv" },
					{ id = "wt", kind = "worktree", path = "/work/ledger-linked" },
					{ id = "sphere", kind = "spheres_file", file = "/test/.config/simul/spheres.json" },
				},
				manual = {}, found = {}, searched = { complete = true, roots = { from },
					skipped = {"Python virtual environments", ".gradle"} },
			}),
		} }
		Move.run.state = live_state
		local preview = sheet()
		has(preview, "omp sessions and history")
		has(preview, "git worktree repair")
		has(preview, "Write docs")
		has_button(preview, "go", "move-confirm=cli:disk-consent")
		has(preview, "No other file in the folders Simul searched names " .. from)
		assert(not string.find(Fake.text(preview), "Python virtual environments", 1, true))
		tap("info", "move-searched")
		local skip_tip = Fake.by_key(Fake.by_key(sheet(), "info-move-searched"), "pop")
		has(skip_tip, "Skipped: Python virtual environments, .gradle")
		tap("info", "move-searched")
		Move.run.state = fake_state
		H.values[Move.run.KEY] = nil
	end

	-- A recheck can retain a newer hit that did not come from the original plan.
	local check = Search.merge({ from = from, to = to, check = {
		found = {{ file = "/tmp/newer", lines = 1 }, { file = "/work/clear", lines = 1 }},
	} }, { found = {}, searched = { complete = false,
		coverage = {{ root = "/tmp", complete = false }, { root = "/work", complete = true }} } })
	assert(#check.found == 1 and check.found[1].file == "/tmp/newer", "U10: carry hits in the incomplete root only")

	-- The two roster calls share a spool but cannot grant their own notes.
	local fs, json = H.tern.fs, H.tern.json
	local write, mkdir, exists, list_files, decode, encode = fs.write, fs.mkdir, fs.exists, fs.list, json.decode, json.encode
	local dirs, encoded = {}, {}
	local root = H.tern.plugin.data .. "/move-notes-v1"
	local function in_spool(path) return string.sub(path, 1, #root) == root end
	fs.mkdir = function(path) if in_spool(path) then dirs[path] = true else mkdir(path) end end
	fs.exists = function(path) return dirs[path] == true or exists(path) end
	fs.list = function(path)
		local ids = list_files(path)
		table.sort(ids)
		return ids
	end
	fs.write = function(path, text) if in_spool(path) then H.files[path] = text else write(path, text) end end
	json.encode = function(row)
		local raw = encode(row)
		if type(row) == "table" and row.session and row.move then encoded[raw] = table.clone(row) end
		return raw
	end
	json.decode = function(raw) return encoded[raw] or decode(raw) end
	H.values.folder_move_notes_v1 = { session = { id = "move", from = from, to = to } }
	local note = "Note: this project's folder moved from " .. from .. " to " .. to .. "."
	local function action(text, answer)
		local draft = { pane = 7, state = "idle", buf = { text = text, cursor = #text } }
		local record, session = Reply.action(roster.ui, draft, roster.pane, os.time(), nil, answer, nil, nil, "session")
		return record, session, draft
	end
	for _, cmd in { "/btw aside", " ?aside", "!pwd", "$ 1+1", "/model", " . ", "c" } do
		local record, eligible = action(cmd)
		assert(record.payload.text == cmd and eligible == nil, "U4: do not reserve on " .. cmd)
	end
	local _, answer_session = action("yes", { question = "continue?", step = "question" })
	assert(answer_session == nil, "U4: answers do not reserve")
	roster.ui.counter = 20
	local first, eligible, draft = action("Continue")
	local other, other_eligible = action("Elsewhere")
	local a, b, dispatches = {}, {}, 0
	local function dispatch() dispatches += 1 end
	assert(Reply.hold_move(a, first, eligible, dispatch))
	assert(Reply.hold_move(b, other, other_eligible, dispatch))
	assert(not Reply.poll_moves(a) and not Reply.poll_moves(b) and dispatches == 0, "U2: wait for the host")
	Notes.identify("PPID=17\n17 /Applications/Tern.app/Contents/MacOS/tern\n")
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, first.id) == nil, "U2: the app host cannot grant a note")
	local daemon = "PPID=18\n18 /Applications/Tern.app/Contents/MacOS/tern daemon\n"
	Notes.identify(daemon)
	Notes.tick(H.tern)
	H.files[root .. "/decisions/" .. first.id] = ""
	assert(not Reply.poll_moves(a), "U2: a partial decision cannot dispatch")
	Notes.tick(H.tern)
	assert(Reply.poll_moves(a) and not Reply.poll_moves(b) and dispatches == 1)
	assert(first.payload.text == note .. "\n\nContinue" and draft.sent_text == "Continue")
	Reply.move_ack(first.id, "unconfirmed")
	Notes.tick(H.tern)
	assert(Reply.move_wire(first.id, "Continue") == note .. "\n\nContinue")
	-- Reload detects the missing send record and gives its draft back.
	local restored = R.init(H.cx, nil)
	restored.ui.drafts[tostring(draft.pane)] = draft
	R.adopt_outbox(restored)
	Notes.tick(H.tern)
	assert(draft.state == "failed", "U3: the draft comes back")
	assert(Reply.poll_moves(b), "U3: definite loss releases the reservation")
	assert(other.payload.text == note .. "\n\nElsewhere")
	Reply.move_ack(other.id, "sent")
	Notes.tick(H.tern)
	local last, last_session = action("Done")
	assert(not Reply.hold_move(b, last, last_session, dispatch) and last.payload.text == "Done",
		"U2: delivery consumes the note; later prompts do not wait")
	H.values.folder_move_notes_v1.session.id = "next-move"
	local late, late_session = action("Do not wait")
	assert(Reply.hold_move(a, late, late_session, dispatch))
	H.clock += 1001
	assert(Reply.poll_moves(a) and late.payload.text == "Do not wait", "U2: a late grant cannot hold back work")
	Reply.move_ack(late.id, "sent")
	Notes.tick(H.tern)
	local next_note, next_session = action("Next prompt")
	assert(Reply.hold_move(a, next_note, next_session, dispatch))
	Notes.tick(H.tern)
	assert(Reply.poll_moves(a) and next_note.payload.text == note .. "\n\nNext prompt", "U2: a prompt without the note does not consume it")

	H.values.folder_move_notes_v1.session.id = "closed-roster"
	local closed, closed_session = action("No dispatch")
	assert(Notes.request(H.tern, closed.id, closed_session))
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, closed.id) == note)
	local spool_write = fs.write
	fs.write = function(path, text)
		if path == root .. "/included/" .. closed.id then Notes.tick(H.tern, os.time() + 6) end
		spool_write(path, text)
	end
	assert(not Notes.include(H.tern, closed.id, note) and Notes.decision(H.tern, closed.id) == nil,
		"expiry wins if the roster wakes after reading an abandoned grant")
	fs.write = spool_write
	local resumed, resumed_session = action("Can send again")
	assert(Reply.hold_move(a, resumed, resumed_session, dispatch))
	Notes.tick(H.tern)
	assert(Reply.poll_moves(a) and resumed.payload.text == note .. "\n\nCan send again")
	Reply.move_ack(resumed.id, "unconfirmed")
	Notes.tick(H.tern, os.time() + 6)
	assert(Reply.move_wire(resumed.id, "Can send again") == resumed.payload.text, "the wire stays available to recall")
	local unsure, unsure_session = action("Do not claim twice")
	assert(Notes.request(H.tern, unsure.id, unsure_session))
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, unsure.id) == nil, "uncertain delivery retains the slot past its expiry")

	-- A delayed field send still dispatches after focus or new input, but it
	-- does not close the editor, move focus, or fold the card.
	for _, change in { "other editor", "new input", "same editor" } do
		local phone = table.clone(H.cx)
		phone.cols, phone.rows = 45, 26
		local send_roster = R.init(phone, nil)
		local scene = table.clone(sample.list)
		scene.at = os.time()
		scene.agents = table.clone(scene.agents)
		local agent = table.clone(scene.agents[1])
		agent.state, agent.dialog, agent.cache, agent.omp_session = "idle", nil, nil, "session"
		scene.agents[1] = agent
		R.adopt(send_roster, scene, os.time())
		local send_ui = send_roster.ui
		send_ui.open, send_ui.editing = agent.pane, agent.pane
		local typed = Reply.draft(send_ui, agent, os.time())
		typed.buf.text, typed.buf.cursor = "Keep the keyboard", #"Keep the keyboard"
		H.values.folder_move_notes_v1.session.id = change
		R.send(send_roster, agent.pane, nil, nil)
		assert(#send_roster.outbox == 0 and typed.state == "sending", "the field send waits for its note")
		if change == "other editor" then
			send_ui.open, send_ui.editing = scene.agents[2].pane, scene.agents[2].pane
		elseif change == "new input" then
			H.block.key(send_roster, { name = "right" }, phone)
			assert(send_ui.editing == agent.pane, "the new input stays in the editor")
		end
		local pending_editor, pending_open, focus = send_ui.editing, send_ui.open, send_roster.frame.focus
		Notes.tick(H.tern)
		assert(Reply.poll_moves(send_roster) and #send_roster.outbox == 1)
		if change == "same editor" then assert(send_ui.editing == nil, "the original editor still closes")
		else
			assert(send_ui.editing == pending_editor and send_ui.open == pending_open and send_roster.frame.focus == focus,
				"a deferred send cannot change a newer editor or its keyboard focus: " .. change)
		end
	end
	H.tern.process.run = process
	print("ok move roster: offer, owned preview, wait, recovery, follow-up, folder identity, Undo and note reservations")
end
return Cases