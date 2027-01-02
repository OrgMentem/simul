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

local T = require("./helpers/check")
local check = T.check

local NOW: number = sample.now

-- The acts roster.luau's `perform` runs for a click; a menu entry's id must be one.
local ACTS: { [string]: boolean } = {
	jump = true,
	["sheet-close"] = true,
	["crew-leave"] = true,
	["crew-join"] = true,
	["cmd"] = true,
	["compact-open"] = true,
	["move-open"] = true,
	["role-switch"] = true,
	["role-level"] = true,
	["effort-set"] = true,
	["layer-act"] = true,
	["dismiss"] = true,
	["sheet-restart"] = true,
	restart = true,
	["sheet-new"] = true,
	["copy-path"] = true,
	["copy-text"] = true,
	["copy-resume"] = true,
	["copy-prompt"] = true,
	["copy-answers"] = true,
	["copy-turn"] = true,
	["rewind-edit"] = true,
	["hist-rewind"] = true,
	terminal = true,
	git = true,
	["dismiss-all"] = true,
	snooze = true,
	wake = true,
	["git-agent"] = true,
	["files-agent"] = true,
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

-- An entry's act and pane, without what it showed (lib/shown.luau).
local function bare(id: string): string
	return (string.gsub(id, "^(%l+=%d+)@.*$", "%1"))
end

-- The entry ids, in order (separators and headers left out). The Copy
-- submenu's entries stand in its place.
local function ids(menu: { any }): { string }
	local out: { string } = {}
	for _, e in menu do
		if type(e) == "table" and e.label == "Copy" and e.items ~= nil then
			for _, id in ids(e.items) do
				table.insert(out, id)
			end
		elseif type(e) == "table" and e.id ~= nil then
			table.insert(out, bare(e.id))
		end
	end
	return out
end

local function has(menu: { any }, id: string): boolean
	return table.find(ids(menu), id) ~= nil
end

local function entry(menu: { any }, id: string): any
	for _, e in menu do
		if type(e) == "table" and e.id ~= nil and bare(e.id) == id then
			return e
		elseif type(e) == "table" and e.items ~= nil then
			local found = entry(e.items, id)
			if found ~= nil then
				return found
			end
		end
	end
	return nil
end

-- A submenu by its row's label.
local function submenu(menu: { any }, label: string): { any }?
	for _, e in menu do
		if type(e) == "table" and e.label == label and e.items ~= nil then
			return e.items
		end
	end
	return nil
end

-- Every id is `<act>=<value>` with a known act and a value, or `copy` (Tern's
-- own copy of the held node's text, under the plugin's label). A submenu's
-- row sends nothing; its entries are checked instead.
local function wellformed(menu: { any }): boolean
	for _, e in menu do
		if type(e) ~= "table" or e.id == nil then
			continue
		elseif e.items ~= nil then
			if not wellformed(e.items) then
				return false
			end
			continue
		end
		local act, value = string.match(e.id, "^([^=]+)=(.+)$")
		if e.id ~= "copy" and (act == nil or value == nil or not ACTS[act]) then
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

local needs = agent(7, "needs", "idle", { reason = { kind = "asks", source = "classifier" }, text = "what do you think?", cache = { tone = "warm", deadline = NOW + 600, ttl = 3600 } })
local menu = agent_menu(needs, "agents")
check(
	"needs-you card: snooze and mark as done first, then new agent, terminal, git block, Files pane, then copy path, copy message and the card's text (its x closes it; no jump or reply: a click reaches them)",
	table.concat(ids(menu), " ") == "snooze=7 dismiss=7 sheet-new=/work/ledger terminal=/work/ledger git-agent=7 files-agent=7 copy-path=a7|/work/ledger copy-text=7 copy",
	table.concat(ids(menu), " ")
)
check("every entry is an act the roster runs, with its target as the value", wellformed(menu))
check("the header names the agent and the menu is tidy", menu[1].header == "agent 7" and tidy(menu))
check("dismiss is not a destructive action", entry(menu, "dismiss=7").danger == nil)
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
check("a working agent has no close, interrupt, reply or dismiss entry (its card has the buttons)", not has(working_menu, "sheet-close=8") and not has(working_menu, "interrupt=8") and not has(working_menu, "reply=8") and not has(working_menu, "dismiss=8"))
check("no message, no copy-message entry", not has(working_menu, "copy-text=8") and has(working_menu, "terminal=/work/ledger"))
check("a parked agent keeps close (its row has only bring back) and has no bring back entry", has(agent_menu(agent(9, "idle", "parked", { parked = true }), "agents"), "sheet-close=9") and not has(agent_menu(agent(9, "idle", "parked", { parked = true }), "agents"), "unpark=9"))
check("an idle agent has no close entry (its open card has the x)", not has(agent_menu(agent(16, "idle", "idle"), "agents"), "sheet-close=16"))
local omp = { version = "0.69.0", latest = "0.70.0", outdated = true }
local function cache(tone: C.Tone): C.Cache
	return { tone = tone, deadline = if tone == "cold" then NOW - 5 else NOW + 1800, ttl = 3600 }
end
check("an idle agent on an older omp with a warm cache: its restart (no pill shows)", has(agent_menu(agent(10, "idle", "idle", { omp = omp, cache = cache("warm") }), "agents"), "restart=10"))
check("an unknown cache: its restart too", has(agent_menu(agent(10, "idle", "idle", { omp = omp }), "agents"), "restart=10"))
check("a cold cache: its restart too (no card has a pill)", has(agent_menu(agent(10, "idle", "idle", { omp = omp, cache = cache("cold") }), "agents"), "restart=10"))
check("a working agent on an older omp has no restart entry (only idle ones restart)", not has(agent_menu(agent(11, "working", "working", { omp = omp }), "agents"), "restart=11"))
-- An agent Tern no longer draws: its queue card has the restart button, so the
-- menu offers it only once the card left the queue (dismissed).
local current = { version = "0.70.0", latest = "0.70.0", outdated = false }
check("a dismissed undrawn agent's menu restarts it", has(agent_menu(agent(17, "working", "working", { omp = current, undrawn = true }), "agents"), "restart=17"))
check("an undrawn agent in the queue has no restart entry (its card's button does it)", not has(agent_menu(agent(18, "needs", "working", { omp = current, undrawn = true }), "agents"), "restart=18"))
check("an undrawn agent whose omp the window has not found has no restart entry", not has(agent_menu(agent(19, "working", "working", { undrawn = true }), "agents"), "restart=19"))
check("no folder and nothing to close: no menu at all", Menus.agent(agent(12, "idle", "idle", { cwd = "", project = "" }), "agents", NOW) == nil)
check("no folder but a needs-you card with a cold cache: only mark as done and copy message (no snooze)", table.concat(ids(agent_menu(agent(12, "needs", "idle", { cwd = "", project = "", text = "hi" }), "agents")), " ") == "dismiss=12 copy-text=12 copy")
check("a snoozed card's menu wakes it", has(agent_menu(agent(13, "idle", "idle", { snoozed = true, dismissed = true }), "agents"), "wake=13"))

do
	local movable = agent(14, "idle", "idle", { omp = current, omp_session = "s14" })
	local got = ids(agent_menu(movable, "agents"))
	check("an idle omp can move to another project: after what opens somewhere, before the copies",
		string.find(table.concat(got, " "), "files-agent=14 move-open=14 copy-path=a14|/work/ledger", 1, true) ~= nil, table.concat(got, " "))
	check("a working one in its project's session cannot", not has(agent_menu(agent(14, "working", "working", { omp = current, omp_session = "s14" }), "agents"), "move-open=14"))
	check("a crew's header has no move: it acts on one member", not has(Menus.crew(movable, "agents", NOW) or {}, "move-open=14"))
end

-- omp's own commands: an omp at its prompt or working; a role switch only
-- for a role omp names a model for.
local roles = { default = "anthropic/claude-haiku-5-5", smol = "openai-codex/gpt-6.1-terra", slow = "bad model; rm -rf" }
local omp_menu = Menus.agent(agent(20, "working", "working", { omp = current }), "agents", NOW, roles) or {}
do
	-- One row opens the compaction sheet (lib/compact_sheet.luau) on every
	-- size (user, 2026-12-13): no submenu, no method rows of their own.
	local small = Menus.agent(agent(20, "working", "working", { omp = current }), "agents", NOW, roles, nil, { narrow = true }) or {}
	local function compact_rows(menu: { any }): string
		local out: { string } = {}
		for _, id in ids(menu) do
			if string.match(id, "^compact") ~= nil or string.match(id, "^cmd=20:") ~= nil then table.insert(out, id) end
		end
		return table.concat(out, " ")
	end
	check("Compact context… is one row that opens the sheet, on the Mac and on a small pane",
		compact_rows(omp_menu) == "compact-open=20:now" and compact_rows(small) == "compact-open=20:now"
			and entry(omp_menu, "compact-open=20:now").label == "Compact context…" and entry(omp_menu, "compact-open=20:now").items == nil
			and wellformed(omp_menu) and tidy(omp_menu) and wellformed(small) and tidy(small), compact_rows(omp_menu))
end
check("a role's entry switches this session to the role", has(omp_menu, "role-switch=20:default") and has(omp_menu, "role-switch=20:smol"))
do
	local labelled = Menus.agent(agent(23, "working", "working", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "default" }), "agents", NOW, { default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }) or {}
	check(
		"a switch entry names the role first, then the model and level after the switch",
		entry(labelled, "role-switch=23:smol").label == "Switch to smol · zai-glm-5-3:auto"
			and entry(labelled, "role-switch=23:slow").label == "Switch to slow · claude-opus-5-5:max"
			and not has(labelled, "role-switch=23:default")
	)
	-- One line per role in omp's cycle, in its order (user, 2026-11-28: "a
	-- switch line for each role the user has set toggleable"); the role the
	-- session runs on now is a dim line in its place with all three facts.
	local function lines(m: { any }): string
		local out: { string } = {}
		for i, e in m do
			if i > 1 and type(e) == "table" and e.header ~= nil then
				table.insert(out, e.header)
			elseif type(e) == "table" and e.id ~= nil and (string.match(e.id, "^role%-switch=") or string.match(e.id, "^role%-level=")) then
				table.insert(out, e.label)
			end
		end
		return table.concat(out, " | ")
	end
	check("every role in the cycle has a line, the current one in its place",
		lines(labelled) == "Switch to smol · zai-glm-5-3:auto | Now on default · claude-opus-5-5 | Switch to slow · claude-opus-5-5:max", lines(labelled))
	local on_auto = Menus.agent(agent(28, "idle", "idle", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "default", effort = "high", effort_configured = "auto" }), "agents", NOW,
		{ default = "anthropic/claude-opus-5-5", slow = "anthropic/claude-opus-5-5:max" }) or {}
	check("a level auto picked shows as such", lines(on_auto) == "Now on default · claude-opus-5-5:high(auto) | Switch to slow · claude-opus-5-5:max", lines(on_auto))
	local picked = Menus.agent(agent(29, "idle", "idle", { omp = current, current_model = "anthropic/claude-fable-5-2", model_role = "temporary", effort = "low", effort_configured = "low" }), "agents", NOW,
		{ default = "anthropic/claude-opus-5-5", slow = "anthropic/claude-opus-5-5:max" }) or {}
	check("a pick with no role: omp's word above a line for every role (Ctrl+P to default passes slow's max)",
		lines(picked) == "Now on temporary · claude-fable-5-2:low | Switch to default · claude-opus-5-5:max | Switch to slow · claude-opus-5-5:max", lines(picked))
	-- After Shift+Tab the session runs slow at off: slow's own line puts max
	-- back (omp's thinking chord), and the dim line goes above the entries.
	local left = Menus.agent(agent(31, "idle", "idle", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "slow", effort = "off", effort_configured = "off" }), "agents", NOW,
		{ default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }, nil, nil, { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "shift+tab" } }) or {}
	check("a role whose level the session left switches back to it",
		lines(left) == "Now on slow · claude-opus-5-5:off | Switch to smol · zai-glm-5-3:auto | Switch to default · claude-opus-5-5:off | Switch to slow · claude-opus-5-5:max"
			and has(left, "role-level=31:slow") and wellformed(left), lines(left))
	local alone = Menus.agent(agent(32, "idle", "idle", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "slow", effort = "off", effort_configured = "off" }), "agents", NOW,
		{ slow = "anthropic/claude-opus-5-5:max" }, { "slow" }) or {}
	check("a cycle of one role still puts its level back", lines(alone) == "Now on slow · claude-opus-5-5:off | Switch to slow · claude-opus-5-5:max", lines(alone))
	local alone_at = Menus.agent(agent(34, "idle", "idle", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "slow", effort = "max", effort_configured = "max" }), "agents", NOW,
		{ slow = "anthropic/claude-opus-5-5:max" }, { "slow" }) or {}
	check("a cycle of one role at its level still names it", lines(alone_at) == "Now on slow · claude-opus-5-5:max", lines(alone_at))
	local own_keys = Menus.agent(agent(33, "idle", "idle", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "slow", effort = "off", effort_configured = "off",
		omp_keys = { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "cmd+t" } } }), "agents", NOW,
		{ default = "anthropic/claude-opus-5-5", slow = "anthropic/claude-opus-5-5:max" }) or {}
	check("an agent whose own thinking chord cannot be typed gets no level entry", not has(own_keys, "role-level=33:slow"), lines(own_keys))
	-- From slow, default has no level of its own: one Alt+P keeps max; with
	-- omp's default chords (no typeable backward one) two Ctrl+P go through
	-- smol, which sets auto.
	local function from_slow(keys: any?): string
		local m = Menus.agent(agent(27, "working", "working", { omp = current, current_model = "anthropic/claude-opus-5-5", model_role = "slow", effort = "max", effort_configured = "max" }), "agents", NOW,
			{ default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }, nil, nil, keys) or {}
		return entry(m, "role-switch=27:default").label
	end
	check("a role with no level of its own names the level the switch leaves",
		from_slow({ model_next = { "ctrl+p" }, model_prev = { "alt+p" } }) == "Switch to default · claude-opus-5-5:max"
			and from_slow(nil) == "Switch to default · claude-opus-5-5:auto", from_slow(nil))
	-- A user's own roles and Ctrl+P order (omp's `cycleOrder`).
	local own = Menus.agent(agent(25, "idle", "idle", { omp = current, current_model = "x/y" }), "agents", NOW,
		{ default = "x/y", fast = "x/z:low", deep = "x/w:max", commit = "x/c" }, { "deep", "fast", "default" }) or {}
	local seen = {}
	for _, id in ids(own) do
		local role = string.match(id, "^role%-switch=25:(.+)$")
		if role ~= nil then table.insert(seen, role) end
	end
	check("a modified role set: its own roles in its own order, none outside the cycle", table.concat(seen, " ") == "deep fast", table.concat(seen, " "))
end
do
	-- Hide the active role's entry, but no entry for a temporary pick.
	local user = { default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }
	local function switches(model: string, role: string?, roles: { [string]: string }?): string
		local m = Menus.agent(agent(24, "working", "working", { omp = current, current_model = model, model_role = role }), "agents", NOW, roles or user) or {}
		local out = {}
		for _, e in m do
			if type(e) == "table" and e.id ~= nil and string.find(e.id, "role-switch=", 1, true) ~= nil then
				table.insert(out, string.match(e.id, "^role%-switch=%d+:(.+)$") or "?")
			end
		end
		return table.concat(out, " ")
	end
	check("on slow (recorded): no slow entry", switches("anthropic/claude-opus-5-5", "slow") == "smol default", switches("anthropic/claude-opus-5-5", "slow"))
	check("a temporary pick on default's model hides no role", switches("anthropic/claude-opus-5-5", "temporary") == "smol default slow", switches("anthropic/claude-opus-5-5", "temporary"))
	check("a model no role names hides nothing", switches("openai/gpt-x", "temporary") == "smol default slow", switches("openai/gpt-x", "temporary"))
	check("a single-role cycle offers no switch from a temporary pick", switches("a/b", "temporary", { default = "a/b" }) == "")
	-- An omp started with `--model <fable>` runs its own default on fable
	-- (C.Agent.role_overrides): on fable it is on default, and slow is one switch.
	local ideas = Menus.agent(agent(26, "idle", "idle", { omp = current, current_model = "anthropic/claude-fable-5-2", model_role = "default",
		role_overrides = { default = "anthropic/claude-fable-5-2" } }), "agents", NOW, user) or {}
	check("a session's own default: no default entry, slow named with its model",
		not has(ideas, "role-switch=26:default") and entry(ideas, "role-switch=26:slow").label == "Switch to slow · claude-opus-5-5:max"
			and has(ideas, "role-switch=26:smol"), table.concat(ids(ideas), " "))
end
check("a model name that is not a plain id gets no entry", not has(omp_menu, "role-switch=20:slow"))
local hibernated = Menus.agent(agent(23, "idle", "idle", { sleep = "asleep", omp_session = "s1", effort_configured = "high" }), "agents", NOW, roles) or {}
local function labels_of(menu: { any }, label: string): string
	for _, entry in menu do
		if type(entry) == "table" and entry.label == label and entry.items ~= nil then
			local out = {}
			for _, sub in entry.items do table.insert(out, sub.header or sub.label) end
			return table.concat(out, " ")
		end
	end
	return ""
end
check("an omp Tern hibernated offers the compaction and the effort, which wake it, and no restart", has(hibernated, "compact-open=23:now") and not has(hibernated, "restart=23")
	and labels_of(hibernated, "Effort") == "Now high auto off low medium xhigh max", labels_of(hibernated, "Effort"))
check("and the roles, with nothing known of the session yet", string.find(table.concat(ids(hibernated), " "), "role-switch=23:", 1, true) ~= nil, table.concat(ids(hibernated), " "))
do
	local blank = Menus.agent(agent(23, "idle", "idle", { sleep = "asleep", omp_session = "s1" }), "agents", NOW, roles) or {}
	check("an effort not known gets no Now line, and every level", labels_of(blank, "Effort") == "auto off low medium high xhigh max", labels_of(blank, "Effort"))
end
do
	local copies = Menus.agent(agent(23, "idle", "idle", { sleep = "asleep", omp_session = "s1", cwd = "/w", tern_file = "/s/1_s1.jsonl" }), "agents", NOW, roles) or {}
	local function offered(list: { any }, id: string): boolean
		for _, entry in list do
			if type(entry) == "table" and (entry.id == id or (entry.items ~= nil and offered(entry.items, id))) then return true end
		end
		return false
	end
	check("an omp Tern hibernated keeps the copies of its session", offered(copies, "copy-path=a23|/s/1_s1.jsonl") and offered(copies, "copy-resume=a23|/s/1_s1.jsonl"))
end
check("an effort names the model that it was drawn for, but no list of them", Menus.effort_act(agent(23, "idle", "idle", { current_model = "x/y:free" }), "low") == "effort-set=23:low:x/y:free"
	and Menus.effort_act(agent(23, "idle", "idle", { current_model = "x/a,x/b" }), "low") == "effort-set=23:low" and Menus.effort_act(agent(23, "idle", "idle"), "low") == "effort-set=23:low")
check("another agent Tern hibernated offers none", not has(Menus.agent(agent(24, "idle", "idle", { sleep = "asleep", program = "claude" }), "agents", NOW, roles) or {}, "compact-open=24:now"))
do
	-- Awake again, with omp's feed, before the host looked at its new process.
	local function woken(extra: { [string]: any }): { any }
		local facts: { [string]: any } = { program = "omp", omp_session = "s1", current_model = "x/y", effort_configured = "high" }
		for k, v in extra do facts[k] = v end
		return Menus.agent(agent(23, "idle", "idle", facts), "agents", NOW, roles) or {}
	end
	local menu = woken({})
	check("an omp that just woke keeps the compaction, the effort and the roles", has(menu, "compact-open=23:now")
		and labels_of(menu, "Effort") == "Now high auto off low medium xhigh max"
		and string.find(table.concat(ids(menu), " "), "role-switch=23:", 1, true) ~= nil, table.concat(ids(menu), " "))
	check("an omp on another host offers none", not has(woken({ remote = "box" }), "compact-open=23:now"))
	check("another agent in a pane that omp's feed still names offers none", not has(woken({ program = "claude" }), "compact-open=23:now"))
end
check("an agent that is not omp, or not at its prompt, working or on a dialog, has none", not has(agent_menu(agent(21, "working", "working"), "agents"), "compact-open=21:now")
	and not has(Menus.agent(agent(22, "idle", "exited", { omp = current }), "agents", NOW, roles) or {}, "compact-open=22:now"))
do
	-- On a dialog the keys would go to it: the entries say they run after the answer.
	local menu = Menus.agent(agent(22, "needs", "waiting_input", { omp = current, omp_session = "s22" }), "agents", NOW, roles) or {}
	local at: number? = nil
	for i, e in menu do
		if type(e) == "table" and e.header == "After you answer" then at = i end
	end
	check("an omp agent on a dialog offers its commands under 'After you answer'",
		at ~= nil and type(menu[at + 1]) == "table" and menu[at + 1].id == "compact-open=22:now" and menu[at + 1].label == "Compact context…")
	-- An omp that takes picks without keys: its role and effort wait for nothing.
	local free = Menus.agent(agent(22, "needs", "waiting_input", { omp = current, omp_session = "s22", program = "omp", current_model = "x/y", effort_configured = "high", picks = true }), "agents", NOW, roles) or {}
	local compact, effort = nil, nil
	for i, e in free do
		if type(e) == "table" and e.id == "compact-open=22:now" then compact = i elseif type(e) == "table" and e.label == "Effort" then effort = i end
	end
	check("only the commands stand under it when omp takes a role without keys", compact ~= nil and effort == compact + 2 and free[effort - 1] == "-")
	-- The pick keeps to the session it was made in: none before the list names it.
	local unnamed = Menus.agent(agent(22, "needs", "waiting_input", { omp = current }), "agents", NOW, roles) or {}
	check("an omp agent on a dialog whose session is not known yet offers none", not has(unnamed, "compact-open=22:now"))
end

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
check("a blank title falls back to a plain word", agent_menu(agent(14, "needs", "idle", { title = "  " }), "agents")[1].header == "Agent")

-- Project and past-line menus -------------------------------------------------------

local facts: Menus.ProjectFacts = { name = "ledger", cwd = "/work/ledger", needs = { 1 } }
local pmenu = Menus.project(facts) or {}
local move = entry(pmenu, "sph:pick-open=12:/work/ledgerledger")
check("the project card can open Edit spheres with that folder picked", move ~= nil and move.label == "Move to a sphere")
check("project card: keep terminal, git, path and text commands", has(pmenu, "terminal=/work/ledger")
	and has(pmenu, "git=/work/ledger") and has(pmenu, "copy-path=/work/ledger") and has(pmenu, "copy"))
check("the project header names it and separates command groups", pmenu[1].header == "ledger" and tidy(pmenu))
local many = ids(Menus.project({ name = "ledger", cwd = "/work/ledger", needs = { 4, 7 } }) or {})
check("two or more agents that need you: dismiss all of them, after the copy group", many[#many] == "dismiss-all=p:4,7:ledger")
check("one agent that needs you: no dismiss-all entry", not has(pmenu, "dismiss-all=p:1:ledger"))
do
	local run = { { id = "layer-act=run|%2Fwork%2Fledger|docs|mrun", label = "docs" } }
	local with = Menus.project({ name = "ledger", cwd = "/work/ledger", needs = {}, run = run }) or {}
	local at, sub = 0, nil
	for i, e in with do if type(e) == "table" and e.label == "Run" then at, sub = i, e.items end end
	check("a project with commands: a Run submenu with them, before the terminal", sub == run and with[at + 1].id == "terminal=/work/ledger")
	local small = Menus.project({ name = "ledger", cwd = "/work/ledger", needs = {}, run = run }, { narrow = true }) or {}
	local small_ids = table.concat(ids(small), " ")
	check("a small pane keeps a single command in the menu itself",
		small_ids == "sph:pick-open=12:/work/ledgerledger layer-act=run|%2Fwork%2Fledger|docs|mrun copy-path=/work/ledger copy", small_ids)
	check("no commands: no Run submenu", (function(): boolean
		for _, e in pmenu do if type(e) == "table" and e.label == "Run" then return false end end
		return true
	end)())
end
do
	-- An agent's menu carries its project's Run entries (user, 2026-12-04).
	local run = { { id = "layer-act=run|/work/ledger|docs|mrun", label = "docs" } }
	local mac = table.concat(ids(Menus.agent(needs, "agents", NOW, nil, nil, nil, nil, run) or {}), " ")
	check("an agent's menu: its project's Run submenu after New agent here, before the terminal",
		mac == "snooze=7 dismiss=7 sheet-new=/work/ledger layer-act terminal=/work/ledger git-agent=7 files-agent=7 copy-path=a7|/work/ledger copy-text=7 copy", mac)
	local phone = table.concat(ids(Menus.agent(needs, "agents", NOW, nil, nil, { narrow = true }, nil, run) or {}), " ")
	check("an agent's menu on a small pane: one Run entry stays in the menu itself, after New agent here",
		phone == "jump=7 snooze=7 dismiss=7 sheet-new=/work/ledger layer-act=run|/work/ledger|docs|mrun copy-path=a7|/work/ledger copy-text=7 copy", phone)
	-- Two or more: the Run submenu, as on the Mac.
	local two = { run[1], { id = "layer-act=run|/work/ledger|test|mrun", label = "test" } }
	local phone_two = Menus.agent(needs, "agents", NOW, nil, nil, { narrow = true }, nil, two) or {}
	check("two Run entries on a small pane: under one Run submenu", submenu(phone_two, "Run") == two and wellformed(phone_two))
end
-- A copy entry names the row it came from, so one check pops on that row only.
local keyed: Menus.ProjectFacts = { name = "ledger", cwd = "/work/ledger", needs = {}, key = "3" }
check("a project card's copy entry names the card", has(Menus.project(keyed) or {}, "copy-path=p3|/work/ledger"))
do
	local Fx = require("../lib/fx")
	local origin, text = Fx.origin("p3|/work/ledger")
	check("the roster splits a copy entry into its row and its text", origin == "p3" and text == "/work/ledger")
	origin, text = Fx.origin("/work/a|b/c")
	check("a plain path, even with a bar in it, names no row", origin == nil and text == "/work/a|b/c")
end
local bare = Menus.project({ name = "", cwd = nil, needs = {} })
check("the unknown project with nothing to offer has no menu (not a header alone)", bare == nil)
local bare_many = Menus.project({ name = "", cwd = nil, needs = { 1, 2, 3 } }) or {}
check("the unknown project with several needs-you agents: dismiss all", table.concat(ids(bare_many), " ") == "copy dismiss-all=p:1,2,3:")
local past: C.PastSession = { file = "/s/b.jsonl", title = "an older chat", at = NOW - 99 } :: any
local past_menu = Menus.past(past, facts)
check(
	"past line: a terminal, then copy its file's path, the folder's, the resume command and the line's text (no resume or card entries)",
	table.concat(ids(past_menu), " ") == "terminal=/work/ledger copy-path=/s/b.jsonl copy-path=/work/ledger copy-resume=/s/b.jsonl copy",
	table.concat(ids(past_menu), " ")
)
check(
	"a past line's copy entries name the line",
	has(Menus.past(past, keyed), "copy-path=s3|/s/b.jsonl") and has(Menus.past(past, keyed), "copy-path=s3|/work/ledger") and has(Menus.past(past, keyed), "copy-resume=s3|/s/b.jsonl")
)
check("the past line's menu is well formed and tidy", wellformed(past_menu) and tidy(past_menu) and past_menu[1].header == "an older chat")

-- Tern's own copy row: named, so Tern adds no bare Copy; it closes the copy
-- group (user, 2026-11-18: "can all the copy options be grouped?"); its
-- label says what the held node is.
local function group_of(m: { any }, id: string): string
	local group: { string } = {}
	for _, e in m do
		if e == "-" then
			if table.find(group, id) ~= nil then
				break
			end
			group = {}
		elseif type(e) == "table" and e.id ~= nil then
			for _, one in ids({ e }) do
				table.insert(group, one)
			end
		end
	end
	return if table.find(group, id) ~= nil then table.concat(group, " ") else ""
end
do
	check("the copy entries are one group, the copy row last in it", group_of(menu, "copy") == "copy-path=a7|/work/ledger copy-text=7 copy" and entry(menu, "copy").label == "Copy card text", group_of(menu, "copy"))
	local busy = Menus.agent(agent(20, "working", "working", { omp = current, text = "done" }), "agents", NOW, roles) or {}
	check("the copy group comes before omp's commands", group_of(busy, "copy") == "copy-path=a20|/work/ledger copy-text=20 copy" and (table.find(ids(busy), "copy") :: number) < (table.find(ids(busy), "compact-open=20:now") :: number), table.concat(ids(busy), " "))
	local line = Menus.agent(needs, "projects", NOW, nil, nil, { noun = "line" }) or {}
	check("an agent's line names a line", entry(line, "copy").label == "Copy line text")
	check("an open card names its header", entry(Menus.agent(needs, "agents", NOW, nil, nil, { noun = "header" }) or {}, "copy").label == "Copy header text")
	local row = Menus.background({ pane = 4, title = "bg", cwd = "/work/ledger" } :: any, { noun = "row" }) or {}
	check("a background row names a row; its copy entries are one group", entry(row, "copy").label == "Copy row text" and group_of(row, "copy") == "copy-path=g4|/work/ledger copy" and wellformed(row) and tidy(row))
	check("a past line names a line; its copy entries are one group", entry(Menus.past(past, facts, { noun = "line" }), "copy").label == "Copy line text" and group_of(past_menu, "copy") == "copy-path=/s/b.jsonl copy-path=/work/ledger copy-resume=/s/b.jsonl copy")
	check("a menu with only its header still has none (no copy row alone)", Menus.agent(agent(12, "idle", "idle", { cwd = "", project = "" }), "agents", NOW) == nil and Menus.background({ pane = 5, title = "bg", cwd = "" } :: any) == nil)
	-- Two or more copy entries: one Copy submenu on the Mac (user,
	-- 2026-12-16), three or more on a small pane, one row alone as is.
	local copy = submenu(menu, "Copy")
	check("the Mac groups the copy entries under one Copy submenu",
		copy ~= nil and table.concat(ids(copy), " ") == "copy-path=a7|/work/ledger copy-text=7 copy" and wellformed(menu) and tidy(menu))
	local small = Menus.agent(needs, "agents", NOW, nil, nil, { narrow = true }) or {}
	local small_copy = submenu(small, "Copy")
	check("a small pane: three copies go under the Copy submenu, Tern's own last",
		small_copy ~= nil and table.concat(ids(small_copy), " ") == "copy-path=a7|/work/ledger copy-text=7 copy" and wellformed(small) and tidy(small))
	local small_row = Menus.background({ pane = 4, title = "bg", cwd = "/work/ledger" } :: any, { narrow = true }) or {}
	check("two copies on a small pane stay rows", submenu(small_row, "Copy") == nil and group_of(small_row, "copy") == "copy-path=g4|/work/ledger copy")
	local lone = Menus.agent(agent(12, "needs", "idle", { cwd = "", project = "" }), "agents", NOW) or {}
	check("one copy entry stays a row", submenu(lone, "Copy") == nil and entry(lone, "copy") ~= nil)
	check("a labelled part names the copy row inside the submenu", (function(): boolean
		local part = { p = { key = "main", actions = { menu = menu } } }
		Menus.label_parts({ part }, menu)
		local items = submenu(part.p.actions.menu, "Copy")
		return items ~= nil and entry(items, "copy").label == "Copy header text" and entry(menu, "copy").label == "Copy card text"
	end)())
end

-- The Effort submenu (user, 2026-12-16): omp's thinking levels, the one now
-- a dim line on top, the same at every pane size; none without a typeable
-- thinking chord or a feed that says the level.
do
	local chords = { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "shift+tab" } }
	local function of(extra: { [string]: any }, place: Menus.Place?, keys: any?): { any }
		local fields: { [string]: any } = { omp = current }
		for k, v in extra do fields[k] = v end
		return Menus.agent(agent(40, "idle", "idle", fields), "agents", NOW, nil, nil, place, keys or chords) or {}
	end
	local mac = of({ effort_configured = "high" })
	local levels = submenu(mac, "Effort")
	check("the Effort submenu offers every other level, the current one a dim line",
		levels ~= nil and levels[1].header == "Now high"
			and table.concat(ids(levels), " ") == "effort-set=40:auto effort-set=40:off effort-set=40:low effort-set=40:medium effort-set=40:xhigh effort-set=40:max"
			and entry(levels, "effort-set=40:low").label == "low" and wellformed(mac) and tidy(mac))
	local phone = of({ effort_configured = "high" }, { narrow = true })
	local small_levels = submenu(phone, "Effort")
	check("a small pane gets the same Effort submenu, no row that opens a sheet",
		small_levels ~= nil and small_levels[1].header == "Now high" and levels ~= nil
			and table.concat(ids(small_levels), " ") == table.concat(ids(levels), " ")
			and wellformed(phone) and tidy(phone))
	check("no Effort without the feed's level", submenu(of({}), "Effort") == nil and submenu(of({}, { narrow = true }), "Effort") == nil)
	check("no Effort when the thinking chord cannot be typed", submenu(of({ effort_configured = "high" }, nil, { thinking = { "cmd+t" } }), "Effort") == nil)
end

-- The views carry the menus ----------------------------------------------------------

-- Agents' lines, plus and last-session line (its own default is the dots
-- alone): the menus ride on them.
local ui: C.Ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, starts = {}, gen = "g", counter = 0, layer_views = { agents = { head = { "new" }, row = { "-lines", "session" } } } }
local settings: C.Settings = { sound = false, all_windows = false, other_lanes = "dim", auto_dismiss = false, ask_marks = true, update_check = true, update_auto = false, remote_messages = false, keep_awake = false, bar_hide = false, phone_return = false, arrival_banner = "off", actions = C.default_actions() }
local function ctx_of(list: C.List?): C.ViewCtx
	return { list = list, ui = ui, settings = settings, now = NOW, detail = nil }
end

local function menu_of(node: Fake.Node?): any
	return if node ~= nil and node.p.actions ~= nil then node.p.actions.menu else nil
end
local card = Card.render(ctx_of(nil), needs) :: Fake.Node
local card_head = Fake.by_key(card, "main")
check("a closed card carries its agent's menu on all of it", has(menu_of(card), "dismiss=7") and has(menu_of(card), "sheet-new=/work/ledger") and menu_of(card_head) == nil)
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
check("an open card's copy row names its header, a closed card's the card", entry(menu_of(Fake.by_key(open_card, "main")), "copy").label == "Copy header text" and entry(menu_of(card), "copy").label == "Copy card text")
check("each other open part names itself (Tern copies only the held part)", (function(): boolean
	local quick = Fake.by_key(open_card, "quick")
	local ctx_line = Fake.by_key(open_card, "ctx")
	return quick ~= nil and entry(menu_of(quick), "copy").label == "Copy quick replies text"
		and ctx_line ~= nil and entry(menu_of(ctx_line), "copy").label == "Copy context line text"
		and has(menu_of(quick), "dismiss=7")
end)())
check("an open card's quick replies lead with the way to their settings, and no other part has it", (function(): boolean
	local quick = menu_of(Fake.by_key(open_card, "quick"))
	local first = if quick ~= nil then quick[2] else nil
	return type(first) == "table" and first.id == "sheet-settings=replies.quick-actions" and first.label == "Edit quick actions"
		and quick[3] == "-" and not has(menu_of(Fake.by_key(open_card, "main")), "sheet-settings=replies.quick-actions")
		and not has(menu_of(Fake.by_key(open_card, "ctx")), "sheet-settings=replies.quick-actions")
end)())

-- The open card's text box holds the field that keeps typing, so its parts
-- carry the menu (Card.hold_text): the prompt bubble led by Copy prompt and
-- its pen, the response by Copy response; Tern's copy row hidden there.
do
	local TurnCopy = require("../lib/turn_copy")
	local saved = TurnCopy.source
	TurnCopy.source = {
		prompt = function(pane: number): (string?, boolean) return if pane == 7 then "fix the ledger" else nil, true end,
		answers = function(_pane: number): { C.Answer }? return nil end,
	}
	local Prompt = require("../lib/v_prompt")
	Prompt.begin()
	local tctx = ctx_of(nil)
	tctx.detail = { pane = 7, text = "the whole answer", pending = false, stream = { items = {}, omitted = 0, whole = true, started = NOW - 60, prompt = "fix the ledger" } } :: any
	local held_card = Card.render(tctx, needs) :: Fake.Node
	local bubble = Fake.by_key(held_card, "p-prompt")
	local bubble_menu = menu_of(if bubble ~= nil then Fake.by_key(bubble, "b") else nil)
	check("the prompt bubble's menu leads with Copy prompt, then Edit & resend",
		bubble_menu ~= nil and bubble_menu[2].id == "copy-prompt=7" and bubble_menu[3].label == "Edit & resend"
			and string.match(bubble_menu[3].id, "^rewind%-edit=7:") ~= nil,
		if bubble_menu ~= nil then table.concat(ids(bubble_menu), " ") else "no menu")
	check("the bubble's lead is not repeated in its copy group, and Tern's copy row is hidden",
		bubble_menu ~= nil and (function(): boolean
				local n = 0
				for _, id in ids(bubble_menu) do if id == "copy-prompt=7" then n += 1 end end
				return n == 1 and entry(bubble_menu, "copy").hidden == true and wellformed(bubble_menu)
			end)())
	local response = Fake.find(held_card, function(node: Fake.Node): boolean
		local m = menu_of(node)
		return m ~= nil and type(m[2]) == "table" and m[2].id == "copy-text=7"
	end)
	check("the response's menu leads with Copy response and offers the turn", response ~= nil
		and menu_of(response)[2].label == "Copy response" and has(menu_of(response), "copy-turn=7") and has(menu_of(response), "copy-prompt=7"))
	check("a message's menu holds only the message's entries, not the agent's",
		response ~= nil and bubble_menu ~= nil and not has(menu_of(response), "dismiss=7") and not has(bubble_menu, "dismiss=7")
			and not has(menu_of(response), "sheet-new=/work/ledger") and not has(menu_of(response), "copy-path=a7|/work/ledger"))
	check("the header's menu offers the prompt and the turn in its copy group, its copy row named",
		has(menu_of(Fake.by_key(held_card, "main")), "copy-prompt=7") and has(menu_of(Fake.by_key(held_card, "main")), "copy-turn=7")
			and entry(menu_of(Fake.by_key(held_card, "main")), "copy").hidden == nil)
	local fields_covered = 0
	Fake.walk(held_card, function(node: Fake.Node, parents: { Fake.Node })
		if node.k == "editor" then
			for _, parent in parents do
				if menu_of(parent) ~= nil then fields_covered += 1 end
			end
		end
	end)
	check("the text box's own field still sits under no menu", fields_covered == 0)
	-- No response: the response part has no menu of its own.
	local quiet = agent(40, "idle", "idle", {})
	TurnCopy.source.prompt = function(): (string?, boolean) return "go", true end
	check("a part with nothing to copy has no message menu", Menus.message(quiet, "response") == nil
		and Menus.message(quiet, "prompt") ~= nil and not has(Menus.message(quiet, "prompt") or {}, "copy-turn=40"))
	TurnCopy.source = saved
end
-- An agent's session: its file's path and the command that resumes it.
do
	local live = Menus.agent(agent(41, "idle", "idle", { text = "ok", session_file = "/s/live.jsonl" }), "agents", NOW) or {}
	check("a live agent's menu copies its session file's path and its resume command",
		has(live, "copy-path=a41|/s/live.jsonl") and has(live, "copy-resume=a41|/s/live.jsonl")
			and entry(live, "copy-text=41").label == "Copy response" and wellformed(live))
end
ui.open = nil

ui.view = "projects"
local pctx = ctx_of(sample.list)
pctx.past = {
	["/work/ledger-app"] = {
		{ file = "/s/one.jsonl", title = "last chat", at = NOW - 3600 },
		{ file = "/s/two.jsonl", title = "older chat", at = NOW - 7200 },
	},
}
-- A session being resumed draws a line under the header that carries the
-- card's menu (no menu of its own).
ui.resumes = { { cwd = "/work/ledger-app", title = "resumed chat", file = "/s/three.jsonl", at = NOW } :: any }
local root = U.div("ar-app", { Projects.render(pctx) }, "app")
ui.resumes = nil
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
check("a project card's copy row names the part held: its header, or a line of its own", (function(): boolean
	local head, pending = nil, nil
	for _, box in boxes do
		if Fake.by_key(box, "r1") ~= nil then
			head, pending = Fake.by_key(box, "head"), Fake.by_key(box, "r1")
		end
	end
	return head ~= nil and pending ~= nil
		and entry(menu_of(head), "copy").label == "Copy header text"
		and entry(menu_of(pending), "copy").label == "Copy line text"
		and has(menu_of(pending), "terminal=/work/ledger-app")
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
		for _, id in ids(line.p.actions.menu) do
			if string.match(id, "^copy%-resume=s%d+|" .. string.gsub(file or "", "%p", "%%%0") .. "$") ~= nil then
				named = true
			end
		end
		if file == nil or not named or has(line.p.actions.menu, "resume=" .. file) then
			return false
		end
	end
	return true
end)())

-- A small pane (the phone's layouts) leaves out the entries that act in the
-- Mac window: the phone runs no window half.
do
	local small: Menus.Place = { narrow = true }
	local function mac(m: { any }): boolean
		for _, id in ids(m) do
			if string.match(id, "^terminal=") or string.match(id, "^git=") or string.match(id, "^git%-agent=") or string.match(id, "^files%-agent=") then
				return true
			end
		end
		return false
	end
	local narrow_agent = Menus.agent(needs, "agents", NOW, nil, nil, small) or {}
	check("a small pane's agent menu keeps copy path and message, without terminal, git block or Files pane",
		table.concat(ids(narrow_agent), " ") == "jump=7 snooze=7 dismiss=7 sheet-new=/work/ledger copy-path=a7|/work/ledger copy-text=7 copy", table.concat(ids(narrow_agent), " "))
	local function opens(state: string, extra: { [string]: any }?): boolean
		return has(Menus.agent(agent(50, "idle", state, extra or {}), "agents", NOW, nil, nil, small) or {}, "jump=50")
	end
	check("a small pane opens the pane of a live agent, also of another window's and from a crew member's tab",
		opens("idle") and opens("working") and opens("waiting_input") and opens("idle", { window = "2" })
			and has(Menus.agent(needs, "agents", NOW, nil, nil, small, nil, nil, nil, true) or {}, "jump=7"))
	check("no Open pane for a pane in no tab: parked or exited",
		not opens("parked", { parked = true }) and not opens("idle", { parked = true }) and not opens("exited"))
	check("a small pane's project, past and background menus have none either",
		not mac(Menus.project(facts, small) or {}) and not mac(Menus.past(past, facts, small))
			and table.concat(ids(Menus.background({ pane = 4, title = "bg", cwd = "/work/ledger" } :: any, small) or {}), " ") == "copy-path=g4|/work/ledger copy")
	-- The views read the pane's size (C.narrow: 77 columns or 26 rows).
	ui.settings_cols, ui.settings_rows = 46, 42
	check("a card in a phone-sized pane carries the small menu", not mac(menu_of(Card.render(ctx_of(nil), needs) :: Fake.Node)))
	ui.settings_cols, ui.settings_rows = 150, 45
	check("a card in a Mac-sized pane keeps them", mac(menu_of(Card.render(ctx_of(nil), needs) :: Fake.Node)))
	ui.settings_cols, ui.settings_rows = nil, nil
end

-- The settings switches -----------------------------------------------------------------

do
	settings.sound = true -- a changed row shows no Reset, only the marker is gone
	local sctx = ctx_of(sample.list)
	sctx.ui.sheet = Route.sheet("settings")
	-- Each tab draws its own rows (Sheets.SETTINGS `page`), so a row is found
	-- in the render of its tab.
	local tabs: { Fake.Node } = {}
	for p = 1, #Sheets.PAGES do
		Sheets.select_page(sctx, p)
		tabs[p] = Sheets.render(sctx) :: Fake.Node
	end
	Sheets.select_page(sctx, 1)
	local layer = tabs[1]
	local rows_by_name: { [string]: number } = {}
	for i, field in Sheets.SETTINGS do
		rows_by_name[field.name] = i
	end
	local function row_node(i: number): Fake.Node?
		return Fake.by_key(tabs[Sheets.SETTINGS[i].page], "row-" .. tostring(i))
	end
	local function row_switch(i: number): Fake.Node?
		local row = row_node(i)
		return if row ~= nil then Fake.by_key(row, "sw") else nil
	end
	local toggles, switched = 0, 0
	for i, field in Sheets.SETTINGS do
		if type(field.default) == "boolean" then
			toggles += 1
			local switch = row_switch(i)
			if switch ~= nil and switch.k == "switch" then switched += 1 end
		end
	end
	check("each on/off setting is a native switch in its tab", switched == toggles, tostring(switched))
	local values: any = settings
	local follows = true
	for i, field in Sheets.SETTINGS do
		if type(field.default) == "boolean" then
			local switch = row_switch(i)
			follows = follows and switch ~= nil and switch.p.on == values[field.name]
		end
	end
	check("a switch's on is its setting's value", follows)
	check("a click on the row's text still flips the same setting", Fake.act(Fake.by_key(layer, "row-1") :: Fake.Node) == "set=" .. Sheets.SETTINGS[1].name)
	local sound_node, windows_node = row_node(rows_by_name.sound), row_node(rows_by_name.all_windows)
	check(
		"a toggle row offers no Reset; a row at its default says (default) under the switch",
		Fake.by_key(sound_node, "reset") == nil and Fake.by_key(windows_node, "reset") == nil
			and string.find(Fake.text(sound_node :: Fake.Node), "(default)", 1, true) == nil
			and string.find(Fake.text(windows_node :: Fake.Node), "(default)", 1, true) ~= nil
	)
	local switches = Fake.all(layer, function(n: Fake.Node): boolean
		return n.k == "switch"
	end)
	check("a switch has no label of its own: the row's text names it", switches[1].p.label == nil and switches[1].p.aria == Sheets.SETTINGS[1].label)
	-- A drop in a settings list names its line's place and the place it went to.
	local q = #Sheets.SETTINGS
	local qa_act, qa_value = Sheets.dragged({ ev = "action", act = "qa-drag", item = "main.layer.scrim.sheet.content.body.inner.qa.row-" .. (q + 3), value = 0 })
	check("a dragged quick action becomes its list's place act", qa_act == "qa-place" and qa_value == "3:1"
		and Sheets.dragged({ ev = "action", act = "qa-drag", item = "row-x", value = 1 }) == nil and Sheets.dragged({ ev = "action", act = "vm-drag", item = "row-20", value = 1 }) == nil)
	check("a quick action's field focus is read from its drag list's path", (Sheets.parse_focus("main.layer.scrim.sheet.content.body.inner.qa.row-" .. (q + 2) .. ".r.prompt.editor")) == "quick")
	-- The palette: one segmented row (signal, multicolour, mono), signal chosen by default.
	local palette_row = row_node(rows_by_name.palette)
	local segments = if palette_row ~= nil then Fake.by_class(palette_row, "ar-choice") else {}
	check("the palette is one row with a segmented control of three choices", #segments == 3 and Fake.act(segments[2]) == "choice=palette:multicolour" and Fake.act(segments[3]) == "choice=palette:mono")
	check("the default palette (signal) is the chosen segment, marked (default)", Fake.has_class(segments[1], "is-on") and not Fake.has_class(segments[2], "is-on") and Fake.by_key(palette_row, "d") ~= nil and Fake.by_key(palette_row, "reset") == nil)
	settings.palette = "mono"
	Sheets.select_page(sctx, Sheets.SETTINGS[rows_by_name.palette].page)
	local mono_layer = Sheets.render(sctx) :: Fake.Node
	Sheets.select_page(sctx, 1)
	local mono_row = Fake.by_key(mono_layer, "row-" .. tostring(rows_by_name.palette))
	check("another palette is the chosen segment, with no (default) and no Reset", Fake.has_class(Fake.by_class(mono_row, "ar-choice")[3], "is-on") and Fake.by_key(mono_row, "d") == nil and Fake.by_key(mono_row, "reset") == nil)
	settings.palette = nil
	local lanes = row_node(rows_by_name.other_lanes)
	local choices = Fake.by_class(lanes, "ar-choice")
	check("the saved Dim choice is distinct from folding the other lanes",
		#choices == 3 and Fake.has_class(choices[2], "is-on") and Fake.by_key(lanes, "d") == nil
			and Fake.act(choices[1]) == "choice=other_lanes:normal" and Fake.act(choices[3]) == "choice=other_lanes:compact")
	local auto_row = rows_by_name.auto_dismiss
	local auto_node = if auto_row ~= nil then row_node(auto_row) else nil
	check(
		"dismiss reports by themselves is an experimental switch, off, and its row flips it",
		auto_row ~= nil and (row_switch(auto_row) :: Fake.Node).p.on == false and Fake.act(auto_node :: Fake.Node) == "set=auto_dismiss" and string.find(Fake.text(auto_node :: Fake.Node), "(experimental)", 1, true) ~= nil
	)
	local classify_row = rows_by_name.classify_model
	local classify_node = if classify_row ~= nil then row_node(classify_row) else nil
	local editor = if classify_node ~= nil then Fake.path(classify_node, "row-" .. classify_row .. ".r.combo.mpf.editor") else nil
	local off = if classify_node ~= nil then Fake.by_key(classify_node, "off") else nil
	check(
		"the classifier model is a field showing @smol (its editor under the tap) beside off, with no list until it is tapped",
		classify_row ~= nil and editor ~= nil and editor.k == "editor"
			and string.find(Fake.text(Fake.by_key(classify_node :: Fake.Node, "preview")), "@smol", 1, true) ~= nil
			and off ~= nil and Fake.act(off) == "mp-off" and string.find(off.p.class or "", "is-on", 1, true) == nil
			and Fake.by_key(classify_node :: Fake.Node, "d") ~= nil and Fake.by_key(classify_node :: Fake.Node, "list") == nil
	)
	-- What the classifier sends and whose quota it uses is said on the row.
	local classify_text = Fake.text(classify_node :: Fake.Node)
	check(
		"the classifier row says which turns it reads, what it sends on the user's omp quota, and that off sends nothing",
		string.find(classify_text, "Reads finished turns", 1, true) ~= nil and string.find(classify_text, "prompt and visible text", 1, true) ~= nil
			and string.find(classify_text, "omp quota", 1, true) ~= nil and string.find(classify_text, "Off sends nothing", 1, true) ~= nil,
		classify_text
	)
	-- Its last failure is drawn under it while the setting still names the model that failed.
	local function classify_row_now(): Fake.Node
		Sheets.select_page(sctx, Sheets.SETTINGS[classify_row :: number].page)
		local node = Fake.by_key(Sheets.render(sctx) :: Fake.Node, "row-" .. tostring(classify_row))
		Sheets.select_page(sctx, 1)
		return node :: Fake.Node
	end
	check("no failure line while the classifier works", #Fake.by_class(classify_node :: Fake.Node, "ar-fail") == 0)
	local current_model = settings.classify_model or C.CLASSIFY.model
	sctx.classifier = { kind = "model", why = "omp answered status 404: No available model matches \"x\"", at = 1700000000, model = current_model }
	local failed_text = Fake.text(classify_row_now())
	check("a model omp cannot use is named under the row, with what to do", string.find(failed_text, "omp cannot use this model", 1, true) ~= nil and string.find(failed_text, "No available model matches", 1, true) ~= nil and string.find(failed_text, "Pick another model or choose Off", 1, true) ~= nil, failed_text)
	sctx.now = 1700000100
	-- A pause that is running (omp is not asked until its end) is claimed; one that ended, or that was never started, is not.
	sctx.classifier = { kind = "transport", why = "omp timed out", at = 1700000000, model = current_model, pause_until = 1700000600 }
	local running_text = Fake.text(classify_row_now())
	check("a failure with a running pause says omp is not asked until its end", string.find(running_text, "omp timed out", 1, true) ~= nil and string.find(running_text, "phrase rules until " .. os.date("%H:%M", 1700000600), 1, true) ~= nil, running_text)
	sctx.now = 1700000700
	local ended_text = Fake.text(classify_row_now())
	check("a pause that ended is not claimed, though the failure's time is older than ten minutes", string.find(ended_text, "omp timed out", 1, true) ~= nil and string.find(ended_text, "until", 1, true) == nil, ended_text)
	sctx.now = 1700000100
	sctx.classifier = { kind = "transport", why = "omp not found", at = 1700000000, model = current_model }
	local none_text = Fake.text(classify_row_now())
	check("a failure that started no pause (no omp, no marker written) claims none", string.find(none_text, "omp not found", 1, true) ~= nil and string.find(none_text, "until", 1, true) == nil, none_text)
	sctx.classifier = { kind = "transport", why = "omp timed out", at = 1700000000, model = current_model, recheck = true }
	local second_text = Fake.text(classify_row_now())
	check("a failed second request says the first answer stands, not that the phrase rules gave the reason", string.find(second_text, "request to split a choice failed", 1, true) ~= nil and string.find(second_text, "Simul keeps the first answer", 1, true) ~= nil and string.find(second_text, "used phrase rules", 1, true) == nil, second_text)
	sctx.classifier = { kind = "transport", why = "omp timed out", at = 1700000000, model = current_model, recheck = true, pause_until = 1700000600 }
	local second_paused = Fake.text(classify_row_now())
	check("a failed second request with a running pause also says omp is not asked until its end", string.find(second_paused, "Simul keeps the first answer", 1, true) ~= nil and string.find(second_paused, "phrase rules for other turns until " .. os.date("%H:%M", 1700000600), 1, true) ~= nil, second_paused)
	sctx.classifier = { kind = "model", why = "old", at = 1700000000, model = "some/other-model" }
	check("a failure of another model than the setting's is not shown", #Fake.by_class(classify_row_now(), "ar-fail") == 0)
	-- The ⓘ says what makes a good model and effort; the last calls of the setting's model are counted under the row.
	check("the classifier row has an ⓘ, closed", #Fake.by_class(classify_row_now(), "ar-info-b") == 1 and #Fake.by_class(classify_row_now(), "ar-info-pop") == 0)
	sctx.classify_stats = { model = current_model, calls = { { ms = 1200, out = 230, ok = true }, { ms = 4100, out = 1283, ok = true }, { ms = 14100, ok = false } } }
	local stats_text = Fake.text(classify_row_now())
	check("the setting's model's last calls show their median and slowest time, most tokens and drops",
		string.find(stats_text, "Last 3 calls: median 4.1 s, slowest 14.1 s, up to 1283 of " .. C.CLASSIFY.max_tokens .. " tokens, 1 dropped", 1, true) ~= nil, stats_text)
	sctx.classify_stats = { model = "some/other-model", calls = { { ms = 1200, out = 230, ok = true } } }
	check("calls of another model than the setting's are not shown", string.find(Fake.text(classify_row_now()), "Last ", 1, true) == nil)
	sctx.classify_stats = nil
	sctx.classifier = nil
	local overlay = Fake.by_key(layer, "sheet")
	check("settings uses the native side sheet and native header", overlay.k == "overlay" and overlay.p.side == "right" and overlay.p.head == "Settings" and overlay.p.icon == "sliders")
	check("settings rows use their page body", C.path_sheet_row(1, "settings") == "layer.scrim.sheet.content.body.inner.row-1")
	check("other sheets keep their original row path", C.path_sheet_row(1, "keys") == "layer.scrim.sheet.body.row-1" and C.path_sheet_row(2, "restart") == "layer.scrim.sheet.body.row-2")
	sctx.ui.settings_cols, sctx.ui.settings_rows = 46, 42
	check("a narrow pane uses a drawer", Fake.by_key(Sheets.render(sctx), "sheet").p.side == "bottom")
	sctx.ui.settings_cols, sctx.ui.settings_rows = 100, 20
	check("a short pane uses a drawer", Fake.by_key(Sheets.render(sctx), "sheet").p.side == "bottom")
	sctx.ui.settings_cols, sctx.ui.settings_rows = nil, nil
	-- The new projects folder (0.92.0) left the settings rows for the spheres (0.98.0).
	check("no tab has a new projects folder row", rows_by_name.project_root == nil)
	Sheets.select_page(sctx, Sheets.REPLIES)
	local replies = Sheets.render(sctx)
	local reply_switches = 0
	for _, field in Sheets.SETTINGS do
		if field.page == Sheets.REPLIES and type(field.default) == "boolean" then reply_switches += 1 end
	end
	check("Replies has a line per quick action, the add line, and no switch but its settings rows'", #Fake.by_class(replies, "ar-qa-set") == #C.ACTIONS + 1 and Fake.has_class(Fake.by_key(replies, "row-" .. (#Sheets.SETTINGS + #C.ACTIONS + 1)) :: Fake.Node, "is-add") and #Fake.all(replies, function(n) return n.k == "switch" end) == reply_switches)
	local first, last = Sheets.page_bounds(sctx)
	check("Replies cursor runs from its first settings row to the add line", first == rows_by_name.return_key and last == #Sheets.SETTINGS + #C.ACTIONS + 1 and sctx.ui.sheet.sel == first)
	check("the settings sheet has Alerts, Replies, Display and Projects", table.concat(Sheets.PAGES, ",") == "Alerts,Replies,Display,Projects")
	Sheets.select_page(sctx, Sheets.DISPLAY)
	first, last = Sheets.page_bounds(sctx)
	check("Display: the Phone group keeps both switches in keyboard reach",
		Fake.by_key(tabs[Sheets.DISPLAY], "g-phone") ~= nil and first <= rows_by_name.bar_hide and last == rows_by_name.phone_return
			and row_switch(rows_by_name.bar_hide) ~= nil and row_switch(rows_by_name.phone_return) ~= nil)
	Sheets.select_page(sctx, Sheets.PROJECTS)
	local projects = Sheets.render(sctx)
	first, last = Sheets.page_bounds(sctx)
	check("Projects: cursor reaches Start budget and Discovery and the spheres explain read-only mode",
		first == rows_by_name.start_budget and last == rows_by_name.discovery and sctx.ui.sheet.sel == first
		and string.find(Fake.text(projects), "Read only", 1, true) ~= nil)
end

-- Leave crew and join crew: only an agent with a spawn lineage and a session.
do
	local lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "s", at = 1 }
	local worker = agent(21, "working", "working", { omp_session = "w", lineage = lineage, reports_to = "parent" })
	local mine = agent(22, "working", "working", { omp_session = "m", lineage = lineage, reports_to = "user" })
	check("a worker can leave its crew; a child that reports to you can join; others have neither",
		has(agent_menu(worker, "agents"), "crew-leave=21") and not has(agent_menu(worker, "agents"), "crew-join=21")
		and has(agent_menu(mine, "agents"), "crew-join=22")
		and not has(agent_menu(agent(23, "working", "working", {}), "agents"), "crew-leave=23"))
end

-- A crew's header acts on the crew (Menus.crew); a member's tab leaves the
-- crew's Snooze and Wake to it (Menus.agent `member`).
do
	local lineage = { parent_session = "boss", parent_pane = 1, reports_to = "user", spawn_id = "s", at = 1 }
	local lead = agent(31, "needs", "idle", { omp_session = "l", lineage = lineage, reports_to = "user", text = "done",
		reason = { kind = "asks", source = "classifier" }, cache = { tone = "warm", deadline = NOW + 600, ttl = 3600 } })
	local crew = Menus.crew(lead, "agents", NOW) or {}
	check("a crew header: snooze, its lead's folder, path and header text; nothing of one member",
		table.concat(ids(crew), " ") == "snooze=31 sheet-new=/work/ledger terminal=/work/ledger git-agent=31 files-agent=31 copy-path=a31|/work/ledger copy",
		table.concat(ids(crew), " "))
	check("the crew header's entries are acts the roster runs, its header the lead's title", wellformed(crew) and crew[1].header == "agent 31")
	local away = table.clone(lead)
	away.window = "2"
	local parked = table.clone(away)
	parked.window, parked.state = nil, "parked"
	check("a parked agent is not offered Files, whose focus would unpark it", string.find(table.concat(ids(Menus.agent(parked, "agents", NOW) or {}), " "), "files-agent", 1, true) == nil)
	check("another window's agent has no pane here to follow in Files", string.find(table.concat(ids(Menus.agent(away, "agents", NOW) or {}), " "), "files-agent", 1, true) == nil)
	local tab = Menus.agent(lead, "agents", NOW, nil, nil, nil, nil, nil, nil, true) or {}
	check("a member's tab: its own menu without the crew's snooze",
		not has(tab, "snooze=31") and has(tab, "dismiss=31") and has(tab, "crew-join=31") and has(tab, "copy-text=31"))
	-- With a snoozed worker, the header wakes the crew; a tab never offers it.
	lead.crew = 31
	local worker = agent(32, "needs", "idle", { crew = 31, snoozed = true })
	local list = { agents = { lead, worker }, crews = { { root = 31, members = { 31, 32 }, needs = { 31 }, lane = "needs", edges = {} } } } :: any
	check("a crew header with a snoozed worker wakes the crew",
		has(Menus.crew(lead, "agents", NOW, nil, nil, list) or {}, "wake=31"))
	check("no member's tab offers the crew's wake",
		not has(Menus.agent(worker, "agents", NOW, nil, nil, nil, nil, nil, list, true) or {}, "wake=32")
		and not has(Menus.agent(lead, "agents", NOW, nil, nil, nil, nil, nil, list, true) or {}, "wake=31"))
end

-- A phone on its side (user's sandbox, 844 × 390): Tern never scrolls a menu
-- that holds a submenu, so one there must fit 370 px, whatever it offers.
do
	local TurnCopy = require("../lib/turn_copy")
	local saved = TurnCopy.source
	TurnCopy.source = {
		prompt = function(_: number): (string?, boolean) return "go", true end,
		answers = function(_: number): { C.Answer }? return {} :: any end,
	}
	local function height(menu: { any }): number
		local px = 0
		for _, e in menu do
			if e == "-" then
				px += 11
			elseif e.header ~= nil then
				px += 28
			elseif not e.hidden then
				px += 44
			end
		end
		return px
	end
	-- The screen, its menu's padding aside; submenus too.
	local function fits(menu: { any }): boolean
		for _, e in menu do
			if e ~= "-" and e.items ~= nil and height(e.items) > 8 * 44 then return false end
		end
		return height(menu) <= 8 * 44
	end
	local function flat(menu: { any }): boolean
		for _, e in menu do
			for _, sub in if e ~= "-" and e.items ~= nil then e.items else {} do
				if sub ~= "-" and sub.items ~= nil then return false end
			end
		end
		return true
	end
	-- Every id a tap can send, submenus included.
	local function every(menu: { any }, out: { string }?): string
		local list: { string } = out or {}
		for _, e in menu do
			if e ~= "-" and e.items ~= nil then
				every(e.items, list)
			elseif e ~= "-" and e.id ~= nil then
				table.insert(list, e.id)
			end
		end
		if out ~= nil then return "" end
		table.sort(list)
		return table.concat(list, " ")
	end
	local lineage = { parent_session = "boss", parent_pane = 1, reports_to = "user", spawn_id = "s", at = 1 }
	local lead = agent(31, "needs", "idle", { crew = 31, omp_session = "l", lineage = lineage, reports_to = "user", text = "done",
		session_file = "/s/a.jsonl", omp = { version = "0.69.0", latest = "0.70.0", outdated = true },
		reason = { kind = "asks", source = "classifier" }, cache = { tone = "warm", deadline = NOW + 600, ttl = 3600 },
		current_model = "anthropic/claude-opus-5-5", model_role = "default", effort = "high", effort_configured = "high" })
	local worker = agent(32, "needs", "idle", { crew = 31, snoozed = true })
	local list = { agents = { lead, worker }, crews = { { root = 31, members = { 31, 32 }, needs = { 31 }, lane = "needs", edges = {} } } } :: any
	local roles = { default = "anthropic/claude-opus-5-5:max", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max", plan = "anthropic/claude-fable-5-2:high" }
	local chords = { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "shift+tab" } }
	local run = { { id = "layer-act=run|/work/ledger|docs|mrun", label = "docs" }, { id = "layer-act=run|/work/ledger|test|mrun", label = "test" } }
	local function at(cols: number, rows: number): { any }
		local place = Menus.place({ settings_cols = cols, settings_rows = rows } :: any, "header")
		return Menus.agent(lead, "agents", NOW, roles, { "smol", "default", "slow", "plan" }, place, chords, run, list) or {}
	end
	local upright, side = at(46, 42), at(100, 20)
	for _, id in { "snooze=31", "wake=31", "dismiss=31", "restart=31", "crew-join=31", "compact-open=31:now", "effort-set=31:max",
		"role-level=31:default", "role-switch=31:smol", "role-switch=31:slow", "role-switch=31:plan", "copy-resume=a31|/s/a.jsonl", "copy" } do
		check("the full menu offers " .. id, string.find(every(upright), id, 1, true) ~= nil, every(upright))
	end
	check("an upright phone keeps the title, the separators and every row in place",
		upright[1].header == "agent 31" and table.find(upright, "-") ~= nil and not fits(upright)
			and submenu(upright, "More") == nil and submenu(upright, "Switch model") == nil)
	check("on its side the menu fits, with no submenu inside another", fits(side) and flat(side) and tidy(side), tostring(height(side)))
	check("on its side no entry is lost", every(side) == every(upright), every(side))
	local models = submenu(side, "Switch model") or {}
	check("the role switches go under Switch model, below the role they leave",
		#models == 5 and string.sub(models[1].header or "", 1, 7) == "Now on " and submenu(side, "Run") ~= nil and submenu(side, "Effort") ~= nil)
	local function quick(menu: { any }): { any }
		local part = { p = { key = "quick", actions = { menu = menu } } }
		Menus.label_parts({ part }, menu)
		return part.p.actions.menu
	end
	local quick_up, quick_side = quick(upright), quick(side)
	check("the quick replies part, with its settings entry, fits too and loses nothing",
		fits(quick_side) and flat(quick_side) and every(quick_side) == every(quick_up)
			and string.find(every(quick_side), "sheet-settings=replies.quick-actions", 1, true) ~= nil, every(quick_side))
	local function bare(rows: number): { any }
		local lone = agent(12, "needs", "idle", { cwd = "", project = "", text = "hi" })
		return Menus.agent(lone, "agents", NOW, nil, nil, Menus.place({ settings_cols = 46, settings_rows = rows } :: any, "card")) or {}
	end
	check("a menu without a submenu stays whole on a short pane: Tern scrolls it",
		bare(20)[1].header == "agent 12" and #bare(20) == #bare(42))
	TurnCopy.source = saved
end

T.done()
