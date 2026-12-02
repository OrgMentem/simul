--!strict
-- Health and Context (0.198.0; user, 2026-11-20: "toggle on in the
-- project's view a column for each project for the health report that is
-- currently only accessible under project settings"; five prototype rounds
-- in the HEALTH session, the last on branch `prototype/health-196`). Two
-- built-in layer sources (lib/layer_sources.luau) read from the host's
-- probes (kv `probes_v1`, lib/probe.luau), the ones a project's page shows:
--   Health   a row on each project card: "2 failing" with the failing
--            checks under it as items, each with its fixes as buttons, or
--            "4 checks pass" (quiet). Its card in cards by layer has Probe all.
--   Context  what a new agent starts with, as one stacked bar per folder:
--            every project, the folders above, the project; the start
--            budget (Settings.start_budget) as a mark across every bar.
-- Both are off until you turn them on. While one is on, the roster asks the
-- host for a probe of each card folder that has none or a day-old one
-- (HealthLayers.ask). A fix never runs by itself: an agent fix, and the
-- removal of a leftover worktree, open the new-agent sheet with a prompt you
-- send yourself (lib/layer_act.luau `draft`).
--
-- This module cannot require lib/layer_sources.luau (that module requires
-- this one), so its sources and facts are plain tables of the shapes there.
local Checks = require("./checks")
local Model = require("./model")
local Page = require("./v_page")
local Probe = require("./probe")
local U = require("./ui")

local HealthLayers = {}

-- A probe older than this is stale: the row says how old, and the roster
-- asks for a new one (the page asks at the same age).
HealthLayers.STALE_S = 86400
-- A folder is asked for again after this long if no probe came.
HealthLayers.ASK_AGAIN_S = 600
-- Folders asked for at once. The host queues at most 16 probes and clears
-- the whole request map when it reads it, so a batch goes only when the
-- last one has landed, and 8 leave room for the page's. BATCH_S: when a
-- batch counts as lost (a host restart); longer than 8 of the host's
-- longest probes (about 90 s each), so the host's queue is empty by then.
HealthLayers.ASK_MAX = 8
HealthLayers.BATCH_S = 900
-- A card folder stays a candidate this long after a roster last drew it
-- (each roster draws its own folders; one VM may hold several rosters).
HealthLayers.SEEN_S = 3600
-- Failing checks a folder shows before "N more on the page".
HealthLayers.ITEMS_MAX = 3

-- The probes' key for a folder: the page's (Probe.canon), so `/private/tmp`
-- and `/tmp` are one folder.
local function key(cwd: string): string
	return Probe.canon(cwd)
end

function HealthLayers.probe_of(probes: { [string]: any }?, cwd: string): any
	return if probes ~= nil then probes[key(cwd)] else nil
end

-- The card folders the Health or Context answers drew (each roster's
-- view, its filtered list), by key, with when; the folders a refresh asked
-- for, in order; the batch on its way, and when each folder was last asked
-- for.
local seen: { [string]: number } = {}
local queued: { string } = {}
local inflight: { [string]: number } = {}
local asked: { [string]: number } = {}

local function remember(cwds: { string }, now: number)
	for _, cwd in cwds do seen[key(cwd)] = now end
end

-- Asks for these folders now, whatever their probes' age (a `refresh`
-- action: one folder, or every folder of a card); they go first, in
-- batches. A folder already waiting or on its way is not asked twice.
function HealthLayers.refresh(cwds: { string })
	for _, cwd in cwds do
		local k = key(cwd)
		if table.find(queued, k) == nil and inflight[k] == nil then table.insert(queued, k) end
	end
end

-- Whether a refresh or a batch is still to be delivered: the roster keeps
-- asking for them after the layers turn off.
function HealthLayers.pending(): boolean
	return #queued > 0 or next(inflight) ~= nil
end

-- Asks the host for the next batch: the folders a refresh queued, then
-- (`auto`: while Health or Context is on) each card folder with no probe
-- or a stale one that was not asked for in the last ASK_AGAIN_S. Nothing
-- while the last batch is on its way.
function HealthLayers.ask(probes: { [string]: any }?, now: number, auto: boolean)
	for k, at in inflight do
		local probe = if probes ~= nil then probes[k] else nil
		local landed = type(probe) == "table" and probe.busy ~= true and type(probe.at) == "number" and probe.at >= at
		if landed or now - at > HealthLayers.BATCH_S then inflight[k] = nil end
	end
	if next(inflight) ~= nil then
		return
	end
	local want: { string } = {}
	while #queued > 0 and #want < HealthLayers.ASK_MAX do
		table.insert(want, table.remove(queued, 1) :: string)
	end
	for k, at in seen do
		if now - at > HealthLayers.SEEN_S then
			seen[k] = nil
			continue
		end
		if not auto or #want >= HealthLayers.ASK_MAX then continue end
		local probe = if probes ~= nil then probes[k] else nil
		local fresh = type(probe) == "table" and (probe.busy == true or (type(probe.at) == "number" and now - probe.at <= HealthLayers.STALE_S))
		if not fresh and now - (asked[k] or 0) > HealthLayers.ASK_AGAIN_S and table.find(want, k) == nil then
			table.insert(want, k)
		end
	end
	for _, k in want do
		asked[k] = now
		inflight[k] = now
	end
	Page.ask(want)
end

-- Forgets the folders, the queue and what was asked for (tests).
function HealthLayers.reset()
	seen, queued = {}, {}
	table.clear(inflight)
	table.clear(asked)
end

local function refresh_action(label: string, cwd: string): any
	return { kind = "refresh", label = label, icon = "refresh", title = "Probe this project's folder", cwd = cwd }
end

-- A failing check's fixes as actions: an agent fix and a leftover
-- worktree's removal are drafts (a removal needs no confirm: you send the
-- prompt yourself); a file opens; a probe runs again. omp's own screens stay
-- on the page.
local function actions_of(check: Checks.Check, cwd: string): { any }
	local out: { any } = {}
	local removals = 0
	for _, fix in check.fixes do
		if fix.kind == "remove-worktree" then removals += 1 end
	end
	for _, fix in check.fixes do
		if fix.kind == "agent" then
			table.insert(out, { kind = "draft", label = "Fix", icon = "sparkle", title = "New agent to fix this check", prompt = fix.brief, cwd = cwd })
		elseif fix.kind == "remove-worktree" then
			table.insert(out, {
				kind = "draft",
				label = if removals > 1 then "" else "Remove",
				icon = "trash",
				title = "New agent to remove " .. (string.match(fix.path :: string, "([^/]+)/*$") or fix.path :: string),
				prompt = "Remove the leftover worktree " .. tostring(fix.path) .. " of this repo. Check first that no live task or agent owns it; then remove it with git worktree remove and tell me what you did.",
				cwd = cwd,
				key = fix.path,
			})
		elseif fix.kind == "open-file" and fix.path ~= nil then
			table.insert(out, { kind = "open", label = "", icon = "file", title = "Open " .. Probe.short(fix.path, cwd), path = fix.path })
		elseif fix.kind == "probe" then
			table.insert(out, refresh_action(fix.label, cwd))
		end
	end
	return out
end

-- A folder's probe that cannot give checks or a start yet: none, running or
-- failed. Nil when it can. Its text is the `probed` fact.
local function pending(probe: any, cwd: string): any?
	local bit: any, fact: any
	if type(probe) ~= "table" then
		bit = { text = "Not probed" }
		fact = { title = "Not probed yet", weight = 1, actions = { refresh_action("Probe", cwd) } }
	elseif probe.busy == true then
		bit = { text = "", kind = "probe-wait" }
		fact = { title = "Probing this folder", weight = 1 }
	elseif probe.ok ~= true or type(probe.total) ~= "number" then
		local why = if type(probe.error) == "string" then ": " .. probe.error else ""
		bit = { text = "Probe failed", tone = "bad" }
		fact = { title = "The probe failed" .. why, weight = 3, actions = { refresh_action("Probe again", cwd) } }
	else
		return nil
	end
	fact.bits = { bit }
	fact.parts = { probed = bit }
	return fact
end

-- One folder's Health fact (exported for the tests). Its facts (user,
-- 2026-11-27): `failing`, "2 failing" or "4 checks pass", whose row form
-- is a line for each failing check with its fixes; `passing`, "4 pass",
-- whose row form is a line for each passing check; `probed`, the probe's
-- state when it needs a look (not probed, probing, failed, or old), with
-- Probe beside the row.
function HealthLayers.health_fact(probe: any, cwd: string, now: number, budget: number?): any
	local waiting = pending(probe, cwd)
	if waiting ~= nil then
		return waiting
	end
	local failing: { { check: Checks.Check, i: number } } = {}
	local passing: { any } = {}
	for i, check in Checks.of(probe, cwd, budget) do
		if check.ok then
			table.insert(passing, { key = "ok:" .. check.id, text = check.text, sub = check.sub })
		else
			table.insert(failing, { check = check, i = i })
		end
	end
	local passes = #passing
	local age = if type(probe.at) == "number" then now - probe.at else nil
	local ago = if age ~= nil then Model.age(math.max(age, 0)) .. " ago" else nil
	local stale = age ~= nil and age > HealthLayers.STALE_S
	local vals = { failing = #failing, passes = passes }
	local parts: { [string]: any } = {}
	if passes > 0 then parts.passing = { text = tostring(passes) .. " pass" } end
	if stale then parts.probed = { text = "Probed " .. (ago :: string) } end
	if #failing == 0 then
		local said = U.plural(passes, "check passes", "checks pass")
		parts.failing = { text = said }
		if stale then
			return { bits = { { text = "Probed " .. (ago :: string) } }, title = said .. " · probed " .. (ago :: string), weight = 1, vals = vals, parts = parts,
				lines = { passing = passing }, actions = { refresh_action("Probe", cwd) } }
		end
		return { bits = { { text = said } }, title = said, weight = 0, quiet = true, vals = vals, parts = parts, lines = { passing = passing } }
	end
	local items: { any } = {}
	for n, fail in failing do
		if n > HealthLayers.ITEMS_MAX then
			table.insert(items, { key = "more", text = string.format("%d more on the page", #failing - HealthLayers.ITEMS_MAX) })
			break
		end
		table.insert(items, { key = fail.check.id, text = fail.check.text, sub = fail.check.sub, tone = "bad", actions = actions_of(fail.check, cwd) })
	end
	local bits: { any } = { { text = tostring(#failing) .. " failing", tone = "bad" } }
	parts.failing = bits[1]
	if stale then table.insert(bits, { text = ago :: string }) end
	return {
		bits = bits,
		title = U.plural(#failing, "failing check", "failing checks") .. (if ago ~= nil then " · probed " .. ago else ""),
		weight = 3,
		vals = vals,
		parts = parts,
		lines = { failing = items, passing = passing },
		actions = if stale then { refresh_action("Probe", cwd) } else nil,
	}
end

-- One folder's Context fact: the start and its three parts in tokens
-- (Probe.split). Nothing is quiet: the card is for comparing; a start over
-- the budget is a Health check (exported for the tests). Its facts: `start`
-- (its row form adds the stacked bar), `above` and `own`; a probe that
-- gives no start yet says why as its start.
function HealthLayers.context_fact(probe: any, cwd: string, budget: number?): any
	local waiting = pending(probe, cwd)
	if waiting ~= nil then
		waiting.parts = { start = waiting.bits[1] }
		return waiting
	end
	local total = probe.total :: number
	local split = Probe.split(probe, cwd) :: Probe.Split
	local over = if budget ~= nil then total - budget else 0
	local start = { text = Probe.k(total), tone = if over > 0 then "strong" else nil }
	local parts: { [string]: any } = { start = start }
	if split.above > 0 then parts.above = { text = Probe.k(split.above) .. " above" } end
	if split.own > 0 then parts.own = { text = Probe.k(split.own) .. " own" } end
	return {
		bits = { start },
		title = "Starts with " .. Probe.k(total) .. " · " .. Checks.split_text(split)
			.. (if over > 0 then " · " .. Probe.k(over) .. " over the budget" else ""),
		weight = if over > 0 then 2 else 0,
		vals = { start = total, shared = split.shared, above = split.above, own = split.own },
		parts = parts,
	}
end

-- Context's note for each sphere while the view groups by sphere: what the
-- folders above add to each of its probed projects, one figure when they
-- agree, else the range.
local function sphere_notes(probes: { [string]: any }?, folders: { string }, sphere_of: (cwd: string) -> string?): { [string]: string }
	local low: { [string]: number } = {}
	local high: { [string]: number } = {}
	for _, cwd in folders do
		local sphere = sphere_of(cwd)
		local probe = HealthLayers.probe_of(probes, cwd)
		if sphere == nil or type(probe) ~= "table" or probe.ok ~= true or type(probe.total) ~= "number" then
			continue
		end
		local above = (Probe.split(probe, cwd) :: Probe.Split).above
		low[sphere] = math.min(low[sphere] or above, above)
		high[sphere] = math.max(high[sphere] or above, above)
	end
	local out: { [string]: string } = {}
	for sphere, lo in low do
		local hi = high[sphere]
		if hi == 0 then
			out[sphere] = "folders above add nothing"
		elseif lo == hi then
			out[sphere] = "folders above add " .. Probe.k(hi) .. " to each project"
		else
			out[sphere] = "folders above add " .. Probe.k(lo) .. " to " .. Probe.k(hi)
		end
	end
	return out
end

local function always(): boolean
	return true
end

-- What a tap on a Health or Context row, line or widget does: the project
-- page of the folder's card, scrolled to the section the layer sums up
-- (`checks` or `start`, lib/v_page.luau; roster.luau `page-at`).
function HealthLayers.page_act(section: string, cwd: string): string
	return "page-at=" .. section .. ":" .. cwd
end

HealthLayers.HEALTH = {
	id = "health",
	label = "Health",
	icon = "stethoscope",
	title = "The checks of each project's page, with their fixes",
	weighs = "Failed probes and failing checks first, then folders not probed yet, being probed, or passing but probed long ago.",
	place = "row",
	default_on = false,
	own_rows = false,
	wants = { "probes", "folders", "budget" },
	shown = always,
	refresh = HealthLayers.refresh,
	answer = function(ctx: any): any
		local dirs: { [string]: any } = {}
		remember(ctx.folders or {}, ctx.now)
		for _, cwd in ctx.folders or {} do
			local fact = HealthLayers.health_fact(HealthLayers.probe_of(ctx.probes, cwd), cwd, ctx.now, ctx.budget)
			-- A tap opens the project page at its checks (HealthLayers.page_act).
			fact.act = HealthLayers.page_act("checks", cwd)
			dirs[cwd] = fact
		end
		return {
			cols = { { id = "failing", label = "Failing" }, { id = "passes", label = "Passing" } },
			fact_cols = {
				{ id = "failing", label = "Failing checks", lines = true },
				{ id = "passing", label = "Passing checks", lines = true },
				{ id = "probed", label = "Reading" },
			},
			-- The failing checks and a probe that needs a look, in the row.
			view = { shape = "list", facts = { "failing", "probed" } },
			dirs = dirs,
			actions = { { kind = "refresh", label = "Probe all", icon = "refresh", title = "Probe every project's folder, one at a time" } },
		}
	end,
}

HealthLayers.CONTEXT = {
	id = "context",
	label = "Context",
	icon = "gauge",
	title = "What a new agent starts with in each project",
	weighs = "Failed probes first, then starts over budget, then folders not probed yet or being probed.",
	place = "row",
	default_on = false,
	own_rows = false,
	wants = { "probes", "folders", "budget", "sphere" },
	shown = always,
	refresh = HealthLayers.refresh,
	answer = function(ctx: any): any
		local dirs: { [string]: any } = {}
		local folders: { string } = ctx.folders or {}
		remember(folders, ctx.now)
		for _, cwd in folders do
			local fact = HealthLayers.context_fact(HealthLayers.probe_of(ctx.probes, cwd), cwd, ctx.budget)
			fact.act = HealthLayers.page_act("start", cwd)
			dirs[cwd] = fact
		end
		local budget: number? = ctx.budget
		return {
			cols = {
				{ id = "start", label = "Start", kind = "tokens", stack = { "shared", "above", "own" } },
				{ id = "shared", label = "Every project", kind = "tokens" },
				{ id = "above", label = "Folders above", kind = "tokens" },
				{ id = "own", label = "Project", kind = "tokens" },
			},
			-- Every project's share is the same on every card: it stays in
			-- the bar and the tooltip, not a fact of its own.
			fact_cols = {
				{ id = "start", label = "Start", kind = "tokens", stack = { "shared", "above", "own" } },
				{ id = "above", label = "Folders above", kind = "tokens" },
				{ id = "own", label = "Project", kind = "tokens" },
			},
			-- The start beside the name, so the layer shows once it is on
			-- (user, 2026-11-27); in the row, the start and its bar.
			view = {
				shape = "bars",
				bar = "start",
				facts = { "start" },
				head = { "start" },
				row = {},
				mark = if budget ~= nil then { value = budget, label = "Budget " .. Probe.k(budget) } else nil,
			},
			dirs = dirs,
			notes = if ctx.sphere ~= nil then sphere_notes(ctx.probes, folders, ctx.sphere) else nil,
		}
	end,
}

return HealthLayers
