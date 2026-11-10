--!strict
-- Snooze and the idle lane's tiers (0.79.0; user, 2026-11-10, after six
-- prototype rounds on branch prototype/sideline: "smart sorting on the idle
-- queue", "We don't want a new primitive, so we'll use the red rails and the
-- cache indicator line", "snooze it is").
--
-- Snooze is a dismissal that keeps its needs-you card: the agent leaves the
-- queue (the bar, the hotkeys and attention.json follow, as for a dismissal),
-- and its full needs-you card sits at the top of the idle lane until you wake
-- it (its arrow, `S`), its state changes, or, with the `snooze_return`
-- setting at `back`, its cache reaches the alert time (`snooze_alert`).
--
-- The idle lane holds the fleet too (there is no fleet lane): warm cache
-- first (snoozed cards and warm idle cards, the soonest to go cold first),
-- then idle, parked, exited (Model.lane), then the care cards and the
-- background rows. The marks are ones the roster already draws: the idle
-- lane's rail, always shown (warm pips orange, past the alert time red, no
-- pulse), the cache line on a warm idle card, and the idle count in red.

local C = require("./contracts")
local Model = require("./model")
local U = require("./ui")

local Snooze = {}

-- The alert time in seconds (the `snooze_alert` setting, in minutes).
function Snooze.near(settings: C.Settings): number
	return (tonumber(settings.snooze_alert or "5") or 5) * 60
end

-- Seconds of cache left, or nil when unknown or cold.
function Snooze.left(agent: C.Agent, now: number): number?
	local deadline = if agent.cache ~= nil then agent.cache.deadline else nil
	if deadline == nil or deadline <= now then
		return nil
	end
	return deadline - now
end

function Snooze.due(ctx: C.ViewCtx, agent: C.Agent): boolean
	local left = Snooze.left(agent, ctx.now)
	return left ~= nil and left <= Snooze.near(ctx.settings)
end

-- A needs-you card's corner: the snooze icon before its × (hidden on a phone,
-- where the card's touch-and-hold menu has it: sideline.css); a snoozed
-- card's corner: wake, the only way back by hand (a tap on the card opens it,
-- as on any card).
function Snooze.corner(agent: C.Agent, corner: { any }): { any }
	if agent.crew ~= nil then
		return corner
	end
	if agent.snoozed then
		table.insert(corner, 1, U.ibutton("wake", "arrow-up", "wake: back to needs you (S)", "wake=" .. agent.pane, "ar-card-x is-wake"))
	elseif agent.lane == "needs" then
		table.insert(corner, 1, U.ibutton("snooze", "moon", "snooze: you are blocked on it (s)", "snooze=" .. agent.pane, "ar-card-x is-snooze"))
	end
	return corner
end

-- Whether the idle lane holds a card past the alert time.
local function any_due(ctx: C.ViewCtx, list: C.List): boolean
	for _, agent in Model.lane(list, "idle") do
		if agent.lane ~= "fleet" and Snooze.due(ctx, agent) then
			return true
		end
	end
	return false
end

-- The idle lane's header and its phone tab: the count turns red while a card
-- is past the alert time (no motion).
function Snooze.lane_class(ctx: C.ViewCtx, lane: string): string
	local list = ctx.visible or ctx.list
	if lane ~= "idle" or list == nil then
		return ""
	end
	return if any_due(ctx, list) then " is-due" else ""
end

-- The warm tier's heading: its name, then the alert settings as tap-sized
-- chips (the same settings as the settings sheet's rows).
local function chip(key: string, label: string, act: string, on: boolean): any
	return U.el("button", { key = key, class = "ar-tier-chip" .. (if on then " is-on" else ""), actions = { click = act } }, {
		U.text("ar-tier-chip-t", label, "t"),
	})
end

local function warm_heading(ctx: C.ViewCtx): any
	local near = ctx.settings.snooze_alert or "5"
	local when: { any } = {}
	for _, n in { "2", "5", "10", "15" } do
		table.insert(when, chip("n" .. n, n .. "m", "choice=snooze_alert:" .. n, n == near))
	end
	local back = ctx.settings.snooze_return == "back"
	return U.div("ar-tier is-warm", {
		U.text("ar-tier-t", "warm cache", "t"),
		U.div("ar-tier-alert", {
			U.text("ar-tier-alert-l", "alert at", "l"),
			U.div("ar-tier-seg", when, "when"),
			U.div("ar-tier-seg", {
				chip("stay", "stay", "choice=snooze_return:stay", not back),
				chip("back", "to needs you", "choice=snooze_return:back", back),
			}, "then"),
		}, "alert"),
	}, "tier0")
end

local TIER_NAME = { [1] = "idle", [2] = "parked", [3] = "exited" }

local function heading(ctx: C.ViewCtx, n: number): any
	if n == 0 then
		return warm_heading(ctx)
	end
	return U.div("ar-tier is-t" .. n, { U.text("ar-tier-t", TIER_NAME[n], "t") }, "tier" .. n)
end

-- The idle lane's nodes in tiers: a heading before each tier's first card,
-- the cache line on each warm idle card (where the `cache_line` setting puts
-- every card's), then the fleet's care cards and background rows.
function Snooze.idle_lane(ctx: C.ViewCtx, list: C.List, kids: { any }, care: { any }, background: { any }): { any }
	local now = ctx.now
	local by_key: { [string]: C.Agent } = {}
	for _, agent in Model.lane(list, "idle") do
		by_key["a" .. agent.pane] = agent
	end
	local out: { any } = {}
	local shown: { [number]: boolean } = {}
	for _, node in kids do
		local key = if type(node) == "table" and node.p ~= nil then node.p.key else nil
		local agent = if key ~= nil then by_key[key] else nil
		if agent ~= nil then
			local tier = Model.idle_tier(agent, now)
			if not shown[tier] then
				shown[tier] = true
				table.insert(out, heading(ctx, tier))
			end
			local left = Snooze.left(agent, now)
			-- A snoozed card is a needs-you card and draws its own line.
			if tier == 0 and left ~= nil and not agent.snoozed then
				local line = U.cache_line(agent.cache, now, "head=" .. agent.pane)
				if line ~= nil then
					node.c = node.c or {}
					table.insert(node.c, if ctx.settings.cache_line == "top" then 1 else math.min(2, #node.c + 1), line)
					node.p.class = (node.p.class or "") .. " is-warm has-cache"
				end
			end
		end
		table.insert(out, node)
	end
	for _, node in care do
		table.insert(out, node)
	end
	for _, node in background do
		table.insert(out, node)
	end
	return out
end

-- The idle lane's rail, always shown in the agents view: a pip per card in
-- lane order; warm pips orange, past the alert time red (no pulse); parked
-- and exited dim; the open card's pip the accent as on every rail.
function Snooze.idle_rail(ctx: C.ViewCtx, list: C.List): any?
	if ctx.ui.view ~= "agents" then
		return nil
	end
	local agents = Model.lane(list, "idle")
	if #agents == 0 then
		return nil
	end
	local near = Snooze.near(ctx.settings)
	local kids: { any } = {}
	for _, agent in agents do
		local left = Snooze.left(agent, ctx.now)
		local tone = if agent.lane == "fleet" then "fleet" elseif left == nil then "mute" elseif left <= near then "due" else "warm"
		local open = agent.pane == ctx.ui.open
		table.insert(kids, U.el("button", {
			key = "s" .. agent.pane,
			class = "ar-rail-pip is-t-" .. tone .. (if open then " is-open" else ""),
			title = agent.title .. (if left ~= nil then " · cache " .. tostring(math.ceil(left / 60)) .. "m" else ""),
			actions = if open then nil else { click = "head=" .. agent.pane },
		}, { U.div("ar-rail-bar", nil, "bar") }))
	end
	return U.div("ar-rail is-idle", kids, "rail")
end

-- With `snooze_return` at `back`: the snoozed and done cards whose cache
-- reached the alert time, to wake (once per spell: `woken` holds pane -> the
-- spell's `since`).
function Snooze.to_wake(ctx: C.ViewCtx, woken: { [number]: number }): { number }
	local out: { number } = {}
	local list = ctx.list
	if ctx.settings.snooze_return ~= "back" or list == nil then
		return out
	end
	for _, agent in list.agents do
		if agent.dismissed and agent.lane == "idle" and woken[agent.pane] ~= agent.since and Snooze.due(ctx, agent) then
			woken[agent.pane] = agent.since
			table.insert(out, agent.pane)
		end
	end
	return out
end

return Snooze
