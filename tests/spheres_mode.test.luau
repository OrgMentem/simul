--!nonstrict
local Mode = require("../lib/spheres_mode")
local Spheres = require("../lib/spheres")
local Text = require("../lib/textedit")
local T = require("./helpers/check")
local check = T.check
local home = "/test"
local reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[
	{"name":"source","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/work/one"}]},
	{"name":"other-kit","auto_adds":[{"kind":"remote","value":"example.com/acme/*"}]},
	{"name":"notes"}
]}]], home)

local function card(id, folder)
	local facts = { anchors = { folder }, project_keys = { folder }, remotes = { "https://example.com/acme/one.git" } }
	local which = Spheres.which(facts, reg, home)
	return { id = id, path = folder, key = Spheres.short(folder, home), facts = facts, which = which, group = which.display or Mode.OTHER,
		signals = { orgs = { "example.com/acme/*" }, markers = {} }, project = { name = id } }
end

local one, two = card("one", "/test/work/one"), card("two", "/test/work/two")
local st = {
	home = home, picked = { one = true }, picks = { "one" }, query = { text = "unmatched" }, folds = { source = true },
	snap = { reg = reg, cards = { one, two }, by_id = { one = one, two = two }, members = { source = { one, two } },
		names = { source = reg.spheres[1], ["other-kit"] = reg.spheres[2], notes = reg.spheres[3] } },
}

check("Find keeps the picked project even when its name does not match", Mode.shown(st, one, "one"))
check("Find excludes an unpicked project that does not match", not Mode.shown(st, two, "two"))
local hits = Mode.card_signals(st, one)
local types = {}
for _, h in hits do types[h.add.kind] = h end
check("The projects folder and the auto-add remain distinct", types.projects_folder ~= nil and types.folder ~= nil)
check("An auto-add in the other sphere remains removable by its real text", types.remote.sphere == "other-kit" and types.remote.add.value == "example.com/acme/*")

st.draft = { target = "notes", add = { kind = "folder", value = "/test/work/two" } }
local preview = Mode.preview(st)
check("Draft counts a project before Find applies", preview.count == 1 and preview.moves.two == "notes")
check("Draft reveals a folded source with a departing project", not Mode.folded(st, "source"))
check("A nonmatching project stays in its original group", preview.moves.one == nil)
check("A draft never changes the file in view", one.group == "source" and #reg.spheres[3].auto_adds == 0)

local latest = { text = "note", cursor = 4 }
st.sheet = { kind = "targets", field = latest }
local found = Mode.choices(st)
check("Move to list filters target names", #found == 1 and found[1].key == "notes")
Text.set(latest, "unmatched")
check("Move to list reports no match", #Mode.choices(st) == 0)

local ordered = Spheres.read([[{"version":2,"spheres":[
	{"name":"remote","auto_adds":[{"kind":"remote","value":"example.com/acme/*"}]},
	{"name":"folder","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/work/one"}]}
]}]], home)
one.group, one.hits = "folder", nil
one.signals.markers = { ".obsidian" }
st.snap.reg = ordered
hits = Mode.card_signals(st, one)
check("The display sphere's rule comes before other matches and unused signals",
	hits[1].sphere == "folder" and hits[1].wins and hits[2].sphere == "folder"
		and hits[3].sphere == "remote" and hits[4].sphere == nil and hits[4].add.value == ".obsidian")

local linked = Spheres.read([[{"version":2,"spheres":[{"name":"clients","projects_folder":"~/clients",
	"bundles":["~/dev/.agents","~/extra"],"allow":["restricted"],"deny":["private"]}],"lists":{
	"restricted":{"restricted":true,"items":["skill:restricted"]},"private":{"items":["skill:private"]}}}]], home)
local adjusted
local cancelled = false
local function edit()
	return Mode.adjust({ home = home, focus = function() end, render = function() end }, linked, "clients",
		function(node) adjusted = node end, function() cancelled = true end)
end
local function off(sheet)
	Mode.act(sheet, "sph:bundle", linked.spheres[1].bundles[2], {})
	Mode.act(sheet, "sph:list", "off|restricted", {})
	Mode.act(sheet, "sph:list", "off|private", {})
end
local sheet = edit()
off(sheet)
Mode.act(sheet, "sph:cancel", nil, {})
local sphere = linked.spheres[1]
check("Adjust then Cancel leaves the plan and its effective row alone", cancelled and not adjusted
	and #sphere.bundles == 2 and sphere.allow[1] == "restricted" and sphere.deny[1] == "private")
sheet = edit()
off(sheet)
Mode.act(sheet, "sph:save", nil, {})
local ordered = require("../lib/ojson")
check("Adjust uses the real sheet to remove an inherited bundle, Allow and Deny", adjusted
	and #ordered.get(adjusted, "bundles").items == 1
	and ordered.get(adjusted, "allow") == nil and ordered.get(adjusted, "deny") == nil,
	if adjusted then ordered.encode(adjusted) else tostring(sheet.error and sheet.error.text))

do
	-- A Spheres-only host shows the same words as Simul for a link it cannot read.
	for _, case in { { code = "based_on_cycle", words = "Sphere links form a cycle at /editors/simul/based_on/pim" },
		{ code = "invalid_based_on", words = "A sphere link is not valid at /editors/simul/based_on/pim" },
		{ code = nil, issue = "Reading sphere links\u{2026}", words = "Reading sphere links\u{2026}" } } do
		local issue = if case.code then case.code .. " at /editors/simul/based_on/pim" else case.issue
		local reason = Mode.reason({ writable = false, readonly = issue, reg = Spheres.read(nil, home), link_issue = issue })
		check("the Spheres page says " .. case.words, reason == case.words)
	end
	-- The next list change would write an array over the value.
	for _, value in { '"client data"', "null", "{}" } do
		local reg = Spheres.read('{"version":2,"owner":"tools","spheres":[{"name":"a","deny":' .. value .. '}]}', home)
		check("Edit spheres makes no change while a deny is " .. value,
			Mode.reason({ writable = true, reg = reg }) == "The spheres file has an invalid value at /spheres/0/deny")
	end
	check("the Spheres page keeps a plain read-only reason", Mode.reason({ writable = false, readonly = "Read only by hand",
		reg = Spheres.read(nil, home) }) == "Read only by hand")
end

do
	local Launch = require("../spheres/setup_launch")
	local calls, why = {}, nil
	local folder = "/remote/projects"
	local api = { kv = { get = function() return "/remote/tern" end }, fs = { exists = function(p) return p == folder .. "/." end },
		process = { run = function(argv, options, done) table.insert(calls, { argv, options.env.TERN_PANE }); done({ status = 0 }) end } }
	local cx = { pane = 7, toast = function(_, _, error) why = error end }
	Launch.open(api, cx, folder, function() return false end)
	check("a phone tap opens omp on the block's host without a desktop window", not why and calls[1][2] == "7"
		and table.concat(calls[1][1], "|") == "/remote/tern|new|tab|--cwd|/remote/projects|--|omp")
	Launch.open(api, cx, folder, function() return true end)
	check("a folder move refuses the launch on that same host", #calls == 1 and why == "The projects folder is not available")
end

do
	local Setup = require("../lib/project_setup")
	local finished, records, requests, keep = nil, {}, {}, nil
	local s = Setup.open({ active = function() return true end, render = function() end,
		finish = function(folder, name) finished = { folder, name } end,
		record = function(id, undo) table.insert(records, { id, undo }) end,
		command = function(cmd, args, _, done)
			table.insert(requests, table.concat(args, ":"))
			if cmd == "apply" then done({ phase = "pending", id = "create" }, "Interrupted")
			elseif not args[2] then done({ phase = "pending", actions = { "finish", "keep" } })
			elseif args[2] == "finish" then done({ phase = "pending" }, "The spheres file changed before publication")
			elseif args[2] == "keep" then keep = done end
		end })
	s.phase, s.folder, s.name, s.plan = "sphere", "/clients", "clients", { id = "create", effect = "hash",
		proposal = { sphere = { name = "clients", projects_folder = "/clients" } } }
	s.outstanding = function() return "an earlier operation" end
	Setup.submit(s, "clients")
	check("Create keeps an earlier Kit journal and does not start a write", s.error == "Finish the change in Kit first" and #records == 0 and #requests == 0)
	s.outstanding = nil
	local record, kit = s.record, { undo = { id = "previous" } }
	for _, failure in { function() error("disk full") end, function() return false end } do
		s.record = function(id, undo) return Setup.remember(kit, id, undo, failure) end
		Setup.submit(s, "clients")
		check("A failed durable save keeps the draft, the previous Undo, and the idle form",
			s.plan.id == "create" and not s.applying and not kit.recover_id and kit.undo.id == "previous"
			and s.error == "Kit cannot save the journal reference" and #requests == 0)
	end
	s.record = record
	Setup.submit(s, "clients")
	check("Recovery reads the journal before offering Keep", requests[2] == "create" and table.find(s.choices, "keep") ~= nil)
	Setup.recover(s, "put-back")
	check("Setup cannot run a recovery action that the journal did not offer", #requests == 2)
	Setup.submit(s, "clients")
	check("A refused Finish keeps the reason and reads the recovery choices again",
		s.error == "The spheres file changed before publication" and requests[3] == "create:finish:--yes" and requests[4] == "create")
	Setup.recover(s, "keep")
	Setup.once(s)
	check("Only for this project waits for Keep to finish", not finished and s.recovery == "create" and requests[5] == "create:keep:--yes")
	keep({ phase = "kept" })
	check("Keep clears the recovery reference and requires a fresh plan", not s.plan and not s.recovery and #records == 2 and not records[2][1])
	Setup.once(s)
	check("Only for this project can continue without creating a sphere", finished[1] == "/clients" and not finished[2])
end

do
	local Setup = require("../lib/project_setup")
	local kit, refuse_clear, completed = {}, true, false
	local proposal = { sphere = { name = "clients", projects_folder = "/clients" } }
	local s = Setup.open({ active = function() return true end, render = function() end,
		outstanding = function() return kit.recover_id end,
		record = function(id, undo) return Setup.remember(kit, id, undo, function() return id ~= nil or not refuse_clear end) end,
		finish = function() completed = true end, command = function(cmd, args, _, done)
			if cmd == "recover" then done({ id = args[1], phase = "planned" })
			elseif cmd == "plan" then done({ id = "new", effect = "new-effect", proposal = proposal })
			elseif args[1] == "old" then done({ draft = { id = "new", effect = "new-effect", proposal = proposal } }, "The draft changed")
			else done({ phase = "done", id = args[1] }) end
		end })
	s.phase, s.folder, s.name, s.plan = "sphere", "/clients", "clients", { id = "old", effect = "old-effect", proposal = proposal }
	Setup.submit(s, "clients")
	check("a failed reference clear offers the original journal in setup", s.recovery == "old" and kit.recover_id == "old" and not completed)
	refuse_clear = false
	Setup.submit(s, "clients")
	check("setup can retry the clear after storage recovers", not s.recovery and not kit.recover_id and not completed)
	Setup.submit(s, "clients")
	Setup.submit(s, "clients")
	check("setup can approve the replacement without leaving for Kit", completed and kit.undo.id == "new")
end

do
	local Setup, Fake = require("../lib/project_setup"), require("./helpers/fake_ui")
	local s = Setup.open({ home = home, standalone = true })
	s.phase, s.folder = "sphere", home .. "/new/clients"
	s.plan = { steps = { { type = "mkdir", paths = { home .. "/new" } }, { type = "mkdir", paths = { s.folder } } },
		proposal = { sphere = { name = "clients" }, summary = { unknown = true, project = s.folder, unchecked = "New folder unchecked" },
			estimate = { skills = 1, mcp = { "sample" }, tokens = 0 } } }
	local review = Fake.text(Setup.body(s, false))
	check("the standalone review names new folders and keeps the estimate apart from unchecked reach",
		review:find("Create folder: ~/new/clients", 1, true) and review:find("Kit estimate: 1 skill · sample", 1, true)
			and review:find("~/new/clients · New folder unchecked", 1, true))
end

do
	local Setup = require("../lib/project_setup")
	local view = { link_issue = "Reading sphere links…", reg = Spheres.read(nil, home) }
	local picked, commands = nil, 0
	local s = Setup.open({ home = home, can_create = true, active = function() return true end, render = function() end,
		view = function() return view end, name_for = function() return "clients" end, set_name = function() end,
		finish = function(folder, sphere) picked = { folder, sphere } end,
		guard = function(current) return current.link_issue end, command = function() commands += 1 end })
	Setup.choose_folder(s, "~/clients")
	check("an unresolved policy does not treat a chosen folder as new or existing", not picked and commands == 0)
	view = { reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"clients","projects_folder":"~/clients"}]}]], home) }
	Setup.submit(s, "clients")
	check("a retry selects the existing sphere without guessing a duplicate", commands == 0 and picked[1] == home .. "/clients" and picked[2] == "clients")
end

do
	local Setup = require("../lib/project_setup")
	local view, reply, picked = { reg = Spheres.read(nil, home) }, nil, nil
	local s = Setup.open({ home = home, can_create = true, active = function() return true end, render = function() end,
		view = function() return view end, name_for = function() return "clients" end, set_name = function() end,
		finish = function(folder, sphere) picked = { folder, sphere } end,
		command = function(cmd, _, _, done) assert(cmd == "project-template"); reply = done end })
	Setup.choose_folder(s, "~/clients")
	view.reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"consulting","projects_folder":"~/clients"}]}]], home)
	reply({ projects = {}, templates = {} })
	check("an outside edit can claim the folder before the first template reply without creating a duplicate",
		picked[1] == home .. "/clients" and picked[2] == "consulting")
end

do
	local Setup = require("../lib/project_setup")
	local view = { reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"dev","projects_folder":"~/dev"}]}]], home) }
	local reply, input, guesses = nil, nil, 0
	local s = Setup.open({ home = home, can_create = true, active = function() return true end, render = function() end,
		view = function() return view end, name_for = function() return "clients" end, set_name = function() end,
		command = function(cmd, _, fields, done)
			if cmd == "project-template" then guesses += 1; reply = done else input = fields end
		end })
	Setup.choose_folder(s, "~/clients")
	view.reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"study","projects_folder":"~/study"}]}]], home)
	reply({ projects = {}, templates = { "dev" }, template = "dev" })
	check("setup requests a new guess if the suggested template disappears", guesses == 2 and input == nil)
	reply({ projects = {}, templates = { "study" }, template = "study" })
	check("setup plans only the replacement suggestion", input.template == "study" and s.guess.template == "study")
end

do
	local Setup = require("../lib/project_setup")
	local delayed, calls, guarding, request = nil, {}, "Reading sphere links…", nil
	local ready = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"pending","projects_folder":"~/pending"},{"name":"dev"}]}]], home)
	local s = Setup.open({ home = home, can_create = true, active = function() return true end, render = function() end,
		view = function() return if guarding then { reg = Spheres.read(nil, home) } else { reg = ready, pending = { pending = true } } end,
		set_name = function() end, name_for = function() return "clients" end,
		guard = function() return guarding end, command = function(cmd, args, input, done)
			table.insert(calls, cmd)
			if cmd == "project-template" then done({ templates = { "dev" }, template = "dev" })
			else delayed, request = done, input end
		end })
	Setup.choose_folder(s, "~/clients")
	check("a pending policy read prevents a stale creation review", #calls == 0 and s.error == guarding)
	guarding = nil
	Setup.submit(s, "clients")
	check("the retry includes the pending roots from the ready policy", request.seeds[1].name == "pending"
		and request.seeds[1].projects_folder == "~/pending")
	local stale = delayed
	Setup.pick(s, "?", "")
	stale({ id = "old", effect = "old", proposal = { sphere = { name = "clients", projects_folder = s.folder }, link = { sphere = "dev" } } })
	check("an invalid choice discards the pending plan", not s.pending and not s.plan and not s.template and s.error == "Use a sphere name")
	Setup.submit(s, "clients")
	delayed({ id = "wrong", effect = "wrong", proposal = { sphere = { name = "clients", projects_folder = s.folder }, link = { sphere = "dev" } } })
	Setup.submit(s, "clients")
	check("Create cannot apply a plan for a different choice", calls[#calls] == "plan" and not table.find(calls, "apply"))
	delayed({ id = "ready", effect = "ready", proposal = { sphere = { name = "clients", projects_folder = s.folder } } })
	s.write_guard = function() return "Wait for the folder move to finish" end
	Setup.submit(s, "clients")
	check("a new move fence blocks Apply after the review", not table.find(calls, "apply") and s.error == "Wait for the folder move to finish")
end

for _, reason in { "Install Spheres", "Spheres is unavailable on this host", "Update Spheres" } do
	local Setup = require("../lib/project_setup")
	local finished, commands = nil, 0
	local s = Setup.open({ project = "atlas", home = home, can_create = false, unavailable = reason,
		view = function() return { reg = Spheres.read(nil, home) } end,
		name_for = function() return "clients" end, set_name = function() end,
		finish = function(folder, name) finished = { folder, name } end,
		command = function() commands += 1 end })
	Setup.choose_folder(s, "~/clients")
	Setup.submit(s, "clients")
	check(reason .. " waits for an explicit choice", s.phase == "sphere" and s.error == reason and not finished and commands == 0)
	Setup.once(s)
	check(reason .. " lets the project use the chosen folder without a sphere", finished[1] == home .. "/clients" and not finished[2])
end

do
	local Setup = require("../lib/project_setup")
	local reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"dev","projects_folder":"~/dev"},{"name":"research"}],
		"lists":{"private":{"restricted":true,"items":["skill:private"]}}}]], home)
	local shape = [[{"name":"clients","projects_folder":"~/clients","allow":["private"]}]]
	local plain = { name = "clients", projects_folder = "~/clients", allow = { "private" } }
	local update = { sphere = plain, link = { sphere = "dev" } }
	local original = getfenv(Setup.adjust)
	setfenv(Setup.adjust, setmetatable({ tern = { json = {
		encode = function() return shape end,
		decode = function(text)
			local tree = ordered.decode(text)
			local deny = ordered.get(tree, "deny")
			return { name = ordered.get(tree, "name"), allow = ordered.get(tree, "allow"), deny = deny and deny.items }
		end,
	} } }, { __index = original }))
	local finished, approved, planned, choices = false, nil, 0, nil
	local competing_reply, deleted_reply
	local setup = Setup.open({
		view = function() return { reg = reg } end,
		render = function() end, focus = function() end, set_name = function() end, name_for = function() return "clients" end,
		active = function() return true end, home = home, can_create = true, finish = function() finished = true end,
		command = function(cmd, args, input, done)
			if cmd == "project-template" then
				if args[1] == home .. "/competing" then competing_reply = done; return end
				if args[1] == home .. "/template-gone" then deleted_reply = done; return end
				local new = args[1] == home .. "/new-folder"
				done({ templates = { "dev", "research" }, template = if new then "research" else "dev",
					projects = if new then { "new-project" } else { "old-project" }, reason = if new then "new match" else "old match" })
			elseif cmd == "plan" then
				planned += 1
				choices = input
				local displayed = table.clone(update)
				displayed.sphere = table.clone(update.sphere)
				displayed.link = if input.template then { sphere = input.template } else nil
				if input.adjusted and input.adjusted.deny then displayed.sphere.deny = input.adjusted.deny end
				displayed.sphere.projects_folder = input.destination
				done({ id = tostring(planned), effect = "effect-" .. planned, proposal = displayed })
			elseif args[1] == "2" then
				update = { sphere = { name = "clients", projects_folder = "~/clients", allow = { "later" } }, link = { sphere = "dev" },
					summary = { skills = 1, mcp = {}, tokens = 0, active = { { "skill:later", "/later" } } } }
				done({ draft = { id = "3", effect = "effect-3", proposal = update } }, "The draft changed")
			else
				approved = table.concat(args, ":")
				done({ id = args[1], phase = "done" })
			end
		end,
	})
	Setup.choose_folder(setup, "~/clients")
	Setup.adjust(setup)
	Setup.editor_event(setup, { ev = "action", act = "sph:list", value = "off|private" })
	Setup.editor_event(setup, { ev = "action", act = "sph:cancel" })
	check("Cancel in setup leaves the reviewed draft and does not send another plan", planned == 1 and not setup.editor and setup.plan.id == "1")
	Setup.adjust(setup)
	Setup.editor_event(setup, { ev = "action", act = "sph:list", value = "off|private" })
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	check("Save in setup sends the changed choice with the plan shown in Adjust", planned == 2
		and choices.adjusted ~= nil and choices.adjusted.allow == nil and choices.adjustFrom == "1")
	Setup.submit(setup, "clients")
	check("The replacement plan waits for approval", setup.plan.id == "3" and not finished and not approved)
	check("The replacement names the new list and skill", setup.notice == "Now allowed: later · skill:later")
	Setup.submit(setup, "?")
	check("an invalid name cannot be approved", not setup.plan and setup.error == "Use a sphere name")
	Setup.submit(setup, "clients")
	check("the next valid review compares with the last valid draft", choices.reviewFrom == "3" and setup.notice == "Now allowed: later · skill:later")
	Setup.adjust(setup)
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	check("the next Adjust uses the latest valid replacement", choices.adjustFrom == "3")
	check("Saving another Adjust keeps those gains visible until Create", setup.notice == "Now allowed: later · skill:later")
	Setup.adjust(setup)
	Text.set(setup.editor.sheet.folder, "~/new-folder")
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	check("Adjust refreshes the projects in the new folder without changing the template", choices.destination == home .. "/new-folder"
		and setup.guess.projects[1] == "new-project" and setup.guess.reason == "new match"
		and choices.template == "dev" and setup.template == "dev" and choices.adjusted ~= nil)
	Setup.adjust(setup)
	Text.set(setup.editor.sheet.folder, "~/competing")
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	local old = reg
	reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"dev"},{"name":"competing","projects_folder":"~/competing"}]}]], home)
	competing_reply({ projects = {}, templates = { "dev", "competing" }, template = "competing" })
	check("Adjust keeps the draft when the chosen folder gets a different sphere",
		not finished and not setup.plan and setup.adjusted ~= nil and setup.error == "Folder belongs to competing")
	Setup.adjust(setup)
	check("Adjust remains available to resolve a folder conflict", setup.editor ~= nil)
	reg = old
	Text.set(setup.editor.sheet.folder, "~/new-folder")
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	Setup.adjust(setup)
	Text.set(setup.editor.sheet.folder, "~/new-folder")
	reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"dev"},{"name":"research","projects_folder":"~/new-folder"}],
		"lists":{"private":{"restricted":true,"items":["skill:private"]}}}]], home)
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	check("saving Adjust in the same folder also preserves edits on a folder conflict",
		not finished and not setup.plan and setup.adjusted ~= nil and setup.error == "Folder belongs to research")
	Setup.submit(setup, "clients-renamed")
	Setup.adjust(setup)
	check("Adjust opens the renamed draft after the folder conflict", setup.editor.sheet.field.text == "clients-renamed")
	Text.set(setup.editor.sheet.field, "clients")
	reg = old
	Text.set(setup.editor.sheet.folder, "~/template-gone")
	Setup.editor_event(setup, { ev = "action", act = "sph:list", value = "deny|private" })
	Setup.editor_event(setup, { ev = "action", act = "sph:save" })
	reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"research"}],
		"lists":{"private":{"restricted":true,"items":["skill:private"]}}}]], home)
	deleted_reply({ projects = {}, templates = { "dev", "research" }, template = "dev" })
	Setup.pick(setup, "clients", "research")
	check("losing a template after Adjust waits for a choice and keeps the deny",
		not setup.plan and setup.error == "Template gone: dev" and setup.adjusted.deny[1] == "private")
	Setup.pick(setup, "clients", "@keep-edits")
	check("Keep edits reviews an unlinked draft that still denies the item",
		choices.template == nil and choices.adjusted.deny[1] == "private" and setup.plan.proposal.sphere.deny[1] == "private")
	Setup.submit(setup, "clients")
	check("Create applies only the displayed plan ID and effect", approved == setup.plan.id .. ":" .. setup.plan.effect .. ":--yes" and finished)
	setfenv(Setup.adjust, original)
end

for _, during_apply in { false, true } do
	local Setup = require("../lib/project_setup")
	local live = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"dev"}]}]], home)
	local removed = Spheres.read([[{"version":2,"owner":"tools","spheres":[]}]], home)
	local row = { name = "clients", projects_folder = home .. "/clients", deny = { "local-block" } }
	local reference, applied, kept = nil, 0, nil
	local s = Setup.open({ can_create = true, home = home, active = function() return true end, render = function() end,
		view = function() return { reg = live } end, finish = function() error("The stale draft cannot finish") end,
		record = function(id) reference = id; return true end,
		command = function(cmd, _, input, done)
			if cmd == "apply" then
				applied += 1
				live = removed
				done({ id = "adjusted", phase = "planned" }, "The draft changed: dev is no longer a sphere")
			else
				assert(cmd == "plan")
				kept = input
				done({ id = "unlinked", effect = "new effect", proposal = { sphere = row } })
			end
		end })
	s.phase, s.folder, s.name, s.template = "sphere", row.projects_folder, row.name, "dev"
	s.adjusted = row
	s.plan = { id = "adjusted", effect = "old effect", proposal = { sphere = row, link = { sphere = "dev" } } }
	s.reviewed = s.plan
	if not during_apply then live = removed end
	Setup.submit(s, row.name)
	check("Create stops if Adjust's template disappears " .. (if during_apply then "during Apply" else "before Apply"),
		s.template_conflict and s.plan == nil and reference == nil and applied == (if during_apply then 1 else 0))
	Setup.pick(s, row.name, "@keep-edits")
	check("Create's template conflict keeps the local deny in a new review",
		kept and not kept.template and kept.adjusted.deny[1] == "local-block" and s.plan.id == "unlinked")
end

do
	local Edits = require("../lib/sphere_edits")
	local starting = [[{"version":2,"spheres":[{"name":"dev","allow":["private"]},{"name":"clients","allow":["private"]},{"name":"other"}],
		"editors":{"simul":{"based_on":{"clients":{"sphere":"dev"}}}},"lists":{"private":{"restricted":true}}}]]
	for case = 1, 6 do
		local child = case % 2 == 0
		local draft = ordered.decode(starting)
		local op = if child then { kind = "list", sphere = "clients", list = "private", mode = "off" }
			else { kind = "discover", sphere = "other", value = if case == 1 then "folders" else "git" }
		local inverse, err = Edits.apply(draft, op, home)
		assert(inverse, err)
		local published = ordered.copy(draft)
		local links = Spheres.based_on(published)
		if child then
			ordered.set(links, "clients", ordered.decode([[{"sphere":"dev","overrides":{"allow":{"remove":["private"]}}}]]))
		end
		local undo = Edits.published_undo(draft, published, inverse)
		ordered.set(ordered.get(published, "lists"), "unrelated", ordered.obj())
		ordered.set(links, "other", ordered.decode([[{"sphere":"dev"}]]))
		if child then
			-- Another window adds an Allow to the parent before the person undoes.
			ordered.set(Spheres.find(published, "dev"), "allow", ordered.arr({ "private", "audit" }))
			ordered.set(ordered.get(published, "lists"), "audit", ordered.decode([[{"restricted":true,"items":["skill:audit"]}]]))
			-- The child's stored fields are stale. The writer supplies effective
			-- fields instead; Undo must not write a grant into those fields.
			ordered.set(Spheres.find(published, "clients"), "allow", ordered.arr({ "audit" }))
			ordered.set(ordered.get(ordered.get(links, "clients"), "overrides"), "discover", "folders")
		end
		local restored, why = Edits.apply(published, undo, home)
		links = Spheres.based_on(published)
		check("Undo preserves unrelated lists and links " .. case, restored
			and ordered.get(ordered.get(published, "lists"), "unrelated") ~= nil and ordered.get(links, "other") ~= nil
			and (if child then ordered.get(ordered.get(ordered.get(links, "clients"), "overrides"), "discover") == "folders"
				and ordered.get(ordered.get(ordered.get(links, "clients"), "overrides"), "allow") == nil
				and ordered.get(Spheres.find(published, "clients"), "allow").items[1] == "audit"
				else ordered.get(ordered.get(links, "clients"), "overrides") == nil)
			and ordered.get(Spheres.find(published, "other"), "discover") == nil, why)
	end
end
do
	local Edits = require("../lib/sphere_edits")
	local tree = ordered.decode([[{"version":2,"owner":"tools","spheres":[{"name":"dev"},{"name":"client","projects_folder":"~/clients"}],
		"editors":{"simul":{"based_on":{"client":{"sphere":"dev","template_id":"adec6207-82a5-483e-bdd8-42c8c5a507ca"}}}}}]])
	local inverse, why = Edits.apply(tree, { kind = "delete", name = "client" }, home)
	assert(inverse, why)
	local published = ordered.copy(tree)
	Spheres.set_editor(published, "based_on", nil)
	local op = Edits.published_undo(tree, published, inverse)
	local redo, failed = Edits.apply(published, op, home)
	check("Undo restores the last removed child and its link from an absent link map", redo and Spheres.find(published, "client") ~= nil
		and ordered.get(ordered.get(Spheres.based_on(published), "client"), "sphere") == "dev", failed)
end
do
	local Edits = require("../lib/sphere_edits")
	local child, parent = "6b61587a-1ab8-4886-a5f8-f25b485a912c", "ec038fed-194f-4b34-85fb-6f39d108a244"
	local base = ordered.decode([[{"version":2,"owner":"tools","spheres":[{"name":"dev"},{"name":"client"}],
		"lists":{"private":{"restricted":true}},"editors":{"simul":{"based_on":{"client":{"sphere":"dev"}}}}}]])
	local link = ordered.get(Spheres.based_on(base), "client")
	ordered.set(Spheres.find(base, "dev"), "template_id", parent)
	ordered.set(Spheres.find(base, "client"), "template_id", child)
	ordered.set(link, "child_id", child)
	ordered.set(link, "template_id", parent)
	local inverse, err = Edits.apply(base, { kind = "list", sphere = "client", list = "private", mode = "off",
		reviewed = { child = child, parent = parent, allow = true, deny = false } }, home)
	assert(inverse, err)
	check("The child keeps its Off after the template turns Off before Save",
		ordered.get(ordered.get(ordered.get(link, "overrides"), "allow"), "remove").items[1] == "private")
	ordered.set(Spheres.find(base, "dev"), "allow", ordered.arr({ "private" }))
	local redo, why = Edits.apply(base, inverse, home)
	check("Undo releases the child's Off without changing the new parent Allow", redo
		and ordered.get(ordered.get(Spheres.based_on(base), "client"), "overrides") == nil
		and ordered.get(Spheres.find(base, "dev"), "allow").items[1] == "private", why)
	local off = assert(Edits.apply(base, { kind = "list", sphere = "client", list = "private", mode = "off",
		reviewed = { child = child, parent = parent, allow = true, deny = false } }, home))
	local rename = assert(Edits.apply(base, { kind = "rename", from = "dev", to = "renamed" }, home))
	local undid, complaint = Edits.apply(base, off, home)
	check("Undo releases a linked exception after its template is renamed", undid
		and ordered.get(ordered.get(Spheres.based_on(base), "client"), "sphere") == "renamed", complaint)
	assert(Edits.apply(base, rename, home))
	local reviewed = { child = child, parent = parent, bundles = { home .. "/shared" } }
	local batch = { kind = "batch", ops = {
		{ kind = "drop_bundle", sphere = "client", path = home .. "/shared", reviewed = reviewed },
		{ kind = "also_use", sphere = "client", other = "dev", on = false, reviewed = reviewed },
		{ kind = "discover", sphere = "client", value = "folders", reviewed = reviewed },
	} }
	ordered.set(Spheres.find(base, "client"), "bundles", ordered.arr({ "~/moved" }))
	local refused, message = Edits.apply(base, batch, home)
	check("Save requests another review if a reviewed exclusion might have moved",
		not refused and string.find(message, "bundle paths changed", 1, true) ~= nil)
	ordered.del(Spheres.find(base, "client"), "bundles")
	ordered.set(Spheres.find(base, "client"), "discover", "folders")
	local restore_choices, problem = Edits.apply(base, batch, home)
	assert(restore_choices, problem)
	local overrides = ordered.get(ordered.get(Spheres.based_on(base), "client"), "overrides")
	check("Save keeps the reviewed choices even when the template no longer supplies those values",
		ordered.get(ordered.get(overrides, "bundles"), "remove").items[1] == home .. "/shared"
		and ordered.get(ordered.get(overrides, "also_use"), "remove").items[1] == "dev" and ordered.get(overrides, "discover") == "folders")
	local released, issue = Edits.apply(base, restore_choices, home)
	check("Undo releases all three choices and keeps the live rows", released
		and ordered.get(ordered.get(Spheres.based_on(base), "client"), "overrides") == nil
		and ordered.get(Spheres.find(base, "client"), "discover") == "folders", issue)
	local deleted = ordered.copy(base)
	local back, problem = Edits.apply(deleted, { kind = "delete", name = "dev" }, home)
	assert(back, problem)
	local published = ordered.copy(deleted)
	ordered.set(ordered.get(Spheres.based_on(published), "client"), "detached", true)
	local undo = Edits.published_undo(deleted, published, back)
	local newer = published
	ordered.set(Spheres.find(newer, "client"), "deny", ordered.arr({ "private" }))
	local before = ordered.encode(newer)
	local undone, reason = Edits.apply(newer, undo, home)
	check("Undo template deletion refuses a later child deny without changing it", undone == nil and reason ~= nil
		and string.find(reason, "deny", 1, true) ~= nil and ordered.encode(newer) == before)
end
T.done()
