--!strict
-- Run with: luau tests/health_layers.test.luau
-- lib/health_layers.luau, lib/layer_act.luau and the parts they rest on: a
-- start's three parts by where its files live (Probe.split), the budget
-- check, the Health and Context facts from a probe, the probes the roster
-- asks for, and the one act every layer action goes through.
local Checks = require("../lib/checks")
local Facts = require("../lib/facts")
local HealthLayers = require("../lib/health_layers")
local LayerAct = require("../lib/layer_act")
local Page = require("../lib/v_page")
local Probe = require("../lib/probe")

local T = require("./helpers/check")
local check = T.check

-- A kv in memory: Page.ask writes the host's `probe_requests` there.
local store: { [string]: any } = {}
Page.api = {
	kv = {
		get = function(key: string): any return store[key] end,
		set = function(key: string, value: any) store[key] = value end,
	},
	log = { warn = function(...: any) end },
}

local NOW = 1000000
local CWD = "/work/dev/ledger"
local MINE = CWD .. "/.omp/AGENTS.md"
local SPHERE = "/work/dev/AGENTS.md"
local SPHERE_OMP = "/work/.omp/AGENTS.md"
local USER = "/Users/me/.omp/agent/AGENTS.md"
local SIBLING = "/work/dev/ledger-old/AGENTS.md"

local function probe(change: ((any) -> ())?): any
	local value: any = {
		at = NOW - 3600,
		ok = true,
		total = 26000,
		files = {
			loaded = { USER, SPHERE, SPHERE_OMP, MINE },
			shadowed = {},
			tokens = { [USER] = 1100, [SPHERE] = 1500, [SPHERE_OMP] = 400, [MINE] = 2000 },
		},
		orphans = {},
	}
	if change ~= nil then change(value) end
	return value
end

do
	local split = Probe.split(probe(), CWD) :: Probe.Split
	check("split: the project's own files, the folders above (and their .omp), the rest shared",
		split.own == 2000 and split.above == 1900 and split.shared == 26000 - 2000 - 1900,
		string.format("%d %d %d", split.own, split.above, split.shared))
	local sib = Probe.split(probe(function(v: any)
		v.files.loaded = { SIBLING }
		v.files.tokens = { [SIBLING] = 900 }
	end), CWD) :: Probe.Split
	check("split: a sibling folder whose name starts like the project's is not above it", sib.above == 0 and sib.own == 0 and sib.shared == 26000)
	local private = Probe.split(probe(function(v: any)
		v.files.loaded = { "/tmp/x/.omp/AGENTS.md" }
		v.files.tokens = { ["/tmp/x/.omp/AGENTS.md"] = 700 }
	end), "/private/tmp/x") :: Probe.Split
	check("split: macOS's /private folder is the same folder", private.own == 700)
	check("split: no total, no split", Probe.split(probe(function(v: any) v.total = nil end), CWD) == nil)
	-- 26000 in all: own files 2000, files above 1900, so 22100 is neither;
	-- an empty folder starts with 20000, which leaves 2100 of skills and MCP
	-- servers that came with this folder's config or a sphere's bundle.
	local mine = Probe.split(probe(function(v: any)
		v.baseline, v.config_here = 20000, true
	end), CWD) :: Probe.Split
	check("split: with a baseline, what lies beyond it is the project's when the folder has config of its own",
		mine.shared == 20000 and mine.own == 4100 and mine.above == 1900,
		string.format("%d %d %d", mine.own, mine.above, mine.shared))
	local bundle = Probe.split(probe(function(v: any)
		v.baseline = 20000
	end), CWD) :: Probe.Split
	check("split: with a baseline and no config of its own, the folders above add it (a sphere's bundle)",
		bundle.shared == 20000 and bundle.own == 2000 and bundle.above == 4000,
		string.format("%d %d %d", bundle.own, bundle.above, bundle.shared))
	local big = Probe.split(probe(function(v: any)
		v.baseline, v.config_here = 30000, true
	end), CWD) :: Probe.Split
	check("split: a baseline over what the files leave takes only that; the files keep their parts",
		big.shared == 22100 and big.own == 2000 and big.above == 1900,
		string.format("%d %d %d", big.own, big.above, big.shared))
end

do
	local function budget_check(list: { Checks.Check }): Checks.Check?
		for _, c in list do
			if c.id == "budget" then return c end
		end
		return nil
	end
	check("budget: none while the budget is off", budget_check(Checks.of(probe(), CWD, nil)) == nil)
	local over = budget_check(Checks.of(probe(), CWD, 24000)) :: Checks.Check
	check("budget: a start over it fails, with the parts and a fix that asks first",
		over ~= nil and not over.ok and over.text == "The start is 26k, 2k over the 24k budget"
			and over.sub == "This project adds 2k · folders above 1.9k · every project 22.1k"
			and over.fixes[1].kind == "agent" and string.find(over.fixes[1].brief or "", "Wait for my approval before you write anything.", 1, true) ~= nil,
		if over ~= nil then over.text .. " / " .. tostring(over.sub) else nil)
	local under = budget_check(Checks.of(probe(), CWD, 32000)) :: Checks.Check
	check("budget: a start under it passes", under ~= nil and under.ok)
	check("budget: a failed probe has no budget check", budget_check(Checks.of(probe(function(v: any) v.ok = false; v.error = "x" end), CWD, 24000)) == nil)
end

do
	local none = HealthLayers.health_fact(nil, CWD, NOW, nil)
	check("health: no probe reads Not probed, with Probe", none.bits[1].text == "Not probed" and none.actions[1].kind == "refresh" and none.actions[1].cwd == CWD)
	local busy = HealthLayers.health_fact(probe(function(v: any) v.busy = true end), CWD, NOW, nil)
	check("health: a running probe has a wait mark and no button", busy.bits[1].kind == "probe-wait" and busy.bits[1].text == "" and busy.actions == nil)
	local failed = HealthLayers.health_fact(probe(function(v: any) v.ok = false; v.error = "omp took too long" end), CWD, NOW, nil)
	check("health: a failed probe says why, with a refresh action", failed.bits[1].tone == "bad" and string.find(failed.title, "omp took too long", 1, true) ~= nil and failed.actions[1].kind == "refresh")
	local good = HealthLayers.health_fact(probe(), CWD, NOW, nil)
	check("health: all passing is quiet, with no failing lines and a line per passing check", good.quiet == true and good.items == nil and good.lines.failing == nil
		and #good.lines.passing == 3 and good.parts.failing.text == "3 checks pass" and good.parts.passing.text == "3 pass" and good.bits[1].text == "3 checks pass", good.bits[1].text)
	local old = HealthLayers.health_fact(probe(function(v: any) v.at = NOW - 3 * 86400 end), CWD, NOW, nil)
	check("health: a stale probe that passes says its age, not quiet, with Probe", old.quiet == nil and old.bits[1].text == "Probed 3d ago" and old.actions[1].kind == "refresh", old.bits[1].text)

	local bad = HealthLayers.health_fact(probe(function(v: any)
		v.files.shadowed = { { path = CWD .. "/CLAUDE.md", by = MINE } }
		v.orphans = { { path = "/wt/a", reason = "leftover" } }
	end), CWD, NOW, 24000)
	check("health: failing checks count in red; each is a line of Failing checks", bad.bits[1].text == "3 failing" and bad.bits[1].tone == "bad" and #bad.lines.failing == 3 and bad.parts.failing == bad.bits[1], bad.bits[1].text)
	local by: { [string]: any } = {}
	for _, item in bad.lines.failing do by[item.key] = item end
	local fix = by.budget.actions[1]
	check("health: an agent fix is a draft in the folder, never a send", fix.kind == "draft" and fix.cwd == CWD and fix.label == "Fix" and string.find(fix.prompt, "budget of 24k", 1, true) ~= nil)
	local remove = by.worktrees.actions[1]
	check("health: one leftover worktree's Remove is a draft that asks an agent", remove.kind == "draft" and remove.label == "Remove" and string.find(remove.prompt, "/wt/a", 1, true) ~= nil)
	local shadow: any = nil
	for key, item in by do
		if string.find(key, "shadowed", 1, true) ~= nil or string.find(item.text, "CLAUDE.md", 1, true) ~= nil then shadow = item end
	end
	local opens = false
	for _, a in if shadow ~= nil then shadow.actions else {} do
		if a.kind == "open" and a.path ~= nil then opens = true end
	end
	check("health: a file fix opens the file", opens)

	local many = HealthLayers.health_fact(probe(function(v: any)
		v.orphans = { { path = "/wt/a", reason = "x" }, { path = "/wt/b", reason = "x" } }
		v.files.shadowed = { { path = CWD .. "/CLAUDE.md", by = MINE }, { path = CWD .. "/.cursorrules" } }
	end), CWD, NOW, 24000)
	check("health: past three failing checks, a last line points to the page", #many.lines.failing == 4 and many.lines.failing[4].key == "more" and many.lines.failing[4].text == "1 more on the page")
	for _, item in many.lines.failing do
		if item.key == "worktrees" then
			check("health: several worktrees get icon-only Remove buttons", item.actions[1].label == "" and item.actions[2].label == "")
		end
	end
end

do
	local fact = HealthLayers.context_fact(probe(), CWD, 24000)
	check("context: the start and its parts as values in tokens", fact.vals.start == 26000 and fact.vals.own == 2000 and fact.vals.above == 1900 and fact.vals.shared == 22100)
	check("context: a start over the budget is strong and weighs more", fact.bits[1].tone == "strong" and fact.weight == 2 and fact.bits[1].text == "26k")
	check("context: no budget, no tone", HealthLayers.context_fact(probe(), CWD, nil).bits[1].tone == nil)
	local answer = HealthLayers.CONTEXT.answer({ folders = { CWD }, probes = { [CWD] = probe() }, budget = nil, now = NOW })
	check("context: no budget, no mark; the start is a stack of its three parts", answer.view.mark == nil and answer.cols[1].kind == "tokens" and table.concat(answer.cols[1].stack, ",") == "shared,above,own")
	local health = HealthLayers.HEALTH.answer({ folders = { CWD }, probes = { [CWD] = probe() }, budget = 24000, now = NOW })
	check("health and context: a tap opens the project page at the checks or the start",
		health.dirs[CWD].act == "page-at=checks:" .. CWD and answer.dirs[CWD].act == "page-at=start:" .. CWD)
	local other = "/work/dev/kiln"
	local grouped = HealthLayers.CONTEXT.answer({
		folders = { CWD, other, "/work/ops/mail" },
		probes = { [CWD] = probe(), [other] = probe(function(v: any) v.files.loaded = { USER } end), ["/work/ops/mail"] = probe(function(v: any) v.files.loaded = { USER } end) },
		budget = 24000,
		now = NOW,
		sphere = function(cwd: string): string? return if string.find(cwd, "/work/dev/", 1, true) then "dev" else "ops" end,
	})
	check("context: the budget is the mark", grouped.view.mark.value == 24000 and grouped.view.mark.label == "Budget 24k")
	check("context: a sphere's note gives the range the folders above add, or nothing",
		grouped.notes.dev == "folders above add 0 to 1.9k" and grouped.notes.ops == "folders above add nothing", tostring(grouped.notes.dev))
	check("context: no spheres, no notes", HealthLayers.CONTEXT.answer({ folders = { CWD }, probes = {}, now = NOW }).notes == nil)
end

do
	local ui = {} :: any
	store = {}
	local folders: { string } = {}
	for i = 1, 8 do table.insert(folders, "/work/p" .. i) end
	table.insert(folders, "/private/tmp/q")
	HealthLayers.HEALTH.answer({ ui = ui, folders = folders, probes = {}, now = NOW })
	local probes: { [string]: any } = {
		["/work/p1"] = { at = NOW - 60, ok = true },
		["/work/p2"] = { at = NOW - 2 * 86400, ok = true },
		["/work/p3"] = { at = NOW - 2 * 86400, busy = true },
		["/work/p8"] = { at = NOW - 60, ok = true },
		["/tmp/q"] = { at = NOW - 60, ok = true },
	}
	HealthLayers.ask(ui, probes, NOW, true)
	local first: { [string]: any } = store.probe_requests or {}
	local n = 0
	for _ in first do n += 1 end
	check("ask: a fresh or running probe is not asked for", first["/work/p1"] == nil and first["/work/p3"] == nil)
	check("ask: macOS's /private/tmp folder finds its /tmp probe", first["/tmp/q"] == nil and first["/private/tmp/q"] == nil)
	check("ask: at most ASK_MAX at a time", n == HealthLayers.ASK_MAX, tostring(n))
	store = {}
	HealthLayers.ask(ui, probes, NOW + 1, true)
	check("ask: nothing more while the batch is on its way (the host clears the map it reads)", store.probe_requests == nil)
	for cwd in first do probes[cwd] = { at = NOW + 2, ok = true } end
	HealthLayers.ask(ui, probes, NOW + 3, true)
	local second: { [string]: any } = store.probe_requests or {}
	local overlap, rest = 0, 0
	for cwd in second do
		if first[cwd] ~= nil then overlap += 1 else rest += 1 end
	end
	check("ask: once it landed, the next batch asks for the rest", overlap == 0 and rest == 5 - HealthLayers.ASK_MAX, string.format("%d %d", overlap, rest))
	check("ask: a stale or missing probe is asked for", (first["/work/p2"] or second["/work/p2"]) ~= nil
		and (first["/work/p4"] or second["/work/p4"]) ~= nil)
	store = {}
	local running = next(second) :: string
	HealthLayers.HEALTH.refresh({ "/work/p1", "/private/tmp/q", running }, ui)
	check("ask: a refresh, or a batch on its way, keeps the asking going after the layers turn off", HealthLayers.pending(ui))
	probes["/work/p8"] = nil -- It would need a probe if the layer were still on.
	HealthLayers.ask(ui, probes, NOW + 4, false)
	check("ask: a refresh does not ask again while the folder is on its way", store.probe_requests == nil)
	HealthLayers.ask(ui, probes, NOW + HealthLayers.BATCH_S + 10, false)
	local forced: { [string]: any } = store.probe_requests or {}
	check("ask: a refresh goes out after a batch that never landed, fresh or not, by the probes' key",
		forced["/work/p1"] ~= nil and forced["/tmp/q"] ~= nil and forced[running] == nil and forced["/work/p8"] == nil)
	for cwd in forced do probes[cwd] = { at = NOW + HealthLayers.BATCH_S + 11, ok = true } end
	HealthLayers.ask(ui, probes, NOW + HealthLayers.BATCH_S + 11, false)
end

do
	local now = NOW + 3 * HealthLayers.BATCH_S
	store = {}
	local a, b, c = {} :: any, {} :: any, {} :: any
	local function folders(prefix: string): { string }
		local out = {}
		for i = 1, 8 do table.insert(out, "/probe/" .. prefix .. tostring(i)) end
		return out
	end
	local a_folders, b_folders, c_folders = folders("a"), folders("b"), folders("c")
	HealthLayers.HEALTH.answer({ ui = a, folders = a_folders, now = now })
	HealthLayers.ask(a, {}, now, true)
	local first: { [string]: any } = store.probe_requests or {}
	store = {} -- The host took A's batch and filled the rest of its queue with page probes.
	HealthLayers.CONTEXT.answer({ ui = b, folders = b_folders, now = now })
	HealthLayers.ask(b, {}, now, true)
	local second: { [string]: any } = store.probe_requests or {}
	local a_count = 0
	for cwd in first do if string.match(cwd, "^/probe/a") then a_count += 1 end end
	check("probe transport: a second roster does not add to the host queue while the first batch waits",
		a_count == 4 and next(second) == nil and HealthLayers.pending(b))
	HealthLayers.HEALTH.answer({ ui = c, folders = c_folders, now = now })
	HealthLayers.ask(c, {}, now, true)
	check("probe transport: a third roster waits behind the second", store.probe_requests == nil and HealthLayers.pending(c))
	local probes: { [string]: any } = {}
	local one = next(first) :: string
	probes[one] = { at = now + 1, ok = true }
	HealthLayers.ask(b, probes, now + 1, true)
	check("probe transport: one reply does not open the next batch", store.probe_requests == nil)
	for cwd in first do probes[cwd] = { at = now + 2, ok = true } end
	HealthLayers.HEALTH.refresh({ "/probe/manual" }, a)
	HealthLayers.ask(a, probes, now + 2, true)
	HealthLayers.ask(c, probes, now + 2, true)
	HealthLayers.ask(b, probes, now + 2, true)
	local next_batch: { [string]: any } = store.probe_requests or {}
	local oldest, refill = 0, 0
	for cwd in next_batch do
		if string.match(cwd, "^/probe/b") then oldest += 1 else refill += 1 end
	end
	check("probe transport: the oldest waiter fills the batch after the explicit refresh",
		oldest == 3 and refill == 1 and next_batch["/probe/manual"] ~= nil)
	for cwd in next_batch do probes[cwd] = { at = now + 3, ok = true } end
	HealthLayers.ask(b, probes, now + 3, false)
end

do
	for i, arrival in { "queued", "running" } do
		local now = NOW + (3 + i) * HealthLayers.BATCH_S + 10
		local a, b = {} :: any, {} :: any
		local cwd = "/probe/shared-" .. arrival
		store = {}
		HealthLayers.HEALTH.refresh({ cwd }, a)
		if arrival == "queued" then HealthLayers.CONTEXT.refresh({ cwd }, b) end
		HealthLayers.ask(a, {}, now, false)
		local first = store.probe_requests
		check("probe refresh: the shared folder goes out once (" .. arrival .. ")", type(first) == "table" and first[cwd] ~= nil)
		store = {}
		if arrival == "running" then HealthLayers.CONTEXT.refresh({ cwd }, b) end
		local reply = { [cwd] = { at = now + 1, ok = true } }
		HealthLayers.ask(a, reply, now + 1, false) -- A sees the reply before B polls.
		HealthLayers.ask(b, reply, now + 1, false)
		check("probe refresh: both rosters use the first probe (" .. arrival .. ")",
			store.probe_requests == nil and not HealthLayers.pending(a) and not HealthLayers.pending(b))
	end
end

do
	local now = NOW + 6 * HealthLayers.BATCH_S
	store = {}
	local mine, other = {} :: any, {} :: any
	local cols = Facts.columns({ on = { health = true, agents = false }, ui = mine, now = now, folders = { CWD } } :: any)
	LayerAct.run("layer-act", "health|||1", {
		columns = function() return cols end,
		open_new = function() error("unexpected new agent") end,
		open_file = function() error("unexpected file") end,
		open_url = function() error("unexpected URL") end,
	})
	HealthLayers.ask(other, {}, now, false)
	local first = store.probe_requests
	check("probe refresh: another roster can send the queued action while its layer is off",
		type(first) == "table" and first[CWD] ~= nil and HealthLayers.pending(mine))
	store = {}
	HealthLayers.ask(mine, {}, now, false)
	check("probe refresh: the requesting roster does not send the same outstanding probe", store.probe_requests == nil)
	HealthLayers.ask(mine, {}, now + HealthLayers.BATCH_S + 1, false)
	check("probe refresh: a request lost before landing does not retry on its own",
		store.probe_requests == nil and not HealthLayers.pending(mine))
	HealthLayers.HEALTH.refresh({ CWD }, mine)
	HealthLayers.ask(mine, {}, now + HealthLayers.BATCH_S + 1, false)
	local retry = store.probe_requests
	check("probe refresh: a new action can request the folder again after a timeout", type(retry) == "table" and retry[CWD] ~= nil)
	HealthLayers.ask(mine, { [CWD] = { at = now + HealthLayers.BATCH_S + 2, ok = true } }, now + HealthLayers.BATCH_S + 2, false)
end

do
	local now = NOW + 8 * HealthLayers.BATCH_S
	local a, b = {} :: any, {} :: any
	store = {}
	local running, pending = "/probe/running", "/probe/after-close"
	HealthLayers.HEALTH.refresh({running}, a)
	HealthLayers.ask(a, {}, now, false)
	store = {}
	HealthLayers.CONTEXT.refresh({pending}, b)
	HealthLayers.close(b)
	HealthLayers.ask(a, { [running] = { at = now + 1, ok = true } }, now + 1, false)
	local sent = store.probe_requests
	check("probe refresh: a refresh survives closure of the roster that queued it",
		type(sent) == "table" and sent[pending] ~= nil and sent[running] == nil)
	HealthLayers.ask(a, { [pending] = { at = now + 2, ok = true } }, now + 2, false)
end

do
	local now = NOW + 10 * HealthLayers.BATCH_S
	local a, b = {} :: any, {} :: any
	store = {}
	HealthLayers.HEALTH.answer({ui = a, now = now, folders = {
		"/turn/a1", "/turn/a2", "/turn/a3", "/turn/a4", "/turn/a5", "/turn/a6", "/turn/a7", "/turn/a8",
	}})
	HealthLayers.ask(a, {}, now, true)
	local first: { [string]: any } = store.probe_requests or {}
	store = {}
	HealthLayers.ask(a, {}, now + 1, true)
	HealthLayers.HEALTH.answer({ui = b, now = now, folders = {"/turn/b1", "/turn/b2", "/turn/b3", "/turn/b4"}})
	HealthLayers.ask(b, {}, now + 1, true)
	local reply: { [string]: any } = {}
	for cwd in first do reply[cwd] = {at = now + 2, ok = true} end
	HealthLayers.ask(a, reply, now + 2, true)
	HealthLayers.ask(b, reply, now + 2, true)
	local sent: { [string]: any } = store.probe_requests or {}
	local all_b = sent["/turn/b1"] ~= nil and sent["/turn/b2"] ~= nil and sent["/turn/b3"] ~= nil and sent["/turn/b4"] ~= nil
	for cwd in sent do if string.match(cwd, "^/turn/a") then all_b = false end end
	check("probe transport: a roster with an active batch cannot reserve the next turn", all_b)
end

do
	local now = NOW + 12 * HealthLayers.BATCH_S
	local a, b = {} :: any, {} :: any
	store = {}
	HealthLayers.HEALTH.answer({ui = a, now = now, folders = {"/priority/auto1", "/priority/auto2", "/priority/auto3"}})
	HealthLayers.HEALTH.refresh({"/priority/first"}, a)
	HealthLayers.CONTEXT.refresh({"/priority/second"}, b)
	HealthLayers.ask(a, {}, now, true)
	local sent: { [string]: any } = store.probe_requests or {}
	local count = 0
	for _ in sent do count += 1 end
	check("probe transport: one batch takes both rosters' refreshes before automatic folders",
		count == 4 and sent["/priority/first"] ~= nil and sent["/priority/second"] ~= nil)
	local replies: { [string]: any } = {}
	for cwd in sent do replies[cwd] = { at = now + 1, ok = true } end
	HealthLayers.ask(a, replies, now + 1, false)
end

do
	local now = NOW + 14 * HealthLayers.BATCH_S
	local owner = {} :: any
	local cwd = "/probe/own-automatic"
	store = {}
	HealthLayers.HEALTH.answer({ on = { health = true }, folders = { cwd }, now = now, ui = owner })
	HealthLayers.ask(owner, {}, now, true)
	local automatic = store.probe_requests
	HealthLayers.HEALTH.refresh({ cwd }, owner)
	local joined = HealthLayers.refresh_pending()
	store = {}
	HealthLayers.ask(owner, {}, now + HealthLayers.BATCH_S + 1, false)
	check("probe refresh: an explicit request joins the sender's automatic probe until it expires",
		type(automatic) == "table" and automatic[cwd] ~= nil and joined and store.probe_requests == nil
			and not HealthLayers.pending(owner) and not HealthLayers.refresh_pending())
end

do
	local now = NOW + 16 * HealthLayers.BATCH_S
	local a, b = {} :: any, {} :: any
	local lost = { "/lost/a", "/lost/b", "/lost/c", "/lost/d" }
	local next_cwd = "/probe/healthy-folder"
	store = {}
	HealthLayers.HEALTH.refresh(lost, a)
	HealthLayers.ask(a, {}, now, false)
	local sent: { [string]: any } = store.probe_requests or {}
	local full = true
	for _, cwd in lost do if sent[cwd] == nil then full = false end end
	store = {}
	HealthLayers.HEALTH.answer({ folders = { next_cwd }, now = now, ui = b })
	HealthLayers.ask(b, {}, now + 1, true)
	local waited = store.probe_requests == nil
	HealthLayers.ask(b, {}, now + HealthLayers.BATCH_S + 1, true)
	local next_batch: { [string]: any } = store.probe_requests or {}
	check("probe transport: four lost refreshes release the next turn at timeout",
		full and waited and next(next_batch) == next_cwd and next(next_batch, next_cwd) == nil and not HealthLayers.pending(a))
end

do
	local drafted: { string } = {}
	local opened: { string } = {}
	local refreshed: { string } = {}
	local cols: { any } = {
		{
			id = "health",
			actions = { { kind = "refresh", label = "Probe all" } },
			refresh = function(cwds: { string }) refreshed = cwds end,
			cells = {
				["/a"] = { actions = { { kind = "refresh", label = "Probe" } }, items = { { key = "k1", actions = { { kind = "draft", label = "Fix", prompt = "do it" }, { kind = "open", label = "", path = "/a/f.md" } } } } },
				["/b"] = {},
			},
		},
	}
	local hooks: LayerAct.Hooks = {
		columns = function(): { any } return cols end,
		open_new = function(cwd: string, prompt: string?) table.insert(drafted, cwd .. ":" .. tostring(prompt)) end,
		open_file = function(path: string) table.insert(opened, path) end,
	}
	check("act: another act is not a layer action", LayerAct.run("page-open", "x", hooks) == false)
	LayerAct.run("layer-act", "health|/a|k1|1", hooks)
	check("act: an item's draft opens the new-agent sheet in its folder with the prompt", drafted[1] == "/a:do it")
	LayerAct.run("layer-act", "health|/a|k1|2", hooks)
	check("act: an open action opens its file", opened[1] == "/a/f.md")
	LayerAct.run("layer-act", "health|/a||1", hooks)
	check("act: a folder's refresh runs the source for that folder", table.concat(refreshed, ",") == "/a")
	LayerAct.run("layer-act", "health|||1", hooks)
	check("act: the header's refresh runs it for every folder of the card", table.concat(refreshed, ",") == "/a,/b")
	check("act: an action that is gone does nothing", LayerAct.run("layer-act", "health|/a|gone|1", hooks) and #drafted == 1)

	local odd = "/tmp/team|tools%x"
	cols[1].cells[odd] = { actions = { { kind = "draft", label = "Fix", prompt = "odd" } } }
	LayerAct.run("layer-act", string.sub(LayerAct.id("health", odd, nil, 1), #"layer-act=" + 1), hooks)
	check("act: a folder with | and % in its path still finds its action", drafted[2] == odd .. ":odd", tostring(drafted[2]))
	local wt = { key = "worktrees", actions = { { kind = "draft", label = "", prompt = "rm A", key = "/wt/A" }, { kind = "draft", label = "", prompt = "rm B", key = "/wt/B" } } }
	cols[1].cells["/a"].items = { wt }
	local stale = string.sub(LayerAct.id("health", "/a", "worktrees", 1, "/wt/A"), #"layer-act=" + 1)
	table.remove(wt.actions, 1)
	LayerAct.run("layer-act", stale, hooks)
	check("act: a Remove drawn before its worktree went does nothing, not the next one's", #drafted == 2)
	check("act: a keyed action is not found by its place", LayerAct.run("layer-act", "health|/a|worktrees|1", hooks) and #drafted == 2)
end

do
	local Layers = require("../lib/layers")
	local opened: { string } = {}
	local run = { kind = "draft", prompt_from = "run", key = "fix" }
	local actions = { run }
	local provider = { simul_layer = 2, label = "CI" }
	Layers.provider_take("ci", provider, true)
	local hooks: LayerAct.Hooks = {
		columns = function() return { { id = "ci", cells = { ["/work/a"] = { items = { { key = "a|b", actions = actions } } } } } } end,
		open_new = function(cwd, prompt) table.insert(opened, cwd .. ":" .. tostring(prompt)) end,
		open_file = function() error("unexpected open") end,
	}
	local function tap(): Layers.PromptRun
		LayerAct.run("layer-act", "ci|/work/a|a%7Cb|kfix", hooks)
		return assert(Layers.pending_prompt("ci", true))
	end
	local first = tap()
	check("act: a double tap asks once and carries the decoded item, folder and action key",
		tap() == first and first.act.item == "a|b" and first.act.dir == "/work/a" and first.act.key == "fix" and #opened == 0)
	actions = {}
	check("act: a facts run that removed the keyed draft cancels the queued tap", Layers.pending_prompt("ci", true) == nil)
	actions = { run }
	check("act: adding the draft back does not revive the old tap", Layers.pending_prompt("ci", true) == nil)
	tap()
	check("act: turning the chip off drops the tap even if its old facts remain",
		Layers.pending_prompt("ci", false) == nil and Layers.pending_prompt("ci", true) == nil and #opened == 0)
	for _, raw in { {}, { simul_layer = 2, prompt = "  " }, { simul_layer = 2, prompt = "yes", cwd = "relative" } } do
		check("act: a refused answer opens nothing and frees the provider", Layers.finish_prompt("ci", tap(), raw) ~= nil and #opened == 0 and Layers.pending_prompt("ci", true) == nil)
	end
	Layers.finish_prompt("ci", tap(), { simul_layer = 2, prompt = "  one\r\ntwo\003three  " })
	check("act: a deferred draft uses the tapped folder and validates the prompt", opened[1] == "/work/a:one\ntwo three")
	local gone = tap()
	Layers.provider_drop("ci")
	Layers.provider_take("ci", provider, true)
	local active = tap()
	Layers.finish_prompt("ci", gone, { simul_layer = 2, prompt = "stale" })
	Layers.finish_prompt("ci", active, { simul_layer = 2, prompt = "fresh", cwd = "/work/b" })
	check("act: a late answer cannot deliver or consume another request; an absolute answer cwd wins", #opened == 2 and opened[2] == "/work/b:fresh")
	local card = true
	hooks.shown = function(cwd) return card and cwd == "/work/a" end
	local hidden = tap()
	card = false
	check("act: a waiting draft whose card a focus change hid is dropped", Layers.pending_prompt("ci", true) == nil and hidden ~= nil)
	card = true
	local late = tap()
	actions = {}
	Layers.finish_prompt("ci", late, { simul_layer = 2, prompt = "late" })
	check("act: an answer that lands after its action went opens nothing", #opened == 2)
	actions = { run }
	local item = { key = "a|b", tap = run, actions = actions }
	hooks.columns = function() return { { id = "ci", cells = { ["/work/a"] = { items = { item } } } } } end
	local line = string.sub(LayerAct.tap_id("ci", "/work/a", item.key, run), #"layer-act=" + 1)
	LayerAct.run("layer-act", line, hooks)
	local pending = assert(Layers.pending_prompt("ci", true))
	check("act: a line requests the same deferred draft as its button", pending.act.item == item.key and pending.act.key == run.key)
	item.tap = { kind = "draft", prompt_from = "run", key = "new" }
	Layers.finish_prompt("ci", pending, { simul_layer = 2, prompt = "stale" })
	check("act: a replaced line tap cannot deliver, even when its old key survives on a button", #opened == 2)
end

T.done()
