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
local C = require("./contracts")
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
-- The rosters take turns using one batch. Do not refill it one slot at a
-- time: project pages can fill the rest of the host's 16-slot queue.
-- BATCH_S lets a batch that never returns count as lost.
HealthLayers.ASK_MAX = 4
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

type Schedule = {
	id: number,
	seen: { [string]: number },
	asked: { [string]: number },
	refreshing: { [string]: boolean },
	ticket: number?,
	waited_at: number?,
}
local schedules: { [C.Ui]: Schedule } = setmetatable({}, { __mode = "k" }) :: any
local next_owner = 0
-- Explicit requests belong to the transport, not their owner. The first
-- polling roster can send every queued refresh in one batch.
local queued: { string } = {}
local refreshing: { [string]: boolean } = {}
local sent: { [string]: number } = {}
local batch_owner: number? = nil
local ticket = 0
-- A roster normally asks once a second. Do not give priority to one that
-- cannot poll (for example, after it closed or became excess).
local WAITER_S = 2

local function schedule(ui: C.Ui): Schedule
	local mine = schedules[ui]
	if mine == nil then
		next_owner += 1
		mine = { id = next_owner, seen = {}, asked = {}, refreshing = {}, ticket = nil, waited_at = nil } :: Schedule
		schedules[ui] = mine
	end
	return mine
end

local function remember(ui: C.Ui?, cwds: { string }, now: number)
	if ui == nil or #cwds == 0 then return end
	local seen = schedule(ui).seen
	for _, cwd in cwds do seen[key(cwd)] = now end
end

function HealthLayers.close(ui: C.Ui)
	schedules[ui] = nil
end

-- An explicit refresh goes before automatic probes, even after its layer
-- turns off. A folder already waiting or on its way is not asked twice.
local function refresh(cwds: { string }, ui: C.Ui?)
	if ui == nil then return end
	local mine = schedule(ui)
	for _, cwd in cwds do
		local folder = key(cwd)
		-- Reuse an automatic probe already in flight.
		if not refreshing[folder] then
			refreshing[folder] = true
			if sent[folder] == nil then table.insert(queued, folder) end
		end
		mine.refreshing[folder] = true
	end
end

function HealthLayers.pending(ui: C.Ui): boolean
	local mine = schedules[ui]
	return mine ~= nil and (batch_owner == mine.id or next(mine.refreshing) ~= nil or mine.ticket ~= nil)
end

-- Any live roster can drive the transport after the requesting roster closes.
function HealthLayers.refresh_pending(): boolean
	return next(refreshing) ~= nil
end

local function landed(probes: { [string]: any }?, cwd: string, at: number): boolean
	local probe = if probes ~= nil then probes[cwd] else nil
	return type(probe) == "table" and probe.busy ~= true and type(probe.at) == "number" and probe.at >= at
end

function HealthLayers.ask(ui: C.Ui, probes: { [string]: any }?, now: number, auto: boolean)
	local mine = schedules[ui]
	local owner = if mine ~= nil then mine.id else nil
	for cwd, at in sent do
		if landed(probes, cwd, at) or now - at > HealthLayers.BATCH_S then
			sent[cwd] = nil
			if refreshing[cwd] then
				refreshing[cwd] = nil
				for _, state in schedules do state.refreshing[cwd] = nil end
			end
		end
	end
	if next(sent) == nil then
		batch_owner = nil
	elseif owner ~= nil and batch_owner == owner then
		-- Owning this batch is already a turn, not a claim on the next one.
		return
	end
	local want: { string } = {}
	for _, cwd in queued do
		table.insert(want, cwd)
		if #want >= HealthLayers.ASK_MAX then break end
	end
	local forced = #want
	if mine ~= nil then
		for cwd, at in mine.seen do
			if now - at > HealthLayers.SEEN_S then
				mine.seen[cwd], mine.asked[cwd] = nil, nil
				continue
			end
			if not auto or #want >= HealthLayers.ASK_MAX or sent[cwd] ~= nil or refreshing[cwd] then continue end
			local probe = if probes ~= nil then probes[cwd] else nil
			local fresh = type(probe) == "table" and (probe.busy == true or (type(probe.at) == "number" and now - probe.at <= HealthLayers.STALE_S))
			if not fresh and now - (mine.asked[cwd] or -math.huge) > HealthLayers.ASK_AGAIN_S then
				table.insert(want, cwd)
			end
		end
	end
	local my_ticket = math.huge
	if mine ~= nil then
		if #want > forced then
			if mine.ticket == nil or now - (mine.waited_at or now) > WAITER_S then
				ticket += 1
				mine.ticket = ticket
			end
			my_ticket = mine.ticket :: number
			mine.waited_at = now
		elseif not auto or forced < HealthLayers.ASK_MAX then
			mine.ticket, mine.waited_at = nil, nil
		end
	end
	if #want == 0 then return end
	if next(sent) ~= nil then return end
	-- Explicit requests fill the batch first. Give any space left to the
	-- oldest automatic waiter, even when a different roster polls first.
	if forced < HealthLayers.ASK_MAX then
		for _, other in schedules do
			local older = other.ticket
			if older ~= nil and older < my_ticket and now - (other.waited_at or now) <= WAITER_S then return end
		end
	end

	if mine ~= nil and #want > forced then mine.ticket, mine.waited_at = nil, nil end
	batch_owner = owner
	for i, cwd in want do
		sent[cwd] = now
		if i <= forced then table.remove(queued, table.find(queued, cwd) :: number) end
		if mine ~= nil and mine.seen[cwd] ~= nil then mine.asked[cwd] = now end
	end
	Page.ask(want)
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
	refresh = refresh,
	answer = function(ctx: any): any
		local dirs: { [string]: any } = {}
		remember(ctx.ui, ctx.folders or {}, ctx.now)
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
	refresh = refresh,
	answer = function(ctx: any): any
		local dirs: { [string]: any } = {}
		local folders: { string } = ctx.folders or {}
		remember(ctx.ui, folders, ctx.now)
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
