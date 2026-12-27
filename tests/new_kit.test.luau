--!nonstrict
-- Run with: luau tests/new_kit.test.luau
-- The Kit of a new project in the New agent form: what the line and its list offer, turn on and
-- count, and the bundles that the start writes. The inventory and the spheres file are made up.
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local NewKit = require("../lib/new_kit")
local View = require("../lib/v_new_kit")
local Editor = require("../lib/spheres_editor")
local Store = require("../lib/spheres_file")
local Kit = require("../lib/kit_state")
local NewAgent = require("../lib/new_agent")
local Kept = require("../lib/new_kept")
local Route = require("../lib/route")
local Sheets = require("../lib/v_sheets")
local T = require("./helpers/check")
local check = T.check

local HOME = "/Users/u"
local KIT = HOME .. "/.config/simul/kit/bundles/"
local FILMS, RESOLVE, PRESS = HOME .. "/films/.agents", KIT .. "resolve", KIT .. "press"
local DEV = HOME .. "/dev/.agents"

local policy: string? = ""
-- Every folder is there except these, and no folder has Git but the ones in `files` (path to text).
local gone: { [string]: boolean }, files: { [string]: string } = {}, {}
Editor.use({
	getenv = function(name) return ({ HOME = HOME, XDG_CONFIG_HOME = HOME .. "/.config" })[name] end,
	fs = {
		exists = function(path)
			if path == HOME .. "/.config/simul/spheres.json" then return policy ~= nil end
			return files[path] ~= nil or not gone[path] and string.find(path, "/.git", 1, true) == nil
		end,
		read = function(path) return files[path] or policy end, list = function() return {} end,
		write = function() end, mkdir = function() end, remove = function() end,
	},
	run = function(argv, _opts, done) if argv[3] == "--resolve" then done({ status = 0, stdout = argv[4] .. "\nfile\n" }) end end,
	now = function() return 1 end, plugin_dir = "/plugin",
})

local function text_of(projects, films, lists)
	return '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films"' .. (films or "") .. '},{"name":"dev","projects_folder":"~/dev"}]'
		.. (if lists then ',"lists":' .. lists else "") .. ',"projects":{' .. (projects or "") .. "}}"
end
local function spheres(projects, films, lists)
	policy = text_of(projects, films, lists)
	Store.reset()
end

local function item(kind, name, bundle, tokens, description)
	return { kind = kind, name = name, path = bundle .. "/" .. kind .. "/" .. name, bundle = bundle, tokens = tokens, description = description }
end
local function bundle(path, own)
	return { path = path, kind = "sphere", spheres = if own then { own } else {}, ownSphere = own, plainDirectory = true, exists = true }
end

-- The last scan's reply: films has a skill and a server, resolve is a bundle of its own.
local function scan()
	return {
		version = 1, home = HOME, startBudget = 32000, notices = {},
		bundles = { { path = HOME .. "/.omp/agent", kind = "global", spheres = {} }, bundle(FILMS, "films"), bundle(DEV, "dev"), bundle(RESOLVE), bundle(PRESS) },
		items = {
			item("skill", "find-docs", HOME .. "/.omp/agent", 50, "Find documents and output"),
			item("skill", "shotlist", FILMS, 60, "Plan the shots of a film"),
			item("mcp", "calendar", FILMS),
			item("skill", "review", DEV, 70, "Review code"),
			item("skill", "resolve-edit", RESOLVE, 100, "Edit footage on a timeline and save the output"),
			item("skill", "resolve-color", RESOLVE, 100, "Grade footage with a node tree"),
			item("skill", "shotlist", RESOLVE, 100, "A copy of the shot list"),
			item("mcp", "davinci", RESOLVE),
			item("skill", "epub", PRESS, 40, "Make a book"),
		},
		columns = {
			{ name = "films", project = HOME .. "/films", checked = true, bundles = { FILMS }, folders = {}, cells = {
				["1"] = { state = "open", tokens = 50 }, ["2"] = { state = "open", tokens = 60 }, ["3"] = { state = "open", tokens = 900 },
			} },
			{ name = "dev", project = HOME .. "/dev", checked = true, bundles = { DEV }, folders = {}, cells = {
				["1"] = { state = "open", tokens = 50 }, ["4"] = { state = "open", tokens = 70 },
			} },
		},
		contextCosts = {
			{ sphere = "films", skills = 2, descriptionTokens = 100, startTokens = 110, estimateOnly = true },
			{ sphere = "dev", skills = 2, descriptionTokens = 100, startTokens = 120, estimateOnly = true },
		},
	}
end
Kit.snapshot = scan

-- `places`: the folders under home that have sessions.
local function form(cwd, message, places)
	local name = string.match(cwd, "([^/]+)$")
	local sheet = { kind = "new", step = 2, row = false, options = {}, filter = { text = "", cursor = 0 },
		form = { cwd = cwd, fresh = { kind = "project", cwd = cwd, name = name, git = true }, prompt = { text = message or "", cursor = 0 } } }
	local ui, list = { sheet = sheet, drafts = {}, view = "agents", lane = "needs", cursor = {} }, { agents = {}, places = {}, facts = { outdated = 0 } }
	for _, place in places or {} do table.insert(list.places, { name = place, cwd = HOME .. "/" .. place }) end
	return { ui = ui, settings = {}, list = list, now = 1 }, sheet, { ui = ui }
end
local focused
local function tap(ctx, act, value)
	NewKit.act({ ui = ctx.ui }, act, value, nil, function(_roster, _reveal, path) focused = path end)
end
local function names(offers)
	local out = {}
	for _, offer in offers do table.insert(out, offer.name) end
	return table.concat(out, " ")
end
-- What the start tells Kit: the bundles to add, and after a `-` the ones to take off the old entry.
local function written(ctx, sheet)
	local change, why = NewKit.chosen(ctx, sheet)
	if why then return "! " .. why end
	if not change then return nil end
	return table.concat(change.use, " ") .. (if #change.stop > 0 then "-" .. table.concat(change.stop, " ") else "")
end
local entry = '"~/films/%s":{"bundles":["~/.config/simul/kit/bundles/resolve"]}'

-- What the line says ---------------------------------------------------------------

do
	spheres()
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("the sphere's own bundle is given, not offered; other spheres' come last", facts.kit == "films" and names(facts.offers) == "resolve press dev", names(facts.offers))
	check("with nothing chosen the start writes nothing", written(ctx, sheet) == nil and #facts.shown == 0)
	check("the detail counts the sphere's start", facts.detail == "2 skills · calendar · ≈1k", facts.detail)
	tap(ctx, "new-bundle", RESOLVE)
	facts = NewKit.facts(ctx, sheet)
	check("a bundle adds its own skills once, and its server", facts.detail == "4 skills · calendar · davinci · ≈1.2k+", facts.detail)
	check("the start writes the chosen bundle", written(ctx, sheet) == RESOLVE)
	tap(ctx, "new-bundle", RESOLVE)
	facts = NewKit.facts(ctx, sheet)
	check("a second tap takes it off, and its chip stays in reach", written(ctx, sheet) == nil and names(facts.shown) == "resolve")
end

do
	spheres()
	local ctx, sheet = form("/Volumes/work/reef")
	sheet.bx_base = "films" -- the pill that the name step had on
	local facts = NewKit.facts(ctx, sheet)
	check("a typed path outside every sphere gets no sphere's kit, whatever the pill", facts.kit == nil and names(facts.offers) == "resolve press films dev", names(facts.offers))
	local tree = View.line(ctx, sheet, false, function() return "" end)
	check("its line says the global kit", Fake.by_key(tree, "lead").p.text == "Agents here get the global kit")
end

do
	spheres('"~/films/series":{"bundles":["' .. PRESS .. '"]}')
	local ctx, sheet = form("~/films/series/reef")
	check("a bundle that a folder above gives is not offered", names(NewKit.facts(ctx, sheet).offers) == "resolve dev")
	spheres(nil, ',"auto_adds":[{"kind":"folder","value":"~/dev/clips"}]')
	ctx, sheet = form("~/dev/clips/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("a folder in two spheres gets the bundles of both", names(facts.offers) == "resolve press" and facts.detail == "3 skills · calendar · ≈1.1k", facts.detail)
	ctx, sheet = form("~/films")
	check("a sphere's own folder takes no bundles of a project", NewKit.facts(ctx, sheet) == nil and written(ctx, sheet) == nil)
	spheres('"~/films":{"bundles":["' .. PRESS .. '"]}')
	ctx, sheet = form("~/films/reef")
	check("so an entry of it gives none", names(NewKit.facts(ctx, sheet).offers) == "resolve press dev")
end

-- The two guesses ------------------------------------------------------------------

do
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"))
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("a bundle that both projects beside it use starts on, with the reason",
		written(ctx, sheet) == RESOLVE and facts.reason == "Both projects in films use resolve", facts.reason)
	tap(ctx, "new-bundle", RESOLVE)
	facts = NewKit.facts(ctx, sheet)
	check("your tap wins over the guess, and the chip stays", written(ctx, sheet) == nil and names(facts.shown) == "resolve" and facts.reason == nil)
	local other, dev = form("~/dev/tool")
	check("the projects of another folder say nothing here", written(other, dev) == nil and #NewKit.facts(other, dev).shown == 0)
end

do
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour") .. ',"~/films/a":{"bundles":["~/press"]},"~/films/b":{"bundles":["~/press2"]}')
	local ctx, sheet = form("~/films/reef")
	check("half of the projects is no habit", #NewKit.facts(ctx, sheet).shown == 0)
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"))
	ctx, sheet = form("~/films/reef", nil, { "films/a", "films/b/cut", "films/coral" })
	check("projects without an entry count too, so two of four is none", #NewKit.facts(ctx, sheet).shown == 0)
	ctx, sheet = form("~/films/reef", nil, { "films", "films/b/cut", "films/b/sound", "films/reef/old", "dev/tool" })
	check("each folder beside this one counts once, and no other", NewKit.facts(ctx, sheet).reason == "2 of 3 projects in films use resolve", NewKit.facts(ctx, sheet).reason)
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour/cut"))
	ctx, sheet = form("~/films/reef")
	check("a bundle of a folder inside a project is not the project's", #NewKit.facts(ctx, sheet).shown == 0)
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour") .. ',"~/films/a":{},"~/films/b":{"bundles":[]}')
	ctx, sheet = form("~/films/reef")
	check("an entry with no bundle is a project too", #NewKit.facts(ctx, sheet).shown == 0)

	-- After a reload the projects come one source at a time.
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"))
	ctx, sheet = form("~/films/reef")
	local list = ctx.list
	ctx.list = nil
	check("no habit counts before the list is here", #NewKit.facts(ctx, sheet).shown == 0)
	ctx.list = list
	check("it counts once the list is here", NewKit.facts(ctx, sheet).reason == "Both projects in films use resolve", NewKit.facts(ctx, sheet).reason)
	View.line(ctx, sheet, false, function() return "" end)
	ctx.raw_repo_projects = { { n = "a", c = HOME .. "/films/a", t = 1 }, { n = "b", c = HOME .. "/films/b", t = 1 } }
	check("and more projects end the habit", #NewKit.facts(ctx, sheet).shown == 0)
	check("the start does what the line showed", written(ctx, sheet) == RESOLVE)
	View.line(ctx, sheet, false, function() return "" end)
	check("once the line shows it, the start does not add it", written(ctx, sheet) == nil)
	spheres(string.format(entry, "coral") .. ',"/Users/u/films/coral/":{"bundles":["' .. RESOLVE .. '"]},"~/films/a":{"bundles":["~/press"]}')
	ctx, sheet = form("~/films/reef")
	check("one project with two spellings is one project", #NewKit.facts(ctx, sheet).shown == 0)
end

do
	spheres()
	local ctx, sheet = form("~/dev/reef", "Cut the Footage to three minutes")
	local facts = NewKit.facts(ctx, sheet)
	check("a topic word of the message offers the bundle, and only offers it",
		names(facts.shown) == "resolve" and facts.reason == "resolve: “Footage” is in the message" and written(ctx, sheet) == nil, facts.reason)
	sheet.form.prompt.text = "Save the output, review the film and resolve the conflict"
	facts = NewKit.facts(ctx, sheet)
	check("a plain word, or a word of another item, offers nothing", #facts.shown == 0 and facts.reason == nil, facts.reason)
	sheet.form.prompt.text = "Cut the footage"
	tap(ctx, "new-bundle", RESOLVE)
	tap(ctx, "new-bundle", RESOLVE)
	check("a bundle that you took off is not offered again by words", NewKit.facts(ctx, sheet).suggest == nil and sheet.bundles[RESOLVE] == false)
	ctx, sheet = form("~/dev/reef")
	sheet.form.fresh.name = "~/footage/reef"
	check("a name typed as a path offers nothing for the folders above it", NewKit.facts(ctx, sheet).suggest == nil)
	sheet.form.fresh.name = "~/dev/footage-tests"
	check("but its own folder does", NewKit.facts(ctx, sheet).reason == "resolve: “footage” is in the name", NewKit.facts(ctx, sheet).reason)
end

-- The policy, the budget -------------------------------------------------------------

do
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:resolve-*","mcp:davinci"]}}')
	local ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", RESOLVE)
	local facts = NewKit.facts(ctx, sheet)
	check("what the sphere denies is not counted, and the line says it",
		facts.reason == "films denies resolve-*, davinci" and facts.detail == "2 skills · calendar · ≈1k", tostring(facts.reason) .. " / " .. facts.detail)
	spheres('"~/films/series":{"deny":["quiet"]}', nil, '{"quiet":{"items":["skill:shotlist","mcp:calendar"]}}')
	ctx, sheet = form("~/films/series/reef")
	check("what an entry above denies leaves the sphere's own kit too", NewKit.facts(ctx, sheet).detail == "1 skill · ≈50", NewKit.facts(ctx, sheet).detail)
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:epu?"]}}')
	ctx, sheet = form("~/films/reef")
	facts = NewKit.facts(ctx, sheet)
	check("a pattern that only omp can match makes the count a limit", facts.detail == "up to 2 skills · calendar · ≈1k"
		and facts.offers[2].counts == "up to 1 skill", facts.detail .. " / " .. facts.offers[2].counts)

	-- Kit's last check still had a deny that the spheres file lost.
	local reply = scan()
	reply.columns[1].cells["2"] = { state = "closed", list = "quiet" }
	reply.contextCosts[1].skills, reply.contextCosts[1].startTokens = 1, 50
	Kit.snapshot = function() return reply end
	spheres()
	ctx, sheet = form("~/films/reef")
	-- Its tokens come with Kit's next check.
	check("what the policy opened since the check counts again", NewKit.facts(ctx, sheet).detail == "2 skills · calendar · ≈950", NewKit.facts(ctx, sheet).detail)
	Kit.snapshot = scan
end

-- A project in no sphere ----------------------------------------------------------------

do
	spheres()
	local ctx, sheet = form("~/else/reef")
	check("a project in no sphere gets the global kit, counted", NewKit.facts(ctx, sheet).detail == "1 skill · ≈50", NewKit.facts(ctx, sheet).detail)
	tap(ctx, "new-bundle", PRESS)
	check("and a bundle adds to it", NewKit.facts(ctx, sheet).detail == "2 skills · ≈90", NewKit.facts(ctx, sheet).detail)
	spheres('"~/else":{"bundles":["' .. PRESS .. '"]}')
	ctx, sheet = form("~/else/reef")
	check("so does one that a folder above gives", NewKit.facts(ctx, sheet).detail == "2 skills · ≈90", NewKit.facts(ctx, sheet).detail)
end

-- The spheres file is newer than Kit's last check -----------------------------------------

do
	spheres(nil, ',"bundles":["' .. PRESS .. '"]')
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("a bundle that the sphere uses since then is given and counted, not offered",
		names(facts.offers) == "resolve dev" and facts.detail == "3 skills · calendar · ≈1.1k", names(facts.offers) .. " / " .. facts.detail)
	spheres(nil, ',"also_use":["dev"]')
	ctx, sheet = form("~/films/reef")
	check("so are the bundles of a sphere that it also uses", names(NewKit.facts(ctx, sheet).offers) == "resolve press")

	local reply = scan()
	table.insert(reply.columns[1].bundles, PRESS)
	reply.bundles[5].spheres = { "films" }
	reply.columns[1].cells["9"] = { state = "open", tokens = 40 }
	reply.contextCosts[1].skills, reply.contextCosts[1].startTokens = 3, 150
	Kit.snapshot = function() return reply end
	spheres()
	ctx, sheet = form("~/films/reef")
	facts = NewKit.facts(ctx, sheet)
	check("a bundle that it stopped using is offered again and not counted",
		names(facts.offers) == "resolve press dev" and facts.detail == "2 skills · calendar · ≈1k", names(facts.offers) .. " / " .. facts.detail)

	-- Move to Kit: the scan shows the new place, the spheres file keeps the old one.
	reply = scan()
	local moved = KIT .. "films"
	reply.bundles[2].path, reply.columns[1].bundles = moved, { moved }
	for _, i in { 2, 3 } do reply.items[i].bundle = moved end
	spheres()
	policy = string.sub(policy, 1, -2) .. ',"editors":{"simul":{"kit_folder":"~/.config/simul/kit","adopted_bundles":{"films":{"source":"~/films/.agents"}}}}}'
	Store.reset()
	ctx, sheet = form("~/films/reef")
	facts = NewKit.facts(ctx, sheet)
	check("a bundle that moved to the Kit folder is still the sphere's own",
		facts.kit == "films" and names(facts.offers) == "resolve press dev" and facts.detail == "2 skills · calendar · ≈1k", names(facts.offers) .. " / " .. facts.detail)

	-- Kit's page checks again while the form is open.
	local live = require("../lib/kit_model").load(scan())
	Kit.snapshot = function() return live end
	NewKit.facts(ctx, sheet)
	reply = scan()
	reply.items[9].name = "novel"
	table.remove(reply.bundles, 4)
	live = require("../lib/kit_model").load(reply)
	check("a new check of the page shows at once", names(NewKit.facts(ctx, sheet).offers) == "press dev", names(NewKit.facts(ctx, sheet).offers))
	Kit.snapshot = scan
end

do
	-- Simul reads a linked spheres file again: for a moment it has no file to show.
	spheres()
	local ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	local view = Editor.view
	Editor.view = function(of)
		local out = table.clone(view(of))
		out.link_pending, out.link_issue, out.writable = true, "Reading sphere links…", false
		return out
	end
	check("the line stays while Simul follows the links of a linked file, and the send works", NewKit.facts(ctx, sheet) ~= nil and written(ctx, sheet) == PRESS)
	-- Kit wrote both for a start that failed.
	tap(ctx, "new-bundle", RESOLVE)
	policy = text_of('"~/films/reef":{"bundles":["~/.config/simul/kit/bundles/resolve","' .. PRESS .. '"]}')
	check("the send reads the project's entry all the same", written(ctx, sheet) == nil)
	tap(ctx, "new-bundle", RESOLVE)
	check("so that it takes off what you turned off", written(ctx, sheet) == "-" .. RESOLVE)
	sheet.form.cwd = "~/dev/reef"
	check("but not for another folder", NewKit.facts(ctx, sheet) == nil)
	Editor.view = view
end

do
	spheres()
	policy = string.gsub(policy, "%],\"projects\"", ',{"name":"repos","auto_adds":[{"kind":"marker","value":".git"}],"bundles":["' .. PRESS .. '"]}],"projects"')
	Store.reset()
	local ctx, sheet = form("~/else/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("a sphere that adds every Git repository has the project with git init", facts.kit == "repos" and names(facts.offers) == "resolve films dev", names(facts.offers))
	local text = policy
	policy = string.gsub(policy, '%.git"', '.git/HEAD"')
	Store.reset()
	check("also by another path that git init always makes", NewKit.facts(form("~/else/reef")).kit == "repos")
	policy = text
	Store.reset()
	check("it counts what Kit never checked there once", facts.detail == "2 skills · ≈90", facts.detail)
	local reply = scan()
	table.insert(reply.columns, { name = "repos", checked = false, estimated = false, folders = {}, cells = {} })
	table.insert(reply.contextCosts, { sphere = "repos", skills = 2, descriptionTokens = 90, startTokens = 90, estimateOnly = true })
	reply.bundles[5].spheres = { "repos" }
	Kit.snapshot = function() return reply end
	ctx, sheet = form("~/else/reef")
	check("also when Kit has an estimate of its start and no check", NewKit.facts(ctx, sheet).detail == "2 skills · ≈90", NewKit.facts(ctx, sheet).detail)
	-- The estimate knows what the sphere itself denies.
	reply = scan()
	table.insert(reply.contextCosts, { sphere = "repos", skills = 1, descriptionTokens = 40, startTokens = 40, estimateOnly = true })
	reply.bundles[5].spheres = { "repos" }
	Kit.snapshot = function() return reply end
	policy = string.gsub(string.gsub(policy, '"name":"repos"', '"name":"repos","deny":["quiet"]'), '"projects"', '"lists":{"quiet":{"items":["skill:find-docs"]}},"projects"')
	Store.reset()
	check("and not what the sphere denies", NewKit.facts(form("~/else/reef")).detail == "1 skill · ≈40", NewKit.facts(form("~/else/reef")).detail)
	policy = text
	Store.reset()
	Kit.snapshot = scan
	sheet.form.fresh.git = false
	facts = NewKit.facts(ctx, sheet)
	check("and not without", facts.kit == nil and names(facts.offers) == "resolve press films dev", names(facts.offers))
end

do
	-- A server that every project has, and a bundle in a folder above a sphere's.
	local estimate = true
	Kit.snapshot = function()
		local reply = scan()
		table.insert(reply.items, item("mcp", "tickets", HOME .. "/.omp/agent", 30))
		reply.columns[1].cells["10"] = { state = "open", tokens = 30 }
		table.insert(reply.bundles, bundle(HOME .. "/group"))
		table.insert(reply.items, item("skill", "minutes", HOME .. "/group", 10, "Write minutes"))
		reply.contextCosts[1].estimateOnly = estimate
		return reply
	end
	spheres(nil, ',"auto_adds":[{"kind":"folder","value":"~/group/clients"}]')
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("the detail names every server that loads", facts.detail == "2 skills · calendar · tickets · ≈1k", facts.detail)
	check("a bundle that Kit takes for no project is not offered", names(facts.offers) == "resolve press dev", names(facts.offers))
	ctx, sheet = form("~/else/reef")
	check("also in no sphere", NewKit.facts(ctx, sheet).detail == "1 skill · tickets · ≈80", NewKit.facts(ctx, sheet).detail)
	estimate = false
	ctx, sheet = form("~/films/reef")
	check("a start that Kit measured holds their tools already", NewKit.facts(ctx, sheet).detail == "2 skills · calendar · tickets · ≈110", NewKit.facts(ctx, sheet).detail)
	Kit.snapshot = scan
end

do
	-- A sphere inside another: its projects get both, and Kit's cost has one of them.
	local function detail(cwd, change, projects, films, lists)
		Kit.snapshot = function()
			local reply = scan()
			if change then change(reply) end
			return reply
		end
		spheres(projects, films, lists)
		local ctx, sheet = form(cwd)
		local facts = NewKit.facts(ctx, sheet)
		Kit.snapshot = scan
		return facts.detail, facts
	end
	local got = detail("~/dev/clips/reef", function(reply)
		reply.columns[1].bundles = { FILMS, DEV }
		reply.columns[1].cells["4"] = { state = "open", tokens = 70 }
	end, nil, ',"auto_adds":[{"kind":"folder","value":"~/dev/clips"}]')
	check("a project in two spheres counts the skills of both", got == "3 skills · calendar · ≈1.1k", got)
	got = detail("~/dev/clips/reef", function(reply)
		reply.columns[1].bundles = { FILMS, DEV }
		reply.columns[1].cells["4"] = { state = "open", tokens = 70 }
		-- films has a copy, which the cost has, and omp loads the one of dev.
		table.insert(reply.items, item("skill", "review", FILMS, 70, "Review code"))
		reply.columns[1].cells["10"] = { state = "closed" }
		reply.contextCosts[1].startTokens = 600
	end, nil, ',"auto_adds":[{"kind":"folder","value":"~/dev/clips"}]')
	check("and the tokens of a skill that both have once", got == "3 skills · calendar · ≈1.5k", got)

	-- A light scan: new bundles and costs, the cells of the last check.
	local function used(reply)
		reply.bundles[5].spheres = { "films" }
		reply.columns[1].stale = true
		reply.contextCosts[1].skills, reply.contextCosts[1].startTokens = 3, 1030
	end
	got = detail("~/films/reef", used, nil, ',"bundles":["' .. PRESS .. '"]')
	check("a bundle that only the costs have counts once", got == "3 skills · calendar · ≈1k+", got)
	got = detail("~/films/reef", function(reply)
		reply.columns[1].stale, reply.contextCosts[1].startTokens = true, 1060
	end, nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:shotlist"]}}')
	check("a deny that the costs know takes nothing off again", got == "1 skill · calendar · ≈1.1k+", got)
	got = detail("~/films/reef", function(reply)
		reply.columns[1].bundles = { FILMS, DEV }
		reply.columns[1].cells["4"] = { state = "open", tokens = 70 }
		reply.bundles[3].spheres = { "dev" }
		reply.contextCosts[1].startTokens = 600
	end, nil, ',"also_use":["dev"]')
	check("the costs have the bundles of a sphere that it also uses", got == "3 skills · calendar · ≈1.5k", got)
	got = detail("~/films/reef", function(reply)
		reply.columns[1].stale = true
		reply.columns[1].bundles = { FILMS, PRESS }
		reply.columns[1].cells["9"] = { state = "open", tokens = 40 }
	end)
	check("and one that only the check has counts not at all", got == "2 skills · calendar · ≈110+", got)
	got = detail("~/films/reef", function(reply)
		reply.columns[1].bundles = { FILMS, PRESS }
		reply.columns[1].cells["9"] = { state = "open", tokens = 40 }
	end)
	check("nor does its cost change by one that only the checked project had", got == "2 skills · calendar · ≈1k", got)
	got = detail("~/films/reef", function(reply)
		reply.columns[1].stale, reply.contextCosts[1].startTokens, reply.contextCosts[1].estimateOnly = true, 2000, false
		table.insert(reply.items, item("skill", "colour-chart", FILMS, 30, "A new skill"))
	end)
	check("a skill that is new since the check counts", got == "3 skills · calendar · ≈2k", got)

	-- Items in no bundle: in the home folder, and in the folder that Kit checked.
	local function loose(reply)
		for i, path in { HOME .. "/.tools/skills/hammer", HOME .. "/films/.tools/skills/slate" } do
			table.insert(reply.items, { kind = "skill", name = "loose-" .. i, path = path, tokens = 20 })
			reply.columns[1].cells[tostring(#reply.items)] = { state = "open", tokens = 20 }
		end
	end
	got = detail("~/films/reef", loose)
	check("what omp finds in the home folder loads, and not what the checked folder has", got == "3 skills · calendar · ≈1k", got)
	got = detail("~/else/reef", loose)
	check("also in no sphere", got == "2 skills · ≈70", got)

	-- Two bundles with a skill of one name: omp loads one.
	local function twice(reply)
		table.insert(reply.items, item("skill", "shotlist", HOME .. "/.omp/agent", 60, "Another shot list"))
		reply.columns[1].cells["10"] = { state = "open", alias = true }
	end
	got = detail("~/films/reef", twice)
	check("a skill of one name counts once", got == "2 skills · calendar · ≈1k", got)
	got = detail("~/films/series/reef", twice, '"~/films/series":{"deny":["quiet"]}', nil, '{"quiet":{"items":["skill:shotlist","mcp:calendar"]}}')
	check("and a deny takes it off once", got == "1 skill · ≈50", got)

	-- Each file of rules loads, whatever its name.
	got = detail("~/films/reef", function(reply)
		reply.columns[1].stale = true
		table.insert(reply.items, item("rule", "headings", HOME .. "/.omp/agent", 200))
		table.insert(reply.items, item("rule", "headings", PRESS, 300))
		reply.contextCosts[1].startTokens = 310
	end, nil, ',"bundles":["' .. PRESS .. '"]')
	check("two rules of one name are two", got == "3 skills · calendar · ≈650+", got)
	-- films has a copy that is off in its file, and dev has one that loads.
	got = detail("~/dev/clips/reef", function(reply)
		reply.columns[1].bundles = { FILMS, DEV }
		local off = item("skill", "review", FILMS, 70, "Review code")
		off.disabled = true
		table.insert(reply.items, off)
		reply.columns[1].cells["10"], reply.columns[1].cells["4"] = { state = "closed" }, { state = "open", tokens = 70 }
		reply.contextCosts[1].startTokens = 600
	end, nil, ',"auto_adds":[{"kind":"folder","value":"~/dev/clips"}]')
	check("a copy that is off is not in the cost", got == "3 skills · calendar · ≈1.6k", got)
	got = detail("~/else/reef", function(reply) reply.items[1].switchedOff = true end)
	check("what your omp settings switch off does not load", got == nil, got)
	-- Kit's estimate shows a server as open that your own list of servers keeps out.
	got = detail("~/films/reef", function(reply) reply.columns[1].estimated, reply.items[3].switchedOff = true, true end)
	check("an estimate is no check by omp", got == "2 skills · ≈110", got)

	-- A package that every start loads.
	local PACKAGE = HOME .. "/.omp/agent/extensions/tools"
	got = detail("~/else/reef", function(reply)
		table.insert(reply.bundles, { path = PACKAGE, kind = "package", spheres = {} })
		table.insert(reply.items, item("skill", "wrench", PACKAGE, 30, "Turn a bolt"))
		table.insert(reply.items, item("mcp", "bench", PACKAGE, 20))
		local off = item("skill", "saw", PACKAGE, 30, "Cut a plank")
		off.disabled = true
		table.insert(reply.items, off)
	end)
	check("a project in no sphere gets the packages of omp too, without what is off", got == "2 skills · bench · ≈100", got)

	-- An entry of a folder above, with a bundle that a sphere's folder is in by now.
	local facts
	got, facts = detail("~/else/reef", function(reply)
		table.insert(reply.bundles, bundle(HOME .. "/group"))
		table.insert(reply.items, item("skill", "minutes", HOME .. "/group", 10, "Write minutes"))
	end, '"~/else":{"bundles":["~/group"]}', ',"auto_adds":[{"kind":"folder","value":"~/group/clients"}]')
	check("omp takes no bundle that holds a sphere's folder", got == "1 skill · ≈50" and names(facts.offers) == "resolve press films dev", got)

	-- Rules that Kit denies are not in the list itself.
	local TOOLS = HOME .. "/.config/simul/kit/bundles/tools"
	local function ruled(reply)
		table.insert(reply.bundles, bundle(TOOLS))
		table.insert(reply.items, item("rule", "headings", HOME .. "/.omp/agent", 200))
		table.insert(reply.items, item("rule", "guide", TOOLS, 200))
		reply.columns[1].cells["10"] = { state = "closed", list = "quiet" }
	end
	local view = Editor.view
	Editor.view = function(of)
		policy = string.gsub(policy, "}$", ',"editors":{"simul":{"rule_items":{"quiet":["rule:headings","rule:guide"],"other":["rule:x"]}}}}')
		Store.reset()
		return view(of)
	end
	got, facts = detail("~/films/reef", ruled, nil, ',"deny":["quiet"]', '{"quiet":{"items":[]}}')
	check("a rule that Kit denies adds no tokens, and its bundle has nothing to offer",
		got == "2 skills · calendar · ≈1k" and names(facts.offers) == "resolve press dev", got .. " / " .. names(facts.offers))
	Editor.view = function(of)
		policy = string.gsub(policy, "}$", ',"editors":{"simul":{"rule_items":{"quiet":["rule:guide","headings"]}}}}')
		Store.reset()
		return view(of)
	end
	got, facts = detail("~/films/reef", ruled, nil, ',"deny":["quiet"]', '{"quiet":{"items":[]}}')
	check("a list with a rule that nobody can read denies no rule, as in Kit", names(facts.offers) == "resolve press tools dev", names(facts.offers))
	Editor.view = view

	-- Without a check of the sphere, its cost has what a folder above denies.
	got = detail("~/films/series/reef", function(reply) reply.columns[1].stale = true end,
		'"~/films/series":{"deny":["quiet"]}', nil, '{"quiet":{"items":["skill:shotlist"]}}')
	check("a skill that a folder above denies takes its tokens along", got == "1 skill · calendar · ≈50+", got)
	-- Kit's estimate of a cost has no subagents.
	local function helped(reply)
		table.insert(reply.items, item("agent", "gaffer", FILMS, 60))
		reply.columns[1].cells["10"] = { state = "open", tokens = 60 }
	end
	got = detail("~/films/series/reef", helped, '"~/films/series":{"deny":["quiet"]}', nil, '{"quiet":{"items":["agent:gaffer","mcp:calendar"]}}')
	check("a subagent that it denies takes none", got == "2 skills · ≈110", got)
	-- films gives the project its bundle, and dev denies one skill of it.
	local text = '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films","auto_adds":[{"kind":"folder","value":"~/dev/clips"}]},'
		.. '{"name":"dev","projects_folder":"~/dev","deny":["quiet"]}],"lists":{"quiet":{"items":["skill:shotlist","mcp:calendar"]}},"projects":{}}'
	for _, stale in { false, true } do
		Kit.snapshot = function()
			local reply = scan()
			reply.columns[1].stale = stale
			reply.columns[1].bundles = { FILMS, DEV }
			reply.columns[1].cells["2"], reply.columns[1].cells["3"] = { state = "closed", list = "quiet" }, { state = "closed", list = "quiet" }
			reply.columns[1].cells["4"] = { state = "open", tokens = 70 }
			return reply
		end
		policy = text
		Store.reset()
		got = NewKit.facts(form("~/dev/clips/reef")).detail
		check("what another sphere denies leaves the cost" .. (if stale then ", also without a check" else ""), got == "2 skills · ≈120", got)
	end
	-- dev denies it in the films folder too, so the cost never had it.
	for _, stale in { false, true } do
		Kit.snapshot = function()
			local reply = scan()
			reply.columns[1].stale = stale
			reply.columns[1].bundles = { FILMS, DEV }
			reply.columns[1].cells["2"] = { state = "closed", list = "quiet" }
			reply.columns[1].cells["4"] = { state = "open", tokens = 70 }
			reply.contextCosts[1].skills, reply.contextCosts[1].startTokens = 1, 50
			return reply
		end
		policy = '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films"},'
			.. '{"name":"dev","projects_folder":"~/dev","auto_adds":[{"kind":"folder","value":"~/films"}],"deny":["quiet"]}],"lists":{"quiet":{"items":["skill:shotlist","mcp:calendar"]}},"projects":{}}'
		Store.reset()
		got = NewKit.facts(form("~/films/reef")).detail
		check("and what is denied in the sphere's own folder does not" .. (if stale then ", also without a check" else ""), got == "2 skills · ≈120", got)
	end
	-- The shot list is only for spheres that allow it. dev does, and it has the films folder too. The cost is for films alone.
	Kit.snapshot = function()
		local reply = scan()
		reply.columns[1].bundles = { FILMS, DEV }
		reply.columns[1].cells["4"] = { state = "open", tokens = 70 }
		reply.contextCosts[1].skills, reply.contextCosts[1].startTokens = 1, 50
		return reply
	end
	policy = '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films"},'
		.. '{"name":"dev","projects_folder":"~/dev","auto_adds":[{"kind":"folder","value":"~/films"}],"allow":["gear"]}],"lists":{"gear":{"restricted":true,"items":["skill:shotlist"]}},"projects":{}}'
	Store.reset()
	got = NewKit.facts(form("~/films/reef")).detail
	check("what only another sphere allows adds its tokens", got == "3 skills · calendar · ≈1.1k", got)
	-- dev is where the films folder is placed by hand, and it has each Git repository.
	Kit.snapshot = function()
		local reply = scan()
		reply.columns[1].cells["2"] = { state = "closed", list = "quiet" }
		reply.contextCosts[1].skills, reply.contextCosts[1].startTokens = 1, 50
		return reply
	end
	policy = '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films"},{"name":"dev","projects_folder":"~/dev","auto_adds":[{"kind":"marker","value":".git"}],"deny":["quiet"]}],'
		.. '"placements":{"~/films":"dev"},"lists":{"quiet":{"items":["skill:shotlist","mcp:calendar"]}},"projects":{}}'
	Store.reset()
	got = NewKit.facts(form("~/films/reef")).detail
	check("nor what a placement of that folder denies", got == "2 skills · ≈120", got)
	policy = string.gsub(policy, ',"auto_adds":%[%b{}%]', "")
	Store.reset()
	got = NewKit.facts(form("~/films/reef")).detail
	check("a project that this placement does not hold gets it, with its tokens", got == "2 skills · calendar · ≈1k", got)
	got = detail("~/films/reef", function(reply)
		table.insert(reply.items, item("skill", "blank", FILMS, 30))
		reply.columns[1].cells["10"] = { state = "closed", reason = "It has no description" }
	end)
	check("what omp skipped does not load, and is not in the cost", got == "2 skills · calendar · ≈1k", got)
	-- The films folder is a repository, and a sphere of its remote denies the shot list. Kit's cost knows no remotes.
	files = { [HOME .. "/films/.git"] = "", [HOME .. "/films/.git/config"] = '[remote "origin"]\n\turl = https://example.com/team/films.git\n' }
	Kit.snapshot = function()
		local reply = scan()
		reply.columns[1].cells["2"] = { state = "closed", list = "quiet" }
		return reply
	end
	policy = '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films"},{"name":"team","auto_adds":[{"kind":"remote","value":"example.com/team/*"}],"deny":["quiet"]}],'
		.. '"lists":{"quiet":{"items":["skill:shotlist"]}},"projects":{}}'
	Store.reset()
	local ctx, sheet = form("~/films/reef")
	sheet.form.fresh.git = false
	check("what the remote of that folder denies leaves the cost", NewKit.facts(ctx, sheet).detail == "1 skill · calendar · ≈950", NewKit.facts(ctx, sheet).detail)
	sheet.form.fresh.git = true
	check("and is in it for a repository of its own", NewKit.facts(ctx, sheet).detail == "2 skills · calendar · ≈1k", NewKit.facts(ctx, sheet).detail)
	files = {}
	Kit.snapshot = scan

	-- Folders that are gone since Kit's check.
	gone = { [PRESS] = true, [DEV] = true }
	got, facts = detail("~/films/reef", nil, nil, ',"also_use":["dev"]')
	check("a bundle whose folder is gone is not offered and does not count", names(facts.offers) == "resolve" and got == "2 skills · calendar · ≈1k", got)
	gone = {}
	spheres()
	ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	gone = { [PRESS] = true }
	local lost = "! Kit cannot add press here now. Send again to start without it."
	check("one that goes while the form is open stops the send, once", written(ctx, sheet) == lost and written(ctx, sheet) == nil)
	ctx, sheet = form("~/films/reef")
	gone = {}
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	gone = { [PRESS] = true }
	spheres(nil, ',"bundles":["' .. PRESS .. '"]')
	check("also when the sphere gives it by now", written(ctx, sheet) == lost)
	gone = {}
end

do
	-- Links: the scan shows the real paths, and the file's own spellings with them.
	local REAL = "/Volumes/sync"
	local function linked(reply)
		for _, at in { 2, 4 } do
			local b = reply.bundles[at]
			b.names, b.path = { b.path }, REAL .. string.sub(b.path, #HOME + 1)
			for _, row in reply.items do if row.bundle == b.names[1] then row.bundle = b.path end end
		end
		reply.columns[1].bundles = { reply.bundles[2].path }
		return reply
	end
	Kit.snapshot = function() return linked(scan()) end
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour") .. "," .. string.format(entry, "reef"))
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("a projects folder behind a link gives its own bundle", facts.kit == "films" and names(facts.offers) == "resolve press dev", names(facts.offers))
	check("an entry that names a bundle through a link is the folder's own", facts.reason == "The last project here used resolve" and written(ctx, sheet) == nil, facts.reason)
	tap(ctx, "new-bundle", facts.offers[1].path)
	check("and goes when you take it off", written(ctx, sheet) == "-" .. facts.offers[1].path)
	ctx, sheet = form("~/films/kelp")
	check("the habit counts it", NewKit.facts(ctx, sheet).reason == "All 3 projects in films use resolve", NewKit.facts(ctx, sheet).reason)

	-- Kit attaches no link and no bundle of another tool.
	Kit.snapshot = function()
		local reply = scan()
		reply.bundles[4].plainDirectory = false
		reply.bundles[5].managedSource = true
		return reply
	end
	spheres(string.format(entry, "reef") .. ',"~/films/series":{"bundles":["' .. PRESS .. '"]}')
	ctx, sheet = form("~/films/reef")
	facts = NewKit.facts(ctx, sheet)
	check("a link in the folder's old entry counts and is not offered", names(facts.offers) == "dev" and facts.detail == "4 skills · calendar · davinci · ≈1.2k+" and written(ctx, sheet) == nil, facts.detail)
	ctx, sheet = form("~/films/series/reef")
	check("a bundle of another tool does not load", NewKit.facts(ctx, sheet).detail == "2 skills · calendar · ≈1k", NewKit.facts(ctx, sheet).detail)
	Kit.snapshot = scan
end

do
	spheres()
	local ctx, sheet = form("~/films/reef")
	check("a start within the budget names no budget", not NewKit.facts(ctx, sheet).over)
	local reply = scan()
	reply.contextCosts[1].startTokens = 40000
	Kit.snapshot = function() return reply end
	ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	Kit.snapshot = scan
	check("a start over the budget names both", facts.over and string.find(facts.detail, "≈40.9k of 32k", 1, true) ~= nil, facts.detail)
end

-- When there is no line --------------------------------------------------------------

do
	policy = nil
	Store.reset()
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("without a spheres file every bundle can still be added", facts.kit == nil and names(facts.offers) == "resolve press films dev", names(facts.offers))
	local reply = scan()
	reply.columns, reply.contextCosts = {}, {}
	Kit.snapshot = function() return reply end
	ctx, sheet = form("~/films/reef")
	facts = NewKit.facts(ctx, sheet)
	Kit.snapshot = scan
	check("and the global kit counts without the check of any sphere", facts.detail == "1 skill · ≈50", facts.detail)
	tap(ctx, "new-bundle", PRESS)
	check("and the start adds it", written(ctx, sheet) == PRESS)
end

do
	spheres()
	local ctx, sheet = form("~/films/reef")
	sheet.form.fresh.kind = "temp"
	check("a temp agent has no line", NewKit.facts(ctx, sheet) == nil)
	sheet.form.fresh = nil
	check("an existing project has none", NewKit.facts(ctx, sheet) == nil)
	Kit.snapshot = function() return nil end
	ctx, sheet = form("~/films/reef")
	check("without an inventory there is none, and the start writes nothing", NewKit.facts(ctx, sheet) == nil and written(ctx, sheet) == nil)
	Kit.snapshot = scan
	policy = string.gsub(policy, '"tools"', '"hand"')
	Store.reset()
	ctx, sheet = form("~/films/reef")
	check("a spheres file that you keep by hand takes none", NewKit.facts(ctx, sheet) == nil)
end

-- An entry that an old project of the same folder left ---------------------------------

do
	spheres(string.format(entry, "reef"))
	local ctx, sheet = form("~/films/reef")
	local facts = NewKit.facts(ctx, sheet)
	check("a leftover entry shows as on, with its reason, and the start leaves it", facts.on[RESOLVE] and written(ctx, sheet) == nil
		and facts.reason == "The last project here used resolve", facts.reason)
	tap(ctx, "new-bundle", RESOLVE)
	check("taken off, the start clears it", written(ctx, sheet) == "-" .. RESOLVE)
	tap(ctx, "new-bundle", RESOLVE)
	tap(ctx, "new-bundle", PRESS)
	check("a bundle beside it is only added", written(ctx, sheet) == PRESS)

	spheres('"/private/tmp/reef":{"bundles":["' .. RESOLVE .. '"]}')
	ctx, sheet = form("/tmp/reef")
	check("an entry with the other spelling of /tmp is the folder's own", NewKit.facts(ctx, sheet).on[RESOLVE] and written(ctx, sheet) == nil)
	tap(ctx, "new-bundle", RESOLVE)
	check("also to take it off", written(ctx, sheet) == "-" .. RESOLVE)

	-- Kit wrote the bundle for a start that failed after it. The cached file is a moment old.
	spheres()
	ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", RESOLVE)
	NewKit.facts(ctx, sheet)
	policy = text_of(string.format(entry, "reef"))
	tap(ctx, "new-bundle", RESOLVE)
	check("the send reads the file again, so your last choice wins", written(ctx, sheet) == "-" .. RESOLVE)
end

-- A choice that Kit cannot do any more ---------------------------------------------------

do
	local lost = "! Kit cannot add press here now. Send again to start without it."
	spheres()
	local ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	tap(ctx, "new-bundle", RESOLVE)
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:epub"]}}')
	check("a bundle with nothing left for the project stops the send, once", written(ctx, sheet) == lost and written(ctx, sheet) == RESOLVE)
	spheres()
	check("if Kit can add it again, it goes", written(ctx, sheet) == RESOLVE .. " " .. PRESS)
	spheres(nil, ',"bundles":["' .. PRESS .. '"]')
	check("one that the sphere gives by now is no loss", written(ctx, sheet) == RESOLVE)
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:epub"]}}')
	check("and a new loss of it is told again", written(ctx, sheet) == lost)
	spheres()
	View.line(ctx, sheet, false, function() return "" end)
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:epub"]}}')
	check("also when the line showed it between the two", written(ctx, sheet) == lost)
	spheres(nil, ',"bundles":["' .. table.concat({ PRESS, RESOLVE, DEV }, '","') .. '"]')
	check("(then there is nothing to add)", View.line(ctx, sheet, false, function() return "" end) == nil)
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:epub"]}}')
	check("or when the sphere gave it", written(ctx, sheet) == lost)
	spheres()
	policy = string.gsub(policy, '"tools"', '"hand"')
	local none = written(ctx, sheet)
	check("a file that Simul cannot write any more says so, once",
		none == "! Kit cannot change bundles now. Send again to start without your choice." and written(ctx, sheet) == nil, none)

	-- What the line showed as on by itself is a promise too.
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"))
	ctx, sheet = form("~/films/reef")
	View.line(ctx, sheet, false, function() return "" end)
	policy = text_of(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"), ',"deny":["quiet"]', '{"quiet":{"items":["skill:resolve-*","skill:shotlist","mcp:davinci"]}}')
	none = written(ctx, sheet)
	check("a habit that Kit cannot follow any more says so", none == "! Kit cannot add resolve here now. Send again to start without it.", none)

	-- The line shows a habit no more once it is lost, and a choice stays.
	local both = '{"quiet":{"items":["skill:resolve-*","skill:shotlist","mcp:davinci","skill:epub"]}}'
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"))
	ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	View.line(ctx, sheet, false, function() return "" end)
	policy = text_of(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"), ',"deny":["quiet"]', both)
	none = written(ctx, sheet)
	check("two losses are one message", none == "! Kit cannot add press, resolve here now. Send again to start without them.", none)
	View.line(ctx, sheet, false, function() return "" end)
	check("and the next send goes", written(ctx, sheet) == nil)
	sheet.form.cwd = "~/films/wreck"
	check("another project hears of its own loss", written(ctx, sheet) == lost, written(ctx, sheet))
	spheres(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"))
	ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	View.line(ctx, sheet, false, function() return "" end)
	policy = text_of(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"), ',"deny":["quiet"]', string.gsub(both, ',"skill:epub"', ""))
	check("one of two is lost", written(ctx, sheet) == "! Kit cannot add resolve here now. Send again to start without it.")
	policy = text_of(string.format(entry, "coral") .. "," .. string.format(entry, "harbour"), ',"deny":["quiet"]', both)
	check("a loss beside one that you know is told too", written(ctx, sheet) == "! Kit cannot add press, resolve here now. Send again to start without them.")
end

do
	-- Two bundles with one name, and a bundle that moves while the form is open.
	local OUTSIDE = HOME .. "/outside/press"
	local reply = scan()
	table.insert(reply.bundles, bundle(OUTSIDE))
	table.insert(reply.items, item("skill", "binding", OUTSIDE, 40, "Bind a book"))
	Kit.snapshot = function() return reply end
	spheres()
	local ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	tap(ctx, "new-bundle", OUTSIDE)
	local lost = "! Kit cannot add press here now. Send again to start without it."
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:epub"]}}')
	check("the first press is lost", written(ctx, sheet) == lost)
	spheres(nil, ',"deny":["quiet"]', '{"quiet":{"items":["skill:binding"]}}')
	check("the other press is another loss", written(ctx, sheet) == lost and written(ctx, sheet) == PRESS)

	local old = '"~/films/reef":{"bundles":["~/outside/press"]}'
	spheres(old)
	ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", OUTSIDE)
	check("a bundle of the old entry is off", written(ctx, sheet) == "-" .. OUTSIDE)
	local Model = require("../lib/kit_model")
	local here, without = Model.load(reply), Model.load(scan())
	Kit.snapshot = function() return without end
	check("it stays off when Kit loses it", written(ctx, sheet) == "-" .. OUTSIDE)
	reply = scan()
	table.insert(reply.bundles, bundle(KIT .. "binder"))
	table.insert(reply.items, item("skill", "binding", KIT .. "binder", 40, "Bind a book"))
	local there = Model.load(reply)
	local function in_kit(projects)
		return string.sub(text_of(projects), 1, -2) .. ',"editors":{"simul":{"kit_folder":"~/.config/simul/kit","adopted_bundles":{"binder":{"source":"~/outside/press"}}}}}'
	end
	Kit.snapshot = function() return there end
	policy = in_kit(old)
	check("and when it moves to the Kit folder", written(ctx, sheet) == "-" .. OUTSIDE and NewKit.facts(ctx, sheet).on[OUTSIDE] == false)
	Kit.snapshot = function() return here end
	policy = text_of(old)
	check("and when Undo takes it back", written(ctx, sheet) == "-" .. OUTSIDE and NewKit.facts(ctx, sheet).on[OUTSIDE] == false)
	-- Undo ran, and the form still has the check that found it in the Kit folder.
	reply = scan()
	local kept = bundle(KIT .. "binder")
	kept.movedFrom = OUTSIDE
	table.insert(reply.bundles, kept)
	table.insert(reply.items, item("skill", "binding", KIT .. "binder", 40, "Bind a book"))
	local before = Model.load(reply)
	Kit.snapshot = function() return before end
	gone = { [KIT .. "binder"] = true }
	check("also before Kit's next check", written(ctx, sheet) == "-" .. OUTSIDE and NewKit.facts(ctx, sheet).on[OUTSIDE] == false)
	gone = {}

	-- Kit moves it while the form still has the check from before the move.
	Kit.snapshot = function() return here end
	spheres()
	ctx, sheet = form("~/films/reef")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", OUTSIDE)
	policy, gone = in_kit(), { [OUTSIDE] = true }
	check("a chosen bundle that moves goes to Kit by the path that both know", written(ctx, sheet) == OUTSIDE)
	Kit.snapshot = function() return there end
	check("and also after Kit's next check", written(ctx, sheet) == OUTSIDE and NewKit.facts(ctx, sheet).on[OUTSIDE] == true)
	gone = {}
	Kit.snapshot = scan
end

-- The list and its keys ------------------------------------------------------------------

do
	spheres()
	local ctx, sheet, roster = form("~/films/reef", "Hello")
	local revealed
	local function focus(_roster, reveal) revealed = reveal and reveal[1] end
	local function press(name, mods)
		local key = mods or {}
		key.name = name
		return NewKit.key(roster, key, focus)
	end
	local chord = { name = "k", ctrl = true, alt = true }
	check("the list is closed: its keys are the message's", NewKit.facts(ctx, sheet) and not press("down") and not press("space"))
	local command = Route.key(Route.state(ctx), chord)
	NewKit.act(roster, command.act, command.value, command.key, focus)
	local text = policy
	policy = string.gsub(policy, '"tools"', '"hand"')
	Store.reset()
	check("a line that goes takes its open list with it, and the keys go back to the message", NewKit.facts(ctx, sheet) == nil and not press("enter"))
	policy = text
	Store.reset()
	NewKit.facts(ctx, sheet)
	NewKit.act(roster, command.act, command.value, command.key, focus)
	check("the chord opens the list on its first row", sheet.kit_list ~= nil and sheet.kit_list.cursor == 1)
	press("down")
	check("an arrow moves to the next row and shows it", sheet.kit_list.cursor == 2 and string.match(revealed, "%.b2$") ~= nil, revealed)
	check("space takes it, and the list stays", press("space") and written(ctx, sheet) == PRESS and sheet.kit_list ~= nil)
	check("Return takes too, and does not start the agent", press("enter") and written(ctx, sheet) == nil and sheet.kit_list ~= nil)
	check("a letter closes the list and goes to the message", not press("a", { text = "a" }) and sheet.kit_list == nil)
	tap(ctx, "new-bundles")
	check("on a Mac the open list takes the caret from the message", focused == "main.app" and Sheets.field_path(sheet) == nil)
	check("esc closes the list alone", press("escape") and sheet.kit_list == nil and ctx.ui.sheet == sheet)
	ctx.ui.return_touch = true
	tap(ctx, "new-bundles")
	check("on a phone the message keeps it, so the keyboard stays", focused == Sheets.field_path(sheet) and focused ~= nil)
	tap(ctx, "new-bundles")
	ctx.ui.return_touch = nil

	tap(ctx, "new-bundles")
	local tree = View.line(ctx, sheet, false, function() return "" end)
	check("a tap in the list keeps it", not NewKit.event(roster, { ev = "focus", id = "main.app.new.body.kit.anchor.pop.list.inner.b1.keep-new-bundle=x.editor" }, focus)
		and sheet.kit_list ~= nil and Fake.by_key(tree, "b1") ~= nil)
	check("a tap beside it only closes it", NewKit.event(roster, { ev = "action", id = "main.app.new.body.prompt.bar.send", act = "sheet-do" }, focus) and sheet.kit_list == nil)
	tap(ctx, "new-bundles")
	check("the phone's typing closes it and is kept", not NewKit.event(roster, { ev = "edit", id = "main.app.new.body.prompt.editor" }, focus) and sheet.kit_list == nil)
	tap(ctx, "new-bundle", RESOLVE)
	sheet.pending = "a1"
	tap(ctx, "new-bundle", RESOLVE)
	check("a start on its way keeps its bundles", sheet.bundles[RESOLVE] == true)
end

-- Your choice stays with the project's message ---------------------------------------------

do
	spheres()
	local ctx, sheet, roster = form("~/films/reef", "Cut the footage")
	NewKit.facts(ctx, sheet)
	tap(ctx, "new-bundle", PRESS)
	Kept.keep(roster)
	local again = { kind = "new", step = 1, filter = { text = "", cursor = 0 }, form = { cwd = "", prompt = { text = "", cursor = 0 } } }
	Kept.fill(again, Kept.take(ctx.ui, nil))
	ctx.ui.sheet = again
	check("a form that closed and opens again has your choice", written(ctx, again) == PRESS)
	NewAgent.back(again, ctx)
	check("back at the name, the choice waits", again.naming == true and again.bundles[PRESS] == true)
	NewAgent.end_name(again)
	check("back at the projects, it is gone", again.bundles == nil)
	Kept.failed(ctx.ui, { cwd = HOME .. "/films/reef", prompt = "Cut it", make = { git = true, bundles = { PRESS }, choices = { [PRESS] = true, [RESOLVE] = false } } })
	again = { kind = "new", step = 1, filter = { text = "", cursor = 0 }, form = { cwd = "", prompt = { text = "", cursor = 0 } } }
	Kept.fill(again, Kept.take(ctx.ui, nil))
	ctx.ui.sheet = again
	check("a start that failed after the form closed gives the choice back", written(ctx, again) == PRESS and again.bundles[RESOLVE] == false)
end

T.done()
