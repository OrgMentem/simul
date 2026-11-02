--!strict
-- Run with: luau tests/menus.test.luau
-- The right-click menus (lib/menus.luau): which entries each agent, project
-- card and past line offers, that every entry id is an act the roster runs
-- with the value naming its target, that labels are the plugin's own text
-- (an agent's title reaches only the clipped header), that Tern's caps
-- show only for non-letter keys, and that the views hang the menus on the
-- cards, lines and project cards; plus the settings sheet's switches
-- (lib/v_sheets.luau).
local C = require("../lib/contracts")
local Card = require("../lib/v_card")
local Fake = require("./helpers/fake_ui")
local Menus = require("../lib/menus")
local Projects = require("../lib/v_projects")
local Route = require("../lib/route")
local Sheets = require("../lib/v_sheets")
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

-- The acts roster.luau's `perform` runs for a click; a menu entry's id must be one.
local ACTS: { [string]: boolean } = {
	jump = true,
	reply = true,
	dismiss = true,
	unpark = true,
	["sheet-interrupt"] = true,
	["sheet-close"] = true,
	["sheet-restart"] = true,
	["sheet-new"] = true,
	["new-here"] = true,
	resume = true,
	older = true,
	["copy-path"] = true,
	fold = true,
}

local function agent(pane: number, lane: C.Lane, state: string, extra: { [string]: any }?): C.Agent
	local a: C.Agent = {
		pane = pane,
		lane = lane,
		state = state :: any,
		since = NOW - 600,
		title = "agent " .. pane,
		project = "ledger",
		cwd = "/work/ledger",
		seen = false,
		dismissed = false,
		alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

-- The entry ids, in order (separators and headers left out).
local function ids(menu: { any }): { string }
	local out: { string } = {}
	for _, e in menu do
		if type(e) == "table" and e.id ~= nil then
			table.insert(out, e.id)
		end
	end
	return out
end

local function has(menu: { any }, id: string): boolean
	return table.find(ids(menu), id) ~= nil
end

local function entry(menu: { any }, id: string): any
	for _, e in menu do
		if type(e) == "table" and e.id == id then
			return e
		end
	end
	return nil
end

-- Every id is `<act>=<value>` with a known act and a value.
local function wellformed(menu: { any }): boolean
	for _, id in ids(menu) do
		local act, value = string.match(id, "^([^=]+)=(.+)$")
		if act == nil or value == nil or not ACTS[act] then
			return false
		end
	end
	return true
end

local function tidy(menu: { any }): boolean
	if menu[1] == "-" or menu[#menu] == "-" then
		return false
	end
	for i = 2, #menu do
		if menu[i] == "-" and menu[i - 1] == "-" then
			return false
		end
	end
	return true
end

-- Agent menus ------------------------------------------------------------------

local needs = agent(7, "needs", "idle", { reason = { kind = "asks", source = "judge" } })
local menu = Menus.agent(needs, "agents", true)
check(
	"needs-you card: jump, reply, dismiss, new agent, copy path and close",
	table.concat(ids(menu), " ") == "jump=7 reply=7 dismiss=7 sheet-new=/work/ledger copy-path=/work/ledger sheet-close=7",
	table.concat(ids(menu), " ")
)
check("every entry is an act the roster runs, with its target as the value", wellformed(menu))
check("the header names the agent; separators sit only between groups", menu[1].header == "agent 7" and tidy(menu))
check("close the agent is danger (its act opens the Cancel-first sheet)", entry(menu, "sheet-close=7").danger == true)
check("only ⏎ and ⇥ show caps; letter verbs show none (Tern writes letters in capitals)", (function(): boolean
	for _, e in menu do
		if type(e) == "table" and e.keys ~= nil then
			for _, key in e.keys do
				if string.match(key, "^%a$") ~= nil then
					return false
				end
			end
		end
	end
	return entry(menu, "jump=7").keys[1] == "⏎" and entry(menu, "reply=7").keys[1] == "⇥" and entry(menu, "dismiss=7").keys == nil
end)())
local in_projects = Menus.agent(needs, "projects", true)
check("the projects view starts the new agent on its card's plus line", has(in_projects, "new-here=/work/ledger") and not has(in_projects, "sheet-new=/work/ledger"))

local working_menu = Menus.agent(agent(8, "working", "working"), "agents", false)
check("a working agent: interrupt, no reply, no dismiss, no bring back", has(working_menu, "sheet-interrupt=8") and not has(working_menu, "reply=8") and not has(working_menu, "dismiss=8") and not has(working_menu, "unpark=8"))
check("a parked agent: bring back", has(Menus.agent(agent(9, "fleet", "parked"), "agents", false), "unpark=9"))
local omp = { version = "0.69.0", latest = "0.70.0", outdated = true }
check("an idle agent on an older omp: the restart review for it alone", has(Menus.agent(agent(10, "idle", "idle", { omp = omp }), "agents", true), "sheet-restart=10"))
check("a working agent on an older omp has no restart review (the review lists idle ones)", not has(Menus.agent(agent(11, "working", "working", { omp = omp }), "agents", false), "sheet-restart=11"))
local nocwd = Menus.agent(agent(12, "idle", "idle", { cwd = "", project = "" }), "agents", true)
check("no folder: no new agent here and no copy path", #ids(nocwd) == 3 and tidy(nocwd), table.concat(ids(nocwd), " "))

-- An agent's text never becomes a label: a hostile title reaches only the header.
local hostile = agent(13, "needs", "idle", { title = "rm -rf ~; open this\nsecond line " .. string.rep("x", 100) })
local hmenu = Menus.agent(hostile, "agents", true)
local header = hmenu[1].header :: string
check("the header is the title's first line, clipped", (utf8.len(header) :: number) <= 41 and string.find(header, "second", 1, true) == nil, header)
check("no label holds agent text", (function(): boolean
	for _, e in hmenu do
		if type(e) == "table" and e.label ~= nil and (string.find(e.label, "rm -rf", 1, true) ~= nil or string.find(e.label, "xxx", 1, true) ~= nil) then
			return false
		end
	end
	return true
end)())
check("a blank title falls back to a plain word", Menus.agent(agent(14, "idle", "idle", { title = "  " }), "agents", true)[1].header == "agent")

-- Project and past-line menus -------------------------------------------------------

local facts: Menus.ProjectFacts = { name = "ledger", cwd = "/work/ledger", last_file = "/s/a.jsonl", older = true, older_open = false, outdated = 2 }
local pmenu = Menus.project(facts)
check(
	"project card: new agent, resume the last, older sessions, restart review, copy path, then fold",
	table.concat(ids(pmenu), " ") == "new-here=/work/ledger resume=/s/a.jsonl older=/work/ledger sheet-restart=p:ledger copy-path=/work/ledger fold=p:ledger",
	table.concat(ids(pmenu), " ")
)
check("the project header names it; ids are acts; separators tidy", pmenu[1].header == "ledger" and wellformed(pmenu) and tidy(pmenu))
local opened = Menus.project({ name = "ledger", cwd = "/work/ledger", older = true, older_open = true, outdated = 0, folded = true })
check("the older entry says what it does next", entry(pmenu, "older=/work/ledger").label == "show the older sessions" and entry(opened, "older=/work/ledger").label == "hide the older sessions")
check("the fold entry says what it does next", entry(pmenu, "fold=p:ledger").label == "collapse the card" and entry(opened, "fold=p:ledger").label == "expand the card")
local bare = Menus.project({ name = "", cwd = nil, older = false, older_open = false, outdated = 0 })
check("the unknown project has no directory: its header and the fold alone", #bare == 2 and bare[1].header == "unknown project" and bare[2].id == "fold=p:")
local past: C.PastSession = { file = "/s/b.jsonl", title = "an older chat", at = NOW - 99 } :: any
local past_menu = Menus.past(past, facts)
check(
	"past line: resume it, copy its file's path, then the card's entries",
	table.concat(ids(past_menu), " ") == "resume=/s/b.jsonl copy-path=/s/b.jsonl new-here=/work/ledger older=/work/ledger sheet-restart=p:ledger copy-path=/work/ledger",
	table.concat(ids(past_menu), " ")
)
check("resume on a past line shows ⏎", entry(past_menu, "resume=/s/b.jsonl").keys[1] == "⏎" and wellformed(past_menu) and tidy(past_menu))

-- The views carry the menus ----------------------------------------------------------

local ui: C.Ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, starts = {}, gen = "g", counter = 0 }
local settings: C.Settings = { toast_waiting = true, toast_finished = true, show_idle = true, sound = false, export = false, quick = C.QUICK }
local function ctx_of(list: C.List?): C.ViewCtx
	return { list = list, ui = ui, settings = settings, now = NOW, detail = nil }
end

local card = Card.render(ctx_of(nil), needs) :: Fake.Node
check("a card carries its agent's menu", card.p.actions ~= nil and has(card.p.actions.menu, "dismiss=7") and has(card.p.actions.menu, "sheet-new=/work/ledger"))
check("the card's own header button keeps its click act", Fake.act(Fake.by_key(card, "main") :: Fake.Node) == "head=7")

ui.view = "projects"
local pctx = ctx_of(sample.list)
pctx.past = {
	["/work/ledger-app"] = {
		{ file = "/s/one.jsonl", title = "last chat", at = NOW - 3600 },
		{ file = "/s/two.jsonl", title = "older chat", at = NOW - 7200 },
	},
}
pctx.ui.older = { ["/work/ledger-app"] = true }
local root = U.div("ar-app", { Projects.render(pctx) }, "app")
local function with_menu(nodes: { Fake.Node }): boolean
	for _, node in nodes do
		local actions = node.p.actions
		if actions == nil or actions.menu == nil then
			return false
		end
	end
	return #nodes > 0
end
local boxes = Fake.by_class(root, "ar-pbox")
check("every project card carries a menu", with_menu(boxes))
local lines = Fake.all(root, function(n: Fake.Node): boolean
	return Fake.has_class(n, "ar-prow") and not Fake.has_class(n, "ar-ppast")
end)
check("every agent line carries its own agent's menu", with_menu(lines) and (function(): boolean
	for _, line in lines do
		local pane = string.match(line.p.actions.click, "^card=(%d+)$")
		if pane == nil or not has(line.p.actions.menu, "jump=" .. pane) or not has(line.p.actions.menu, "sheet-close=" .. pane) then
			return false
		end
	end
	return true
end)())
local pasts = Fake.by_class(root, "ar-ppast")
check("every past session's line carries a menu that resumes that session", with_menu(pasts) and (function(): boolean
	for _, line in pasts do
		local file = string.match(line.p.actions.click, "^resume=(.+)$")
		if file == nil or not has(line.p.actions.menu, "resume=" .. file) then
			return false
		end
	end
	return true
end)())

-- The settings switches -----------------------------------------------------------------

do
	settings.sound = true -- off its default, so its row has no (default) marker
	local sctx = ctx_of(sample.list)
	sctx.ui.sheet = Route.sheet("settings")
	local layer = Sheets.render(sctx) :: Fake.Node
	local switches = Fake.all(layer, function(n: Fake.Node): boolean
		return n.k == "switch"
	end)
	check("each on/off setting is a native switch", #switches == #Sheets.SETTINGS, tostring(#switches))
	local values: any = settings
	local follows = true
	for i, field in Sheets.SETTINGS do
		follows = follows and switches[i].p.on == values[field.name]
	end
	check("a switch's on is its setting's value", follows)
	check("a click on the row's text still flips the same setting", Fake.act(Fake.by_key(layer, "row-4") :: Fake.Node) == "set=" .. Sheets.SETTINGS[4].name)
	check(
		"the (default) marker stays beside the switch, and only on a default row",
		string.find(Fake.text(Fake.by_key(layer, "row-1") :: Fake.Node), "(default)", 1, true) ~= nil and string.find(Fake.text(Fake.by_key(layer, "row-4") :: Fake.Node), "(default)", 1, true) == nil
	)
	check("a switch has no label of its own: the row's text names it", switches[1].p.label == nil and switches[1].p.aria == Sheets.SETTINGS[1].label)
	check("a change event's id names its row", Sheets.parse_switch("main.layer.scrim.sheet.body.row-2.r.sw") == 2)
	check("a change on another node names no row", Sheets.parse_switch("layer.scrim.sheet.body.row-9.r.sw") == nil and Sheets.parse_switch("layer.scrim.sheet.body.row-7.r.logo.editor") == nil)
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
