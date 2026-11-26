--!strict
-- Snooze and the idle lane's tiers (0.79.0; user, 2026-11-10, after six
-- prototype rounds on branch prototype/sideline: "smart sorting on the idle
-- queue", "We don't want a new primitive, so we'll use the red rails and the
-- cache indicator line", "snooze it is"). 0.83.0, from the tier-nav
-- prototype (design B; user, 2026-11-10: "the header is above the scrollable
-- area in the idle lane, and the user cant up/down smoothly between all cards
-- in that lane like before", then "release B with snooze changes").
--
-- Snooze is a dismissal that keeps its needs-you card: the agent leaves the
-- queue (the bar, the hotkeys and attention.json follow, as for a dismissal),
-- and its full needs-you card sits at the top of the idle lane until you wake
-- it (its menu, `S`), its state changes, or its cache reaches its wake time:
-- a snooze always wakes. Each snoozed card sets its own wake time, in minutes
-- before its cache goes cold, in a row under its header (Snooze.row; stored
-- with the spell, simul.snooze_alert); the `snooze_alert` setting is the
-- default. A card whose cache is cold or unknown cannot be snoozed.
--
-- The idle lane is in tiers: warm cache first (snoozed cards and warm idle
-- cards, the soonest to go cold first), then cold (Model.lane). A parked
-- agent that is idle sits here too (0.133.0). There are no caption rows and
-- no tier tags (0.106.0;
-- user, 2026-11-13: "remove the warm/cold badges from Simul card headers"):
-- the cache line and the rail say the tier, and the rail leaves a gap before
-- each tier's first pip. `J` / `K` step to the next tier's first card or back
-- to a tier's first card.

local C = require("./contracts")
local Idle = require("./idle")
local Model = require("./model")
local U = require("./ui")

local Snooze = {}

-- The tiers' tags use sentence case, as the lane names do. Tier 1 is "Cold" (0.83.3;
-- user, 2026-11-10: "is it correct to say "cold" rather than idle?"): the
-- lane already says idle, and what sets it apart from warm is its cache.
Snooze.TAG = { [0] = "Warm", [1] = "Cold" }

-- The wake times on offer, in minutes (the `snooze_alert` choices).
local ALERTS = { "2", "5", "10", "15" }

-- The default wake time in seconds (the `snooze_alert` setting, in minutes).
function Snooze.near(settings: C.Settings): number
	return (tonumber(settings.snooze_alert or "5") or 5) * 60
end

local function alert_min(ctx: C.ViewCtx, agent: C.Agent): string
	return (if agent.snoozed then agent.snooze_alert else nil) or ctx.settings.snooze_alert or "5"
end

-- The earliest wake, in seconds of cache left, that still comes before omp's
-- idle compaction (lib/idle.luau), or nil when omp will not compact it first.
-- A wake after the compaction finds a summary on a cold card, so the wake
-- comes first, whatever its chip says.
function Snooze.floor_s(agent: C.Agent): number?
	local cache = agent.cache
	return if cache ~= nil then Idle.wake_floor(cache.compacts_at, cache.deadline) else nil
end

-- A card's wake (or alert) time in seconds of cache left: a snoozed card's
-- own, else the setting's; never after omp's idle compaction.
function Snooze.alert_s(ctx: C.ViewCtx, agent: C.Agent): number
	local chosen = (tonumber(alert_min(ctx, agent)) or 5) * 60
	local floor = Snooze.floor_s(agent)
	return if floor ~= nil then math.max(chosen, floor) else chosen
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
	return left ~= nil and left <= Snooze.alert_s(ctx, agent)
end

-- Whether a needs-you agent can be snoozed: not a crew card, and its cache
-- has more than the shortest wake time left (user, 2026-11-10: "there's no
-- point snoozing cold cards"), and more than its wake before omp's idle
-- compaction: such a snooze would wake at once.
function Snooze.can(agent: C.Agent, now: number): boolean
	local left = Snooze.left(agent, now)
	local least = math.max((tonumber(ALERTS[1]) :: number) * 60, Snooze.floor_s(agent) or 0)
	return agent.lane == "needs" and agent.crew == nil and left ~= nil and left > least
end

-- The wake time a new snooze takes: the setting's, or, when the cache has no
-- more than that left, the longest time still ahead (so it does not wake at
-- once). Nil: the setting's.
function Snooze.start_alert(ctx: C.ViewCtx, agent: C.Agent): string?
	local left = Snooze.left(agent, ctx.now)
	if left == nil or left > Snooze.near(ctx.settings) then
		return nil
	end
	local best: string? = nil
	for _, n in ALERTS do
		if (tonumber(n) :: number) * 60 < left then
			best = n
		end
	end
	return best
end

-- A needs-you card's corner: the snooze icon before its × (hidden on a phone,
-- where the card's touch-and-hold menu has it: lanes.css), while its cache is
-- warm. A snoozed card's corner: the × alone (wake is in its menu and on `S`;
-- its `warm` tag went in 0.106.0, the cache line says it).
function Snooze.corner(agent: C.Agent, corner: { any }, now: number): { any }
	if agent.crew == nil and not agent.snoozed and Snooze.can(agent, now) then
		table.insert(corner, 1, U.ibutton("snooze", "moon", "Snooze (s)", "snooze=" .. agent.pane, "ar-card-x is-snooze"))
	end
	return corner
end

-- Whether the idle lane holds a card past its alert time.
local function any_due(ctx: C.ViewCtx, list: C.List): boolean
	for _, agent in Model.lane(list, "idle") do
		if Snooze.due(ctx, agent) then
			return true
		end
	end
	return false
end

-- The idle lane's header and its half of the lane toggle: the count turns red
-- while a card is past its alert time (no motion).
function Snooze.lane_class(ctx: C.ViewCtx, lane: string): string
	local list = ctx.visible or ctx.list
	if lane ~= "idle" or list == nil then
		return ""
	end
	return if any_due(ctx, list) then " is-due" else ""
end

-- Tiers ------------------------------------------------------------------------

export type Tier = { n: number, agents: { C.Agent } }

-- The idle lane's agents by tier, in lane order (Model.lane sorts by tier).
function Snooze.tiers(list: C.List, now: number): { Tier }
	local out: { Tier } = {}
	for _, agent in Model.lane(list, "idle") do
		local n = Model.idle_tier(agent, now)
		local last = out[#out]
		if last == nil or last.n ~= n then
			last = { n = n, agents = {} }
			table.insert(out, last)
		end
		table.insert(last.agents, agent)
	end
	return out
end

-- The tier that holds `pane` (its index in `tiers`) and its place there.
local function find(tiers: { Tier }, pane: number?): (number?, number?)
	if pane == nil then
		return nil, nil
	end
	for ti, tier in tiers do
		for i, agent in tier.agents do
			if agent.pane == pane then
				return ti, i
			end
		end
	end
	return nil, nil
end

-- The tag of the open card's tier, for the lane header's `2 of 6 · idle`.
function Snooze.open_tag(ctx: C.ViewCtx, list: C.List): string?
	local tiers = Snooze.tiers(list, ctx.now)
	local ti = find(tiers, ctx.ui.open)
	return if ti ~= nil then Snooze.TAG[tiers[ti].n] else nil
end

-- `J`: the next tier's first card; `K`: the first card of this tier, or, on
-- it, of the tier before. From `pane` (the open card, else the cursor); nil
-- at the end.
function Snooze.jump(list: C.List, now: number, pane: number?, down: boolean): number?
	local tiers = Snooze.tiers(list, now)
	local ti, i = find(tiers, pane)
	if ti == nil or i == nil then
		return if #tiers > 0 then tiers[1].agents[1].pane else nil
	end
	local target: C.Agent? = nil
	if down then
		target = if tiers[ti + 1] ~= nil then tiers[ti + 1].agents[1] else nil
	elseif i > 1 then
		target = tiers[ti].agents[1]
	elseif tiers[ti - 1] ~= nil then
		target = tiers[ti - 1].agents[1]
	end
	return if target ~= nil then target.pane else nil
end

-- A snoozed card's wake row (under its header, the card open): "wake [2 5 10
-- 15] min before cold", only the times still ahead of its cache (and its
-- own), a dot on the setting's (the user: "need some way to clarify that "5m" =
-- not in 5m, but 5m before cold"; "no 15m if there's only 10m remaining").
-- When omp compacts the agent while idle (lib/idle.luau), the times at or
-- under its wake floor give way to one chip, the floor ("7"), with omp's
-- compaction icon (as the line's mark): those wakes would all come after the
-- compaction.
function Snooze.row(ctx: C.ViewCtx, agent: C.Agent): any
	local m = alert_min(ctx, agent)
	local default = ctx.settings.snooze_alert or "5"
	local left = Snooze.left(agent, ctx.now)
	local floor = Snooze.floor_s(agent)
	local floor_min = if floor ~= nil then math.floor(floor / 60) else nil
	local under = floor_min ~= nil and (tonumber(m) or 5) <= floor_min
	local chips: { any } = {}
	if floor_min ~= nil then
		local cache = agent.cache
		local at = if cache ~= nil then cache.compacts_at else nil
		local deadline = if cache ~= nil then cache.deadline else nil
		local before = if at ~= nil and deadline ~= nil then math.floor((deadline - at) / 60) else floor_min
		table.insert(chips, U.el("button", {
			key = "floor",
			class = "ar-wake-chip is-floor" .. (if under then " is-on" else ""),
			title = string.format("Wake %d min before the cache goes cold: omp compacts it while idle at %d min (its idle compaction setting)", floor_min, before),
			actions = { click = "snooze-alert=" .. agent.pane .. ":" .. ALERTS[1] },
		}, { U.icon("context.compaction"), U.text("ar-wake-chip-t", tostring(floor_min), "t") }))
	end
	for _, n in ALERTS do
		local minutes = tonumber(n) :: number
		local shown = n == m or left == nil or minutes * 60 < left
		if shown and (floor_min == nil or minutes > floor_min) then
			table.insert(chips, U.el("button", {
				key = "n" .. n,
				class = "ar-wake-chip" .. (if n == m then " is-on" else "") .. (if n == default then " is-default" else ""),
				title = "Wake " .. n .. " min before the cache goes cold" .. (if n == default then " (the default, in settings)" else ""),
				actions = { click = "snooze-alert=" .. agent.pane .. ":" .. n },
			}, { U.text("ar-wake-chip-t", n, "t") }))
		end
	end
	local wake_s = Snooze.alert_s(ctx, agent)
	local when = if left ~= nil
		then "Wakes in " .. Model.age(math.max(0, left - wake_s)) .. ", " .. math.floor(wake_s / 60) .. " min before its cache goes cold"
			.. (if under then ", before omp compacts it" else "")
		else "Its cache is cold: it wakes when its state changes"
	return U.div("ar-wake", {
		U.el("span", { key = "moon", class = "ar-wake-i", title = when }, { U.icon("moon") }),
		U.text("ar-wake-l", "Wake", "l"),
		U.div("ar-wake-seg", chips, "when"),
		U.text("ar-wake-l", "Min before cold", "l2"),
	}, "wake")
end

-- The wake point on a snoozed card's cache line: a tick where its last N
-- minutes begin (the line drains to the left; 5 % steps, Model.width_class).
local function wake_tick(ctx: C.ViewCtx, agent: C.Agent, node: any): boolean
	if type(node) ~= "table" or node.p == nil then
		return false
	end
	if node.p.key == "cache" and string.find(node.p.class or "", "ar-card-cache", 1, true) ~= nil then
		local ttl = if agent.cache ~= nil then agent.cache.ttl else nil
		if ttl ~= nil and ttl > 0 then
			-- The tick sits on the cache line (lanes.css `has-wake`).
			node.p.class ..= " has-wake"
			node.c = node.c or {}
			table.insert(node.c, U.div("ar-wake-tick " .. Model.width_class(Snooze.alert_s(ctx, agent) / ttl), nil, "tick"))
		end
		return true
	end
	for _, child in node.c or {} do
		if wake_tick(ctx, agent, child) then
			return true
		end
	end
	return false
end

-- The idle lane's nodes: each tier's first card and the open card lead their
-- header with the tier's tag (a tier's first card after another tier also
-- draws a firmer top edge); a warm idle card gets the cache line as its top
-- edge, as every card does; a snoozed card its wake tick, and
-- open, its wake row.
function Snooze.idle_lane(ctx: C.ViewCtx, list: C.List, kids: { any }): { any }
	local now = ctx.now
	local tier_of: { [string]: number } = {}
	local agent_of: { [string]: C.Agent } = {}
	local first_of: { [string]: number } = {}
	for ti, tier in Snooze.tiers(list, now) do
		for i, agent in tier.agents do
			local key = "a" .. agent.pane
			tier_of[key], agent_of[key] = tier.n, agent
			if i == 1 then
				first_of[key] = ti
			end
		end
	end
	local out: { any } = {}
	for _, node in kids do
		local key = if type(node) == "table" and node.p ~= nil then node.p.key else nil
		local agent = if key ~= nil then agent_of[key] else nil
		-- A close waiting for its undo time is its undo line alone
		-- (lib/close_undo.luau): no cache line or wake tick.
		local held = ctx.held ~= nil and agent ~= nil and ctx.held[agent.pane] ~= nil
		if agent ~= nil and key ~= nil and not held then
			local tier = tier_of[key]
			local open = agent.pane == ctx.ui.open
			if first_of[key] ~= nil and (first_of[key] :: number) > 1 then
				node.p.class = (node.p.class or "") .. " is-tier-start"
			end
			local left = Snooze.left(agent, now)
			-- A snoozed card is a needs-you card and draws its own line; so
			-- does a crew card (Crew.render), and a second child keyed
			-- `cache` makes Tern refuse the whole view ("duplicate child key").
			if tier == 0 and left ~= nil and not agent.snoozed then
				local line, cache_class = require("./v_card").cache_edge(agent, now)
				if line ~= nil then
					node.c = node.c or {}
					local has_line = false
					for _, child in node.c do
						if type(child) == "table" and child.p ~= nil and child.p.key == "cache" then
							has_line = true
							break
						end
					end
					if not has_line then
						table.insert(node.c, 1, line)
					end
					node.p.class = (node.p.class or "") .. " is-warm" .. cache_class
				end
			end
			if agent.snoozed then
				wake_tick(ctx, agent, node)
				if open and agent.crew == nil then
					-- Right under the header (`main`), whatever comes before it
					-- (the cache line at the `top` setting, a menu wrapper).
					node.c = node.c or {}
					local at = #node.c + 1
					for i, child in node.c do
						if type(child) == "table" and child.p ~= nil and child.p.key == "main" then
							at = i + 1
							break
						end
					end
					table.insert(node.c, at, Snooze.row(ctx, agent))
				end
			end
		end
		table.insert(out, node)
	end
	return out
end

-- The idle lane's rail, always shown in the agents view: a pip per card in
-- lane order, a gap before each tier's first; warm pips orange, past the
-- alert time red (no pulse); the open card's pip the accent as on every rail.
-- A card on its way out (a held close, a fold) has no pip, as on the other
-- rails (Model.settled).
function Snooze.idle_rail(ctx: C.ViewCtx, list: C.List): any?
	if ctx.ui.view ~= "agents" then
		return nil
	end
	local tiers = Snooze.tiers(list, ctx.now)
	if #tiers == 0 then
		return nil
	end
	local kids: { any } = {}
	for ti, tier in tiers do
		local shown = 0
		for _, agent in tier.agents do
			local open = agent.pane == ctx.ui.open
			if ctx.leaving == nil or not ctx.leaving[agent.pane] or open then
				shown += 1
				local near = Snooze.alert_s(ctx, agent)
				local left = Snooze.left(agent, ctx.now)
				local tone = if left == nil then "mute" elseif left <= near then "due" else "warm"
				table.insert(kids, U.el("button", {
					key = "s" .. agent.pane,
					class = "ar-rail-pip is-t-" .. tone .. (if open then " is-open" else "") .. (if shown == 1 and ti > 1 then " is-tier-start" else ""),
					title = agent.title .. (if left ~= nil then " · cache " .. tostring(math.ceil(left / 60)) .. "m" else ""),
					actions = if open then nil else { click = "head=" .. agent.pane },
				}, { U.div("ar-rail-bar", nil, "bar") }))
			end
		end
	end
	if #kids == 0 then
		return nil
	end
	return U.div("ar-rail is-idle", kids, "rail")
end

-- Whether a card's cache is known to be cold (its deadline passed, or the
-- cache says so).
local function cold(agent: C.Agent, now: number): boolean
	local cache = agent.cache
	if cache == nil then
		return false
	end
	return (cache.deadline ~= nil and cache.deadline <= now) or (cache.deadline == nil and cache.tone == "cold")
end

-- The cards to wake into the queue: a snoozed card whose cache reached its
-- wake time, or went cold before it could (a snooze from before 0.83.0, or a
-- roster that was not running at the time: user, 2026-11-10, of a snoozed
-- card with no cache line and a grey pip, "can we always keep the cache line
-- with the warm row?"), always; a card marked done, with `snooze_return` at
-- `back`. Once per spell: `woken` holds pane -> the spell's `since`, which the
-- caller records once the wake went out (a wake refused while the list is
-- stale is tried again; 0.83.3).
function Snooze.to_wake(ctx: C.ViewCtx, woken: { [number]: number }): { number }
	local out: { number } = {}
	local list = ctx.list
	if list == nil then
		return out
	end
	local back = ctx.settings.snooze_return == "back"
	for _, agent in list.agents do
		local due = Snooze.due(ctx, agent) or (agent.snoozed == true and cold(agent, ctx.now))
		if agent.dismissed and agent.lane == "idle" and (agent.snoozed or back) and woken[agent.pane] ~= agent.since and due then
			table.insert(out, agent.pane)
		end
	end
	return out
end

return Snooze
