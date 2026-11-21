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
-- Folders asked for at once (the host queues at most 16 probes).
HealthLayers.ASK_MAX = 8
-- Failing checks a folder shows before "N more on the page".
HealthLayers.ITEMS_MAX = 3

local asked: { [string]: number } = {}

-- Asks the host for a probe of each card folder of `list` with no probe, or
-- a probe older than STALE_S, that was not asked for in the last
-- ASK_AGAIN_S; at most ASK_MAX at a time, the rest at a later look.
function HealthLayers.ask(probes: { [string]: any }?, list: any, now: number)
	if list == nil then
		return
	end
	local want: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, project in Model.projects(list, now) do
		local cwd = project.cwd
		if cwd == nil or seen[cwd] then
			continue
		end
		seen[cwd] = true
		local probe = if probes ~= nil then probes[cwd] else nil
		local fresh = type(probe) == "table" and (probe.busy == true or (type(probe.at) == "number" and now - probe.at <= HealthLayers.STALE_S))
		if not fresh and now - (asked[cwd] or 0) > HealthLayers.ASK_AGAIN_S and #want < HealthLayers.ASK_MAX then
			table.insert(want, cwd)
			asked[cwd] = now
		end
	end
	Page.ask(want)
end

-- Forgets which folders were asked for (tests).
function HealthLayers.reset()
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
			table.insert(out, { kind = "draft", label = "Fix", icon = "sparkle", title = fix.label, prompt = fix.brief, cwd = cwd })
		elseif fix.kind == "remove-worktree" then
			table.insert(out, {
				kind = "draft",
				label = if removals > 1 then "" else "Remove",
				icon = "trash",
				title = fix.label,
				prompt = "Remove the leftover worktree " .. tostring(fix.path) .. " of this repo. Check first that no live task or agent owns it; then remove it with git worktree remove and tell me what you did.",
				cwd = cwd,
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
-- failed. Nil when it can.
local function pending(probe: any, cwd: string): any?
	if type(probe) ~= "table" then
		return { bits = { { text = "Not probed" } }, title = "Not probed yet", weight = 1, actions = { refresh_action("Probe", cwd) } }
	elseif probe.busy == true then
		return { bits = { { text = "Probing…", tone = "accent" } }, title = "Probing this folder", weight = 1 }
	elseif probe.ok ~= true or type(probe.total) ~= "number" then
		local why = if type(probe.error) == "string" then ": " .. probe.error else ""
		return { bits = { { text = "Probe failed", tone = "bad" } }, title = "The probe failed" .. why, weight = 3, actions = { refresh_action("Again", cwd) } }
	end
	return nil
end

-- One folder's Health fact (exported for the tests).
function HealthLayers.health_fact(probe: any, cwd: string, now: number, budget: number?): any
	local waiting = pending(probe, cwd)
	if waiting ~= nil then
		return waiting
	end
	local failing: { { check: Checks.Check, i: number } } = {}
	local passes = 0
	for i, check in Checks.of(probe, cwd, budget) do
		if check.ok then
			passes += 1
		else
			table.insert(failing, { check = check, i = i })
		end
	end
	local age = if type(probe.at) == "number" then now - probe.at else nil
	local ago = if age ~= nil then Model.age(math.max(age, 0)) .. " ago" else nil
	local stale = age ~= nil and age > HealthLayers.STALE_S
	local vals = { failing = #failing, passes = passes }
	if #failing == 0 then
		local passing = U.plural(passes, "check passes", "checks pass")
		if stale then
			return { bits = { { text = "Probed " .. (ago :: string) } }, title = passing .. " · probed " .. (ago :: string), weight = 1, vals = vals, actions = { refresh_action("Probe", cwd) } }
		end
		return { bits = { { text = passing } }, title = passing, weight = 0, quiet = true, vals = vals }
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
	if stale then table.insert(bits, { text = ago :: string }) end
	return {
		bits = bits,
		title = U.plural(#failing, "failing check", "failing checks") .. (if ago ~= nil then " · probed " .. ago else ""),
		weight = 3,
		vals = vals,
		items = items,
		actions = if stale then { refresh_action("Probe", cwd) } else nil,
	}
end

-- One folder's Context fact: the start and its three parts in tokens
-- (Probe.split). Nothing is quiet: the card is for comparing; a start over
-- the budget is a Health check (exported for the tests).
function HealthLayers.context_fact(probe: any, cwd: string, budget: number?): any
	local waiting = pending(probe, cwd)
	if waiting ~= nil then
		return waiting
	end
	local total = probe.total :: number
	local split = Probe.split(probe, cwd) :: Probe.Split
	local over = if budget ~= nil then total - budget else 0
	return {
		bits = { { text = Probe.k(total), tone = if over > 0 then "strong" else nil } },
		title = "Starts with " .. Probe.k(total) .. " · " .. Checks.split_text(split)
			.. (if over > 0 then " · " .. Probe.k(over) .. " over the budget" else ""),
		weight = if over > 0 then 2 else 0,
		vals = { start = total, shared = split.shared, above = split.above, own = split.own },
	}
end

-- Context's note for each area while the view groups by area: what the
-- folders above add to each of its probed projects, one figure when they
-- agree, else the range.
local function area_notes(probes: { [string]: any }?, folders: { string }, area_of: (cwd: string) -> string?): { [string]: string }
	local low: { [string]: number } = {}
	local high: { [string]: number } = {}
	for _, cwd in folders do
		local area = area_of(cwd)
		local probe = if probes ~= nil then probes[cwd] else nil
		if area == nil or type(probe) ~= "table" or probe.ok ~= true or type(probe.total) ~= "number" then
			continue
		end
		local above = (Probe.split(probe, cwd) :: Probe.Split).above
		low[area] = math.min(low[area] or above, above)
		high[area] = math.max(high[area] or above, above)
	end
	local out: { [string]: string } = {}
	for area, lo in low do
		local hi = high[area]
		if hi == 0 then
			out[area] = "folders above add nothing"
		elseif lo == hi then
			out[area] = "folders above add " .. Probe.k(hi) .. " to each project"
		else
			out[area] = "folders above add " .. Probe.k(lo) .. " to " .. Probe.k(hi)
		end
	end
	return out
end

local function always(): boolean
	return true
end

HealthLayers.HEALTH = {
	id = "health",
	label = "Health",
	icon = "stethoscope",
	title = "The checks of each project's page, with their fixes",
	place = "row",
	default_on = false,
	own_rows = false,
	wants = { "probes", "folders", "budget" },
	shown = always,
	refresh = Page.ask,
	answer = function(ctx: any): any
		local dirs: { [string]: any } = {}
		for _, cwd in ctx.folders or {} do
			dirs[cwd] = HealthLayers.health_fact((ctx.probes or {})[cwd], cwd, ctx.now, ctx.budget)
		end
		return {
			cols = { { id = "failing", label = "Failing" }, { id = "passes", label = "Passing" } },
			view = { shape = "list", place = "row" },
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
	place = "row",
	default_on = false,
	own_rows = false,
	wants = { "probes", "folders", "budget", "area" },
	shown = always,
	refresh = Page.ask,
	answer = function(ctx: any): any
		local dirs: { [string]: any } = {}
		local folders: { string } = ctx.folders or {}
		for _, cwd in folders do
			dirs[cwd] = HealthLayers.context_fact((ctx.probes or {})[cwd], cwd, ctx.budget)
		end
		local budget: number? = ctx.budget
		return {
			cols = {
				{ id = "start", label = "Start", kind = "tokens", stack = { "shared", "above", "own" } },
				{ id = "shared", label = "Every project", kind = "tokens" },
				{ id = "above", label = "Folders above", kind = "tokens" },
				{ id = "own", label = "Project", kind = "tokens" },
			},
			view = {
				shape = "bars",
				bar = "start",
				place = "off",
				mark = if budget ~= nil then { value = budget, label = "Budget " .. Probe.k(budget) } else nil,
			},
			dirs = dirs,
			notes = if ctx.area ~= nil then area_notes(ctx.probes, folders, ctx.area) else nil,
		}
	end,
}

return HealthLayers
