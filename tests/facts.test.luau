--!strict
-- Run with: luau tests/facts.test.luau
-- The fact table (lib/facts.luau) over the layer sources
-- (lib/layer_sources.luau): which columns are on and in what order, each
-- built-in's cells, provider cells, and a layer card's line order.
local C = require("../lib/contracts")
local Facts = require("../lib/facts")
local Sources = require("../lib/layer_sources")

local T = require("./helpers/check")
local check = T.check

local function layers(): C.Layers
	return {
		git = {
			["/w/a"] = { b = "topic", def = false, d = 3, a = 2, t = 100 },
			["/w/b"] = { b = "main", def = true, d = 0, a = 0, t = 100 },
			["/w/c"] = { b = "main", def = true, d = 1, a = 0, t = 0 },
		},
		forge = { ["/w/a"] = { pr = 1, is = 0 }, ["/w/b"] = { pr = 0, is = 0 }, ["/w/c"] = { pr = 0, is = 4 } },
		repos = {},
		providers = {
			{ id = "zeta", label = "Zeta", icon = "flag", title = "Z", every = 180, forge = false, dirs = { ["/w/a"] = { bits = { { text = "1 open" } } } } },
			{ id = "alpha", label = "Alpha", icon = "bug", title = "A", every = 180, forge = false, dirs = {
				["/w/a"] = { bits = { { text = "P1 2", tone = "warn" } }, title = "two P1", quiet = true },
				["/w/c"] = { bits = { { text = "P0 1", tone = "bad" }, { text = "9 open", tone = "strong" } } },
			} },
		},
		have = { forge = true },
	}
end

local NOW = 1000000000
local CARDED = { ["/w/a"] = true, ["/w/b"] = true, ["/w/c"] = true }

-- Agents is on unless `on` says otherwise; the helper turns it off unless
-- the check names it, so the other checks see only the layers they turn
-- on.
local function input(on: C.LayersOn, working: { [string]: number }?, l: C.Layers?): Facts.Inputs
	local with: { [string]: boolean } = table.clone(on)
	if with.agents == nil then with.agents = false end
	return {
		layers = l or layers(),
		on = with,
		working = function(cwd: string): number return (working or {})[cwd] or 0 end,
		age = function(t: number): string return tostring(t) .. "s" end,
		short_age = function(t: number): string return tostring(NOW - t) .. "s ago" end,
		carded = function(cwd: string): boolean return CARDED[cwd] == true end,
		now = NOW,
		recent_s = 86400,
	}
end

-- One built-in's cells, from `lanes` or `past` (Simul's own state).
local function cells_of(id: string, set: (Facts.Inputs) -> ()): { [string]: Facts.Cell }
	local with = input({ [id] = true })
	set(with)
	local col = Facts.columns(with)[1]
	assert(col ~= nil and col.id == id)
	return col.cells
end

local function ids(cols: { Facts.Column }): string
	local out = {}
	for _, c in cols do table.insert(out, c.id) end
	return table.concat(out, ",")
end

do
	check("nothing on but agents, which is on until turned off", ids(Facts.columns({ layers = layers(), working = function() return 0 end, age = tostring, short_age = tostring, carded = function() return false end, now = NOW, recent_s = 1 } :: any)) == "agents")
	check("agents off: no columns", #Facts.columns(input({ agents = false })) == 0)
	local none = input({ git = true, agents = false })
	none.layers = nil
	check("no layers yet: no git column", #Facts.columns(none) == 0)
	local all = Facts.columns(input({ git = true, forge = true, alpha = true, zeta = true, repos = true, agents = false }))
	check("order: git, providers as listed, forge; no legacy repos chip", ids(all) == "git,zeta,alpha,forge", ids(all))
	local l = layers()
	l.have.forge = false
	check("forge needs a source", ids(Facts.columns(input({ forge = true, agents = false }, nil, l))) == "")
	local picked = input({ git = true, alpha = true, forge = true, agents = false })
	picked.ui = { layer_views = { git = { head = { "changed", "push" }, row = { "-none" } } }, layer_order = { "repos", "forge", "git" } }
	local cols = Facts.columns(picked)
	check("your order of the layers orders the columns; the rest keep theirs", ids(cols) == "forge,git,alpha", ids(cols))
	local head = (cols[2].cells["/w/a"] :: Facts.Cell).head :: { Facts.Bit }
	check("facts you put in the header are the cell's header bits, with their look", #head == 2 and head[1].text == "●3" and head[1].kind == "dirty" and head[2].text == "↑2")
	check("a layer with an empty row keeps its own facts on its line", #(cols[2].cells["/w/a"] :: Facts.Cell).bits == 3)
	picked.ui = { layer_views = { git = { row = { "branch" } } } }
	check("a folder with none of the row's facts has none, not all of its own", #(Facts.columns(picked)[1].cells["/w/c"] :: Facts.Cell).bits == 0)
	check("a clean repo has no git cell until you pick its last commit, then it shows that alone, quiet", Facts.columns(picked)[1].cells["/w/b"] == nil and (function()
		picked.ui = { layer_views = { git = { row = { "last" } } } }
		local b = Facts.columns(picked)[1].cells["/w/b"] :: Facts.Cell
		return b ~= nil and #b.bits == 1 and b.quiet
	end)())
	picked.ui = { layer_views = { alpha = { row = { "-own" } } } }
	check("a provider's own facts as one fact", ((Facts.columns(picked)[2].cells["/w/c"] :: Facts.Cell).bits[2]).text == "9 open")
end

do
	-- Agents: built from Simul's own state, its live agents and its past
	-- sessions.
	local cols = Facts.columns(input({ agents = true, git = true }))
	check("agents leads the order", cols[1].id == "agents" and cols[2].id == "git")
	local agent_input = input({ agents = true })
	agent_input.lanes = {
		["/w/a"] = { needs = 2, working = 1, idle = 3 },
		["/w/b"] = { needs = 0, working = 0, idle = 2 },
		["/w/c"] = { needs = 0, working = 0, idle = 0 },
		["/w/d"] = { needs = 0, working = 2, idle = 1 },
	}
	local source = Sources.BUILTIN[1]
	assert(source.id == "agents")
	local answer = assert(source.answer(agent_input))
	check("agents: the source weighs needs above working, then idle", answer.dirs["/w/a"].weight == 2 and answer.dirs["/w/d"].weight == 1 and answer.dirs["/w/b"].weight == 0)
	local lanes = Facts.columns(agent_input)[1].cells
	local a = lanes["/w/a"]
	local texts: { string } = {}
	for _, b in a.bits do table.insert(texts, b.text) end
	check("agents: the bits count every lane", table.concat(texts, "|") == "2 need you|1 working|3 idle")
	check("agents: the cell keeps the source weight", a.weight == 2)
	check("agents: only idle agents are quiet", lanes["/w/b"].quiet and not a.quiet)
	check("agents: no agent, no cell", lanes["/w/c"] == nil)
	check("agents: a folder with an agent that needs you opens that agent's card; the others do nothing",
		a.act == "agent-needs=/w/a" and lanes["/w/b"].act == nil and lanes["/w/d"].act == nil)
	local day = 86400
	local now = 100 * day
	-- Last session checked in the header: its age, title and older count.
	local function past(sessions: { C.PastSession }, lanes: { [string]: C.LayerLanes }?): Facts.Cell?
		return cells_of("agents", function(i: Facts.Inputs)
			i.now, i.recent_s = now, 30 * day
			i.short_age = function(): string return "1h" end
			i.past = { ["/w/a"] = sessions }
			i.lanes = lanes
			;(i :: any).ui = { layer_views = { agents = { head = { "needs", "working", "idle", "last" } } } }
		end)["/w/a"]
	end
	local h = past({ { file = "a", title = "Last", at = now - 3600 }, { file = "b", title = "Old", at = now - 3 * day }, { file = "c", title = "Older", at = now - 20 * day } }) :: Facts.Cell
	check("past: the last session, then how many older", h.bits[1].text == "1h" and h.bits[2].text == "Last" and h.bits[3].text == "2 older" and not h.quiet and h.weight == 0)
	check("past: sessions per day over the last week, oldest first", table.concat(h.vals.week, ",") == "0,0,0,1,0,0,1" and h.vals.n == 3, table.concat(h.vals.week, ","))
	check("past: quiet when the last session is older than recent_s", (past({ { file = "a", title = "x", at = now - 40 * day } }) :: Facts.Cell).quiet)
	local both = past({ { file = "a", title = "Last", at = now - 3600 } }, { ["/w/a"] = { needs = 0, working = 0, idle = 1 } }) :: Facts.Cell
	local texts2: { string } = {}
	for _, b in both.bits do table.insert(texts2, b.text) end
	check("agents and past: the lanes, then the last session", table.concat(texts2, "|") == "1 idle|1h|Last", table.concat(texts2, "|"))
	check("agents and past: a recent closed session keeps idle agents loud", not both.quiet)
	local old = past({ { file = "a", title = "x", at = now - 40 * day } }, { ["/w/a"] = { needs = 0, working = 0, idle = 1 } }) :: Facts.Cell
	check("agents and past: idle agents and an old session are quiet", old.quiet)
	check("past: only folders with a project card", cells_of("agents", function(i: Facts.Inputs)
		i.past = { ["/elsewhere"] = { { file = "a", title = "x", at = NOW } } }
	end)["/elsewhere"] == nil)
	local off = cells_of("agents", function(i: Facts.Inputs)
		i.now, i.recent_s, i.short_age = now, 30 * day, function(): string return "1h" end
		i.past = { ["/w/a"] = { { file = "a", title = "Last", at = now - 3600 } } }
		i.lanes = { ["/w/a"] = { needs = 0, working = 0, idle = 1 } }
	end)["/w/a"]
	local texts3: { string } = {}
	for _, b in off.bits do table.insert(texts3, b.text) end
	check("agents: Last session unchecked, no session title on the card", table.concat(texts3, "|") == "1 idle", table.concat(texts3, "|"))
end

do
	local l = layers()
	l.repos = { { n = "new", c = "/r/new", t = NOW, s = 1, l = "2026-11-21" } }
	check("repo discovery and an old repos chip setting create no column", #Facts.columns(input({ repos = true }, nil, l)) == 0)
end

do
	local git = Facts.columns(input({ git = true }, { ["/w/c"] = 1 }))[1]
	check("git: clean default branch has no cell", git.cells["/w/b"] == nil)
	local a = git.cells["/w/a"]
	check("git: branch, changes, push", a ~= nil and #a.bits == 3 and a.bits[1].kind == "branch" and a.bits[2].text == "●3" and a.bits[3].text == "↑2")
	check("git: unattended changes warn, weigh most and are not quiet", a ~= nil and a.bits[2].tone == "warn" and a.weight == 2 and not a.quiet)
	local c = git.cells["/w/c"]
	check("git: changes with an agent working do not warn and are quiet", c ~= nil and c.bits[1].tone == nil and c.weight == 1 and c.quiet)
	local g = layers()
	g.git["/w/a"].d = 0
	local branch = Facts.columns(input({ git = true }, nil, g))[1].cells["/w/a"] :: Facts.Cell
	check("git: commits to push are not quiet", not branch.quiet)
	g.git["/w/a"].a = 0
	local alone = Facts.columns(input({ git = true }, nil, g))[1].cells["/w/a"] :: Facts.Cell
	check("git: a branch alone is quiet", alone.quiet and #alone.bits == 1)
	check("git: no count to push at zero", alone.title == "topic · 0 changed · last commit 100s" and branch.title == "topic · 0 changed · 2 to push · last commit 100s")
	check("git: tap opens the git block", a ~= nil and a.act == "git=/w/a")
	check("git: title names the last commit only with one", a ~= nil and string.find(a.title, "last commit 100s", 1, true) ~= nil and c ~= nil and string.find(c.title, "last commit", 1, true) == nil)
end

do
	local forge = Facts.columns(input({ forge = true }))[1]
	check("forge: zero counts have no cell", forge.cells["/w/b"] == nil)
	check("forge: only nonzero bits", #(forge.cells["/w/a"] :: Facts.Cell).bits == 1 and (forge.cells["/w/c"] :: Facts.Cell).bits[1].text == "4 issues")
	check("forge: PRs weigh more than issues alone", (forge.cells["/w/a"] :: Facts.Cell).weight == 1 and (forge.cells["/w/c"] :: Facts.Cell).weight == 0)
	check("forge: issues alone are quiet, a PR is not", (forge.cells["/w/c"] :: Facts.Cell).quiet and not (forge.cells["/w/a"] :: Facts.Cell).quiet)
end

do
	local alpha = Facts.columns(input({ alpha = true }))[1]
	local c = alpha.cells["/w/c"] :: Facts.Cell
	check("provider: tones kept, weight from the worst", c.bits[1].tone == "bad" and c.weight == 3)
	check("provider: own title kept", (alpha.cells["/w/a"] :: Facts.Cell).title == "two P1")
	check("provider: default title is label and facts", c.title == "Alpha: P0 1 · 9 open")
	check("provider: the provider decides quiet, whatever its tones", (alpha.cells["/w/a"] :: Facts.Cell).quiet and not c.quiet)
	local lines = Facts.lines(alpha, { "/w/b", "/w/a", "/w/c" })
	check("lines: folders with a cell, heaviest first", #lines == 2 and lines[1].cwd == "/w/c" and lines[2].cwd == "/w/a")
	local zeta = Facts.columns(input({ zeta = true }))[1]
	zeta.cells["/w/b"] = { bits = { { text = "x" } }, title = "x", weight = 0, quiet = false }
	local tie = Facts.lines(zeta, { "/w/b", "/w/a" })
	check("lines: equal weight keeps the card order", tie[1].cwd == "/w/b" and tie[2].cwd == "/w/a")
	check("lines: folders outside the order are left out", #Facts.lines(alpha, { "/w/a" }) == 1)
end

do
	-- A value as a fact, by its col's kind.
	local function t(c: any, v: any, bare: boolean?): string return Facts.value_text(c, v, 10000, bare) end
	local sessions = { id = "s", label = "S", unit = "sessions", unit_one = "session" }
	check("values: a count takes its unit, one its unit_one", t(sessions, 14) == "14 sessions" and t(sessions, 1) == "1 session" and t({ id = "s", label = "S", unit = "runs" }, 1) == "1 runs")
	check("values: a table cell drops the unit", t(sessions, 14, true) == "14")
	check("values: money in dollars, cents below $100", t({ id = "c", label = "C", kind = "money" }, 413.4) == "$413" and t({ id = "c", label = "C", kind = "money" }, 18.571) == "$18.57")
	check("values: percent, delta, meter, tokens", t({ id = "p", label = "P", kind = "percent" }, 8.2) == "8%" and t({ id = "d", label = "D", kind = "delta" }, 43) == "+43%"
		and t({ id = "m", label = "M", kind = "meter" }, 0.84) == "84%" and t({ id = "k", label = "K", kind = "tokens" }, 1.2e9) == "1.2B")
	local tokens = { id = "k", label = "K", kind = "tokens" }
	check("values: tokens that would round to 1000 of one unit read in the next (simul-8f1994b37d48185a)",
		t(tokens, 999500) == "1M" and t(tokens, 999.6e6) == "1B" and t(tokens, 999499) == "999k" and t(tokens, 999.96) == "1k" and t(tokens, 950) == "950", t(tokens, 999500))
	check("values: an age counts back from now", t({ id = "a", label = "A", kind = "age" }, 10000 - 240) == "4m ago")
	check("values: an age writes as the roster's: now, then weeks past a week",
		t({ id = "a", label = "A", kind = "age" }, 10000 - 30) == "now" and t({ id = "a", label = "A", kind = "age" }, 10000 - 10 * 86400) == "1w ago")
end

-- Two lists of one folder can hold one key: a line's action is its own list's.
do
	local Fake = require("./helpers/fake_ui")
	require("../lib/ui").use(Fake.ui)
	local Layers = require("../lib/layers")
	local LayerAct = require("../lib/layer_act")
	local Shapes = require("../lib/v_layer_shapes")
	LayerAct.sha256 = function(data: string): string return data end
	local function link(url: string): any
		return { key = "T1", text = "One", tap = { kind = "link", url = url }, actions = { { kind = "link", url = url, key = "go" }, { kind = "link", url = url } } }
	end
	local columns: { any } = {}
	-- The provider's answer with these lists; the row picks `mine`, the start
	-- panel `blocked`.
	local function answer(lines: { [string]: any }): any
		local cols = {}
		for _, id in { "mine", "blocked", "review" } do table.insert(cols, { id = id, label = id, lines = true }) end
		Layers.reset()
		assert(Layers.provider_take("t", { simul_layer = 3, label = "T", cols = cols, dirs = { ["/w/a"] = { bits = { { text = "1" } }, lines = lines } } }, true) == nil)
		local l = layers()
		l.providers = { Layers.provider("t") :: any }
		local with = input({ t = true }, nil, l)
		with.ui = { layer_views = { t = { row = { "mine" }, start = { "blocked" } } } } :: any
		columns = Facts.columns(with)
		return columns[1]
	end
	local function clicks(col: any, items: any): { string }
		local out: { string } = {}
		local function walk(node: any)
			local click = node.p and node.p.actions and node.p.actions.click
			if click then table.insert(out, (string.sub(click, #"layer-act=" + 1))) end
			for _, kid in node.c or {} do walk(kid) end
		end
		for _, node in Shapes.items(col, "/w/a", { items = items } :: any, {}) do walk(node) end
		return out
	end
	local function opens(address: string): string
		local url = "nothing"
		LayerAct.run("layer-act", address, { columns = function() return columns end, open_new = function() end,
			open_file = function() end, open_url = function(u: string) url = u end })
		return url
	end
	local function all(addresses: { string }, url: string): boolean
		for _, address in addresses do
			if opens(address) ~= url then return false end
		end
		return #addresses > 0
	end
	local mine, blocked = "https://mine.example/", "https://blocked.example/"
	local col = answer({ mine = { link(mine) }, blocked = { link(blocked) } })
	local cell = col.cells["/w/a"]
	local row, start = clicks(col, cell.items), clicks(col, cell.start_items)
	check("lists: a row's tap and buttons run the line of the list the row shows", all(row, mine))
	check("lists: the start panel's run the line of its own list", all(start, blocked))
	answer({ blocked = { link(mine) } })
	check("lists: a line that moved to one other list still runs there", all(row, mine))
	answer({ blocked = { link(blocked) }, review = { link("https://review.example/") } })
	check("lists: a line that left its list for two others does nothing", all(row, "nothing"))
	answer({ mine = { link(mine) }, blocked = { link(blocked) } })
	check("lists: an address that names no list does nothing when two hold the key",
		opens("t|/w/a|T1|tT1") == "nothing" and opens("t|/w/a|T1|kgo") == "nothing")
end

T.done()
