--!strict
-- Run with: luau tests/ctx_bar.test.luau
-- The context line's two tap areas and their panels (lib/ctx_bar.luau): what
-- each end says, what a tap opens, the prices and the limits of a role, what a
-- pick shows before omp has it, and what closes a panel.
local Bar = require("../lib/ctx_bar")
local Quota = require("../lib/quota")
local VCold = require("../lib/v_cold")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local T = require("./helpers/check")
local check = T.check

local NOW = os.time()
local ROLES = { default = "anthropic/claude-sonnet-5-5", slow = "anthropic/claude-opus-5-5:max", smol = "openai-codex/gpt-6.1-terra:auto", plan = "openai/gpt-6-astra" }
local CATALOG = { models = {
	["anthropic/claude-opus-5-5"] = { name = "Opus", window = 1000000, native = false, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } },
	["anthropic/claude-sonnet-5-5"] = { name = "Sonnet", window = 1000000, native = false, cost = { input = 2, output = 10, cacheRead = 0.1, cacheWrite = 2.5 } },
	["openai-codex/gpt-6.1-terra"] = { name = "Terra", window = 500000, native = true, cost = { input = 1, output = 5, cacheRead = 0.05, cacheWrite = 0 } },
	["openai/gpt-6-astra"] = { name = "Astra", window = 300000, native = true, cost = { input = 3, output = 15, cacheRead = 0.3, cacheWrite = 0 } },
} }
local function agent(extra: { [string]: any }?): any
	local a: any = { pane = 4, lane = "idle", state = "idle", since = NOW - 600, title = "agent", project = "p", cwd = "/work/p", program = "omp",
		omp = { version = "19.9.1" }, omp_session = "s4", model_key = "anthropic/claude-opus-5-5", current_model = "anthropic/claude-opus-5-5", model_role = "slow", role_overrides = {},
		effort = "max", effort_configured = "max", context = 0.41, context_tokens = 410000, context_total = "1M",
		cache = { tone = "warm", deadline = NOW + 1200, ttl = 3600 } }
	-- `false` takes a field away.
	for k, v in extra or {} do a[k] = if v == false then nil else v end
	return a
end
local function ctx_of(ui: any, a: any): any
	return { ui = ui, now = NOW, list = { agents = { a } }, model_roles = ROLES, model_cycle = { "smol", "default", "slow", "plan" },
		compact = { settings = require("../lib/cold").settings(nil), catalog = CATALOG, roles = ROLES } }
end
local function line(a: any): any
	local ctx = ctx_of({ drafts = {} }, a)
	return Bar.line(ctx, a, VCold.line(ctx, a)).p
end
local function acts(root: any): { [string]: any }
	local out = {}
	Fake.walk(root, function(node) if node.p.actions ~= nil and node.p.actions.click ~= nil then out[node.p.actions.click] = node end end)
	return out
end
local function texts(root: any): string
	local out = {}
	Fake.walk(root, function(node) if type(node.p.text) == "string" then table.insert(out, node.p.text) end end)
	return table.concat(out, "|")
end

do
	local p = line(agent())
	check("the left end says what the agent holds, the right end what it runs on", p.label == "41% of 1M" and p.total == "slow" and p.role == "ar.context.bar.neutral", tostring(p.total) .. " " .. p.role)
	check("a role on its configured model still has a word to tap", line(agent({ model_role = "default", current_model = ROLES.default, effort_configured = "auto", effort = "auto" })).total ~= nil)
	local cold = line(agent({ cache = { tone = "cold", ttl = 3600, deadline = NOW - 60 }, compaction = { id = "m", method = "snapcompact", reason = "manual", at = NOW - 60, before = 900000, after = 410000, goals = {}, user_since = 0, undo = "none" } }))
	check("a cache note goes left and leaves the model", string.find(cold.label, "41% of 1M · ", 1, true) ~= nil and cold.total == "slow", tostring(cold.total))
	local function ran(extra: { [string]: any }): string
		local c: any = { id = "m", method = "snapcompact", reason = "manual", at = NOW - 60, before = 97692, after = 186854, goals = {}, user_since = 0, undo = "none" }
		for k, v in extra do c[k] = v end
		return line(agent({ compaction = c })).label
	end
	check("a Snapcompact of turns that its count before left out shows only what it left", string.find(ran({}), "snapcompact 187K", 1, true) ~= nil and string.find(ran({}), "→", 1, true) == nil, ran({}))
	check("a summary that the model cannot read does not name its sizes", string.find(ran({ method = "remote", before = 232000, after = 46000, reader = "openai-codex", unread = true }), "46K", 1, true) == nil)
	local bare = line(agent({ context = false }))
	check("no share known: the line stays as it is", bare.label == nil and bare.role ~= "ar.context.bar")
end

local function decorated(a: any): { string }
	local out: { any } = { Fake.ui.node("meter", { key = "ctx" }) }
	Bar.decorate(a, out)
	local found = {}
	for _, node in if out[3] ~= nil then out[3].c else {} do table.insert(found, node.p.actions.click) end
	return found
end
Quota.use(nil)
check("omp: two tap areas, in the one anchor the history moves", table.concat(decorated(agent()), " ") == "bar-open=4:ctx bar-open=4:run")
check("another program and no quota source: none", #decorated(agent({ omp = false, program = "claude" })) == 0)
Quota.use({ json = {}, getenv = function() return nil end, runtime = { os = "macos" } }, function() return { reports = {
	{ provider = "anthropic", fetchedAt = NOW * 1000, limits = { { id = "w", amount = { usedFraction = 0.72 }, window = { id = "w", durationMs = 604800000, resetsAt = (NOW + 9000) * 1000 } } } } } } end)
check("another program with a quota source: the rings alone", table.concat(decorated(agent({ omp = false, program = "claude" })), " ") == "bar-open=4:run")

-- A roster whose `run` notes the acts.
local function roster_of(a: any): (any, { string }, (string, string?) -> boolean, () -> any)
	local ui: any = { drafts = {} }
	local roster: any = { ui = ui, list = { agents = { a } }, cx = { render = function() end } }
	local ran: { string } = {}
	return roster, ran, function(act, value) return Bar.act(roster, act, value, function(x, v) table.insert(ran, x .. "=" .. (v or "")) end) end,
		function() return Bar.layer(ctx_of(ui, roster.list.agents[1]), roster.list.agents[1], "card") end
end

local function roster_layer(): any
	local _, _, act, layer = roster_of(agent())
	act("bar-open", "4:run")
	return layer()
end

do
	local roster, ran, act, layer = roster_of(agent())
	check("nothing is open before a tap", layer() == nil)
	check("a tap on the left opens Context over the line", act("bar-open", "4:ctx") and layer().c[1].p.anchor.node == "card.ctx")
	local seen = acts(layer())
	check("it offers each way to compact now, and omp's own screen", seen["compact-go=4:summary"] ~= nil and seen["compact-go=4:snapcompact"] ~= nil and seen["compact-go=4:shake"] ~= nil and seen["bar-screen=4:context"] ~= nil)
	check("it says what the next send costs on the warm cache", string.find(texts(layer()), "410K of 1M|next send $0.08", 1, true) ~= nil, texts(layer()))
	check("a compaction is the roster's to run, and closes the panel", act("compact-go", "4:shake") == false and layer() == nil)
	act("bar-open", "4:ctx")
	check("What fills it runs omp's /context and goes to the pane", act("bar-screen", "4:context") and table.concat(ran, " ") == "cmd=4:context jump=4" and layer() == nil)
	act("bar-open", "4:ctx")
	check("its ⓘ opens the sheet that explains the choices, in its place", acts(layer())["compact-open=4:auto"] ~= nil and act("compact-open", "4:auto") == false and layer() == nil)
	act("bar-screen", "4:quit")
	check("no other command goes that way", #ran == 2)
	act("bar-open", "4:ctx")
	check("Esc closes it, once", Bar.key(roster.ui, { name = "escape" }) and not Bar.key(roster.ui, { name = "escape" }) and layer() == nil)
	act("bar-open", "4:ctx")
	local frames = layer().c
	check("one tree has the panel over the line and the phone's sheet, with one body", #frames == 2 and frames[2].p.anchor == "center" and frames[2].p.actions.outside == "bar-close"
		and frames[1].p.key ~= frames[2].p.key and texts(frames[1]) == texts(frames[2]))
	check("another card closes it", Bar.layer(ctx_of(roster.ui, agent({ pane = 5 })), agent({ pane = 5 }), "card") == nil and layer() == nil)
end

do
	local roster, _, act, layer = roster_of(agent())
	act("bar-open", "4:run")
	local root = layer()
	local seen = acts(root)
	check("a tap on the right opens Model at the line's right end", root.c[1].p.anchor.node == "card.ctxr")
	check("the rings are on top", #Fake.by_class(root.c[1], "qr-ring") == 1)
	check("each other role of the cycle that fits is one tap", seen["role-switch=4:smol"] ~= nil and seen["role-switch=4:default"] ~= nil and seen["role-switch=4:slow"] == nil)
	check("a model whose window is smaller than the context is off", seen["role-switch=4:plan"] == nil and Fake.by_key(root, "role-plan").p.disabled == true and string.find(texts(Fake.by_key(root, "role-plan")), "too small", 1, true) ~= nil)
	check("the current role pays for a cache read, another for all of the context", string.find(texts(Fake.by_key(root, "role-slow")), "28%|$0.08", 1, true) ~= nil
		and string.find(texts(Fake.by_key(root, "role-default")), "28%|$1.64", 1, true) ~= nil, texts(root))
	check("the effort levels, for the model that the panel shows, the current one with no act", seen["effort-set=4:high:anthropic/claude-opus-5-5"] ~= nil and seen["effort-set=4:max:anthropic/claude-opus-5-5"] == nil)
	check("the current role and level close the panel, as a pick does", Fake.by_key(root, "role-slow").p.actions.click == "bar-close" and Fake.by_key(root, "level-max").p.actions.click == "bar-close")
	for _, pick in { { "role-switch", "4:default" }, { "role-level", "4:slow" }, { "effort-set", "4:high:anthropic/claude-opus-5-5" } } do
		act("bar-open", "4:run")
		check(pick[1] .. " is the roster's to run, and closes the panel", act(pick[1], pick[2]) == false and layer() == nil)
	end
	roster.ui.role_refused = { pane = 4, text = "omp did not switch", at = NOW, seen = "" }
	act("bar-open", "4:run")
	check("a switch that stopped says why", string.find(texts(layer()), "omp did not switch", 1, true) ~= nil)
end

do
	-- A model that no role of the cycle has: `/model`, or a role outside it.
	local _, _, act, layer = roster_of(agent({ current_model = "openai/gpt-6-astra", model_key = "openai/gpt-6-astra", model_role = "temporary", effort = "high", effort_configured = "auto", context_tokens = 100000, context = 0.33 }))
	act("bar-open", "4:run")
	local body = layer().c[1]
	local own = Fake.by_key(body, "now")
	check("a session on a model of no role has its own line, first and ticked", own ~= nil and Fake.has_class(own, "is-on") and #Fake.by_class(body, "is-on") == 2
		and Fake.by_key(body, "roles").c[1] == own and string.find(texts(own), "now|gpt-6-astra:high(auto)", 1, true) ~= nil and own.p.actions.click == "bar-close", if own ~= nil then texts(own) else nil)
	check("a session on a role has none", Fake.by_key(roster_layer(), "now") == nil)
end

do
	-- A switch on its way: omp has not taken the first press yet.
	local RoleSwitch = require("../lib/role_switch")
	local a = agent({ pane = 44, effort = "xhigh", effort_configured = "auto" })
	local before = line(a)
	local _, _, act, layer = roster_of(a)
	RoleSwitch.start(44, "default", { roles = ROLES, order = { "smol", "default", "slow", "plan" }, keys = require("../lib/omp_keys").DEFAULTS,
		agent = function() return a end, press = function() return true end, refuse = function() end, now = function() return 0 end, after = function() end } :: any)
	check("the context line names the pick at once, with no level that the old model's auto chose", before.total == "slow · xhigh(auto)" and line(a).total == "auto", tostring(before.total) .. " | " .. tostring(line(a).total))
	check("and what the agent holds stays as it was", line(a).label == before.label, line(a).label)
	act("bar-open", "44:run")
	local now_on = Fake.by_key(layer(), "role-default")
	check("the panel has the tick on it, with the price of a new cache", Fake.has_class(now_on, "is-on") and not Fake.has_class(Fake.by_key(layer(), "role-slow"), "is-on")
		and string.find(texts(now_on), "$1.64", 1, true) ~= nil, texts(now_on))
end

do
	-- An OpenAI summary: another provider's model gets what it replaced.
	local gpt = "openai-codex/gpt-6.1-terra"
	local c = { id = "r", method = "remote", reason = "threshold", at = NOW - 60, before = 232000, after = 46000, goals = {}, user_since = 2, undo = "none", reader = "openai-codex" }
	local function cost(root: any, role: string): string return Fake.text(Fake.by_key(Fake.by_key(root, "role-" .. role), "c")) end
	local _, _, act, layer = roster_of(agent({ context_tokens = 98000, context = 0.2, model_role = "smol", current_model = gpt, model_key = gpt, compaction = c }))
	act("bar-open", "4:run")
	check("a model that cannot read the summary costs at least the price on this size", cost(layer(), "slow") == "≥$0.78" and cost(layer(), "smol") == "$0", cost(layer(), "slow") .. " " .. cost(layer(), "smol"))
	local back = table.clone(c) :: any
	back.unread = true
	local _, _, act2, layer2 = roster_of(agent({ context_tokens = 623000, context = 0.62, compaction = back }))
	act2("bar-open", "4:run")
	local root = layer2()
	check("the summary's own provider is a way back, though the turns do not fit its window", acts(root)["role-switch=4:smol"] ~= nil and cost(root, "smol") == "≤$0.62", cost(root, "smol"))
	local terra = CATALOG.models[gpt] :: any
	terra.native = false
	root = layer2()
	check("on an API that cannot read it, the same provider is no way back", acts(root)["role-switch=4:smol"] == nil and cost(root, "smol") == "too small", cost(root, "smol"))
	terra.native = nil
	root = layer2()
	check("an API that no feed names makes no claim and blocks nothing", acts(root)["role-switch=4:smol"] ~= nil and cost(root, "smol") == "–", cost(root, "smol"))
	terra.native = true
	back.mixed = true
	root = layer2()
	check("with summaries of two providers no price, and still a way back", cost(root, "smol") == "–" and cost(root, "default") == "$2.49" and acts(root)["role-switch=4:smol"] ~= nil, cost(root, "smol"))
	check("nor for a model that can read the older one", cost(root, "plan") == "–" and acts(root)["role-switch=4:plan"] ~= nil, cost(root, "plan"))
	local opus, astra = CATALOG.models["anthropic/claude-opus-5-5"] :: any, CATALOG.models["openai/gpt-6-astra"] :: any
	astra.native = false
	root = layer2()
	check("two models that read neither have one size", cost(root, "plan") == "too small", cost(root, "plan"))
	opus.native, astra.native = nil, nil
	root = layer2()
	check("nor is an unknown API taken for the same one", cost(root, "plan") == "–" and cost(root, "default") == "–" and cost(root, "slow") == "$0.12", cost(root, "plan") .. " " .. cost(root, "default") .. " " .. cost(root, "slow"))
	opus.native, astra.native = false, true
	back.mixed = nil
	local plan = ROLES.plan
	ROLES.plan = "gpt-6.1-terra"
	c.unread = nil
	check("a selector that the catalogue does not resolve makes no claim", string.find(Fake.by_key(layer(), "role-plan").p.title, "cannot read", 1, true) == nil, Fake.by_key(layer(), "role-plan").p.title)
	ROLES.plan = plan
	root = layer2()
	check("another that cannot read it either pays for the size as it is", cost(root, "default") == "$2.49" and cost(root, "plan") == "too small", cost(root, "default") .. " " .. cost(root, "plan"))
end

do
	-- Tern pulls a sheet from its head, and never from a button there.
	local function buttons(root: any): number
		local n = 0
		Fake.walk(root, function(node) if node.p.tag == "button" or (node.p.attrs ~= nil and node.p.attrs.role == "button") then n += 1 end end)
		return n
	end
	local function keys(root: any): string
		local out = {}
		for key in acts(root) do table.insert(out, key) end
		table.sort(out)
		return table.concat(out, " ")
	end
	local roster, _, act, layer = roster_of(agent())
	for _, side in { "ctx", "run" } do
		act("bar-open", "4:" .. side)
		local root = layer()
		local mac, phone = root.c[1], root.c[2]
		check(side .. ": the phone's panel is its sheet's head, with no button to stop a pull", phone.p["end"] == Fake.event_id(root, phone.c[1], "layer") and buttons(phone) == 0, phone.p["end"])
		check(side .. ": the Mac's panel keeps its buttons, and both have the same acts", mac.p["end"] == nil and buttons(mac) > 0 and keys(mac) == keys(phone))
	end
	local ctx = ctx_of(roster.ui, agent())
	ctx.model_roles, ctx.model_cycle = table.clone(ROLES), table.clone(ctx.model_cycle)
	for i = 1, 4 do
		ctx.model_roles["more" .. i] = ROLES.default
		table.insert(ctx.model_cycle, "more" .. i)
	end
	local long = Bar.layer(ctx, agent(), "card").c[2]
	check("a list too long for a small phone stays in the body, which scrolls", long.p["end"] == nil and buttons(long) > 0)
end

do
	local _, _, act, layer = roster_of(agent({ effort_configured = "low", effort = "low" }))
	act("bar-open", "4:run")
	check("off its role's own level, the current role puts it back", acts(layer())["role-level=4:slow"] ~= nil)
	local _, _, act2, layer2 = roster_of(agent({ state = "waiting_input" }))
	act2("bar-open", "4:run")
	check("while the agent asks: the pick waits, and no command goes to its question", acts(layer2())["bar-screen=4:model"] == nil
		and string.find(texts(layer2()), "after you answer", 1, true) ~= nil)
	local _, _, act3, layer3 = roster_of(agent({ omp = false, program = "claude", omp_session = false, current_model = false, model_role = false, model_key = false }))
	act3("bar-open", "4:run")
	check("another program: the rings and nothing to switch", #Fake.by_class(layer3().c[1], "qr-ring") == 1 and #Fake.by_class(layer3(), "cxp-row") == 0 and #Fake.by_class(layer3(), "cxp-level") == 0)
end

T.done()
