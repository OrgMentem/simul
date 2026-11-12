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
	["sheet-close"] = true,
	["cmd"] = true,
	["dismiss"] = true,
	["sheet-restart"] = true,
	["sheet-new"] = true,
	["copy-path"] = true,
	["copy-text"] = true,
	["copy-resume"] = true,
	terminal = true,
	git = true,
	["dismiss-all"] = true,
	snooze = true,
	wake = true,
	["git-agent"] = true,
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

local function agent_menu(a: C.Agent, view: string): { any }
	return Menus.agent(a, view, NOW) or {}
end

local needs = agent(7, "needs", "idle", { reason = { kind = "asks", source = "classifier" }, text = "what do you think?", cache = { tone = "warm", deadline = NOW + 600, ttl = 3600, seen = false } })
local menu = agent_menu(needs, "agents")
check(
	"needs-you card: new agent, copy path, terminal, git block, copy message, snooze, mark as done (its x closes it; no jump or reply: a click reaches them)",
	table.concat(ids(menu), " ") == "sheet-new=/work/ledger copy-path=a7|/work/ledger terminal=/work/ledger git-agent=7 copy-text=7 snooze=7 dismiss=7",
	table.concat(ids(menu), " ")
)
check("every entry is an act the roster runs, with its target as the value", wellformed(menu))
check("the header names the agent and the menu is tidy", menu[1].header == "agent 7" and tidy(menu))
check("mark as done moves the agent to idle (dismiss), not danger", entry(menu, "dismiss=7").label == "mark as done" and entry(menu, "dismiss=7").danger == nil)
check("no entry shows a letter cap (Tern writes letters in capitals)", (function(): boolean
	for _, e in menu do
		if type(e) == "table" and e.keys ~= nil then
			return false
		end
	end
	return true
end)())
check("the projects view leaves out the new agent entry (the header's plus does it)", not has(agent_menu(needs, "projects"), "sheet-new=/work/ledger") and not has(agent_menu(needs, "projects"), "new-here=/work/ledger"))

local working = agent(8, "working", "working")
local working_menu = agent_menu(working, "agents")
check("a working agent has no close, interrupt, reply or dismiss entry (its card has the buttons)", not has(working_menu, "sheet-close=8") and not has(working_menu, "sheet-interrupt=8") and not has(working_menu, "reply=8") and not has(working_menu, "dismiss=8"))
check("no message, no copy-message entry", not has(working_menu, "copy-text=8") and has(working_menu, "terminal=/work/ledger"))
check("a parked agent keeps close (its row has only bring back) and has no bring back entry", has(agent_menu(agent(9, "fleet", "parked"), "agents"), "sheet-close=9") and not has(agent_menu(agent(9, "fleet", "parked"), "agents"), "unpark=9"))
check("an exited agent has no close entry (its row has the x)", not has(agent_menu(agent(15, "fleet", "exited"), "agents"), "sheet-close=15"))
check("an idle agent has no close entry (its open card has the x)", not has(agent_menu(agent(16, "idle", "idle"), "agents"), "sheet-close=16"))
local omp = { version = "0.69.0", latest = "0.70.0", outdated = true }
local function cache(tone: C.Tone): C.Cache
	return { tone = tone, seen = true, deadline = if tone == "cold" then NOW - 5 else NOW + 1800, ttl = 3600 }
end
check("an idle agent on an older omp with a warm cache: the restart review (no pill shows)", has(agent_menu(agent(10, "idle", "idle", { omp = omp, cache = cache("warm") }), "agents"), "sheet-restart=10"))
check("an unknown cache: the restart review too", has(agent_menu(agent(10, "idle", "idle", { omp = omp }), "agents"), "sheet-restart=10"))
check("a cold cache: the restart review too (no card has a pill)", has(agent_menu(agent(10, "idle", "idle", { omp = omp, cache = cache("cold") }), "agents"), "sheet-restart=10"))
check("a working agent on an older omp has no restart review (the review lists idle ones)", not has(agent_menu(agent(11, "working", "working", { omp = omp }), "agents"), "sheet-restart=11"))
-- An agent Tern no longer draws: its queue card has the restart button, so the
-- menu offers it only once the card left the queue (dismissed).
local current = { version = "0.70.0", latest = "0.70.0", outdated = false }
check("a dismissed undrawn agent's menu restarts it", has(agent_menu(agent(17, "working", "working", { omp = current, undrawn = true }), "agents"), "sheet-restart=17"))
check("an undrawn agent in the queue has no restart entry (its card's button does it)", not has(agent_menu(agent(18, "needs", "working", { omp = current, undrawn = true }), "agents"), "sheet-restart=18"))
check("an undrawn agent whose omp the window has not found has no restart entry", not has(agent_menu(agent(19, "working", "working", { undrawn = true }), "agents"), "sheet-restart=19"))
check("no folder and nothing to close: no menu at all", Menus.agent(agent(12, "idle", "idle", { cwd = "", project = "" }), "agents", NOW) == nil)
check("no folder but a needs-you card with a cold cache: only copy message and mark as done (no snooze)", table.concat(ids(agent_menu(agent(12, "needs", "idle", { cwd = "", project = "", text = "hi" }), "agents")), " ") == "copy-text=12 dismiss=12")
check("a snoozed card's menu wakes it", has(agent_menu(agent(13, "idle", "idle", { snoozed = true, dismissed = true }), "agents"), "wake=13"))

-- omp's own commands: an omp at its prompt or working; a role's /switch only
-- for a role omp names a model for.
local roles = { default = "anthropic/claude-haiku-5-5", smol = "openai-codex/gpt-6.1-terra", slow = "bad model; rm -rf" }
local omp_menu = Menus.agent(agent(20, "working", "working", { omp = current }), "agents", NOW, roles) or {}
check("an omp's menu hands off and compacts its context", has(omp_menu, "cmd=20:handoff") and has(omp_menu, "cmd=20:compact") and wellformed(omp_menu) and tidy(omp_menu), table.concat(ids(omp_menu), " "))
check("a role's model switches this session", has(omp_menu, "cmd=20:switch anthropic/claude-haiku-5-5") and has(omp_menu, "cmd=20:switch openai-codex/gpt-6.1-terra"))
check("a model name that is not a plain id gets no entry", not has(omp_menu, "cmd=20:switch bad model; rm -rf"))
check("an agent that is not omp, or not at its prompt or working, has none", not has(agent_menu(agent(21, "working", "working"), "agents"), "cmd=21:handoff") and not has(Menus.agent(agent(22, "needs", "waiting_input", { omp = current }), "agents", NOW, roles) or {}, "cmd=22:handoff"))

-- An agent's text never becomes a label: a hostile title reaches only the header.
local hostile = agent(13, "needs", "idle", { title = "rm -rf ~; open this\nsecond line " .. string.rep("x", 100) })
local hmenu = agent_menu(hostile, "agents")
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
check("a blank title falls back to a plain word", agent_menu(agent(14, "needs", "idle", { title = "  " }), "agents")[1].header == "agent")

-- Project and past-line menus -------------------------------------------------------

local facts: Menus.ProjectFacts = { name = "ledger", cwd = "/work/ledger", needs = 1 }
local pmenu = Menus.project(facts) or {}
check(
	"project card: copy path, a terminal and the git block (no new agent, resume, older, restart or fold: the card's controls do them)",
	table.concat(ids(pmenu), " ") == "copy-path=/work/ledger terminal=/work/ledger git=/work/ledger",
	table.concat(ids(pmenu), " ")
)
check("the project header names it; ids are acts; separators tidy", pmenu[1].header == "ledger" and wellformed(pmenu) and tidy(pmenu))
local many = Menus.project({ name = "ledger", cwd = "/work/ledger", needs = 2 }) or {}
check("two or more agents that need you: dismiss all of them", table.concat(ids(many), " ") == "copy-path=/work/ledger terminal=/work/ledger git=/work/ledger dismiss-all=p:ledger", table.concat(ids(many), " "))
check("one agent that needs you: no dismiss-all entry", not has(pmenu, "dismiss-all=p:ledger"))
-- A copy entry names the row it came from, so one check pops on that row only.
local keyed: Menus.ProjectFacts = { name = "ledger", cwd = "/work/ledger", needs = 0, key = "3" }
check("a project card's copy entry names the card", has(Menus.project(keyed) or {}, "copy-path=p3|/work/ledger"))
do
	local Fx = require("../lib/fx")
	local origin, text = Fx.origin("p3|/work/ledger")
	check("the roster splits a copy entry into its row and its text", origin == "p3" and text == "/work/ledger")
	origin, text = Fx.origin("/work/a|b/c")
	check("a plain path, even with a bar in it, names no row", origin == nil and text == "/work/a|b/c")
end
local bare = Menus.project({ name = "", cwd = nil, needs = 0 })
check("the unknown project with nothing to offer has no menu (not a header alone)", bare == nil)
local bare_many = Menus.project({ name = "", cwd = nil, needs = 3 }) or {}
check("the unknown project with several needs-you agents: dismiss all", #bare_many == 2 and bare_many[2].id == "dismiss-all=p:")
local past: C.PastSession = { file = "/s/b.jsonl", title = "an older chat", at = NOW - 99 } :: any
local past_menu = Menus.past(past, facts)
check(
	"past line: copy its file's path, the folder's, the resume command and a terminal (no resume or card entries)",
	table.concat(ids(past_menu), " ") == "copy-path=/s/b.jsonl copy-path=/work/ledger copy-resume=/s/b.jsonl terminal=/work/ledger",
	table.concat(ids(past_menu), " ")
)
check(
	"a past line's copy entries name the line",
	has(Menus.past(past, keyed), "copy-path=s3|/s/b.jsonl") and has(Menus.past(past, keyed), "copy-path=s3|/work/ledger") and has(Menus.past(past, keyed), "copy-resume=s3|/s/b.jsonl")
)
check("the past line's menu is well formed and tidy", wellformed(past_menu) and tidy(past_menu) and past_menu[1].header == "an older chat")

-- The views carry the menus ----------------------------------------------------------

local ui: C.Ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, starts = {}, gen = "g", counter = 0 }
local settings: C.Settings = { toast_waiting = true, toast_finished = true, show_idle = true, sound = false, export = false, stack = false, all_windows = false, quiet = false, auto_dismiss = false, ask_marks = true, actions = C.default_actions() }
local function ctx_of(list: C.List?): C.ViewCtx
	return { list = list, ui = ui, settings = settings, now = NOW, detail = nil }
end

local function menu_of(node: Fake.Node?): any
	return if node ~= nil and node.p.actions ~= nil then node.p.actions.menu else nil
end
local card = Card.render(ctx_of(nil), needs) :: Fake.Node
local card_head = Fake.by_key(card, "main")
check("a card's header carries its agent's menu", has(menu_of(card_head), "dismiss=7") and has(menu_of(card_head), "sheet-new=/work/ledger"))
check("the card's own header button keeps its click act", Fake.act(card_head :: Fake.Node) == "head=7")
local plain = Card.render(ctx_of(nil), agent(12, "idle", "idle", { cwd = "", project = "" })) :: Fake.Node
check("a card with nothing to offer carries no menu", menu_of(plain) == nil and menu_of(Fake.by_key(plain, "main")) == nil)

-- A touch and hold (or a right-click) opens the innermost menu, so a menu on
-- any node around a text field replaces the field's own (Paste).
ui.open = 7
local open_card = Card.render(ctx_of(nil), needs) :: Fake.Node
local fields, covered = 0, 0
Fake.walk(open_card, function(node: Fake.Node, parents: { Fake.Node })
	if node.k == "editor" then
		fields += 1
		for _, parent in parents do
			if menu_of(parent) ~= nil then
				covered += 1
			end
		end
	end
end)
check("an open card's text fields sit under no menu", fields > 0 and covered == 0, string.format("%d fields, %d menus around them", fields, covered))
check("the open card's header still carries the menu", has(menu_of(Fake.by_key(open_card, "main")), "dismiss=7"))
ui.open = nil

ui.view = "projects"
local pctx = ctx_of(sample.list)
pctx.past = {
	["/work/ledger-app"] = {
		{ file = "/s/one.jsonl", title = "last chat", at = NOW - 3600 },
		{ file = "/s/two.jsonl", title = "older chat", at = NOW - 7200 },
	},
}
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
check("every project card with a folder carries a menu", (function(): boolean
	for _, box in boxes do
		local named = Fake.has_class(box, "is-unknown")
		local has_menu = menu_of(Fake.by_key(box, "head")) ~= nil
		if has_menu == named and not named then
			return false
		end
	end
	return #boxes > 0
end)())
local lines = Fake.all(root, function(n: Fake.Node): boolean
	return Fake.has_class(n, "ar-prow") and not Fake.has_class(n, "ar-ppast")
end)
check("an agent line carries no entry a tap or a button does", #lines > 0 and (function(): boolean
	for _, line in lines do
		local pane = string.match(line.p.actions.click, "^card=(%d+)$")
		local menu = line.p.actions.menu
		if pane == nil or (menu ~= nil and (has(menu, "jump=" .. pane) or has(menu, "new-here=/work/ledger-app") or has(menu, "sheet-new=/work/ledger-app"))) then
			return false
		end
	end
	return true
end)())
local pasts = Fake.by_class(root, "ar-ppast")
check("every past session's line carries a menu that copies that session's resume command", with_menu(pasts) and (function(): boolean
	for _, line in pasts do
		local file = string.match(line.p.actions.click, "^resume=(.+)$")
		-- The entry names the line it came from (`s<box>|<file>`, lib/fx.luau).
		local named = false
		for _, entry in line.p.actions.menu do
			if type(entry) == "table" and entry.id ~= nil and string.match(entry.id, "^copy%-resume=s%d+|" .. string.gsub(file or "", "%p", "%%%0") .. "$") ~= nil then
				named = true
			end
		end
		if file == nil or not named or has(line.p.actions.menu, "resume=" .. file) then
			return false
		end
	end
	return true
end)())

-- The settings switches -----------------------------------------------------------------

do
	settings.sound = true -- changed rows offer Reset
	local sctx = ctx_of(sample.list)
	sctx.ui.sheet = Route.sheet("settings")
	local layer = Sheets.render(sctx) :: Fake.Node
	local switches = Fake.all(layer, function(n: Fake.Node): boolean
		return n.k == "switch"
	end)
	local toggles = 0
	for _, field in Sheets.SETTINGS do
		if type(field.default) == "boolean" then toggles += 1 end
	end
	check("each on/off setting is a native switch", #switches == toggles, tostring(#switches))
	local values: any = settings
	local follows = true
	for i, field in Sheets.SETTINGS do
		if type(field.default) == "boolean" then follows = follows and switches[i].p.on == values[field.name] end
	end
	check("a switch's on is its setting's value", follows)
	check("a click on the row's text still flips the same setting", Fake.act(Fake.by_key(layer, "row-4") :: Fake.Node) == "set=" .. Sheets.SETTINGS[4].name)
	check(
		"only a changed setting offers Reset; no default marker",
		Fake.by_key(Fake.by_key(layer, "row-1"), "reset") == nil and Fake.act(Fake.by_key(Fake.by_key(layer, "row-4"), "reset")) == "settings-reset=4" and string.find(Fake.text(layer), "(default)", 1, true) == nil
	)
	check("a switch has no label of its own: the row's text names it", switches[1].p.label == nil and switches[1].p.aria == Sheets.SETTINGS[1].label)
	check("a change event's id names its row", Sheets.parse_switch("main.layer.scrim.sheet.content.body.inner.row-2.r.sw") == 2)
	local rows_by_name: { [string]: number } = {}
	for i, field in Sheets.SETTINGS do
		rows_by_name[field.name] = i
	end
	check(
		"a change on another node names no row",
		Sheets.parse_switch("layer.scrim.sheet.content.body.inner.row-" .. rows_by_name.return_key .. ".r.sw") == nil
			and Sheets.parse_switch("layer.scrim.sheet.content.body.inner.row-7.r.logo.editor") == nil
	)
	-- The palette: one segmented row (signal, multicolour, mono), signal chosen by default.
	local palette_row = Fake.by_key(layer, "row-" .. tostring(rows_by_name.palette))
	local segments = if palette_row ~= nil then Fake.by_class(palette_row, "ar-choice") else {}
	check("the palette is one row with a segmented control of three choices", #segments == 3 and Fake.act(segments[2]) == "choice=palette:multicolour" and Fake.act(segments[3]) == "choice=palette:mono")
	check("the default palette (signal) is the chosen segment, and the row has no Reset", Fake.has_class(segments[1], "is-primary") and not Fake.has_class(segments[2], "is-primary") and Fake.by_key(palette_row, "reset") == nil)
	settings.palette = "mono"
	local mono_layer = Sheets.render(sctx) :: Fake.Node
	local mono_row = Fake.by_key(mono_layer, "row-" .. tostring(rows_by_name.palette))
	check("another palette is the chosen segment and offers Reset", Fake.has_class(Fake.by_class(mono_row, "ar-choice")[3], "is-primary") and Fake.act(Fake.by_key(mono_row, "reset")) == "settings-reset=" .. rows_by_name.palette)
	settings.palette = nil
	local quiet_row = rows_by_name.quiet
	local quiet_node = if quiet_row ~= nil then Fake.by_key(layer, "row-" .. quiet_row) else nil
	check(
		"the quiet carousel is a switch of its own, off, and its row flips it",
		quiet_row ~= nil and switches[quiet_row].p.on == false and Fake.act(quiet_node :: Fake.Node) == "set=quiet" and string.find(Fake.text(quiet_node :: Fake.Node), "other lanes show headers only while a card is open", 1, true) ~= nil
	)
	local auto_row = rows_by_name.auto_dismiss
	local auto_node = if auto_row ~= nil then Fake.by_key(layer, "row-" .. auto_row) else nil
	check(
		"dismiss reports by themselves is an experimental switch, off, and its row flips it",
		auto_row ~= nil and switches[auto_row].p.on == false and Fake.act(auto_node :: Fake.Node) == "set=auto_dismiss" and string.find(Fake.text(auto_node :: Fake.Node), "(experimental)", 1, true) ~= nil
	)
	local classify_row = rows_by_name.classify_model
	local classify_node = if classify_row ~= nil then Fake.by_key(layer, "row-" .. classify_row) else nil
	local segments = if classify_node ~= nil then Fake.all(classify_node, function(n: Fake.Node): boolean
		return n.p.tag == "button" and string.find(Fake.act(n) or "", "^choice=classify_model:") ~= nil
	end) else {}
	local acts: { string } = {}
	for _, segment in segments do
		table.insert(acts, Fake.act(segment) or "")
	end
	check(
		"the classifier model is a choice row: the recommendation (GLM 5.3), GLM 5.3 Flash, @smol and off, the default marked",
		classify_row ~= nil and #segments == 4
			and table.concat(acts, " ") == "choice=classify_model:mistral/zai-glm-5-3 choice=classify_model:mistral/zai-glm-5-3-flash choice=classify_model:@smol choice=classify_model:off"
			and string.find(segments[1].p.class or "", "is-primary", 1, true) ~= nil and string.find(segments[4].p.class or "", "is-primary", 1, true) == nil
			and Fake.by_key(classify_node :: Fake.Node, "reset") == nil,
		table.concat(acts, " ")
	)
	local overlay = Fake.by_key(layer, "sheet")
	check("settings uses the native side sheet and native header", overlay.k == "overlay" and overlay.p.side == "right" and overlay.p.head == "settings" and overlay.p.icon == "sliders")
	check("settings rows use their page body", C.path_sheet_row(1, "settings") == "layer.scrim.sheet.content.body.inner.row-1")
	check("other sheets keep their original row path", C.path_sheet_row(1, "keys") == "layer.scrim.sheet.body.row-1" and C.path_sheet_row(2, "restart") == "layer.scrim.sheet.body.row-2")
	sctx.ui.settings_cols, sctx.ui.settings_rows = 46, 42
	check("a narrow pane uses a drawer", Fake.by_key(Sheets.render(sctx), "sheet").p.side == "bottom")
	sctx.ui.settings_cols, sctx.ui.settings_rows = 100, 20
	check("a short pane uses a drawer", Fake.by_key(Sheets.render(sctx), "sheet").p.side == "bottom")
	-- The new projects folder (0.92.0): a text field, the folder in effect, Reset when set.
	local rr = rows_by_name.project_root
	check("the new projects folder is the last General row", rr == Sheets.ROOT_ROW and rr == #Sheets.SETTINGS and select(2, Sheets.page_bounds(sctx)) == rr)
	local function root_node(): Fake.Node
		return Fake.by_key(Sheets.render(sctx), "row-" .. rr) :: Fake.Node
	end
	local unset = root_node()
	check("unset: the row shows the home folder, a set button, no Reset, no switch", string.find(Fake.text(unset), "now: ~ (the home folder)", 1, true) ~= nil and Fake.by_key(unset, "reset") == nil and Fake.act(Fake.by_key(unset, "edit") :: Fake.Node) == "set=project_root" and #Fake.all(unset, function(n) return n.k == "switch" end) == 0)
	sctx.roots_env = "~/@dev:~/@pim"
	check("AGENT_RADAR_ROOTS: the row names it", string.find(Fake.text(root_node()), "now: ~/@dev (from AGENT_RADAR_ROOTS)", 1, true) ~= nil)
	settings.project_root = "/srv/projects"
	local set_row = root_node()
	check("set: the setting wins, and the row offers Reset", string.find(Fake.text(set_row), "now: /srv/projects (set here)", 1, true) ~= nil and Fake.act(Fake.by_key(set_row, "reset") :: Fake.Node) == "settings-reset=" .. rr)
	local extra = Route.extra(sctx.ui.sheet)
	extra.field, extra.root_edit, extra.root_error = "root", { text = "code", cursor = 4 }, "not saved: a folder starts with / or ~/"
	local editing = root_node()
	check("editing: the field is active and shows why a value was refused", Fake.has_class(Fake.by_key(editing, "f") :: Fake.Node, "is-active") and string.find(Fake.text(editing), "not saved: a folder starts with / or ~/", 1, true) ~= nil)
	check("editing: the focus path is the row's editor, and its focus event names it", Sheets.field_path(sctx.ui.sheet) == C.path_sheet_row(rr, "settings") .. ".r.f.editor" and Sheets.parse_focus("main." .. C.path_sheet_row(rr, "settings") .. ".r.f.editor") == "root")
	extra.field, extra.root_edit, extra.root_error = nil, nil, nil
	settings.project_root, sctx.roots_env = nil, nil
	Sheets.select_page(sctx, 2)
	local replies = Sheets.render(sctx)
	check("Replies has a line per quick action, the add line and no switches", #Fake.by_class(replies, "ar-qa-set") == #C.ACTIONS + 1 and Fake.has_class(Fake.by_key(replies, "row-" .. (#Sheets.SETTINGS + #C.ACTIONS + 1)) :: Fake.Node, "is-add") and #Fake.all(replies, function(n) return n.k == "switch" end) == 0)
	local first, last = Sheets.page_bounds(sctx)
	check("Replies cursor stays within its rows, the add line last", first == #Sheets.SETTINGS + 1 and last == #Sheets.SETTINGS + #C.ACTIONS + 1 and sctx.ui.sheet.sel == first)
	check("the settings sheet has General and Replies only", table.concat(Sheets.PAGES, ",") == "General,Replies")
	Sheets.select_page(sctx, 3)
	check("a third page wraps to General", Sheets.page(sctx.ui.sheet) == 1)
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
