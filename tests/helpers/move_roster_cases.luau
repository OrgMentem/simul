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
	local block_id = string.sub(require("../../lib/spheres_view_kind"), #"spheres." + 1)
	local decode = H.tern.json.decode
	local inventory
	H.tern.json.decode = function(text)
		if text == "project inventory" then return inventory end
		if text ~= "daemon plugin list" then return decode(text) end
		return { plugins = { { id = "spheres", status = "ready", host = true, blocks = { { id = block_id } } } } }
	end
	local real, delayed = {}, {}
	H.tern.process.run = function(argv, opts, cb)
		if argv[2] == "plugin" and argv[3] == "list" and argv[4] == "--json" then
			return cb({ status = 0, stdout = "daemon plugin list" })
		end
		if string.match(argv[2] or "", "/project%-inventory%.ts$") and inventory then
			return cb({ status = 0, stdout = "project inventory" })
		end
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
	-- A phone opens Projects before either a roster inventory or a desktop window exists.
	do
		local runner, cold = Move.run, R.init(H.cx, nil)
		local restore_fs = require("./move_request_fs")(H.tern)
		local id, change, other = "phone-project", "release:watcher", "release:other"
		local record = { id = id, controller = "Simul", revision = 4, phase = "resume-blocked", project = "ledger-app", from = from, to = to,
			disk = { outcome = "refused", resume = { state = "blocked", reasons = {{ id = change, why = "Still held" }, { id = other, why = "Second hold" }} } },
			failed = {{ id = change, kind = "disk", label = "Watcher", why = "Still held" }, { id = other, kind = "disk", label = "Other", why = "Second hold" }}, plan = { changes = {} }, shells = {} }
		runner.host_fence(record, nil, H.tern, "Spheres")
		assert(not runner.state(H.tern).active)
		runner.host_fence(record, nil, H.tern, "Simul")
		local function board() return require("../../lib/v_projects").render(R.ctx(cold)) end
		local repair = Fake.by_key(board(), "parked-move")
		assert(repair and Fake.text(repair):find("Still held", 1, true) and not H.values[runner.KEY])
		local value = id .. ":@4:failed:" .. change .. ":1"
		assert(Fake.act(Fake.by_key(repair, "f1")) == "move-parked-fix=" .. value)
		R.perform(cold, "move-parked-fix", "old:old:failed:" .. change .. ":1", nil, nil)
		assert(not Fake.text(board()):find("Finishes when a desktop window opens", 1, true))
		R.perform(cold, "move-parked-fix", value, nil, nil)
		local first = runner.state().active.queued
		assert(first and first[change] and not first[other], "Only the tapped release is queued")
		assert(Fake.text(board()):find("Finishes when a desktop window opens", 1, true))
		-- A heartbeat is not an acknowledgement. Neither it nor the second tap can replace the first token.
		Move.poll(cold, function() end)
		H.values.folder_move_inventory_v1 = { desktop = { at = H.clock + 360000, seen_s = os.time() } }
		assert(Move.poll(cold, function() end), "A new desktop heartbeat must update the open Projects board without another tap")
		assert(not Move.poll(cold, function() end), "The same pending receipt must not repaint the board")
		local next_value = id .. ":@4:failed:" .. other .. ":1"
		local second_row = Fake.by_key(board(), id .. ":failed:" .. other)
		assert(Fake.act(Fake.by_key(second_row, "f1")) == "move-parked-fix=" .. next_value)
		-- A phone can still be showing the old action when the host learns the generation.
		record.generation = "native-generation"
		runner.host_fence(record, nil, H.tern, "Simul")
		R.perform(cold, "move-parked-fix", next_value, nil, nil)
		local pending = runner.state().active.queued
		assert(pending[change] and pending[other] and Fake.text(board()):find("Queued", 1, true))
		H.values.folder_move_inventory_v1 = { desktop = { at = H.clock, seen_s = os.time() - 20 } }
		assert(Fake.text(board()):find("Finishes when a desktop window opens", 1, true))
		H.values.folder_move_inventory_v1 = nil
		local inbox = require("../../lib/move_requests")
		for _, token in pending do
			local request = inbox.get(H.tern, token)
			assert(request.id == id and request.revision == record.revision and not request.generation)
		end
		inbox.update(H.tern, inbox.get(H.tern, pending[change]), "rejected", "Provider changed")
		inbox.update(H.tern, inbox.get(H.tern, pending[other]), "rejected", "Still busy")
		local notice = Fake.by_key(board(), pending[change])
		assert(Fake.act(notice) == "move-dismiss=" .. pending[change] and Fake.text(board()):find("Provider changed", 1, true))
		R.perform(cold, "move-dismiss", pending[change], nil, nil)
		assert(not Fake.text(board()):find("Provider changed", 1, true) and Fake.text(board()):find("Still busy", 1, true))
		R.perform(cold, "move-dismiss", pending[other], nil, nil)
		runner.host_fence(nil, id, H.tern, "Simul")
		assert(not Fake.by_key(board(), "parked-move"))
		restore_fs()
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
			phase = "planned", move_id = "draft", generation = "preview", agents = list }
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
	-- One folder moves at a time: the button of another project is off and says why.
	state.active = { from = "/elsewhere/pilot", to = "/other/pilot", phase = "waiting" }
	has(page(), "Finish or stop the move of /elsewhere/pilot first")
	has_button(page(), "f1", nil)
	state.active = nil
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
	Move.run.confirm = function(id, generation, digest) confirmed = id .. ":" .. generation .. ":" .. digest end
	Move.act(R.ctx(roster), "move-confirm", "draft:preview:plan", "other-roster")
	assert(not confirmed, "U6: a different roster cannot confirm")
	local loading = sheet()
	assert(Fake.by_key(loading, "sheet").p.head == "Move ledger-app")
	has(loading, "Simul changes")
	has(loading, "omp history")
	has(loading, "You change after")
	has(Fake.by_key(loading, "link"), "Links and worktrees")
	has(Fake.by_key(loading, "search"), "Files that name")
	has_button(loading, "go", nil)
	assert(#Fake.by_class(loading, "ar-wait-spinner") == 2, "the initial checks wait, and no provider has reported")
	local r = state.sheet
	r.steps = { links = "done", providers = { names = { "rumen", "kata" }, state = "wait" }, search = "wait" }
	local partial = sheet()
	assert(#Fake.by_class(Fake.by_key(partial, "link"), "ar-wait-spinner") == 0)
	has(Fake.by_key(partial, "providers"), "rumen · kata")
	assert(#Fake.by_class(Fake.by_key(partial, "providers"), "ar-wait-spinner") == 1)
	assert(#Fake.by_class(Fake.by_key(partial, "search"), "ar-wait-spinner") == 1)
	r.steps.providers.state, r.steps.search = "done", "done"
	assert(#Fake.by_class(sheet(), "ar-wait-spinner") == 0)
	has_button(sheet(), "go", nil)
	r.digest = "plan"
	r.runs = {{ id = "serve", label = "Dev server", cwd = from .. "/api" }}
	r.manual = {{ kind = "run-stop", id = "run-stop:serve", run = "serve", file = from .. "/api", todo = "Stop Dev server yourself" }}
	local config, extra_config = "/test/.config/rumen/config.yaml", "/test/.config/rumen/other.yaml"
	local provider = { id = "rumen", label = "Rumen", path = "/test/bin/rumen-layer", sha256 = "fixture", holds = true, refuse = H.tern.json.null }
	local edit = { id = "provider:rumen:" .. config, kind = "provider", provider = "rumen", label = "Rumen",
		file = config, what = "2 project paths", edits = {
			{ key = "projects.ledger.path", from = from, to = to },
			{ key = "projects.api.path", from = from .. "/api", to = to .. "/api" },
		} }
	local release = { id = "release:rumen", kind = "disk", why = "The config lock was busy" }
	r.plan = { changes = {{ id = "link", kind = "link", path = "/tmp/link" },
		{ id = "wt", kind = "worktree", path = "/work/ledger-test" },
		{ id = "remote", kind = "remote", repo = "/work/mirror" },
		edit, { id = "provider:rumen:" .. extra_config, kind = "provider", provider = "rumen", label = "Rumen",
			file = extra_config, edits = {{ key = "projects.web.path", from = from .. "/web", to = to .. "/web" }} } },
		providers = { provider,
			{ id = "queues", label = "Queues", path = "/test/bin/queues-layer", sha256 = "queue-fixture", holds = true },
			{ id = "read-only", label = "Read only", path = "/test/bin/read-only-layer", sha256 = "read-fixture", holds = false } },
		manual = {
			{ id = "venv", kind = "venv", file = "/tmp/.venv", todo = "Make the Python environment .venv again", why = "Old folder" },
			{ id = "provider:manual", kind = "provider", provider = "rumen", label = "Rumen", file = "/test/.config/rumen/rollover.yaml",
				todo = "Update the verification root", why = "The scanner still names the old folder" },
			{ id = "provider:unavailable", kind = "provider_unavailable", provider = "kata", label = "Kata", file = "/test/bin/kata-layer",
				todo = "Kata did not answer", why = "Kata may still name the old folder" },
			{ id = "chezmoi:manual", kind = "chezmoi", label = "chezmoi", file = "/test/dotfiles/dot_config/rumen/config.yaml",
				todo = "Change the path in dot_config/rumen/config.yaml", why = "chezmoi apply would put the old path back" },
		},
		found = {{ file = "/tmp/config", lines = 2 }}, searched = {
			complete = false, unreadable = {"/test/.viminfo"}, timed_out = {"/test/.config", "/work/other-checkout"},
			incomplete = {"/test/.viminfo", "/test/.config", "/work/other-checkout", "/private/agents", extra_config},
			chezmoi_incomplete = { extra_config },
		},
		inside = { count = 51, lines = 100, files = {{ file = from .. "/notes/design.md", lines = 3 }} },
		sync = {{ service = "Syncthing", root = "/work", ["end"] = "out", devices = 1 },
			{ service = "Syncthing", root = "/acme", ["end"] = "into", devices = 2, size = 1.4e9 }},
	}
	table.insert(r.plan.changes, { id = "link:kit", kind = "link", path = "/tmp/kit-link",
		notice = "The link will use an absolute path instead of its old text" })
	local preview = sheet()
	has(Fake.by_key(Fake.by_key(preview, "sync-1"), "path"), "/work")
	has(preview, "1.4 GB goes to 2 other devices")
	has(Fake.by_key(preview, "agents"), "LEAD")
	has(preview, "cold")
	has(preview, "Simul changes")
	has(preview, "You change after")
	local link_notice = Fake.by_key(preview, "link-notice-" .. #r.plan.changes)
	has(link_notice, "/tmp/kit-link")
	has(link_notice, "The link will use an absolute path instead of its old text")
	local function sheet_row(frame, words)
		for _, node in Fake.by_class(frame, "ar-mv-item") do
			if string.find(Fake.text(node), words, 1, true) then return node end
		end
		error(words)
	end
	local ptext = Fake.text(preview)
	local link_at = assert(string.find(ptext, "1 link", 1, true))
	local worktree_at = assert(string.find(ptext, "1 worktree", 1, true))
	local remote_at = assert(string.find(ptext, "1 remote", 1, true))
	local provider_at = assert(string.find(ptext, "rumen/config.yaml", 1, true))
	assert(link_at < worktree_at and worktree_at < remote_at and remote_at < provider_at)
	has_button(Fake.by_key(preview, "link"), "toggle", "move-fold=draft:preview:link")
	assert(not string.find(ptext, "/tmp/link", 1, true), "a closed fold does not show its paths")
	tap("move-fold", "draft:preview:link")
	has(Fake.by_key(sheet(), "link"), "/tmp/link")
	has(sheet_row(preview, "rumen/config.yaml"), "Rumen holds its runs")
	has(preview, "rumen/other.yaml")
	has(preview, "Queues holds its runs")
	assert(not string.find(ptext, "Read only holds", 1, true))
	local manual = sheet_row(preview, "Update the verification root")
	has(Fake.by_key(manual, "path"), "~/.config/rumen/rollover.yaml")
	has(manual, "The scanner still names the old folder Rumen")
	has(sheet_row(preview, "Kata did not answer"), "Kata may still name the old folder")
	local source = sheet_row(preview, "~/dotfiles/dot_config/rumen/config.yaml")
	has(source, "chezmoi apply would put the old path back")
	has(Fake.by_key(Fake.by_key(preview, "chezmoi-probe"), "path"), "~/.config/rumen/other.yaml")
	has(Fake.by_key(Fake.by_key(preview, "incomplete"), "path"), "/private/agents")
	has(preview, "2 lines")
	has(preview, "Could not read:")
	-- A gap in the search comes first: the person reads it before the rows it may miss.
	assert(assert(string.find(ptext, "Not searched in time:", 1, true)) < assert(string.find(ptext, "Update the verification root", 1, true)))
	assert(not string.find(ptext, "/work/other-checkout", 1, true))
	local inside = Fake.by_key(preview, "inside")
	has(inside, "51 files inside ledger-app name the old path")
	has_button(inside, "toggle", "move-fold=draft:preview:inside")
	assert(not string.find(Fake.text(inside), "notes/design.md", 1, true))
	tap("move-fold", "draft:preview:inside")
	inside = Fake.by_key(sheet(), "inside")
	has(inside, from .. "/notes/design.md")
	has(inside, "50 more not listed")
	tap("move-fold", "draft:preview:inside")
	assert(not string.find(Fake.text(Fake.by_key(sheet(), "inside")), "notes/design.md", 1, true))
	local searched_longer
	Move.run.search_longer = function(id, generation) searched_longer = id .. ":" .. generation end
	has_button(preview, "longer", "move-search-longer=draft:preview")
	Move.act(R.ctx(roster), "move-search-longer", "draft:preview", "other-roster")
	tap("move-search-longer", "draft:old-generation")
	assert(searched_longer == nil, "only the owner of the current sheet can search longer")
	tap("move-search-longer", "draft:preview")
	assert(searched_longer == "draft:preview")
	r.search_ms, r.longer = 15000, true
	has_button(sheet(), "longer", nil)
	r.longer = nil
	assert(not Fake.by_key(sheet(), "longer"), "only one longer search is available")
	r.search_ms = nil
	local resolved_adoption
	Move.run.resolve_adoption = function(id, generation, adoption_id, choice)
		resolved_adoption = id .. ":" .. generation .. ":" .. adoption_id .. ":" .. choice
	end
	r.plan.refuse, r.plan.adoption = "kit_adoption", { id = "test-adoption", phase = "done" }
	local adoption = sheet()
	has_button(adoption, "kit-done", "move-kit-done=draft:preview:test-adoption")
	has_button(adoption, "kit-undo", "move-kit-undo=draft:preview:test-adoption")
	has_button(adoption, "go", nil)
	Move.act(R.ctx(roster), "move-kit-done", "draft:preview:test-adoption", "other-roster")
	tap("move-kit-undo", "draft:old-generation:test-adoption")
	tap("move-kit-done", "other-move:preview:test-adoption")
	assert(resolved_adoption == nil)
	tap("move-kit-undo", "draft:preview:test-adoption")
	assert(resolved_adoption == "draft:preview:test-adoption:undo")
	r.plan.refuse, r.plan.adoption = nil, nil
	has_button(Fake.by_key(preview, "info-move-searched"), "i", "info=move-searched")
	tap("info", "move-searched")
	local tip = Fake.by_key(Fake.by_key(sheet(), "info-move-searched"), "pop")
	for _, path in {"~/.viminfo", "~/.config", "/work/other-checkout", "/private/agents"} do has(tip, path) end
	tap("info", "move-searched")
	has(preview, "Stop Dev server yourself")
	has(preview, "Start it again in " .. to .. "/api")
	assert(not string.find(Fake.text(preview), "Simul stops it", 1, true))
	has_button(preview, "go", nil)
	has_button(Fake.by_key(preview, "stop-run-1"), "stop", "move-stop-run=draft:preview:serve")
	local stopped
	Move.run.stop_run = function(id, generation, run) stopped = id .. ":" .. generation .. ":" .. run end
	Move.act(R.ctx(roster), "move-stop-run", "draft:preview:serve", "other-roster")
	tap("move-stop-run", "draft:old-generation:serve")
	tap("move-stop-run", "draft:preview:other")
	assert(stopped == nil)
	tap("move-stop-run", "draft:preview:serve")
	assert(stopped == "draft:preview:serve")
	r.manual, r.runs = nil, nil
	has_button(sheet(), "go", "move-confirm=draft:preview:plan")
	tap("move-confirm", "other-move:preview:plan")
	assert(confirmed == nil)
	tap("move-confirm", "draft:preview:plan")
	assert(confirmed == "draft:preview:plan")
	r.plan.refuse, provider.refuse, r.message = "provider", "a run works in this folder", "provider"
	local held = sheet()
	has(held, "Rumen holds the move: a run works in this folder")
	assert(not string.find(Fake.text(held), " provider ", 1, true), "the internal refusal code must not be shown")
	has_button(held, "go", nil)
	r.plan.refuse, provider.refuse, r.message = nil, H.tern.json.null, nil
	do
		local ordinary, receipt = "/test/other.json", "/test/.local/state/simul/kit-consent.json"
		local function collision(file, label)
			return { id = "provider_collision:" .. file, kind = "provider_collision", file = file,
				provider = string.lower(label), label = label, todo = "Change the path in " .. file,
				why = "Simul and " .. label .. " plan to change the same file" }
		end
		local original = r.plan.manual
		r.plan.manual = { collision(ordinary, "Queues") }
		local allowed = sheet()
		has(allowed, "Change the path in " .. ordinary)
		has_button(allowed, "go", "move-confirm=draft:preview:plan")
		table.insert(r.plan.manual, collision(receipt, "Rumen"))
		r.plan.refuse, r.plan.refuse_at, r.message = "provider", receipt, "provider"
		local blocked = sheet()
		local problems = Fake.by_key(blocked, "problems")
		has(problems, "Rumen")
		has(problems, "~/.local/state/simul/kit-consent.json")
		assert(not Fake.text(problems):find("Queues", 1, true))
		has(blocked, "Change the path in " .. ordinary)
		has_button(blocked, "go", nil)
		r.plan.manual, r.plan.refuse, r.plan.refuse_at, r.message = original, nil, nil, nil
	end
	r.plan.refuse, r.plan.refuse_at, r.plan.changes_complete = "changes_incomplete", "/test/.config", false
	local refused = sheet()
	has(refused, "Simul could not check every link and worktree in ~/.config, so it cannot move the folder")
	has_button(refused, "go", nil)
	r.plan.refuse, r.plan.refuse_at, r.plan.changes_complete = nil, nil, true
	for code, words in { no_parent = "There is no folder at ", cross_fs = " is on another disk", not_dir = " is not a folder now",
		symlink = "A link stands at ", same = "The folder is already at ", inside = " is inside the folder that would move", stale_destination = "The spheres file changed after the check" } do
		r.plan.refuse = code
		local told = sheet()
		has(told, words)
		assert(not string.find(Fake.text(told), ": " .. code, 1, true), "the internal refusal code must not be shown")
		-- A move refused after its review gives the code as the message, or as the error with no plan refusal.
		r.message = code
		local _, twice = string.gsub(Fake.text(sheet()), words, "")
		assert(twice == 1 and (code == "inside" or code == "same" or not string.find(Fake.text(sheet()), code .. " ", 1, true)), "a refused move says its cause once, in words: " .. code)
		r.plan.refuse, r.message, r.error = nil, nil, code
		has(sheet(), words)
		r.error = nil
	end
	list[1].state = "working"
	has(page(), "Move folder when it finishes")
	has_button(sheet(), "go", "move-wait=draft:preview:plan")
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
	has_button(page(), "f1", "move-cancel=draft:preview")
	local cancelled
	Move.run.cancel = function(generation) cancelled = generation end
	tap("move-cancel", "draft:preview")
	assert(cancelled == "preview")
	r.id, r.phase, r.marker = "move", "unknown", "/acme/recovery-marker"
	has(page(), "Simul could not verify the folder move")
	has(page(), from .. " → " .. to .. " · " .. r.marker)
	local opened_recovery, confirmed_recovery
	Move.run.open_recovery = function(id, generation, owner) opened_recovery = id .. ":" .. generation .. ":" .. owner end
	Move.run.confirm_recovery = function(id, generation, digest) confirmed_recovery = id .. ":" .. generation .. ":" .. digest end
	for _, evidence in { "mixed", "missing", "keep-old" } do
		local mixed, keep = evidence ~= "missing", evidence == "keep-old"
		local reason = if keep then "The original folder is still at the old path"
			elseif mixed then "The session folders differ from the pre-move list" else "No pre-move session list"
		local recovery = { state = evidence, reason = reason, snapshot = mixed, readable = true, matched = if mixed then 1 else 0,
			expected = if mixed then 2 else 0, confirmation = "proof", choice = if keep then "keep-old" else "finish-move",
			old = { path = "/sessions/old", folders = if mixed then {
				{ path = "/sessions/old", before = 2, old = 1, new = 0, unchecked = 0, readable = true },
			} else {} },
			new = { path = "/sessions/new", folders = if mixed then {
				{ path = "/sessions/new", before = 0, old = 0, new = 1, unchecked = 0, readable = true },
			} else {} } }
		r.disk = { outcome = "unknown", recovery = recovery }
		has_button(Fake.by_key(page(), "mv-move:unknown"), "f1", "page-mv-fix=move:preview:unknown:1")
		tap("page-mv-fix", "move:preview:unknown:1")
		assert(opened_recovery == "move:preview:" .. r.owner)
		state.sheet = { id = r.id, owner = r.owner, generation = evidence, from = from, to = to, recovery = recovery }
		local recover = sheet()
		has(recover, reason)
		has(recover, "Old session folders")
		has(recover, "New session folders")
		has(recover, "/sessions/old")
		has(recover, "/sessions/new")
		has(recover, if mixed then "2 before · 1 now · 1 with the old path" else "No session folder found")
		has_button(recover, "go", "move-confirm=move:" .. evidence .. ":proof")
		has(Fake.by_key(recover, "go"), if keep then "Keep old folder" else "Confirm recovery")
		if keep then has(recover, "Resume stopped agents at the old path without moving session files.") end
		confirmed_recovery = nil
		Move.act(R.ctx(roster), "move-confirm", "move:" .. evidence .. ":proof", "other-roster")
		tap("move-confirm", "move:" .. evidence .. ":stale")
		assert(confirmed_recovery == nil)
		tap("move-confirm", "move:" .. evidence .. ":proof")
		assert(confirmed_recovery == "move:" .. evidence .. ":proof")
		state.sheet = nil
	end
	local path = from .. "/.agents/skills"
	r.phase, r.disk = "rollback-blocked", { outcome = "refused", rollback = { path = path, why = "The link changed", target = "../Kit/skills" } }
	local block = Fake.by_key(page(), "mv-move:rollback")
	has(block, path)
	has_button(block, "f1", "page-mv-fix=move:preview:rollback:1")
	opened_recovery = nil
	tap("page-mv-fix", "move:preview:rollback:1")
	assert(opened_recovery == "move:preview:" .. r.owner)
	state.sheet = { id = r.id, owner = r.owner, generation = "link-check", from = from, to = to, rollback = r.disk.rollback }
	local blocked_sheet, retried = sheet(), nil
	has(blocked_sheet, path)
	has(blocked_sheet, "The link changed")
	has(blocked_sheet, "Original target")
	has(blocked_sheet, "../Kit/skills")
	has_button(blocked_sheet, "go", "move-confirm=move:link-check")
	has(Fake.by_key(blocked_sheet, "go"), "Retry")
	Move.run.retry_rollback = function(id, generation) retried = generation .. ":" .. id end
	Move.act(R.ctx(roster), "move-confirm", "move:link-check", "other-roster")
	tap("move-confirm", "another-id:link-check")
	tap("move-confirm", "move:old-sheet")
	assert(retried == nil)
	tap("move-confirm", "move:link-check")
	assert(retried == "link-check:move")
	r.phase, state.sheet = "unknown", nil
	r.disk = nil
	r.failed = { release }
	local prior = { id = "prior", phase = "finished", from = "/old/ledger-app", to = from, disk = { outcome = "success" },
		failed = {{ id = "release:rumen", kind = "disk", label = "Rumen", why = "Older release timed out" }} }
	local other = { id = "unrelated", phase = "finished", from = "/old/other", to = "/work/other", disk = { outcome = "success" },
		failed = {{ id = "release:rumen", kind = "disk", label = "Rumen", why = "Unrelated release timed out" }} }
	state.records = { r, prior, other }
	local release_retried
	Move.run.retry = function(id, generation, change) release_retried = id .. ":" .. generation .. ":" .. change end
	local release_text = "Simul could not confirm that Rumen released its hold"
	local release_act = "page-mv-fix=move:preview:failed:release:rumen:1"
	r.phase, r.disk = "resume-blocked", { outcome = "refused", resume = { state = "blocked", reasons = { release } } }
	local held = Fake.by_key(page(), "mv-move:failed:release:rumen")
	has(held, release_text)
	has_button(held, "f1", release_act)
	assert(not Fake.by_key(page(), "mv-move:rollback"))
	tap("page-mv-fix", "move:preview:failed:release:rumen:1")
	assert(release_retried == "move:preview:release:rumen")
	r.phase, r.disk, release_retried = "unknown", nil, nil
	local unknown_release = Fake.by_key(page(), "mv-move:failed:release:rumen")
	has(unknown_release, release_text)
	has(unknown_release, release.why)
	has_button(unknown_release, "f1", release_act)
	local command = "rumen config relocate --from '" .. from .. "' --to '" .. to .. "' --release move"
	local reason, old_copy, copied = release.why, H.cx.copy, nil
	release.undo, release.why = command, "Rumen changed since the preview\n" .. command
	H.cx.copy = function(_, text) copied = text end
	local with_command = Fake.by_key(page(), "mv-move:failed:release:rumen")
	has(with_command, "Rumen changed since the preview " .. command)
	local command_text = Fake.text(with_command)
	local _, ending = string.find(command_text, command, 1, true)
	assert(ending and not string.find(command_text, command, ending + 1, true), "show the manual command only once")
	has_button(with_command, "f2", "page-mv-fix=move:preview:failed:release:rumen:2")
	assert(copied == nil, "showing a manual command does not copy or run it")
	tap("page-mv-fix", "move:preview:failed:release:rumen:2")
	assert(copied == command, "Copy must put only the provider's exact command on the clipboard")
	H.cx.copy, release.why = old_copy, reason
	assert(release_retried == nil, "rendering an unknown result never retries a release")
	tap("page-mv-fix", "move:preview:failed:release:rumen:1")
	assert(release_retried == "move:preview:release:rumen", "an unknown outcome still offers an explicit release")
	local older_release = Fake.by_key(page(), "mv-prior:failed:release:rumen")
	has(older_release, "Older release timed out")
	has_button(older_release, "f1", "page-mv-fix=prior:prior:failed:release:rumen:1")
	assert(not Fake.by_key(older_release, "f2"), "a release without manual instructions only offers Retry")
	tap("page-mv-fix", "prior:prior:failed:release:rumen:1")
	assert(release_retried == "prior:prior:release:rumen", "Retry must target the older record even during an unknown result")
	r.phase = "finished"
	r.failed = {{ id = "run-stop:serve", kind = "recovery", file = "Stop Dev server yourself", why = "Simul cannot verify that the run stopped" }}
	has(page(), "Stop Dev server yourself")
	assert(not string.find(Fake.text(page()), "could not restore Stop", 1, true), "U7: the run that did not stop gives the next step")
	r.disk = { outcome = "refused", prepare_refusal = { provider = "rumen", label = "Rumen", why = "run ledger-1 started after the preview" } }
	table.insert(r.failed, release)
	local declined = page()
	has(declined, "The folder did not move")
	has(declined, "Rumen holds the move: run ledger-1 started after the preview")
	local refused_release = Fake.by_key(declined, "mv-move:failed:release:rumen")
	has(refused_release, release_text)
	has(refused_release, release.why)
	has_button(refused_release, "f1", release_act)
	tap("page-mv-fix", "move:preview:failed:release:rumen:1")
	assert(release_retried == "move:preview:release:rumen")
	r.disk = nil
	r.phase, r.failed = "unknown", nil
	local undos = 0
	local function on_move() undos += 1 end
	Move.poll(roster, on_move)
	r.phase, r.disk = "resuming", { outcome = "success" }
	Move.poll(roster, on_move)
	assert(undos == 0 and Move.page_path(roster.ui.page, from) == from, "U12: disk commit is not the finish transition")
	r.phase, state.active = "finished", nil
	r.failed = {{ id = "link", why = "It changed" }, { id = "wt", why = "The worktree changed" },
		{ id = edit.id, kind = "disk", why = "The project value changed" }, release }
	r.done = { "provider:rumen:" .. extra_config }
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
	local edit_check = Fake.by_key(after, "mv-move:failed:" .. edit.id)
	has(edit_check, "Rumen did not change ~/.config/rumen/config.yaml")
	has(edit_check, "The project value changed")
	has_button(edit_check, "f1", "page-mv-fix=move:preview:failed:" .. edit.id .. ":1")
	has_button(edit_check, "f2", "page-mv-fix=move:preview:failed:" .. edit.id .. ":2")
	local held_after = Fake.by_key(after, "mv-move:failed:release:rumen")
	has(held_after, release_text)
	has(held_after, release.why)
	has_button(held_after, "f1", release_act)
	has(held_after, command)
	has_button(held_after, "f2", "page-mv-fix=move:preview:failed:release:rumen:2")
	assert(not string.find(Fake.text(held_after), "stay paused", 1, true))
	local past_release = Fake.by_key(after, "mv-prior:failed:release:rumen")
	has(past_release, "Older release timed out")
	has_button(past_release, "f1", "page-mv-fix=prior:prior:failed:release:rumen:1")
	assert(not Fake.by_key(after, "mv-unrelated:failed:release:rumen"), "an unrelated release stays off this page")
	assert(not string.find(Fake.text(after), "~/.config/rumen/other.yaml", 1, true), "the successful provider edit shows no check")
	has(after, "The search did not finish /tmp")
	assert(not string.find(Fake.text(after), "could not read", 1, true), "unreadable files are not checks")
	assert(not string.find(Fake.text(after), "~/.config/private", 1, true))
	tap("info", "move-searched-move")
	local after_tip = Fake.by_key(Fake.by_key(page(), "info-move-searched-move"), "pop")
	for _, path in {"~/.viminfo", "~/.kube/config", "~/bin/start", "~/.config/private", "/tmp"} do has(after_tip, path) end
	has(after, "Make the Python environment .venv again")
	has(after, "1 file still names " .. from)
	has(after, "Its folder is in the projects folder of acme")
	has(after, to)
	-- Search limits stay in the tip even when there are no follow-up checks.
	local saved_check, saved_failed = r.check, r.failed
	r.check, r.failed = { searched = {
		complete = false, unreadable = {"/test/.viminfo"}, incomplete = {"/test/.viminfo", extra_config},
		chezmoi_incomplete = {extra_config},
		skipped = {"Python virtual environments", "node_modules"},
	} }, nil
	tap("info", "move-searched-move")
	local quiet = page()
	assert(not string.find(Fake.text(quiet), "could not read", 1, true))
	assert(not string.find(Fake.text(quiet), "could not check whether chezmoi manages", 1, true))
	has_button(Fake.by_key(quiet, "info-move-searched-move"), "i", "info=move-searched-move")
	tap("info", "move-searched-move")
	local quiet_tip = Fake.by_key(Fake.by_key(page(), "info-move-searched-move"), "pop")
	has(quiet_tip, "~/.viminfo")
	has(quiet_tip, "chezmoi probe did not finish: ~/.config/rumen/other.yaml")
	has(quiet_tip, "Skipped: Python virtual environments, node_modules")
	r.check, r.failed = saved_check, saved_failed
	local retried, marked
	Move.run.retry = function(id, generation, change) retried = id .. ":" .. generation .. ":" .. change end
	Move.run.mark_done = function(id, generation, change) marked = id .. ":" .. generation .. ":" .. change end
	tap("page-mv-fix", "move:preview:failed:" .. edit.id .. ":1")
	assert(retried == "move:preview:" .. edit.id)
	local previous_page = roster.ui.page
	tap("page-mv-fix", "move:preview:failed:" .. edit.id .. ":2")
	local brief = roster.ui.sheet.form.prompt.text
	assert(string.find(brief, "Simul asked Rumen for these edits:", 1, true))
	assert(string.find(brief, config, 1, true))
	for _, change in edit.edits do
		assert(string.find(brief, change.key .. ": `" .. change.from .. "` → `" .. change.to .. "`", 1, true))
	end
	roster.ui.sheet, roster.ui.page = nil, previous_page
	tap("page-mv-fix", "move:preview:failed:link:1")
	tap("page-mv-fix", "move:preview:manual:venv:2")
	assert(retried == "move:preview:link" and marked == "move:preview:venv")
	tap("page-mv-fix", "move:preview:failed:wt:2")
	assert(string.find(roster.ui.sheet.form.prompt.text, "git worktree repair did not change /work/ledger-test", 1, true))
	roster.ui.sheet = nil
	roster.ui.page = { name = "ledger-app", passing = true }
	has(page(), "Its folder is outside the projects folder of acme")
	assert(Move.page_path(roster.ui.page, from) == from, "U5: a new page at the former path must stay there")
	state.records = {}
	tap("page-mv-agent", to)
	assert(roster.ui.sheet and roster.ui.sheet.kind == "new", "the agent fix must open the form")
	assert(roster.ui.sheet.form.cwd == "/acme")
	local move_brief = roster.ui.sheet.form.prompt.text
	local scope = "--sphere acme --projects-folder /acme"
	assert(string.find(move_brief, "simul move plan --from " .. from .. " --to " .. to .. " " .. scope, 1, true))
	assert(string.find(move_brief, 'simul move apply --plan "$plan" --exec-id "$id" ' .. scope, 1, true))
	assert(string.find(move_brief, "wait for my go-ahead", 1, true))
	assert(not string.find(move_brief, "omp mv", 1, true) and not string.find(move_brief, "git worktree repair", 1, true))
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
			-- The board reads projects from the worker, not the roster. Supply
			-- the same Git relationship and live pane that the worker sees.
			H.clock += 20001
			local checkout = if anchor == worktree .. "/docs" then worktree
				elseif anchor == nested_git .. "/test" then nested_git
				elseif anchor == outside_git then outside_git else from
			local common = if checkout == nested_git then nested_git .. "/.git"
				elseif checkout ~= outside_git then from .. "/.git" else nil
			local rows = {
				{ path = from, real = from, fixed = true, repo = if common == from .. "/.git" then common else nil },
				{ path = anchor, real = anchor, checkout = checkout, repo = common, panes = { { pane = 1, state = "idle" } } },
			}
			local primary = if checkout == nested_git then nested_git else from
			local trees = { { path = primary, exists = true } }
			if checkout == worktree then table.insert(trees, { path = worktree, exists = true }) end
			inventory = { v = 1, host = "fixture", rows = rows, gaps = {},
				repos = if common then { { key = common, primary = primary, at = 0, trees = trees } } else {} }
			local nested = R.init(H.cx, nil)
			local scene = table.clone(sample.list)
			local agent = table.clone(scene.agents[1])
			agent.project, agent.cwd, agent.home, agent.state, agent.title = "ledger-app", anchor, nil, "idle", "Write docs"
			scene.agents, scene.places = { agent }, {}
			R.adopt(nested, scene, os.time())
			local at = function(act, value) R.perform(nested, act, value, nil, nil) end
			local nested_page = function() return settled(function() return Page.render(R.ctx(nested)) end) end
			H.values.folder_move_inventory_v1 = { main = { at = H.clock, seen_s = os.time(), agents = { agent } } }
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
			if anchor == worktree .. "/docs" then
				local renamed = table.clone(scene)
				local named_agent = table.clone(agent)
				named_agent.project = "release-ledger"
				renamed.agents = { named_agent }
				R.adopt(nested, renamed, os.time())
				at("sph:open", nil)
				local named_bulb = Fake.by_key(R.render(nested, R.ctx(nested)), "folder-move")
				local action = "page-move-at=" .. #"release-ledger" .. ":release-ledger" .. from
				assert(named_bulb and Fake.act(named_bulb) == action, "the bulb uses the roster name, not the inventory basename")
				at("page-move-at", #"release-ledger" .. ":release-ledger" .. from)
				assert(nested.ui.page.name == "release-ledger" and Move.target(nested.ui.page) == from)
			end
		end
		Editor.view, Move.run.offer, Move.run.open, Move.run.publish_projects = saved_view, saved_offer, saved_open, saved_publish
		inventory = nil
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
			phase = "planned", owner = Move.owner(roster), move_id = "cli-preview", generation = "cli", digest = "disk-consent",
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
		local decoded_preview = sheet()
		has(decoded_preview, "omp history")
		has(decoded_preview, "1 worktree")
		has(decoded_preview, "Write docs")
		has_button(decoded_preview, "go", "move-confirm=cli-preview:cli:disk-consent")
		has(decoded_preview, "Nothing else names the folder in the places the search covers.")
		assert(not string.find(Fake.text(decoded_preview), "Python virtual environments", 1, true))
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
	assert(Notes.decision(H.tern, unsure.id) ~= note, "uncertain delivery retains the slot past its expiry")

	-- A roster that dies between include and its ack strands the inclusion:
	-- the slot holds the note for a while, then comes back.
	H.values.folder_move_notes_v1.session.id = "stranded"
	local lost, lost_session = action("Lost with its roster")
	assert(Notes.request(H.tern, lost.id, lost_session))
	Notes.tick(H.tern)
	assert(Notes.include(H.tern, lost.id, note))
	local lost_request = root .. "/requests/" .. lost.id
	local lost_slot = root .. "/slots/" .. H.tern.sha256("stranded\0" .. lost_session)
	fs.write(lost_request, json.encode({ session = lost_session, move = "stranded", expires = os.time() - 1 }))
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, lost.id) == nil and Notes.included(H.tern, lost.id) == note
		and H.files[lost_slot] == lost.id, "an expired grant revokes but keeps the stranded inclusion's slot")
	local meanwhile, meanwhile_session = action("Meanwhile")
	assert(Notes.request(H.tern, meanwhile.id, meanwhile_session))
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, meanwhile.id) == "", "a send behind a stranded inclusion goes without the note at once")
	Notes.settle(H.tern, meanwhile.id, false)
	Notes.tick(H.tern, os.time() + Notes.RECLAIM_S - 10)
	assert(H.files[lost_slot] == lost.id and H.files[lost_request] ~= nil, "the inclusion holds the slot until the reclaim")
	Notes.tick(H.tern, os.time() + Notes.RECLAIM_S)
	assert(H.files[lost_request] == nil and H.files[lost_slot] == nil, "the reclaim removes the stranded request and slot")
	assert(Reply.move_wire(lost.id, "Lost with its roster") == note .. "\n\nLost with its roster",
		"a recall after the reclaim still puts the note in front")
	local again, again_session = action("After the reclaim")
	assert(Notes.request(H.tern, again.id, again_session))
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, again.id) == note, "the note goes with the next send after the reclaim")
	Notes.settle(H.tern, again.id, false)
	Notes.tick(H.tern)

	-- A request the daemon reaches before its holder waits while the same
	-- tick can resolve the holder: it gets the note at the next tick.
	local function holder(move, id, expires, settled)
		H.values.folder_move_notes_v1.session.id = move
		assert(Notes.request(H.tern, id, "session"))
		Notes.tick(H.tern)
		assert(Notes.include(H.tern, id, note))
		fs.write(root .. "/requests/" .. id, json.encode({ session = "session", move = move, expires = expires }))
		if settled then Notes.settle(H.tern, id, false) end
	end
	for _, case in { { "settled-holder", os.time() - 1, true }, { "reclaimed-holder", os.time() - Notes.RECLAIM_S - 1, false } } do
		local move, expires, settled = case[1], case[2], case[3]
		holder(move, "z-" .. move, expires, settled)
		assert(Notes.request(H.tern, "a-" .. move, "session"))
		Notes.tick(H.tern)
		assert(Notes.decision(H.tern, "a-" .. move) == nil and H.files[root .. "/requests/z-" .. move] == nil,
			"a holder the tick resolves does not deny the note: " .. move)
		Notes.tick(H.tern)
		assert(Notes.decision(H.tern, "a-" .. move) == note, "the note goes once its holder is resolved: " .. move)
		Notes.settle(H.tern, "a-" .. move, false)
		Notes.tick(H.tern)
	end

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
	-- A send a reload leaves unanswered may still have run: it keeps the note
	-- until the reclaim, and later sends go at once without it.
	do
		local phone = table.clone(H.cx)
		phone.cols, phone.rows = 45, 26
		local old = R.init(phone, nil)
		local scene = table.clone(sample.list)
		scene.at = os.time()
		scene.agents = table.clone(scene.agents)
		local agent = table.clone(scene.agents[1])
		agent.state, agent.dialog, agent.cache, agent.omp_session = "idle", nil, nil, "session"
		scene.agents[1] = agent
		R.adopt(old, scene, os.time())
		local typed = Reply.draft(old.ui, agent, os.time())
		typed.buf.text, typed.buf.cursor = "Lost in the reload", #"Lost in the reload"
		H.values.folder_move_notes_v1.session.id = "reload"
		R.send(old, agent.pane, nil, nil)
		Notes.tick(H.tern)
		assert(Reply.poll_moves(old) and #old.outbox == 1 and Notes.included(H.tern, old.outbox[1].id) == note)
		local reloaded = R.init(phone, nil)
		reloaded.ui.drafts[tostring(agent.pane)] = typed
		R.adopt_outbox(reloaded)
		assert(#reloaded.outbox == 1, "the reload keeps the record in flight")
		reloaded.outbox[1].at = os.time() - 30
		local lost_id = reloaded.outbox[1].id
		R.look(reloaded)
		assert(#reloaded.outbox == 0 and typed.state == "failed", "the unanswered record comes back")
		fs.write(root .. "/requests/" .. lost_id, json.encode({ session = "session", move = "reload", expires = os.time() - 1 }))
		Notes.tick(H.tern)
		local retry, retry_session = action("After the reload")
		assert(Notes.request(H.tern, retry.id, retry_session))
		Notes.tick(H.tern)
		assert(Notes.decision(H.tern, retry.id) == "", "a send after an unanswered record goes at once without the note")
		Notes.settle(H.tern, retry.id, false)
		Notes.tick(H.tern, os.time() + Notes.RECLAIM_S)
		local reclaimed, reclaimed_session = action("After the reclaim")
		assert(Notes.request(H.tern, reclaimed.id, reclaimed_session))
		Notes.tick(H.tern)
		assert(Notes.decision(H.tern, reclaimed.id) == note, "the reclaim gives the note back")
		Notes.settle(H.tern, reclaimed.id, false)
		Notes.tick(H.tern)
	end
	H.tern.process.run = process
	print("ok move roster: offer, owned preview, wait, recovery, follow-up, folder identity, Undo and note reservations")
end
return Cases