--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Inventory = require("../../lib/inventory")
local InventoryHost = require("../../lib/inventory_host")
local View = require("../../lib/v_spheres_edit")
local Mode = View.mode
local Store = require("../../lib/spheres_file")
local S = require("../../lib/spheres")
local J = require("../../lib/ojson")
local Past = require("../../lib/past")
local Archive = require("../../lib/archive")
local Close = require("../../lib/close_undo")
local sample = require("../samples/model")
local Cases = {}

local FILE = "/test/.config/simul/spheres.json"
local FIXTURE = [[{"version":2,"owner":"tools","spheres":[
 {"name":"client","deny":["client data"],"auto_adds":[{"kind":"remote","value":"github.com/client/*"}]},
 {"name":"public","auto_adds":[{"kind":"folder","value":"~/two"}]},
 {"name":"work","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/work/hidden"},{"kind":"folder","value":"/test/work/hidden"}]},
 {"name":"desk"},{"name":"lab"},{"name":"notes"},{"name":"ops"}
 ],"lists":{"client data":{"items":["mcp:notion"]}},
 "placements":{"~/one":"client","~/work/hidden":"client"},"editors":{"simul":{"seeded":1}}}]]

local function check(message, condition)
	assert(condition, message)
	print("ok edit spheres: " .. message)
end

function Cases.run(R)
	-- Keep this suite focused on the editor and CAS. The worker's own tests
	-- supply the same versioned rows to the real inventory join.
	local prior
	InventoryHost.read = function(_, ctx, reg, home)
		local past, archive = Past.all(), Archive.folders()
		if prior and prior.reg == reg and prior.list == ctx.raw_list and prior.raw_repos == ctx.raw_repo_projects
			and prior.past == past and prior.archive == archive then return prior.cards, prior.paths, prior.info end
		local input = { v = 1, host = "fixture", rows = {}, repos = {} }
		local known = {}
		local function row(path)
			if not known[path] then
				known[path] = { path = path, real = path }
				table.insert(input.rows, known[path])
			end
			return known[path]
		end
		for _, place in ctx.raw_list.places or {} do row(place.cwd).fixed = true end
		for _, p in ctx.raw_repo_projects or {} do row(p.c).fixture_repo = true end
		for _, a in ctx.raw_list.agents do
			local r = row(a.cwd)
			r.panes = r.panes or {}
			table.insert(r.panes, { pane = a.pane, state = "idle" })
			if not a.home then continue end
			local key = a.home .. "/.git"
			if not r.repo then table.insert(input.repos, { key = key, primary = a.home, at = 0,
				trees = { { path = a.cwd, exists = true }, { path = a.home, exists = true } } }) end
			r.repo, r.checkout = key, a.cwd
		end
		for path in past do row(path).at = 1 end
		for _, path in archive do row(path).at = 1 end
		for _, r in input.rows do
			if not r.fixture_repo then continue end
			r.scan, r.repo = true, r.path .. "/.git"
			table.insert(input.repos, { key = r.repo, primary = r.path, at = math.floor(ctx.now_ms / 1000), trees = {} })
		end
		local cards, paths, history = Inventory.project(input, reg, home, "30", math.floor(ctx.now_ms / 1000))
		local info = { gaps = {}, history = history, host = input.host }
		prior = { reg = reg, list = ctx.raw_list, raw_repos = ctx.raw_repo_projects, past = past, archive = archive,
			cards = cards, paths = paths, info = info }
		return cards, paths, info
	end
	H.values.spheres_tour_seen_v1 = 1
	H.files[FILE] = FIXTURE
	H.tern.fs.write = function(path, bytes) H.files[path] = bytes end
	local pending = nil
	local broken_config, path_aliases = false, {}
	local delay, deferred = {}, {}
	local remote_config, kata_names = {}, {}
	local block_id = string.sub(require("../../lib/spheres_view_kind"), #"spheres." + 1)
	local compatible = { id = "spheres", status = "ready", host = true, blocks = { { id = "page" }, { id = block_id } } }
	local mismatched = { id = "spheres", status = "ready", host = true, blocks = { { id = "page" } } }
	local failed = { id = "spheres", status = "failed", host = true, blocks = compatible.blocks }
	local installed = { compatible }
	H.tern.json.decode = function(text)
		assert(text == "daemon plugin list")
		return { plugins = installed }
	end
	local mount_answers = false
	H.tern.process.run = function(argv, opts, done)
		if argv[4] == "--" and argv[1] == "/usr/bin/perl" then
			-- lib/mount_fs.luau's reader; without `mount_answers` the mount stands still.
			local out = {}
			for i = 5, #argv do
				local text = H.files[string.match(argv[i], "^%d+:(.*)$")]
				table.insert(out, if text then "f " .. #text .. " " .. #text .. "\n" .. text else "- 0 0\n")
			end
			done({ status = if mount_answers then 0 else 211, stdout = if mount_answers then table.concat(out) else "" })
		elseif argv[2] == "plugin" and argv[3] == "list" and argv[4] == "--json" then
			done({ status = 0, stdout = "daemon plugin list" })
		elseif argv[3] == "--folders" or argv[3] == "--markers" then
			local parts = {}
			for path in string.gmatch(opts.stdin, "([^%z]+)%z") do
				local alias = path_aliases[path]
				table.insert(parts, (if alias == false then "" else alias or path) .. "\0")
			end
			local result = { status = 0, stdout = table.concat(parts) }
			-- `lost`: the helper times out with no answer. `path`: it stands still at that path.
			if delay.lost and argv[3] == "--folders" then result = { status = 1, timed_out = true, stdout = "" } end
			if delay[argv[3]] or (delay.path and string.find(opts.stdin, delay.path, 1, true)) then
				table.insert(deferred, function() done(result) end)
			else done(result) end
		elseif string.match(argv[2] or "", "/sphere%-signals%.sh$") then
			local parts = {}
			for path in string.gmatch(opts.stdin, "([^%z]+)%z") do
				local remote = remote_config[path]
				local payload = (if remote then "remote.origin.url\n" .. remote .. "\0" else "") .. "\0" .. (kata_names[path] or "") .. "\0"
				table.insert(parts, if broken_config and path == "/test/two" then "?\0\0\0" else "0\0" .. payload)
			end
			local result = { status = 0, stdout = table.concat(parts) }
			if delay.signals then table.insert(deferred, function() done(result) end) else done(result) end
		elseif argv[3] == FILE then
			assert(pending == nil)
			pending = function(conflict)
				if not conflict then H.files[FILE] = H.files[argv[5]] end
				H.files[argv[5]], pending = nil, nil
				done({ status = if conflict then 4 else 0 })
			end
		elseif done then done({ status = 0, stdout = "" }) end
	end
	local now = os.time()
	local list = table.clone(sample.list)
	list.at, list.agents, list.facts, list.focus = now, {}, { others = {}, counts = { needs = 0, idle = 0, working = 0 }, outdated = 0, restartable = 0, context_warm = 0, context_hot = 0, projects = 0 }, nil
	list.places = { { name = "one", cwd = "/test/one" }, { name = "two", cwd = "/test/two" }, { name = "hidden", cwd = "/test/work/hidden" } }
	list.crews, list.background = nil, nil
	local roster = R.init(H.cx, nil)
	R.adopt(roster, list, now)
	local function draw()
		local ctx = R.ctx(roster)
		return R.render(roster, ctx), ctx
	end
	H.cx.render = function() draw() end
	local function flush_probes()
		for _ = 1, 24 do
			local timer = nil
			for at, item in H.timers do
				if item.ms == 0 then timer = table.remove(H.timers, at); break end
			end
			if timer == nil then return end
			timer.fn()
		end
		error("probe callbacks did not settle")
	end
	local function act(name, value, ev)
		R.perform(roster, name, value, nil, ev)
		flush_probes()
		return draw()
	end
	local function patch(f)
		local tree = J.decode(H.files[FILE]); f(tree); H.files[FILE] = J.encode(tree); Store.forget()
	end
	local function persist()
		assert(pending ~= nil, "expected a file write")
		pending(false)
	end
	local function read()
		return S.read(H.files[FILE], "/test")
	end
	local function click_path(root, title)
		local head = Fake.find(root, function(node) return node.p.title == title end)
		assert(head ~= nil, title)
		return head
	end
	local function send_click(root, title)
		local node = click_path(root, title)
		local act, value = string.match(Fake.act(node) or "", "^([^=]+)=(.*)$")
		act = act or Fake.act(node)
		assert(act)
		H.block.event(roster, { ev = "action", act = act, value = value, id = Fake.event_id(root, node, "main") }, H.cx)
		return draw()
	end
	local function key(name, text)
		assert(H.block.key(roster, { name = name, text = text }, H.cx))
		flush_probes()
		return draw()
	end
	local function finish_paths()
		table.clear(delay)
		for _, done in deferred do done() end
		table.clear(deferred)
		draw()
		flush_probes()
	end
	local function preflight_deadline()
		for i = #H.timers, 1, -1 do
			if H.timers[i].ms == 2500 then
				H.clock += 2500
				table.remove(H.timers, i).fn()
				flush_probes()
				return
			end
		end
		error("expected a preflight deadline")
	end

	roster.ui.view = "projects"
	installed = {}
	act("sph:open")
	check("an absent Spheres leaves Projects open and shows Install Spheres in place",
		Mode.get(roster.ui) == nil and Fake.text(draw()):find("Install Spheres", 1, true) ~= nil)
	installed = { failed }
	act("sph:open")
	check("a failed Spheres host shows unavailable despite its matching manifest block",
		Mode.get(roster.ui) == nil and Fake.text(draw()):find("Spheres is unavailable on this host", 1, true) ~= nil)
	installed = { mismatched }
	act("sph:open")
	check("an incompatible Spheres leaves Projects open and shows Update Spheres in place",
		Mode.get(roster.ui) == nil and Fake.text(draw()):find("Update Spheres", 1, true) ~= nil)
	installed = { compatible }
	local before = draw()
	local main = send_click(before, "Update Spheres")
	flush_probes()
	main = draw()
	local st = Mode.get(roster.ui)
	check("entry replaces the foot row and offers empty spheres", Fake.by_class(main, "sph-bar")[1] and Fake.by_key(main, "g-notes"))
	check("the host opens the editor without asking a window to route a link", #H.opened == 0)
	check("native drag source ids match the drawn roster paths", Fake.duplicate_key(main) == nil and next(st.draw.cards) ~= nil)
	main = send_click(main, "Pick one")
	key("/", "/")
	key("z", "z")
	main = draw()
	check("Find hides other cards but keeps the pick", Fake.by_class(main, "sph-card")[1] and #Fake.by_class(main, "sph-card") == 1 and st.picks[1])
	main = key("escape")
	check("Closing Find keeps the pick", #st.picks == 1 and #Fake.by_class(main, "sph-card") == 3)
	main = send_click(main, "Fold client")
	check("Folding drops picks and their drag sources", #st.picks == 0 and not Fake.find(main, function(n) return n.p.title == "Pick one" end))
	main = send_click(main, "Show client")

	-- The real view allocates a new history table on every draw during a claim.
	Past.claim("a-claimed-session", now + 60)
	act("sph:rule", "public|folder|/test/two")
	local cached = Mode.preview(st)
	draw()
	check("a session claim does not discard the draft counts on each draw", Mode.preview(st) == cached)
	H.clock += Store.PATH_MS
	draw()
	flush_probes()
	check("an unchanged periodic probe keeps the draft counts", Mode.preview(st) == cached)
	key("escape")

	-- The field that opens the sheet must receive the first touch, not a button.
	main = send_click(draw(), "Pick one")
	local function focus_node(root, node, region)
		H.block.event(roster, { ev = "focus", id = Fake.event_id(root, node, region) }, H.cx)
	end
	for _, title in { "Name a new sphere", "Choose a sphere by name" } do
		local trigger = click_path(main, title)
		focus_node(main, Fake.by_key(trigger, "editor"), "main")
		local kind = if title == "Name a new sphere" then "new" else "targets"
		check(title .. " does not open on overlay focus alone", st.sheet == nil)
		main = send_click(main, title)
		check(title .. " opens on the parent click", st.sheet and st.sheet.kind == kind)
		local layer = View.layer(st, R.ctx(roster))
		focus_node(layer, Fake.by_key(layer, "field"), "layer")
		layer = View.layer(st, R.ctx(roster))
		local preserve = Fake.by_key(Fake.by_key(layer, "keep-stay"), "editor")
		focus_node(layer, preserve, "layer")
		local input = Fake.by_key(layer, "field")
		local path = Fake.event_id(layer, input, "layer")
		check("a tap on the sheet background returns typing to the field", roster.frame.focus == path)
		H.block.event(roster, { ev = "edit", id = path, from = 0, to = #input.p.text, text = "ops", cursor = 3 }, H.cx)
		check("the sheet accepts the resulting edit", st.sheet.field.text == "ops")
		main = key("escape")
	end
	key("escape")

	roster.ui.pivot = "layer"
	send_click(draw(), "Sort projects by Needs you first")
	main = H.block.view(roster, H.cx).main
	send_click(main, "Sort by Name, A to Z")
	main = H.block.view(roster, H.cx).main
	check("the edit board's sort works without changing Cards by layer",
		roster.ui.pivot == "layer" and Fake.find(main, function(n) return n.p.title == "Sort projects by Name, A to Z" end))

	-- A deny change evaluates projects even when Focus or Find hides them.
	roster.list.focus = { view = { "public" }, mapped = { "public" }, mode = "Work" }
	R.refilter(roster)
	check("Focus hides the denied projects from the board", #Fake.by_class(draw(), "sph-card") == 1)
	key("/", "/")
	key("x", "x")
	act("sph:edit", "client")
	act("sph:list", "off|client data")
	local result = st.sheet.result
	local hit = result and result.lists[1]
	check("a tap that lifts a deny asks, with projects hidden by Focus and Find",
		st.sheet.kind == "confirm" and hit and #hit.items[1].keys == 2 and pending == nil)
	act("sph:cancel")
	check("Cancel returns to the sphere's sheet with the deny kept", st.sheet.kind == "edit" and st.sheet.modes["client data"] == "deny")
	act("sph:list", "off|client data")
	act("sph:confirm")
	check("Undo waits until the accepted write completes", #st.undo == 0 and pending ~= nil)
	patch(function(tree)
		local list = J.get(J.get(tree, "lists"), "client data")
		table.insert(J.get(list, "items").items, "mcp:calendar")
	end)
	pending(true)
	flush_probes()
	check("a changed opening on CAS retry renews consent", pending == nil and #st.undo == 0 and st.sheet.kind == "confirm"
		and #st.sheet.result.lists[1].items == 2 and #read().spheres[1].deny == 1)
	act("sph:confirm")
	persist()
	check("the approved write keeps one undo and the sheet, which shows the new mode",
		#st.undo == 1 and #read().spheres[1].deny == 0 and st.sheet.kind == "edit" and st.sheet.modes["client data"] == nil)
	key("escape")
	key("escape")
	key("u", "u")
	persist()
	check("Undo restores the deny", #read().spheres[1].deny == 1 and #st.undo == 0)
	roster.list.focus = nil
	R.refilter(roster)

	-- The sphere's sheet applies each control on its own gesture, with Undo.
	local function type_in(key_name, text)
		local layer = View.layer(st, R.ctx(roster))
		local node = Fake.by_key(layer, key_name)
		local id = Fake.event_id(layer, node, "layer")
		H.block.event(roster, { ev = "focus", id = id }, H.cx)
		H.block.event(roster, { ev = "edit", id = id, from = 0, to = #node.p.text, text = text, cursor = #text }, H.cx)
		flush_probes()
	end
	act("sph:edit", "notes")
	type_in("field", "journal")
	key("enter")
	persist()
	local layer = View.layer(st, R.ctx(roster))
	check("⏎ in the name renames at once; the sheet stays, with Undo and no Save",
		read().spheres[6].name == "journal" and st.sheet.kind == "edit" and st.sheet.name == "journal"
			and Fake.by_key(layer, "undo") ~= nil and Fake.by_key(layer, "save") == nil)
	act("sph:undo")
	persist()
	check("Undo in the sheet restores the name, and the sheet follows it", read().spheres[6].name == "notes" and st.sheet.name == "notes")
	type_in("auto", "~")
	key("enter")
	check("a typed auto-add that is not valid says why at its field", pending == nil and st.error and st.error.control == "auto")
	type_in("auto", "~/fresh")
	key("enter")
	persist()
	local fresh = read().spheres[6].auto_adds[1]
	check("a typed folder auto-add that moves no project applies at once",
		fresh and fresh.kind == "folder" and st.sheet.kind == "edit" and st.sheet.auto.text == "")
	type_in("field", "journal")
	act("sph:cancel")
	persist()
	check("a tap outside applies the typed name; nothing waits for a Save", read().spheres[6].name == "journal" and st.sheet == nil)
	key("u", "u")
	persist()
	key("u", "u")
	persist()
	check("Undo on the board reverses the rename, then the auto-add", read().spheres[6].name == "notes" and #read().spheres[6].auto_adds == 0)

	-- The logo field takes only a PNG that loads; the sheet and the board show it.
	local art = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\200\0\0\0\200\8\2" .. string.rep("x", 30) .. "\0\0\0\0IEND\174\66\96\130"
	H.files["/test/art/notes.png"], H.files["/test/art/cut.png"] = art, string.sub(art, 1, -5)
	act("sph:edit", "notes")
	for _, bad in { "art/notes.png", "~/art/none.png", "~/art/cut.png" } do
		type_in("logo", bad)
		key("enter")
		check("the logo " .. bad .. " says why at its field and writes nothing",
			pending == nil and st.error and st.error.control == "logo" and st.sheet.logo.text == bad)
	end
	type_in("logo", "/test/art/notes.png")
	key("enter")
	persist()
	local blobs = {}
	H.cx.blob = function(_, bytes) table.insert(blobs, bytes); return "blob-" .. #blobs end
	-- The next look at the spheres file (roster.luau `look`), then a render.
	require("../../lib/project_spheres").refresh(roster, { text = H.files[FILE] } :: any, H.clock)
	H.block.view(roster, H.cx)
	local with_logo = View.layer(st, R.ctx(roster))
	local shown = Fake.find(Fake.by_key(with_logo, "logo-label"), function(node) return node.k == "image" end)
	check("⏎ in the logo field saves a PNG that loads, and the sheet shows it",
		read().spheres[6].logo == "~/art/notes.png" and st.sheet.logo.text == "~/art/notes.png" and shown ~= nil
			and #blobs == 1 and blobs[1] == art)
	H.files["/test/art/notes.png"] = nil
	type_in("field", "journal")
	act("sph:cancel")
	persist()
	check("a rename keeps the logo, and a PNG that has gone since does not hold the sheet open",
		st.sheet == nil and read().spheres[6].name == "journal" and read().spheres[6].logo == "~/art/notes.png")
	key("u", "u")
	persist()
	act("sph:edit", "notes")
	type_in("logo", "")
	act("sph:cancel")
	persist()
	check("an empty field removes the logo", read().spheres[6].logo == nil and st.undo[#st.undo].label == "Logo of notes")
	key("u", "u")
	persist()
	check("Undo brings the logo back", read().spheres[6].logo == "~/art/notes.png")
	key("u", "u")
	persist()
	check("Undo of the first logo leaves none", read().spheres[6].logo == nil and read().spheres[6].name == "notes")

	-- The sheet offers images from the sphere's projects; one tap applies.
	local run_process, searched = H.tern.process.run, nil
	H.tern.process.run = function(argv, opts, done)
		if argv[1] == "/usr/bin/find" then searched = { argv = argv, done = done } else run_process(argv, opts, done) end
	end
	H.files["/test/work/app/logo.png"], H.files["/test/work/app/docs/icon.png"] = art, string.sub(art, 1, -5)
	act("sph:edit", "work")
	local function logos()
		H.block.view(roster, H.cx)
		local ctx = R.ctx(roster)
		ctx.logo_image = function(path) return if H.files[path] == art then "blob-" .. path else nil end
		return View.layer(st, ctx)
	end
	check("the sheet looks for images in the sphere's projects folder", searched ~= nil and table.find(searched.argv, "/test/work") ~= nil
		and #Fake.by_class(logos(), "ar-wait-spinner") == 1)
	searched.done({ status = 0, stdout = "/test/work/app/docs/icon.png\0/test/work/app/logo.png\0", stderr = "" })
	local picks = Fake.by_class(logos(), "sph-logo")
	check("only images that load are offered", #picks == 1 and Fake.act(picks[1]) == "sph:logo=~/work/app/logo.png")
	act("sph:logo", "~/work/app/logo.png")
	persist()
	picks = Fake.by_class(logos(), "sph-logo")
	check("a picked image is the logo at once, and it shows lit", read().spheres[3].logo == "~/work/app/logo.png" and st.sheet.logo.text == "~/work/app/logo.png"
		and picks[1].p.attrs["aria-pressed"] == "true" and Fake.act(picks[1]) == nil)
	type_in("logo", "~/typed.png")
	act("sph:logo", "~/work/app/docs/icon.png")
	check("a tile whose file has gone says so and keeps the typed path",
		pending == nil and st.error and st.error.control == "logo" and st.sheet.logo.text == "~/typed.png")
	type_in("logo", "~/work/app/logo.png")
	act("sph:logo", "")
	persist()
	check("× removes the logo", read().spheres[3].logo == nil and st.sheet.logo.text == "")
	key("escape")
	-- Six images load over two renders.
	act("sph:edit", "work")
	local many = {}
	for i = 1, 6 do
		H.files["/test/work/p" .. i .. "/logo.png"] = string.gsub(art, "x", tostring(i))
		many[i] = "/test/work/p" .. i .. "/logo.png\0"
	end
	H.cx.render = function() end
	local reads = 0
	local function draw_sheet()
		local ctx = R.ctx(roster)
		ctx.logo_image = function(path) reads += 1; return "blob-" .. path end
		return View.layer(st, ctx)
	end
	searched.done({ status = 0, stdout = table.concat(many), stderr = "" })
	local first = #Fake.by_class(draw_sheet(), "sph-logo")
	local second = draw_sheet()
	check("a render reads four images; the next one reads the rest, once",
		first == 4 and #Fake.by_class(second, "sph-logo") == 6 and #Fake.by_class(second, "ar-wait-spinner") == 0
			and #Fake.by_class(draw_sheet(), "sph-logo") == 6 and reads == 6)
	H.cx.render = function() draw() end
	key("escape")
	local late = searched.done
	act("sph:edit", "work")
	late({ status = 0, stdout = "/test/work/app/logo.png\0", stderr = "" })
	check("a search that ends after its sheet closed changes no other sheet", st.sheet.search.finding == true and #st.sheet.search.found == 0)
	key("escape")
	key("u", "u")
	persist()
	key("u", "u")
	persist()
	searched = nil
	act("sph:edit", "notes")
	local before_folder = searched
	type_in("folder", "~/jots")
	key("enter")
	persist()
	check("a new projects folder starts the search again there", before_folder == nil and searched ~= nil
		and table.find(searched.argv, "/test/jots") ~= nil and st.sheet.search.finding == true)
	key("escape")
	key("u", "u")
	persist()
	H.tern.process.run = run_process
	check("Undo takes both logo changes back", read().spheres[3].logo == nil)

	-- Tab out of the name starts its write; the folder keeps taking keys
	-- meanwhile, and a tap on a third field queues the folder's commit.
	act("sph:edit", "notes")
	type_in("field", "journal")
	key("tab")
	check("Tab out of the typed name starts its write", pending ~= nil and st.busy == "name")
	for _, ch in { "~", "/", "w", "x" } do key(ch, ch) end
	check("keys typed into the folder during the write reach it", st.sheet.folder.text == "~/wx" and st.sheet.focus == "folder")
	local busy_layer = View.layer(st, R.ctx(roster))
	H.block.event(roster, { ev = "focus", id = Fake.event_id(busy_layer, Fake.by_key(busy_layer, "auto"), "layer") }, H.cx)
	check("a tap on another field during the write moves the focus", st.sheet.focus == "auto")
	persist()
	flush_probes()
	check("the folder's queued commit writes once the rename ends", pending ~= nil and st.busy == "folder"
		and read().spheres[6].name == "journal")
	persist()
	check("the queued commit saves the folder typed during the write",
		read().spheres[6].projects_folder == "~/wx" and st.busy == nil and st.sheet.kind == "edit")
	act("sph:cancel")
	key("u", "u")
	persist()
	key("u", "u")
	persist()
	check("Undo reverses the folder, then the rename", read().spheres[6].name == "notes" and read().spheres[6].projects_folder == nil)

	-- A field the user returns to during the write leaves the queue: the
	-- write's end neither saves nor trims the text still being typed.
	act("sph:edit", "notes")
	type_in("field", "journal")
	key("tab")
	for _, ch in { "~", "/", "w" } do key(ch, ch) end
	for _, field in { "auto", "folder" } do
		local layer = View.layer(st, R.ctx(roster))
		H.block.event(roster, { ev = "focus", id = Fake.event_id(layer, Fake.by_key(layer, field), "layer") }, H.cx)
	end
	key("x", "x")
	key("/", "/")
	persist()
	flush_probes()
	check("a field the user returns to during the write keeps its text, and the write's end saves nothing from it",
		pending == nil and st.busy == nil and st.sheet.focus == "folder" and st.sheet.folder.text == "~/wx/"
			and read().spheres[6].name == "journal" and read().spheres[6].projects_folder == nil)
	key("p", "p")
	act("sph:cancel")
	persist()
	check("its next leave saves the whole text", read().spheres[6].projects_folder == "~/wx/p" and st.sheet == nil)
	key("u", "u")
	persist()
	key("u", "u")
	persist()
	check("Undo reverses that folder, then the rename", read().spheres[6].name == "notes" and read().spheres[6].projects_folder == nil)

	act("sph:edit", "client")
	type_in("auto", "~/two")
	key("enter")
	check("a typed auto-add that moves another project goes to the board's draft with its count",
		pending == nil and st.sheet == nil and st.draft and st.draft.target == "client" and Mode.preview(st).count == 1)
	key("escape")
	act("sph:edit", "client")
	type_in("add", "bogus")
	key("enter")
	check("an item that is not kind:pattern says why at its list", pending == nil and st.error and st.error.control == "item:client data")
	type_in("add", "skill:publish-*")
	key("enter")
	persist()
	local items = read().lists["client data"].items
	check("⏎ adds a list item in place", items[#items] == "skill:publish-*" and st.sheet.kind == "edit")
	act("sph:item", "client%20data|mcp:notion")
	check("removing an item from a deny list still asks before it lifts the deny", st.sheet.kind == "confirm" and pending == nil)
	act("sph:confirm")
	persist()
	check("the approved removal applies and the sheet comes back",
		table.find(read().lists["client data"].items, "mcp:notion") == nil and st.sheet.kind == "edit")
	key("escape")

	-- A reload drops the VM's state; kv keeps the Undo steps.
	local steps = #st.undo
	Mode.forget()
	act("sph:open")
	st = Mode.get(roster.ui)
	check("after a reload Edit spheres still has its Undo steps",
		steps > 0 and #st.undo == steps and st.undo[steps].label == "Remove mcp:notion from client data")
	key("u", "u")
	persist()
	check("Undo after a reload restores the removed item", table.find(read().lists["client data"].items, "mcp:notion") ~= nil)
	patch(function(tree) J.set(J.get(J.get(tree, "lists"), "client data"), "items", J.decode('["mcp:other"]')) end)
	Mode.forget()
	act("sph:open")
	st = Mode.get(roster.ui)
	key("u", "u")
	check("Undo after a reload refuses when the file changed since", pending == nil and st.error and st.error.control == "undo")
	patch(function(tree) J.set(J.get(J.get(tree, "lists"), "client data"), "items", J.decode('["mcp:notion","mcp:calendar"]')) end)

	main = send_click(draw(), "Pick one")
	local one_id = st.picks[1]
	local own
	for _, h in Mode.card_signals(st, st.snap.by_id[one_id]) do
		if h.sphere == nil and h.add.kind == "folder" then own = h end
	end
	act("sph:signal", one_id .. "|" .. own.id)
	act("sph:to", "desk")
	persist()
	check("a sphere chosen for a card's own folder applies at once when no other project moves",
		read().spheres[4].auto_adds[1] ~= nil and st.draft == nil)
	key("u", "u")
	persist()
	local function stored_steps()
		return J.get(J.decode(H.values.spheres_undo_v1), "steps").items
	end
	local function sphere_named(name)
		for _, sphere in read().spheres do if sphere.name == name then return sphere end end
		return nil
	end
	local function node_named(tree, name)
		for i, node in J.get(tree, "spheres").items do if J.get(node, "name") == name then return node, i end end
		return nil, nil
	end
	local function finished_move(id)
		H.values.folder_moves_v1 = { records = { { id = id, phase = "finished", from = "/test/moved-from", to = "/test/moved-to",
			disk = { outcome = "success" } } } }
		Mode.after_folder_move(roster.ui)
		H.values.folder_moves_v1 = nil
	end
	finished_move("move-1")
	check("a folder move clears the kept Undo steps", #st.undo == 0 and #stored_steps() == 0)
	H.values.folder_moves_v1 = { records = { { id = "move-1", phase = "finished", disk = { outcome = "success" } } } }
	act("sph:edit", "desk")
	act("sph:discover", "git")
	persist()
	Mode.after_folder_move(roster.ui)
	H.values.folder_moves_v1 = nil
	check("a pane that first sees an old folder move keeps the steps made since", #st.undo == 1 and #stored_steps() == 1)
	act("sph:cancel")

	-- Undo after a reload finds its sphere by name: lab uses Git too, and
	-- the file now lists lab where desk was.
	patch(function(tree)
		local desk, at = node_named(tree, "desk")
		local lab, lab_at = node_named(tree, "lab")
		J.set(lab, "discover", "git")
		local items = J.get(tree, "spheres").items
		items[at], items[lab_at] = lab, desk
	end)
	Mode.forget()
	act("sph:open")
	st = Mode.get(roster.ui)
	key("u", "u")
	persist()
	check("Undo after a reload resets the sphere it changed, wherever the file moved it",
		sphere_named("desk").discover == nil and sphere_named("lab").discover == "git" and #st.undo == 0)
	patch(function(tree)
		local desk, at = node_named(tree, "desk")
		local lab, lab_at = node_named(tree, "lab")
		J.del(lab, "discover")
		local items = J.get(tree, "spheres").items
		items[at], items[lab_at] = lab, desk
	end)

	-- Undo after a reload puts a projects folder back only while no other
	-- sphere holds it.
	act("sph:edit", "lab")
	type_in("folder", "~/lab-one")
	key("enter")
	persist()
	type_in("folder", "~/lab-two")
	key("enter")
	persist()
	act("sph:cancel")
	Mode.forget()
	act("sph:open")
	st = Mode.get(roster.ui)
	patch(function(tree) J.set((node_named(tree, "ops")), "projects_folder", "~/lab-one") end)
	key("u", "u")
	check("Undo after a reload refuses a projects folder another sphere holds now",
		pending == nil and st.error and st.error.control == "undo" and sphere_named("lab").projects_folder == "~/lab-two")
	path_aliases["/test/ops-link"] = "/test/lab-one"
	patch(function(tree) J.set((node_named(tree, "ops")), "projects_folder", "~/ops-link") end)
	key("u", "u")
	check("a saved Undo also refuses an alias of the folder", pending == nil and st.error and st.error.control == "undo"
		and sphere_named("lab").projects_folder == "~/lab-two")
	path_aliases["/test/ops-link"] = nil
	patch(function(tree) J.del((node_named(tree, "ops")), "projects_folder") end)
	key("u", "u")
	persist()
	key("u", "u")
	persist()
	check("with the folder free again, Undo puts it back", sphere_named("lab").projects_folder == nil and #st.undo == 0)

	-- Two panes share the steps. Undo removes the step it ran, even when
	-- another pane added one while it waited.
	local other = R.init(H.cx, nil)
	R.adopt(other, list, now)
	other.ui.view = "projects"
	R.perform(other, "sph:open")
	flush_probes()
	local other_st = Mode.get(other.ui)
	act("sph:edit", "desk")
	act("sph:discover", "git")
	persist()
	act("sph:cancel")
	act("sph:edit", "lab")
	act("sph:discover", "git")
	R.perform(other, "sph:undo")
	flush_probes()
	check("the other pane shows the same step", other_st.undo == st.undo and pending ~= nil)
	persist()
	persist()
	check("Undo in one pane removes its own step and keeps the one the other pane added",
		#st.undo == 1 and st.undo[1].label == "Discovery of lab" and sphere_named("desk").discover == nil
			and sphere_named("lab").discover == "git")
	R.perform(other, "sph:done")

	-- Another VM's write of the list stays: each change reads the stored
	-- list and applies one operation to it.
	local stored = J.decode(H.values.spheres_undo_v1)
	local foreign = J.obj()
	J.set(foreign, "id", "other-vm-1")
	J.set(foreign, "at", J.num(H.clock))
	J.set(foreign, "label", "Dismiss suggestion")
	J.set(foreign, "dismiss", "other-suggestion")
	table.insert(J.get(stored, "steps").items, foreign)
	H.values.spheres_undo_v1 = J.encode(stored)
	H.values["spheres_undo_v1~w"] = { w = "other", n = 1 }
	local before_push = H.values.spheres_undo_v1
	act("sph:discover", "none")
	persist()
	local ids = {}
	for _, row in stored_steps() do table.insert(ids, J.get(row, "id")) end
	check("a step keeps the one another VM wrote before it", #ids == 3 and ids[2] == "other-vm-1")
	H.values.spheres_undo_v1 = before_push
	H.values["spheres_undo_v1~w"] = { w = "other", n = 2 }
	draw()
	check("a write from another process that had not read the new step does not drop it", #stored_steps() == 3 and #st.undo == 3)
	-- A failed read of the stored list is not an empty list.
	local kept_steps, kv_get = H.values.spheres_undo_v1, H.tern.kv.get
	H.tern.kv.get = function(k)
		if k == "spheres_undo_v1" then error("Too many open files") end
		return kv_get(k)
	end
	act("sph:discover", "git")
	persist()
	check("a failed read keeps the stored Undo steps", H.values.spheres_undo_v1 == kept_steps)
	act("sph:undo")
	check("Undo cannot use stale steps when the shared list is unreadable",
		pending == nil and st.error and st.error.control == "undo" and sphere_named("lab").discover == "git")
	H.tern.kv.get = kv_get
	draw()
	check("the step made meanwhile goes in once kv reads again", #stored_steps() == 4 and #st.undo == 4)
	act("sph:cancel")
	act("sph:undo")
	check("Undo can start before a folder move ends", pending ~= nil)
	finished_move("move-2")
	check("the next folder move clears those steps", #st.undo == 0)
	pending(true)
	flush_probes()
	check("a retry cannot apply the expired step", pending == nil and st.error and st.error.control == "undo"
		and sphere_named("lab").discover == "git")
	patch(function(tree) J.del((node_named(tree, "lab")), "discover") end)

	-- An auto-add that moves no project writes at once, but each attempt
	-- checks the file it changes: one that moves a project goes to the draft.
	local was_pin = nil
	patch(function(tree)
		was_pin = J.get(J.get(tree, "placements"), "~/one")
		J.set(J.get(tree, "placements"), "~/one", "client")
	end)
	act("sph:edit", "desk")
	type_in("auto", "~/one")
	key("enter")
	check("an auto-add that a pin holds back writes at once", pending ~= nil and st.sheet and st.sheet.kind == "edit")
	patch(function(tree) J.del(J.get(tree, "placements"), "~/one") end)
	pending(true)
	flush_probes()
	check("a retry against a file without the pin goes to the draft with its count",
		pending == nil and st.sheet == nil and st.draft and st.draft.target == "desk" and Mode.preview(st).count == 1
			and #sphere_named("desk").auto_adds == 0 and #st.undo == 0)
	st.draft = nil
	if was_pin ~= nil then patch(function(tree) J.set(J.get(tree, "placements"), "~/one", was_pin) end) end

	-- ⏎ in a field that holds the file's value closes the sheet the way a
	-- tap outside does, so the other typed fields apply.
	act("sph:edit", "client")
	type_in("add", "skill:review-*")
	type_in("field", "client")
	key("enter")
	persist()
	check("⏎ in an unchanged name keeps a typed list item: it applies as the sheet closes",
		table.find(read().lists["client data"].items, "skill:review-*") ~= nil and st.sheet == nil)
	key("u", "u")
	if st.sheet and st.sheet.kind == "confirm" then act("sph:confirm") end
	persist()

	-- A folder that the write refuses keeps the sheet once; a second close
	-- drops it.
	act("sph:edit", "client")
	type_in("folder", "~/work")
	act("sph:cancel")
	check("a close that the write refuses keeps the sheet and says why at the folder",
		pending == nil and st.sheet and st.sheet.kind == "edit" and st.error and st.error.control == "folder")
	act("sph:cancel")
	check("a second close drops the folder the write refused",
		pending == nil and st.sheet == nil and sphere_named("client").projects_folder == nil and #st.undo == 0)

	-- In a draft, a card can only be dropped on a board group, not a bar target.
	main = send_click(draw(), "Pick two")
	local id = st.picks[1]
	local hit
	for _, h in Mode.card_signals(st, st.snap.by_id[id]) do if h.sphere == "public" then hit = h end end
	act("sph:signal", id .. "|" .. hit.id)
	check("a card rule creates a removal draft without writing", st.draft.remove == "public" and Mode.preview(st).moves[id] == "-")
	key("enter")
	persist()
	check("applying the draft moves the project to Other", #read().spheres[2].auto_adds == 0 and st.snap.by_id[id].group == "-")

	main = draw()
	local source = nil
	for path, card_id in st.draw.cards do if card_id == id then source = path end end
	local target = st.draw.order_id .. ".g-work"
	act("sph:drop", nil, { id = target, item = source .. ".forged" })
	check("a forged path is not a drag source", pending == nil and #st.undo == 1)
	act("sph:drop", nil, { id = target, item = source })
	persist()
	check("drop uses the same hand placement as Move", read().placements["/test/two"] == "work" and #st.undo == 2)
	local same = nil
	for path, card_id in st.draw.cards do if card_id == id then same = path end end
	act("sph:drop", nil, { id = target, item = same })
	check("dropping on the current sphere changes nothing", pending == nil and #st.undo == 2)

	patch(function(tree) J.set(J.get(tree, "placements"), "~/two", J.null) end)
	key("u", "u")
	check("a concurrent placement refuses guarded Undo at its control", pending == nil and st.error.control == "undo" and read().placements["/test/two"] == J.null)

	broken_config = true
	H.clock += 20000
	draw()
	flush_probes()
	act("sph:edit", "client")
	act("sph:list", "off|client data")
	local uncertain = st.sheet.result.unknown[1]
	check("a failed config read does not hide the patterns on an unknown checkout",
		st.sheet.kind == "confirm" and uncertain and uncertain.root == "~/two"
			and table.find(uncertain.lists[1].patterns, "mcp:notion") ~= nil and pending == nil)
	act("sph:cancel")
	act("sph:cancel")
	patch(function(tree) J.set(tree, "owner", "hand") end)
	main = draw()
	check("a hand-owned file keeps the board but removes drag and writes", st.reason and next(st.draw.cards) == nil and #Fake.by_class(main, "sph-card") > 0)
	act("sph:edit", "client")
	local layer = View.layer(st, R.ctx(roster))
	check("the read-only sphere sheet has no Save or Delete", Fake.by_key(layer, "save") == nil and Fake.by_key(layer, "delete") == nil)
	act("sph:delete")
	check("a stale Delete cannot write a hand-owned file", pending == nil and read().spheres[1].name == "client")

	act("sph:cancel")
	act("sph:done")
	broken_config = false
	H.files[FILE] = [[{"version":2,"owner":"tools","spheres":[{"name":"plain"}],"editors":{"simul":{"seeded":1}}}]]
	Store.forget()
	roster.raw_repo_projects = { { n = "discovered", c = "/test/discovered" } }
	main = act("sph:open")
	st = Mode.get(roster.ui)
	check("the repository list starts folded", Fake.by_key(main, "repos") == nil)
	main = key("/", "/")
	main = send_click(main, "Pick discovered")
	main = key("escape")
	check("a repository picked during Find stays visible", #st.picks == 1 and Fake.by_key(main, "repos") ~= nil)
	main = send_click(main, "Fold 1 repository")
	check("explicit fold drops the newly hidden repository pick", #st.picks == 0 and Fake.by_key(main, "repos") == nil)
	send_click(main, "Pick one")
	act("sph:to", "plain")
	check("moving with no prior deny does not ask before the probes finish", not st.sheet and pending)
	persist()
	act("sph:done")

	-- A project entry the CLI reports stops every write, and the editor names its field.
	for _, case in {
		{ "[]", "invalid_projects", "/projects" },
		{ "null", "invalid_projects", "/projects" },
		{ '{"relative/a":{}}', "invalid_project_path", "/projects/relative~1a" },
		{ '{"~/one":null}', "invalid_project", "/projects/~0~1one" },
		{ '{"~/one":{"deny":"free"}}', "unknown_list", "/projects/~0~1one/deny" },
		{ '{"~/one":{"deny":["free","gone"]}}', "unknown_list", "/projects/~0~1one/deny/1" },
		{ '{"~/one":{"bundles":"~/bundle"}}', "invalid_bundle", "/projects/~0~1one/bundles" },
		{ '{"~/one":{"bundles":["~/bundle","relative"]}}', "invalid_bundle", "/projects/~0~1one/bundles/1" },
	} do
		local text = [[{"version":2,"owner":"tools","spheres":[{"name":"plain"}],"lists":{"free":{"items":[]}},"projects":]]
			.. case[1] .. [[,"editors":{"simul":{"seeded":1}}}]]
		H.files[FILE] = text
		Store.forget()
		local problems = read().problems
		check("the reader reports " .. case[3] .. " for projects " .. case[1],
			#problems == 1 and problems[1].code == case[2] and problems[1].at == case[3])
		act("sph:open")
		st = Mode.get(roster.ui)
		check("Edit spheres names " .. case[3], st.reason ~= nil and string.sub(st.reason, -#case[3]) == case[3])
		act("sph:edit", "plain")
		act("sph:discover", "git")
		check("and leaves the file unchanged", pending == nil and H.files[FILE] == text)
		act("sph:cancel")
		act("sph:done")
	end
	H.files[FILE] = [[{"version":2,"spheres":[],"lists":{"free":{}},
		"projects":{"~/empty":{},"/test/one/":{"deny":["free"],"bundles":["~/bundle"]},"~/two":{"deny":[],"bundles":[],"other":1}}}]]
	check("valid project entries have no problem", #read().problems == 0 and #read().projects == 1)

	-- One checkout has two agents; Focus can show the other. The linked
	-- worktree has its own placement, not a placement on the main checkout.
	local active, primary, common = "/test/linked", "/test/right", "/test/right/.git"
	H.files[active .. "/.git"] = "gitdir: " .. common .. "/worktrees/linked\n"
	H.files[common .. "/worktrees/linked/commondir"] = "../..\n"
	path_aliases["/test/client-link"] = active
	H.files[FILE] = [[{"version":2,"owner":"tools","spheres":[
		{"name":"client","projects_folder":"~/client-link","deny":["client data"]},
		{"name":"plain"},{"name":"destination"}],
		"placements":{"~/linked":"plain"},"lists":{"client data":{"items":["mcp:notion"]}},
		"editors":{"simul":{"seeded":1}}}]]
	Store.forget()
	local agents = {}
	for i, path in { "/test/wrong", "/test/wrong", active } do
		local agent = table.clone(sample.list.agents[8])
		agent.pane, agent.project, agent.cwd, agent.home = 200 + i, "app", path, if path == active then primary else nil
		table.insert(agents, agent)
	end
	local with_agents = table.clone(list)
	with_agents.agents = agents
	R.adopt(roster, with_agents, now)
	roster.ui.view = "agents"
	local hooks = { api = H.tern, confirm = function() end, refresh = R.refilter }
	assert(Close.hold(roster, { kind = "close", pane = 201 }, 201, hooks))
	local function menu_pick(path)
		return act("sph:pick-open", #path .. ":" .. path .. "app")
	end
	menu_pick("/test/stale")
	st = Mode.get(roster.ui)
	check("a menu path that has gone never picks a project by name alone", #st.picks == 0)
	main = menu_pick(primary)
	flush_probes()
	local chosen = st.snap.by_id[st.picks[1]]
	check("the menu keeps the explicit primary checkout even with live worktrees",
		chosen and chosen.root == primary)
	main = menu_pick(active)
	chosen = st.snap.by_id[st.picks[1]]
	check("the menu picks the explicit non-primary checkout even when another checkout has more agents",
		chosen and chosen.root == active and chosen.primary == primary and chosen.root ~= chosen.primary)
	check("Auto is available for the active worktree's placement", Fake.by_key(draw(), "to:~") ~= nil)
	installed = { mismatched }
	act("sph:to", "destination")
	check("an incompatible Spheres at Apply keeps the pick and never starts a write",
		pending == nil and st.error and st.error.text == "Update Spheres" and #st.picks == 1 and read().placements[active] == "plain")
	installed = { compatible }
	act("sph:to", "destination")
	persist()
	check("Move updates the active worktree's existing placement", read().placements[active] == "destination" and read().placements[primary] == nil)
	menu_pick(active)
	act("sph:to", "~")
	persist()
	check("Auto clears the active worktree's existing placement", read().placements[active] == nil)

	act("sph:edit", "client")
	H.block.key(roster, { name = "z", meta = true }, H.cx)
	check("a sphere sheet does not undo an agent close", Close.held(roster, 201))
	act("sph:list", "off|client data")
	local again = st.sheet and st.sheet.result
	check("turning Off a deny on a symlinked projects folder asks", again and again.status == "opened" and pending == nil)
	act("sph:cancel")
	act("sph:cancel")
	assert(H.block.key(roster, { name = "z", meta = true }, H.cx))
	check("Command-Z on the board undoes the pending agent close", not Close.held(roster, 201))

	for _, source in { "folder auto-add", "placement" } do
		patch(function(tree)
			local sphere = J.get(tree, "spheres").items[1]
			J.set(sphere, "projects_folder", nil)
			J.set(sphere, "auto_adds", if source == "folder auto-add" then J.decode(' [{"kind":"folder","value":"~/client-link"}] ') else nil)
			J.set(tree, "placements", if source == "placement" then J.decode('{"~/client-link":"client"}') else nil)
		end)
		draw()
		flush_probes()
		act("sph:edit", "client")
		act("sph:list", "off|client data")
		local opened = st.sheet and st.sheet.result
		check("turning Off a deny matched by a symlinked " .. source .. " asks", opened and opened.status == "opened" and pending == nil)
		act("sph:cancel")
		act("sph:cancel")
	end

	patch(function(tree)
		local sphere = J.get(tree, "spheres").items[1]
		J.set(sphere, "projects_folder", "~/unknown-policy-path")
		J.set(tree, "placements", nil)
	end)
	path_aliases["/test/unknown-policy-path"] = false
	draw()
	flush_probes()
	act("sph:edit", "client")
	act("sph:list", "off|client data")
	check("an unresolved policy path is uncertain instead of safe",
		st.sheet and st.sheet.result and st.sheet.result.status == "uncertain" and pending == nil)
	act("sph:cancel")
	act("sph:cancel")
	act("sph:done")

	local function scene(source, places, placement)
		local override = table.clone(list)
		override.places, override.focus = places, nil
		R.adopt(roster, override, now)
		roster.raw_repo_projects, roster.repo_projects = nil, nil
		H.files[FILE] = '{"version":2,"owner":"tools","spheres":[{"name":"client","deny":["client data"],' .. source
			.. '},{"name":"destination"}],"lists":{"client data":{"items":["mcp:notion"]}},"editors":{"simul":{"seeded":1}},'
			.. '"placements":' .. (placement or '{}') .. '}'
		Store.forget()
		act("sph:open")
		st = Mode.get(roster.ui)
		flush_probes()
	end
	local function turn_off()
		act("sph:edit", "client")
		act("sph:list", "off|client data")
		return st.sheet and st.sheet.result
	end
	local function leave()
		while st.sheet do act("sph:cancel") end
		act("sph:done")
	end
	local other = "/test/old-checkout"
	local policy = "/test/deny-link"
	path_aliases[policy] = "/test/old-deny-folder"
	scene('"projects_folder":"~/deny-link"', { { name = "one", cwd = other } })
	path_aliases[policy] = other
	st.real.until_at[policy] = H.clock
	delay["--folders"] = true
	local stale = turn_off()
	check("the expired path waits before it can write", stale == nil and pending == nil and st.busy == "list:client data")
	preflight_deadline()
	stale = st.sheet.result
	check("an expired policy path does not prove that a deny will stay closed", stale and stale.status == "uncertain" and pending == nil)
	finish_paths()
	leave()

	path_aliases[policy] = "/test/old-deny-folder"
	scene('"projects_folder":"~/deny-link"', { { name = "one", cwd = other } })
	path_aliases[policy] = other
	local retargeted = turn_off()
	check("preflight follows a retargeted policy link even inside the cache lifetime",
		st.real.until_at[policy] > H.clock and st.real.values[policy] ~= other
			and retargeted and retargeted.status == "opened" and pending == nil)
	leave()

	local alias_rule = "/test/rule-alias"
	path_aliases[alias_rule] = other
	scene('"projects_folder":"~/rule-alias"', { { name = "one", cwd = other } })
	check("a symlinked projects folder supplies board membership", st.snap.cards[1].group == "client")
	leave()
	scene('"auto_adds":[{"kind":"folder","value":"~/rule-alias"}]', { { name = "one", cwd = other } })
	send_click(draw(), "Pick old-checkout")
	local card = st.snap.by_id[st.picks[1]]
	local rule = Mode.card_signals(st, card)[1]
	check("a symlinked auto-add supplies membership and retains the raw value for Remove",
		card.group == "client" and rule.wins and rule.add.value == alias_rule)
	act("sph:signal", card.id .. "|" .. rule.id)
	check("Remove previews the checkout that matched through a symlink",
		Mode.preview(st).count == 1 and Mode.preview(st).moves[card.id] == Mode.OTHER)
	leave()

	for _, kind in { "remote", "marker" } do
		local root = "/test/changed-" .. kind
		local value = if kind == "remote" then "github.com/clients/*" else "kata:client"
		scene('"auto_adds":[{"kind":"' .. kind .. '","value":"' .. value .. '"}]', { { name = "one", cwd = root } })
		if kind == "remote" then remote_config[root] = "https://github.com/clients/app.git" else kata_names[root] = "client" end
		delay.signals = true
		local waiting = turn_off()
		local layer = View.layer(st, R.ctx(roster))
		check("the tapped list shows its spinner and waits for fresh " .. kind .. " facts",
			waiting == nil and pending == nil and Fake.by_key(Fake.by_key(layer, "list-" .. Mode.segment("client data")), "wait") ~= nil)
		finish_paths()
		local refreshed = st.sheet.result
		check("preflight detects a new " .. kind .. " before the cached result expires",
			refreshed and refreshed.status == "opened" and pending == nil)
		leave()
	end

	local older = "/test/older-checkout"
	local scope = "/test/denied"
	scene('"projects_folder":"' .. scope .. '"', { { name = "one", cwd = older } })
	path_aliases[older] = scope
	st.real.until_at[older] = H.clock
	delay["--folders"] = true
	stale = turn_off()
	preflight_deadline()
	stale = st.sheet.result
	check("an expired checkout anchor does not prove that a deny will stay closed",
		stale and stale.status == "uncertain" and stale.unknown[1] and stale.unknown[1].root == "~/older-checkout" and pending == nil)
	finish_paths()
	leave()

	local shared, first, second = "/test/shared", "/test/shared/first", "/test/shared/second"
	H.files[shared .. "/.git"] = ""
	H.files[shared .. "/.obsidian"] = ""
	delay["--markers"] = true
	scene('"auto_adds":[{"kind":"marker","value":".obsidian"}]', { { name = "first", cwd = first }, { name = "second", cwd = second } })
	local marker = turn_off()
	preflight_deadline()
	marker = st.sheet.result
	check("every anchor in a shared checkout keeps its unresolved marker",
		st.snap.by_path[first].markers_pending and st.snap.by_path[second].markers_pending
			and marker and marker.status == "uncertain" and pending == nil)
	finish_paths()
	act("sph:cancel")
	act("sph:cancel")
	local stable_markers = st.snap
	delay["--markers"] = true
	H.clock += Store.PATH_MS
	draw()
	flush_probes()
	check("the board keeps unchanged marker results while they refresh", st.snap == stable_markers)
	finish_paths()
	leave()

	local worktree, main_root, main_link = "/test/worktree", "/test/main", "/test/main-link"
	local worktree_sub = worktree .. "/src"
	scene('"projects_folder":"~/main/src"', { { name = "one", cwd = worktree_sub } })
	H.files[worktree .. "/.git"] = "gitdir: " .. main_link .. "/.git/worktrees/w\n"
	H.files[main_link .. "/.git/worktrees/w/commondir"] = "../..\n"
	path_aliases[main_link] = main_root
	path_aliases[main_link .. "/src"] = main_root .. "/src"
	delay["--folders"] = true
	patch(function(tree) J.set(J.get(tree, "editors"), "probe", J.obj()) end)
	draw()
	flush_probes()
	local unresolved = turn_off()
	preflight_deadline()
	unresolved = st.sheet.result
	check("consent is uncertain while the git-derived path is still pending",
		st.snap.by_path[worktree_sub].path_unknown and unresolved and unresolved.status == "uncertain" and pending == nil)
	finish_paths()
	act("sph:cancel")
	act("sph:cancel")
	local linked = st.snap.by_path[worktree_sub]
	local inherited = turn_off()
	check("a git-derived primary and its anchor resolve through symbolic links",
		linked.primary == main_root and linked.facts.anchors[2] == main_root .. "/src"
			and inherited and inherited.status == "opened" and pending == nil)
	leave()

	-- An ovnfs checkout of a linked worktree is placed by the primary checkout, as the worktree is.
	local copy = "/test/checkouts/side"
	H.files[worktree], H.files[copy .. "/.git"] = "", "gitdir: /test/.local/state/ovnfs/git/side\n"
	H.files["/test/.local/state/ovnfs/state.json"] = '{"bases":[{"id":"b","dir":"' .. worktree .. '"}],"checkouts":[{"name":"side","base":"b"}]}'
	local decode = H.tern.json.decode
	H.tern.json.decode = function(body) return J.decode(body) or decode(body) end
	scene('"projects_folder":"~/main"', { { name = "side", cwd = copy } })
	flush_probes()
	finish_paths()
	draw()
	flush_probes()
	local side
	local function card_of_copy()
		side = nil
		for _, card in st.snap.cards do if card.path == copy then side = card end end
		return side
	end
	check("a card of a checkout that is not read yet takes no write", card_of_copy() and side.path_unknown and side.incomplete == true)
	mount_answers = true
	-- The retry after a stall waits for its pause; only then does the card change by itself.
	H.clock += 6000
	for at = #H.timers, 1, -1 do
		if H.timers[at].ms == 5000 then table.remove(H.timers, at).fn() end
	end
	for _ = 1, 4 do flush_probes(); finish_paths() end
	card_of_copy()
	check("the card is complete once the checkout is read", side and not side.path_unknown and not side.incomplete)
	check("an ovnfs checkout's card is keyed by the primary checkout of its source", side.root == copy
		and side.primary == main_root and side.group == "client")
	H.tern.json.decode = decode
	leave()

	-- A sphere says "0 projects" only once the scan and the remotes are in.
	local function count_of(name)
		return Fake.by_key(Fake.by_key(Fake.by_key(draw(), "g-" .. name), "fold"), "count").p.text
	end
	local cloned = "/test/just-cloned"
	remote_config[cloned] = "https://github.com/fresh/app.git"
	local by_remote = '"auto_adds":[{"kind":"remote","value":"github.com/fresh/*"}]'
	local read_rows, unread = InventoryHost.read, { gaps = {}, history = {}, host = "fixture", pending = true, unread = true }
	local none, no_paths = {}, {}
	InventoryHost.read = function() return none, no_paths, unread end
	scene(by_remote, { { name = "one", cwd = cloned } })
	check("no sphere shows a project count before the first scan", count_of("client") == "…" and count_of("destination") == "…")
	act("sph:new")
	type_in("folder", "~/new")
	check("New sphere also waits for the first scan",
		Fake.text(Fake.by_key(View.layer(st, R.ctx(roster)), "joins")) == "Checking this folder…")
	key("escape")
	InventoryHost.read = read_rows
	delay.signals = true
	draw()
	flush_probes()
	check("a sphere that takes a remote waits for the remotes, and one without auto-adds is empty",
		count_of("client") == "…" and count_of("destination") == "0 projects")
	finish_paths()
	check("the count follows the remotes", count_of("client") == "1 project" and count_of("destination") == "0 projects")
	leave()

	do
		local function count() return Fake.text(Fake.by_key(View.layer(st, R.ctx(roster)), "joins")) end
		local checkout, link = "/test/linked-checkout", "/tmp/source"
		path_aliases[checkout], path_aliases[link] = "/private/tmp/source/app", "/private/tmp/source"
		delay.path = checkout
		scene('"projects_folder":"~/elsewhere"', { { name = "app", cwd = checkout } })
		check("a folder sphere cannot claim zero before the checkout link resolves", count_of("client") == "…")
		act("sph:new")
		type_in("folder", link)
		check("a resolved folder waits for the checkout link", count() == "Checking this folder…")
		finish_paths()
		check("the count uses the physical folder on both sides", count() == "1 project joins this sphere")
		path_aliases[checkout] = "/test/elsewhere/app"
		H.clock += Store.PATH_MS
		delay.path = checkout
		draw()
		flush_probes()
		check("a count never uses the previous checkout while its link is checked", count() == "Checking this folder…")
		finish_paths()
		check("a retargeted checkout leaves the preview", count() == "No project joins yet")
		leave()
		path_aliases[checkout], path_aliases[link] = nil, nil
	end

	local from_archive, from_past = "/test/other/archive", "/test/other/past"
	Archive.set({ { file = "/tmp/archive-only.jsonl", at = now, cwd = from_archive, title = "Archive only" } })
	Past.set({ [from_past] = { { file = "/tmp/claimed.jsonl", at = now, title = "Claimed", cwd = from_past } } })
	Past.claim("/tmp/claimed.jsonl", now + 60)
	scene('"projects_folder":"~/other"', {})
	local history = turn_off()
	local keys = history and history.lists[1] and history.lists[1].items[1].keys
	check("access includes archive-only and claimed Past checkouts even without repository cards",
		#st.snap.cards == 0 and keys and table.find(keys, "~/other/archive") and table.find(keys, "~/other/past"))
	leave()

	local placed, alias = "/test/placed", "/test/place-link"
	path_aliases[alias] = placed
	scene('"projects_folder":"~/none"', { { name = "one", cwd = placed } }, '{"~/place-link":"client"}')
	main = send_click(draw(), "Pick placed")
	check("a symbolic link placement is visible on the checkout card", Fake.by_key(main, "to:~") ~= nil)
	act("sph:to", "destination")
	if st.sheet then act("sph:confirm") end
	persist()
	local placements = J.get(J.decode(H.files[FILE]), "placements")
	check("Move updates an aliased placement without adding a second key",
		#placements.keys == 1 and J.get(placements, "~/place-link") == "destination")
	key("u", "u")
	if st.sheet then act("sph:confirm") end
	persist()
	placements = J.get(J.decode(H.files[FILE]), "placements")
	check("Undo restores the original key spelling and value", #placements.keys == 1 and J.get(placements, "~/place-link") == "client")

	act("sph:edit", "client")
	local layer = View.layer(st, R.ctx(roster))
	local off = Fake.by_key(layer, "off")
	check("an unfocused edit sheet leaves the list mode buttons under the finger", Fake.by_key(off, "editor") == nil)
	H.block.event(roster, { ev = "action", id = Fake.event_id(layer, off, "layer"), act = "sph:list", value = "off|client data" }, H.cx)
	flush_probes()
	check("tapping Off asks before it lifts the deny, without focusing a name field",
		st.sheet.kind == "confirm" and st.sheet.job.back.focus == nil and pending == nil)
	act("sph:cancel")
	layer = View.layer(st, R.ctx(roster))
	focus_node(layer, Fake.by_key(layer, "field"), "layer")
	layer = View.layer(st, R.ctx(roster))
	check("after a name tap the list buttons preserve that typing field", Fake.by_key(Fake.by_key(layer, "off"), "editor") ~= nil)
	leave()

	local many = J.obj()
	for i = 1, 599 do J.set(many, "~/unrelated-" .. i, "destination") end
	J.set(many, "~/place-link", "client")
	scene('"projects_folder":"~/none"', { { name = "one", cwd = placed } }, J.encode(many))
	send_click(draw(), "Pick placed")
	delay["--folders"] = true
	act("sph:to", "destination")
	check("large placement checks start one batch without writing", #deferred == 1 and pending == nil)
	table.remove(deferred, 1)()
	flush_probes()
	check("Move waits for the next placement batch", #deferred == 1 and pending == nil)
	preflight_deadline()
	finish_paths()
	check("the whole placement check shares one deadline and a late batch cannot write",
		st.busy == nil and pending == nil and read().placements[alias] == "client")

	act("sph:to", "destination")
	if st.sheet then act("sph:confirm") end
	persist()
	placements = J.get(J.decode(H.files[FILE]), "placements")
	check("Move updates its alias with 600 placement keys", #placements.keys == 600 and J.get(placements, "~/place-link") == "destination")
	send_click(draw(), "Pick placed")
	act("sph:to", Mode.AUTO)
	if st.sheet then act("sph:confirm") end
	persist()
	J.del(many, "~/place-link")
	placements = J.get(J.decode(H.files[FILE]), "placements")
	check("Auto clears its alias and leaves all 599 other placements intact", J.encode(placements) == J.encode(many))

	-- The window has stopped publishing but its last list still serves the phone.
	-- The host must derive the display groups without rematching a remote pane.
	leave()
	local snapshot = table.clone(list)
	snapshot.focus_spheres_file = [[{"version":2,"owner":"tools","spheres":[{"name":"old"}],"placements":{"~/linked":"old","~/orphan":"old"},"editors":{"simul":{"seeded":1}}}]]
	snapshot.focus_home = "/test"
	snapshot.places = { { name = "orphan", cwd = "/test/orphan" } }
	snapshot.folder_spheres = { ["/test/orphan"] = { "old" } }
	local local_agent, remote_agent = table.clone(agents[3]), table.clone(agents[3])
	local_agent.project, local_agent.spheres, local_agent.sphere_local = "linked", { "old" }, true
	remote_agent.project, remote_agent.pane, remote_agent.spheres, remote_agent.sphere_local = "remote", 320, {}, nil
	snapshot.agents = { local_agent, remote_agent }
	H.files[FILE] = snapshot.focus_spheres_file
	Store.forget()
	R.adopt(roster, snapshot, now)
	act("sph:open")
	local mode = Mode.get(roster.ui)
	act("sph:edit", "old")
	local edit = View.layer(mode, R.ctx(roster))
	local field = Fake.by_key(edit, "field")
	H.block.event(roster, { ev = "edit", id = Fake.event_id(edit, field, "layer"), from = 0, to = 3, text = "renamed", cursor = 7 }, H.cx)
	key("enter")
	persist()
	key("escape")
	act("sph:done")
	R.look(roster)
	local ctx = R.ctx(roster)
	local Projects = require("../../lib/v_projects")
	local Model = require("../../lib/model")
	local groups = {}
	for _, project in Model.projects(ctx.list, now) do groups[project.name] = Projects.sphere_for(ctx, project) end
	check("with no window poll, a rename regroups a local worktree and a project without agents",
		groups.linked == "renamed" and groups.orphan == "renamed")
	check("the host never applies its policy to a remote pane with the same path", groups.remote == nil)
	check("regrouping does not rewrite the last window snapshot", roster.list == snapshot and local_agent.spheres[1] == "old")

	-- A fresh file and editor: /test/one is in `held` by its projects folder
	-- alone, so another folder lifts the deny.
	H.files[FILE] = [[{"version":2,"owner":"tools","spheres":[{"name":"held","projects_folder":"/test/one","deny":["client data"]}],
		"lists":{"client data":{"items":["mcp:notion"]}}}]]
	Store.forget()
	Mode.forget()
	R.adopt(roster, list, now)
	roster.ui.view = "projects"
	act("sph:open")
	st = Mode.get(roster.ui)
	local function type_over(key_name, text)
		local layer = View.layer(st, R.ctx(roster))
		local node = Fake.by_key(layer, key_name)
		local id = Fake.event_id(layer, node, "layer")
		H.block.event(roster, { ev = "focus", id = id }, H.cx)
		H.block.event(roster, { ev = "edit", id = id, from = 0, to = #node.p.text, text = text, cursor = #text }, H.cx)
		flush_probes()
	end

	for _, typed in { { "auto", "~/two" }, { "auto", "nonsense!" }, { "add", "skill:x" } } do
		act("sph:edit", "held")
		type_over(typed[1], typed[2])
		act("sph:kit")
		check("View in Kit does not drop a typed " .. typed[2],
			Mode.kit_link(st) == nil and Mode.get(roster.ui) == st and st.sheet and st.sheet.kind == "edit" and pending == nil)
		st.sheet = nil
	end

	act("sph:edit", "held")
	type_over("folder", "~/elsewhere")
	key("enter")
	check("a typed folder that lifts a deny asks", st.sheet.kind == "confirm" and pending == nil)
	act("sph:cancel")
	check("closing the question keeps the typed folder to edit", st.sheet.kind == "edit" and st.sheet.folder.text == "~/elsewhere")
	act("sph:cancel")
	check("the first close after that closes the sheet and does not ask again",
		st.sheet == nil and pending == nil and read().spheres[1].projects_folder == "/test/one")

	act("sph:edit", "held")
	type_over("folder", "~/elsewhere")
	key("enter")
	act("sph:cancel")
	type_over("add", "skill:kept")
	act("sph:cancel")
	check("the close after a question drops only what it named", pending ~= nil)
	persist()
	check("and applies the other typed values", st.sheet == nil and read().spheres[1].projects_folder == "/test/one"
		and table.find(read().lists["client data"].items, "skill:kept") ~= nil)

	-- One close writes an item and a folder: the question is about the folder.
	for _, case in { { "mcp:slack", "/test/one" }, { "mcp:teams", "~/elsewhere" } } do
		local item, folder = case[1], case[2]
		act("sph:edit", "held")
		type_over("add", item)
		type_over("folder", "~/elsewhere")
		act("sph:cancel")
		check("a close that would lift a deny asks for " .. item, st.sheet.kind == "confirm" and pending == nil)
		act("sph:cancel")
		type_over("folder", folder)
		act("sph:cancel")
		check("the item typed beside the refused folder is written: " .. item, pending ~= nil)
		persist()
		check("and the folder stays: " .. item, st.sheet == nil and read().spheres[1].projects_folder == "/test/one"
			and table.find(read().lists["client data"].items, item) ~= nil)
	end

	-- A rename in Edit spheres keeps the sphere chosen in this roster.
	do
		while st and st.sheet do act("sph:cancel") end
		act("sph:done")
		H.files[FILE] = FIXTURE
		Store.forget()
		local shown = table.clone(list)
		shown.focus, shown.focus_spheres_file, shown.focus_home = { view = nil }, FIXTURE, "/test"
		R.adopt(roster, shown, now)
		roster.focus_override = { spheres = { "lab", "notes" } }
		draw()
		roster.focus_ended = { override = { all = true, before = { "notes" } } }
		roster.ui.view = "projects"
		act("sph:open")
		st = Mode.get(roster.ui)
		flush_probes()
		act("sph:edit", "notes")
		type_in("field", "journal")
		key("enter")
		persist()
		check("until a list reads the renamed file the old name stays chosen",
			table.concat(roster.focus_override.spheres, ",") == "lab,notes")
		local after = table.clone(shown)
		after.focus_spheres_file = H.files[FILE]
		R.adopt(roster, after, now)
		draw()
		check("a rename keeps the sphere chosen and remembered",
			table.concat(roster.focus_override.spheres, ",") == "lab,journal" and roster.focus_ended.override.before[1] == "journal")
	end

	-- The roster's folder memberships resolve a worktree's main checkout too.
	do
		H.files["/test/wts/feature/.git"] = "gitdir: /test/Code/app/.git/worktrees/feature\n"
		path_aliases["/test/Code/app"] = "/test/code/app"
		local shown = table.clone(list)
		shown.agents, shown.places, shown.folder_spheres = {}, {}, nil
		shown.focus_home = "/test"
		shown.focus_spheres_file = '{"version":2,"spheres":[{"name":"work","projects_folder":"/test/code"}]}'
		local viewer = { list = shown, focus_view = {} }
		local V = require("../../lib/focus_view")
		local layers = { repos = { { n = "feature", c = "/test/wts/feature" } } }
		V.prepare(viewer, {}, layers)
		V.prepare(viewer, {}, layers)
		check("a worktree's main checkout matches its sphere by the name on disk",
			viewer.focus_folders.folders["/test/wts/feature"][1] == "work")
	end

	-- An auto-add that moves a card goes to the draft. The other typed values apply.
	local function held(adds, extra)
		H.files[FILE] = [[{"version":2,"owner":"tools","spheres":[{"name":"held","auto_adds":[]] .. adds .. "]" .. (extra or "")
			.. [[}],"lists":{"free":{"items":["mcp:a","mcp:b","mcp:c"]}}}]]
		Store.forget()
		Mode.forget()
		act("sph:open")
		st = Mode.get(roster.ui)
		act("sph:edit", "held")
	end
	local function folders(...)
		local out = {}
		for _, path in { ... } do table.insert(out, '{"kind":"folder","value":"' .. path .. '"}') end
		return table.concat(out, ",")
	end
	local function adds()
		local out = {}
		for _, add in read().spheres[1].auto_adds do table.insert(out, add.value) end
		return table.concat(out, " ")
	end
	local function items() return table.concat(read().lists.free.items, " ") end

	-- The typed rule is not yet among the board's known paths.
	do
		local link = "/test/typed-link"
		path_aliases[link] = "/test/two"
		held("")
		type_over("auto", "~/typed-link")
		delay.path = link
		key("enter")
		check("a folder auto-add waits for its link before it can move a project", st.busy == "auto" and pending == nil)
		finish_paths()
		check("a linked folder that moves a project opens the draft without writing",
			st.sheet == nil and st.draft and Mode.preview(st).count == 1 and pending == nil and adds() == "")
		key("escape")

		local pin = "/test/other-pin"
		path_aliases[pin] = "/test/two"
		held("")
		patch(function(tree) J.set(tree, "placements", J.decode('{"~/other-pin":null}')) end)
		draw()
		flush_probes()
		path_aliases[pin], st.real.until_at[pin], delay.path = "/test/unrelated", 0, pin
		type_over("auto", "~/typed-link")
		key("enter")
		check("an old pin cannot let a moving auto-add skip its draft", pending == nil and st.draft and Mode.preview(st).pending)
		finish_paths()
		check("the draft counts the project once the pin moves away", Mode.preview(st).count == 1 and adds() == "")
		key("escape")
		path_aliases[pin] = nil

		held("")
		type_over("auto", "~/typed-link")
		type_over("field", "renamed")
		delay.path = link
		act("sph:cancel")
		check("a typed auto-add waits for the rename", pending ~= nil and st.draft == nil)
		persist()
		flush_probes()
		local apply = Fake.by_key(draw(), "apply")
		check("a draft on a renamed sphere offers no zero or Apply while its path is unknown",
			st.draft.target == "renamed" and Fake.text(apply) == "Auto-add · …" and not Fake.act(apply))
		key("enter")
		check("Return cannot apply the pending rule", pending == nil and adds() == "")
		finish_paths()
		check("the link moves the project to the renamed sphere",
			Mode.preview(st).count == 1 and Mode.preview(st).groups.renamed)
		path_aliases[link] = "/test/elsewhere"
		H.clock += Store.PATH_MS
		delay.path = link
		draw()
		flush_probes()
		check("an expired draft waits for a new answer", Mode.preview(st).pending)
		finish_paths()
		check("the draft loses the project after the link moves", Mode.preview(st).count == 0 and not Mode.preview(st).pending)
		key("escape")
		path_aliases[link] = nil
	end

	held("", [=[,"projects_folder":"~/before"]=])
	type_over("folder", "~/after")
	key("enter")
	type_over("folder", "~/before")
	type_over("auto", "")
	persist()
	flush_probes()
	check("leaving a folder retyped during its write queues that new edit",
		pending ~= nil and read().spheres[1].projects_folder == "~/after" and st.sheet.folder.text == "~/before")
	persist()
	check("the second write restores the retyped folder", read().spheres[1].projects_folder == "~/before")

	held(folders("~/two"))
	type_over("add", "mcp:typed")
	type_over("folder", "~/newf")
	act("sph:auto-remove", "folder|/test/two")
	check("a moving auto-add waits for the other values", st.draft == nil and pending ~= nil)
	persist()
	check("and the typed folder and item apply", st.sheet == nil and st.draft
		and read().spheres[1].projects_folder == "~/newf" and items() == "mcp:a mcp:b mcp:c mcp:typed")

	held(folders("~/two"))
	type_over("auto", "~/other")
	act("sph:auto-remove", "folder|/test/two")
	check("a second typed auto-add keeps the sheet and says so", st.sheet and st.sheet.kind == "edit" and st.draft == nil
		and st.error.control == "auto" and st.sheet.auto.text == "~/other" and pending == nil)

	held(folders("~/two"))
	type_over("add", "nonsense")
	act("sph:auto-remove", "folder|/test/two")
	check("a field that does not pass leaves no draft behind the sheet", st.sheet and st.sheet.kind == "edit"
		and st.draft == nil and st.error.control == "item:free" and pending == nil)

	-- Another sphere holds the typed folder: the write refuses it each time.
	held(folders("~/two"), [[},{"name":"other","projects_folder":"~/taken"]])
	type_over("folder", "~/taken")
	for _ = 1, 2 do act("sph:auto-remove", "folder|/test/two") end
	check("the x pressed again after a refused write keeps the typed folder", st.sheet and st.sheet.kind == "edit"
		and st.sheet.folder.text == "~/taken" and pending == nil)

	check("a refused write leaves no draft behind the sheet", st.draft == nil)
	held("", [[},{"name":"other","projects_folder":"~/taken"]])
	type_over("auto", "~/two")
	type_over("folder", "~/taken")
	act("sph:cancel")
	check("a refused close keeps the auto-add in its field, not on the board",
		st.sheet and st.sheet.auto.text == "~/two" and st.draft == nil and pending == nil)
	act("sph:cancel")
	check("dropping the refused close leaves no auto-add draft", not st.sheet and not st.draft and adds() == "")

	-- The links of a typed projects folder are followed before the write.
	path_aliases["/test/taken-link"], path_aliases["/test/home-link"] = "/test/taken", "/test"
	path_aliases["/test/free-link"], path_aliases["/test/loop"] = "/test/free", false
	for _, link in { "~/taken-link", "~/home-link", "~/loop" } do
		held("", [[},{"name":"other","projects_folder":"~/taken"]])
		type_over("folder", link)
		key("enter")
		check("a typed folder that leads to a folder no sphere can take is refused: " .. link, pending == nil and st.error
			and st.error.control == "folder" and st.sheet.folder.text == link and read().spheres[1].projects_folder == nil)
		st.sheet = nil
	end
	held("", [[},{"name":"other","projects_folder":"~/loop"},{"name":"whole","projects_folder":"~/home-link"]])
	type_over("folder", "~/free-link")
	key("enter")
	persist()
	check("a link to a free folder is saved as typed, beside folders written by hand",
		read().spheres[1].projects_folder == "~/free-link" and read().spheres[3].projects_folder == "~/home-link")
	held("", [=[,"projects_folder":"~/home-link"]=])
	type_over("field", "kept")
	key("enter")
	persist()
	check("a sphere with a folder written by hand still takes other edits",
		read().spheres[1].name == "kept" and read().spheres[1].projects_folder == "~/home-link")
	-- A folder edit does not follow a placement, which can be in a mount that stands still.
	delay.path = "/test/stalled/app"
	held("")
	patch(function(tree) J.set(tree, "placements", J.decode('{"~/stalled/app":"held"}')) end)
	draw()
	flush_probes()
	type_over("folder", "~/free-link")
	key("enter")
	check("a folder edit does not wait for an unrelated placement in a stalled mount", pending ~= nil and st.error == nil)
	persist()
	check("and saves the folder beside that placement", read().spheres[1].projects_folder == "~/free-link"
		and read().placements["/test/stalled/app"] == "held")
	finish_paths()
	for _, link in { "taken-link", "home-link", "free-link", "loop" } do path_aliases["/test/" .. link] = nil end

	-- The old name typed again while its rename runs is a new draft.
	held("")
	type_over("field", "kept")
	key("enter")
	type_over("field", "held")
	persist()
	check("a name typed during a rename stays in the field", read().spheres[1].name == "kept" and st.sheet.name == "kept"
		and st.sheet.field.text == "held")
	st.sheet = nil

	-- The other value asks first: no draft until that write succeeds.
	held(folders("~/two"), [=[,"projects_folder":"/test/one","deny":["free"]]=])
	type_over("folder", "~/elsewhere")
	act("sph:auto-remove", "folder|/test/two")
	check("a moving auto-add asks for the typed folder first", st.sheet.kind == "confirm" and st.draft == nil)
	act("sph:cancel")
	check("a closed question leaves no draft behind the sheet", st.sheet.kind == "edit" and st.draft == nil)
	type_over("folder", "~/other")
	act("sph:auto-remove", "folder|/test/two")
	act("sph:confirm")
	persist()
	check("the draft comes once the write succeeds", st.sheet == nil and st.draft and st.draft.remove == "held")

	-- A key after esc is not text of the field the close left.
	held("")
	type_over("folder", "~/newf")
	key("escape")
	key("u", "u")
	check("a key while the close writes stays out of the left field", pending ~= nil and st.sheet.folder.text == "~/newf")
	persist()
	check("and the sheet closes with what was typed", st.sheet == nil and read().spheres[1].projects_folder == "~/newf")

	held("")
	type_over("folder", "~/newf")
	key("escape")
	type_over("add", "mcp:back")
	key("u", "u")
	persist()
	check("a key after a return to a field is text again", st.sheet and st.sheet.items.free.text ~= "mcp:back"
		and st.sheet.items.free.text:find("u", 1, true) ~= nil)

	-- Text typed while the closing write runs keeps the sheet.
	held("")
	type_over("field", "kept")
	act("sph:cancel")
	type_over("add", "mcp:later")
	persist()
	check("text typed during the closing write stays in the sheet", st.sheet and st.sheet.kind == "edit"
		and read().spheres[1].name == "kept" and st.sheet.items.free.text == "mcp:later")
	act("sph:cancel")
	persist()
	check("and the next close writes it", st.sheet == nil and items() == "mcp:a mcp:b mcp:c mcp:later")

	held("")
	type_over("add", "mcp:one")
	act("sph:cancel")
	type_over("folder", "~/newf")
	persist()
	check("what the close wrote leaves its field", st.sheet and st.sheet.items.free.text == ""
		and st.sheet.folder.text == "~/newf" and items() == "mcp:a mcp:b mcp:c mcp:one")

	held("")
	act("sph:delete")
	type_over("add", "mcp:lost")
	check("a sphere being deleted takes no text", pending ~= nil and (st.sheet.items.free == nil or st.sheet.items.free.text == ""))
	persist()

	-- Neither path is on the board after deletion. Undo must ask for both
	-- before it retries, even when the folder check has no cached answer.
	held("", [=[,"projects_folder":"~/undo-folder"]=])
	patch(function(tree) J.set(tree, "placements", J.decode('{"~/undo-pin":"held"}')) end)
	draw()
	flush_probes()
	act("sph:delete")
	persist()
	H.clock += Store.PATH_MS
	draw()
	flush_probes()
	check("deletion removes the sphere and its pin", not sphere_named("held") and not read().placements["/test/undo-pin"])
	act("sph:undo")
	persist()
	check("Undo after expiry restores both the projects folder and the pin",
		sphere_named("held").projects_folder == "~/undo-folder" and read().placements["/test/undo-pin"] == "held")

	-- A x names its entry: another writer may have moved it since it was drawn.
	local function tap(title)
		local x = Fake.find(View.layer(st, R.ctx(roster)), function(n) return n.p.title == title end)
		return string.match(Fake.act(x), "^([^=]+)=(.*)$")
	end
	held("")
	local name, value = tap("Remove mcp:b from free")
	patch(function(tree) J.set(J.get(J.get(tree, "lists"), "free"), "items", J.decode('["mcp:b","mcp:c"]')) end)
	act(name, value)
	persist()
	check("the x removes the item it names", items() == "mcp:c")
	act(name, value)
	check("and refuses an item that has gone, by name", pending == nil and st.error.text:find("mcp:b", 1, true) ~= nil)

	held(folders("~/u1", "~/u2", "~/u3"))
	name, value = tap("Remove the auto-add ~/u2")
	patch(function(tree) table.remove(J.get(J.get(tree, "spheres").items[1], "auto_adds").items, 1) end)
	act(name, value)
	persist()
	check("the x removes the auto-add it names", adds() == "/test/u3")
	act(name, value)
	check("and refuses an auto-add that has gone, by name", pending == nil and st.error.text:find("~/u2", 1, true) ~= nil)

	held("", [=[,"bundles":["~/b1","~/b2","~/b3"]]=])
	name, value = tap("Stop using ~/b2")
	patch(function(tree) table.remove(J.get(J.get(tree, "spheres").items[1], "bundles").items, 1) end)
	act(name, value)
	persist()
	check("the x removes the bundle it names", table.concat(read().spheres[1].bundles, " ") == "/test/b3")
	act(name, value)
	check("and refuses a bundle that has gone, by name", pending == nil and st.error.text:find("~/b2", 1, true) ~= nil)

	-- The fields take text while a write runs: its end clears only what it sent.
	for _, field in { { "add", "mcp:first", "mcp:second" }, { "auto", "~/first", "~/second" } } do
		held("")
		type_over(field[1], field[2])
		key("enter")
		type_over(field[1], field[3])
		persist()
		local buf = if field[1] == "add" then st.sheet.items.free else st.sheet.auto
		check("text typed during the write stays in the " .. field[1] .. " field", buf.text == field[3])
		st.sheet = nil
	end

	-- A queued commit keeps the error of the write before it.
	held("", [[},{"name":"other"]])
	type_over("folder", "~/later")
	type_over("field", "kept")
	type_over("add", "")
	patch(function(tree) J.set((node_named(tree, "other")), "projects_folder", "~/later") end)
	pending(true)
	flush_probes()
	persist()
	check("the queued rename keeps the folder's error", st.sheet.name == "kept" and st.error and st.error.control == "folder"
		and st.sheet.folder.text == "~/later")
	st.sheet = nil

	-- A list that goes while its item is typed: the refusal still shows.
	held("")
	type_over("add", "mcp:orphan")
	patch(function(tree) J.del(J.get(tree, "lists"), "free") end)
	draw()
	act("sph:cancel")
	check("the refusal of an item for a list that has gone is drawn", st.sheet and st.error.control == "item:free"
		and #Fake.by_class(View.layer(st, R.ctx(roster)), "sph-error") == 1)
	act("sph:cancel")
	check("and a second close drops it", st.sheet == nil and pending == nil)

	-- The file turns read only while a value is typed.
	held("")
	type_over("add", "mcp:typed")
	type_over("folder", "~/typed-notes")
	patch(function(tree) J.set(tree, "owner", "hand") end)
	draw()
	act("sph:cancel")
	check("the first close of a read-only sheet says what it cannot save", st.sheet and st.error
		and st.error.text:find('projects folder "~/typed-notes"', 1, true) ~= nil
		and st.error.text:find('item for free "mcp:typed"', 1, true) ~= nil and st.error.text:find((string.gsub(st.reason, "%.$", "")), 1, true) ~= nil
		and #Fake.by_class(View.layer(st, R.ctx(roster)), "sph-error") == 1)
	key("escape")
	check("the second close drops it", st.sheet == nil and pending == nil)
	held("")
	patch(function(tree) J.set(tree, "owner", "hand") end)
	draw()
	act("sph:cancel")
	check("a read-only sheet with nothing typed closes at once", st.sheet == nil)

	-- The read-only sheet draws no field, so a key after its warning changes none.
	held("")
	type_over("folder", "~/typed-notes")
	patch(function(tree) J.set(tree, "owner", "hand") end)
	draw()
	act("sph:cancel")
	key("x", "x")
	H.block.event(roster, { ev = "edit", id = "layer.scrim.sheet.body.inner.field", from = 0, to = 4, text = "late", cursor = 4 }, H.cx)
	patch(function(tree) J.set(tree, "owner", "tools") end)
	draw()
	check("a key or late edit on the read-only sheet changes no field", st.sheet and st.sheet.field.text == "held"
		and st.sheet.folder.text == "~/typed-notes")
	patch(function(tree) J.set(tree, "owner", "hand") end)
	draw()
	act("sph:cancel")
	key("x", "x")
	key("escape")
	check("and escape still closes it", st.sheet == nil and pending == nil)

	-- No sphere yet.
	st.tour = 1
	patch(function(tree)
		J.set(tree, "owner", "hand")
		J.set(tree, "spheres", J.arr())
		J.set(tree, "placements", J.decode("{}"))
		J.set(tree, "editors", J.decode('{"simul":{"seeded":1}}'))
	end)
	main = draw()
	local function first(root) return Fake.find(root, function(n) return n.p.title == "No spheres yet" end) end
	check("a read-only file with no spheres says what one is and offers none",
		first(main) ~= nil and first(main).p.text ~= nil and Fake.by_key(main, "new-sphere") == nil)
	patch(function(tree) J.set(tree, "owner", "tools") end)
	main = draw()
	check("the tour waits for the first sphere", not st.tour_drawn)
	act("sph:tour-show")
	check("also when asked for", not st.tour_drawn)
	act(Fake.act(Fake.by_key(main, "new-sphere")))
	check("New sphere asks for a name and a folder, which starts empty with nothing to suggest",
		st.sheet and st.sheet.kind == "new" and st.sheet.folder.text == "")
	key("escape")
	local wider = table.clone(roster.list)
	wider.places = table.clone(wider.places)
	table.insert(wider.places, { name = "b", cwd = "/test/more/b" })
	table.insert(wider.places, { name = "c", cwd = "/test/more/c" })
	wider.rev += 1
	R.adopt(roster, wider, os.time())
	draw()
	flush_probes()
	act("sph:new")
	check("without a projects folder in Settings the folder of most projects is the suggestion, never the home folder", st.sheet.folder.text == "~/more", st.sheet.folder.text)
	key("escape")
	roster.settings.project_root = "~/work"
	draw()
	act("sph:new")
	local function joins() return Fake.text(Fake.by_key(View.layer(st, R.ctx(roster)), "joins")) end
	check("the projects folder of Settings is the suggestion, with the projects that join", st.sheet.folder.text == "~/work" and joins() == "1 project joins this sphere")
	type_over("folder", "~/nowhere")
	check("the count follows the folder", joins() == "No project joins yet")
	-- The board does not know this link: no count until it is followed.
	path_aliases["/test/join-link"], path_aliases["/test/home-link"] = "/test/more", "/test"
	delay["--folders"] = true
	type_over("folder", "~/join-link")
	check("a folder whose links are not followed yet shows no count", joins() == "Checking this folder…", joins())
	finish_paths()
	check("the count follows the link before Create", joins() == "2 projects join this sphere", joins())
	delay["--folders"] = true
	type_over("folder", "~/home-link")
	type_over("folder", "~/not-made-yet")
	table.remove(deferred, 1)()
	check("a late answer for older text does not count for the newer folder", joins() == "Checking this folder…", joins())
	finish_paths()
	check("a folder that does not exist yet has its own count", joins() == "No project joins yet", joins())
	type_over("folder", "~/home-link")
	check("a link to the home folder says why", string.find(joins(), "home folder", 1, true) ~= nil, joins())
	-- An expired answer is no count, also when the check that follows times out.
	path_aliases["/test/moved-link"] = "/test/more"
	type_over("folder", "~/moved-link")
	check("a link has its count while its answer is fresh", joins() == "2 projects join this sphere", joins())
	path_aliases["/test/moved-link"] = "/test"
	H.clock += Store.PATH_MS
	check("an expired answer shows no count", joins() == "Checking this folder…", joins())
	delay.lost = true
	draw()
	flush_probes()
	check("a check that times out does not bring the old count back", joins() == "Checking this folder…", joins())
	delay.lost = nil
	H.clock += Store.PATH_MS
	draw()
	flush_probes()
	check("the next check follows the moved link", string.find(joins(), "home folder", 1, true) ~= nil, joins())
	path_aliases["/test/moved-link"] = nil
	-- The link moves after its count: the write follows it again.
	type_over("folder", "~/join-link")
	path_aliases["/test/join-link"] = "/test"
	type_over("field", "studio")
	key("enter")
	check("Create follows the link again and refuses the home folder", pending == nil and #read().spheres == 0
		and st.sheet and st.sheet.folder.text == "~/join-link" and st.error and st.error.control == "create")
	path_aliases["/test/join-link"], path_aliases["/test/home-link"] = nil, nil
	type_over("folder", "relative")
	check("a folder that no sphere can have says why", string.find(joins(), "full path from /", 1, true) ~= nil)
	type_over("folder", "/")
	check("nor the top folder", string.find(joins(), "Not the top folder", 1, true) ~= nil)
	type_over("field", "studio")
	key("enter")
	check("and is not saved", pending == nil and st.sheet ~= nil and st.error and st.error.control == "create")
	do
		local file = "/test/ordinary-file"
		path_aliases[file .. "/."] = false
		type_over("folder", file)
		delay.path = file .. "/."
		key("enter")
		check("Create waits for the directory check", pending == nil and st.busy == "create")
		finish_paths()
		check("a file cannot be the projects folder", pending == nil and st.sheet and st.sheet.folder.text == file
			and st.error and st.error.text == "That is a file, not a folder.")
		path_aliases[file .. "/."] = nil
	end
	type_over("folder", "~/work")
	key("tab")
	check("⇥ goes between the two fields", st.sheet.focus == "field")
	key("enter")
	persist()
	local made = read().spheres
	check("Create makes the sphere with its folder in one edit", #made == 1 and made[1].name == "studio" and S.norm(made[1].projects_folder, "/test") == "/test/work" and st.sheet == nil and #st.undo > 0)
	main = draw()
	check("then the empty state goes and the tour can start", first(main) == nil and Mode.can_tour(st))
	act("sph:tour-end")
	key("u", "u")
	persist()
	check("one Undo takes both back", #read().spheres == 0)
	main = draw()
	table.insert(st.picks, st.snap.cards[1].id)
	st.picked[st.snap.cards[1].id] = true
	act("sph:new")
	type_over("folder", "~/nowhere")
	check("a picked project that Create moves counts", joins() == "1 project joins this sphere", joins())
	key("escape")
	-- Pinned to Other under the name of a link: the write moves that placement.
	path_aliases["/test/pinned-link"] = st.snap.cards[1].root
	patch(function(tree) J.set(tree, "placements", J.decode('{"~/pinned-link":null}')) end)
	draw()
	flush_probes()
	draw()
	check("the project is pinned through the link", st.snap.cards[1].pin ~= nil)
	act("sph:new")
	type_over("folder", "~/nowhere")
	check("so does a pick that is pinned through a link", joins() == "1 project joins this sphere", joins())
	key("escape")
	patch(function(tree) J.set(tree, "placements", J.decode("{}")) end)
	path_aliases["/test/pinned-link"] = nil
	draw()
	-- The folder of another sphere is a link that moves away from the typed one.
	table.clear(st.picks)
	table.clear(st.picked)
	path_aliases["/test/other-link"] = "/test/more"
	patch(function(tree) J.set(tree, "spheres", J.decode('[{"name":"other","projects_folder":"~/other-link"}]')) end)
	draw()
	flush_probes()
	H.clock += Store.PATH_MS
	path_aliases["/test/other-link"] = "/test/elsewhere"
	delay.path = "/test/other-link"
	draw()
	flush_probes()
	act("sph:new")
	type_over("folder", "~/more")
	check("an old answer for another sphere's folder refuses nothing", joins() == "Checking this folder…", joins())
	finish_paths()
	check("the count follows the moved link of the other sphere", joins() == "2 projects join this sphere", joins())
	-- Only the other sphere's answer expires, and its link now leads here.
	path_aliases["/test/other-link"] = "/test/more"
	st.real.until_at["/test/other-link"] = 0
	check("an expired answer for another sphere's folder shows no count", joins() == "Checking this folder…", joins())
	draw()
	flush_probes()
	check("the next draw checks that folder again", string.find(joins(), "sphere other has this projects folder", 1, true) ~= nil, joins())
	key("escape")
	patch(function(tree) J.set(tree, "spheres", J.arr()) end)
	path_aliases["/test/other-link"] = nil
	draw()
	flush_probes()
	-- An aliased pin wins over the folder. Its previous target is not a fresh answer.
	do
		local link = "/test/new-pin"
		path_aliases[link] = "/test/more/b"
		patch(function(tree) J.set(tree, "placements", J.decode('{"~/new-pin":null}')) end)
		draw()
		flush_probes()
		act("sph:new")
		type_over("folder", "~/more")
		check("an aliased pin keeps one card out of the count", joins() == "1 project joins this sphere")
		path_aliases[link], st.real.until_at[link], delay.path = "/test/unrelated", 0, link
		draw()
		flush_probes()
		check("the count waits for an expired placement", joins() == "Checking this folder…")
		finish_paths()
		check("the count releases the old target of the pin", joins() == "2 projects join this sphere")
		key("escape")
		path_aliases[link] = nil
		patch(function(tree) J.set(tree, "placements", J.decode("{}")) end)
	end
	do
		local link = "/test/narrow"
		path_aliases[link] = "/test/more/c"
		patch(function(tree)
			J.set(tree, "spheres", J.decode('[{"name":"other","auto_adds":[{"kind":"folder","value":"~/narrow"}]}]'))
		end)
		draw()
		flush_probes()
		act("sph:new")
		type_over("folder", "~/more")
		check("a more specific folder auto-add wins through a link", joins() == "1 project joins this sphere")
		path_aliases[link], st.real.until_at[link], delay.path = "/test/unrelated", 0, link
		draw()
		flush_probes()
		check("the count waits for a competing folder auto-add", joins() == "Checking this folder…")
		finish_paths()
		check("the old target no longer wins", joins() == "2 projects join this sphere")
		key("escape")
		path_aliases[link] = nil
		patch(function(tree) J.set(tree, "spheres", J.arr()) end)
		draw()
		flush_probes()
	end
	do
		-- Every name here fits, but appending another "-1" would not.
		patch(function(tree)
			local rows = J.get(tree, "spheres").items
			for i = 0, 14 do
				local row = J.obj()
				J.set(row, "name", "new" .. string.rep("-1", i))
				table.insert(rows, row)
			end
		end)
		draw()
		flush_probes()
		act("sph:new")
		type_over("folder", "~/more")
		check("existing names cannot make the preview's temporary name too long", joins() == "2 projects join this sphere")
		key("escape")
		patch(function(tree) J.set(tree, "spheres", J.arr()) end)
		draw()
		flush_probes()
	end
	-- Kit shows no sphere while the file has none, also with a projects folder
	-- in Settings that Edit spheres proposes as one.
	patch(function(tree) J.set(tree, "editors", J.decode("{}")) end)
	act("sph:done")
	R.perform(roster, "kit-new-sphere", nil, nil, nil)
	local kit = Mode.get(roster.ui)
	check("Kit's New sphere opens the sheet beside a proposed sphere", kit ~= nil and kit.sheet ~= nil and kit.sheet.kind == "new")
end

return Cases
