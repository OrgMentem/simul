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

local policy = ""
Editor.use({
	getenv = function(name) return ({ HOME = HOME, XDG_CONFIG_HOME = HOME .. "/.config" })[name] end,
	fs = {
		exists = function(path) return path == HOME .. "/.config/simul/spheres.json" end,
		read = function() return policy end, list = function() return {} end,
		write = function() end, mkdir = function() end, remove = function() end,
	},
	run = function(argv, _opts, done) if argv[3] == "--resolve" then done({ status = 0, stdout = argv[4] .. "\nfile\n" }) end end,
	now = function() return 1 end, plugin_dir = "/plugin",
})

local function spheres(projects, films, lists)
	policy = '{"version":2,"owner":"tools","spheres":[{"name":"films","projects_folder":"~/films"' .. (films or "") .. '},{"name":"dev","projects_folder":"~/dev"}]'
		.. (if lists then ',"lists":' .. lists else "") .. ',"projects":{' .. (projects or "") .. "}}"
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

local function form(cwd, message, settings)
	local name = string.match(cwd, "([^/]+)$")
	local sheet = { kind = "new", step = 2, row = false, options = {}, filter = { text = "", cursor = 0 },
		form = { cwd = cwd, fresh = { kind = "project", cwd = cwd, name = name, git = true }, prompt = { text = message or "", cursor = 0 } } }
	local ui = { sheet = sheet, drafts = {}, view = "agents", lane = "needs", cursor = {} }
	return { ui = ui, settings = settings or {}, list = { agents = {}, facts = { outdated = 0 } }, now = 1 }, sheet, { ui = ui }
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
local function written(ctx, sheet)
	local paths = NewKit.chosen(ctx, sheet)
	return if paths then table.concat(paths, " ") else nil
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
	check("a bundle that you took off is not offered again by words", NewKit.facts(ctx, sheet).suggest == nil)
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
	check("taken off, the start clears it", written(ctx, sheet) == "")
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
