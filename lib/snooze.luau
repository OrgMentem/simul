--!strict
-- Snooze and the idle lane's tiers (0.79.0; user, 2026-11-10, after six
-- prototype rounds on branch prototype/sideline: "smart sorting on the idle
-- queue", "We don't want a new primitive, so we'll use the red rails and the
-- cache indicator line", "snooze it is"). 0.83.0, from the tier-nav
-- prototype (design B; user, 2026-11-10: "the header is above the scrollable
-- sphere in the idle lane, and the user cant up/down smoothly between all cards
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
-- cards), then cold, each with the card put down last first (Model.lane). A parked
-- agent that is idle sits here too (0.133.0). There are no caption rows and
-- no tier tags (0.106.0;
-- user, 2026-11-13: "remove the warm/cold badges from Simul card headers"):
-- the cache line and the rail say the tier: the warm pips sit in a sleeve
-- (lib/rail_tiers.luau, 0.392.0). `J` / `K` step to the next tier's first card or back
-- to a tier's first card.

local C = require("./contracts")
local Idle = require("./idle")
local Model = require("./model")
local RailTiers = require("./rail_tiers")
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

-- Seconds of cache left at a wake time of `minutes`, never after omp's idle
-- compaction.
local function wake_s(minutes: string, agent: C.Agent): number
	local chosen = (tonumber(minutes) or 5) * 60
	local floor = Snooze.floor_s(agent)
	return if floor ~= nil then math.max(chosen, floor) else chosen
end

-- A card's wake (or alert) time in seconds of cache left: a snoozed card's
-- own, else the setting's; never after omp's idle compaction.
function Snooze.alert_s(ctx: C.ViewCtx, agent: C.Agent): number
	return wake_s(alert_min(ctx, agent), agent)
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

-- A crew snooze (user, 2026-12-06, "build B"): Snooze on a crew
-- card snoozes each member that needs you, each with its own wake time, so
-- the card leaves Needs you once none is left there. Only a warm member
-- wakes the crew; when one does, every snoozed member wakes with it
-- (Snooze.to_wake), and the card comes back whole. A crew whose members that
-- need you are all cold is not snoozed, as a cold card is not.
--
-- Each member's snooze is its own action, and the members of one crew can
-- sit in different windows, so the snoozes land one by one: a crew counts as
-- out of warm members only once none of them needs you any more, so a cold
-- member's snooze that lands before a warm one's wakes nothing.

-- The crew `agent` is a member of, or nil.
local function crew_of(list: C.List?, agent: C.Agent): C.Crew?
	if list == nil or agent.crew == nil then
		return nil
	end
	for _, crew in list.crews or {} do
		if crew.root == agent.crew then
			return crew
		end
	end
	return nil
end

-- An agent's own lane: a crew's root stands in its crew's lane (lib/links.luau).
local function own_lane(agent: C.Agent): C.Lane
	return agent.own_lane or agent.lane
end

-- Whether one agent's cache has more than the shortest wake time left (user,
-- 2026-11-10: "there's no point snoozing cold cards"), and more than its
-- wake before omp's idle compaction: such a snooze would wake at once.
local function warm_enough(agent: C.Agent, now: number): boolean
	local left = Snooze.left(agent, now)
	local least = math.max((tonumber(ALERTS[1]) :: number) * 60, Snooze.floor_s(agent) or 0)
	return left ~= nil and left > least
end

-- The agents a snooze of `agent`'s card takes, the warmest first (a crew's
-- warm members go before its cold ones, so a cold one never waits snoozed
-- alone: Snooze.to_wake). Empty when the card cannot be snoozed: also while it,
-- or a member of its crew, waits for you in the middle of its turn. Such a
-- request keeps no wake time, so its card would not come back.
function Snooze.targets(list: C.List?, agent: C.Agent, now: number): { C.Agent }
	if agent.crew == nil then
		return if agent.lane == "needs" and Model.mid_turn(agent) == nil and warm_enough(agent, now) then { agent } else {}
	end
	local crew = crew_of(list, agent)
	if list == nil or crew == nil or crew.lane ~= "needs" then
		return {}
	end
	local out: { C.Agent } = {}
	local warm = false
	for _, pane in crew.needs do
		local member = Model.by_pane(list.agents, pane)
		if member ~= nil and own_lane(member) == "needs" then
			if Model.mid_turn(member) ~= nil then
				return {}
			end
			table.insert(out, member)
			warm = warm or warm_enough(member, now)
		end
	end
	if not warm then
		return {}
	end
	table.sort(out, function(a, b)
		return (Snooze.left(a, now) or -1) > (Snooze.left(b, now) or -1)
	end)
	return out
end

-- Whether `agent`'s card can be snoozed. A crew member's needs `list`.
function Snooze.can(agent: C.Agent, now: number, list: C.List?): boolean
	return #Snooze.targets(list, agent, now) > 0
end

-- The snoozed agents a wake of `agent`'s card takes back: its own, or its
-- crew's snoozed members.
function Snooze.snoozed_in(list: C.List?, agent: C.Agent): { C.Agent }
	local crew = crew_of(list, agent)
	if list == nil or crew == nil then
		return if agent.snoozed then { agent } else {}
	end
	local out: { C.Agent } = {}
	for _, pane in crew.members do
		local member = Model.by_pane(list.agents, pane)
		if member ~= nil and member.snoozed then
			table.insert(out, member)
		end
	end
	return out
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
function Snooze.corner(ctx: C.ViewCtx, agent: C.Agent, corner: { any }): { any }
	if not agent.snoozed and own_lane(agent) == "needs" and Snooze.can(agent, ctx.now, ctx.list) then
		local title = if agent.crew ~= nil then "Snooze the crew (s)" else "Snooze (s)"
		local value = require("./shown").snooze(agent, Snooze.targets(ctx.list, agent, ctx.now))
		table.insert(corner, 1, U.ibutton("snooze", "moon", title, "snooze=" .. value, "ar-card-x is-snooze ar-press"))
	end
	return corner
end

-- Whether the idle lane holds a card past its alert time.
local function any_due(ctx: C.ViewCtx, list: C.List): boolean
	for _, agent in Model.lane(list, "idle") do
		if Snooze.due(ctx, Model.idle_face(list, agent, ctx.now)) then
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
	for _, agent in Model.lane(list, "idle", now) do
		local n = Model.idle_tier(Model.idle_face(list, agent, now), now)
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

-- The tiers without the cards in `held` (closes that wait for their undo
-- time). The whole list sorts first: a held crew member still sets its
-- card's place on screen.
local function open_tiers(list: C.List, now: number, held: { [number]: any }?): { Tier }
	local tiers = Snooze.tiers(list, now)
	if held == nil then
		return tiers
	end
	local out: { Tier } = {}
	for _, tier in tiers do
		local kept: { C.Agent } = {}
		for _, agent in tier.agents do
			if held[agent.pane] == nil then
				table.insert(kept, agent)
			end
		end
		if #kept > 0 then
			table.insert(out, { n = tier.n, agents = kept })
		end
	end
	return out
end

-- `J`: the next tier's first card; `K`: the first card of this tier, or, on
-- it, of the tier before. From `pane` (the open card, else the cursor),
-- never to a card in `held`; nil at the end.
function Snooze.jump(list: C.List, now: number, pane: number?, down: boolean, held: { [number]: any }?): number?
	local tiers = open_tiers(list, now, held)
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

-- The last tier's first card not in `held`: `K` from the line under the tiers.
function Snooze.last(list: C.List, now: number, held: { [number]: any }?): number?
	local tiers = open_tiers(list, now, held)
	return if #tiers > 0 then tiers[#tiers].agents[1].pane else nil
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
	-- A floor below the shortest chip replaces no wake time.
	local floor_min = if floor ~= nil and floor >= (tonumber(ALERTS[1]) :: number) * 60 then math.floor(floor / 60) else nil
	local under = floor_min ~= nil and (tonumber(m) or 5) <= floor_min
	local chips: { any } = {}
	if floor_min ~= nil then
		local cache = agent.cache
		local at = if cache ~= nil then cache.compacts_at else nil
		local deadline = if cache ~= nil then cache.deadline else nil
		local before = if at ~= nil and deadline ~= nil then math.floor((deadline - at) / 60) else floor_min
		table.insert(chips, U.el("button", {
			key = "floor",
			class = "ar-wake-chip ar-press is-floor" .. (if under then " is-on" else ""),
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
				class = "ar-wake-chip ar-press" .. (if n == m then " is-on" else "") .. (if n == default then " is-default" else ""),
				title = "Wake " .. n .. " min before the cache goes cold" .. (if n == default then " (the default, in settings)" else ""),
				actions = { click = "snooze-alert=" .. agent.pane .. ":" .. n },
			}, { U.text("ar-wake-chip-t", n, "t") }))
		end
	end
	local wake_s = Snooze.alert_s(ctx, agent)
	local when = if left ~= nil
		then (if left - wake_s < 60 then "Wakes now" else "Wakes in " .. Model.age(left - wake_s)) .. ", " .. math.floor(wake_s / 60) .. " min before its cache goes cold"
			.. (if under then ", before omp compacts it" else "")
		else "Its cache is cold: it wakes when its state changes"
	return U.div("ar-wake", {
		U.el("span", { key = "moon", class = "ar-wake-i", title = when }, { U.icon("moon") }),
		U.text("ar-wake-l", "Wake", "l"),
		U.div("ar-wake-seg", chips, "when"),
		U.text("ar-wake-l", "Min before cold", "l2"),
	}, "wake")
end

-- The wake point on a snoozed card's cache line `line`: a tick where its last
-- N minutes begin (the line drains to the left; 5 % steps, Model.width_class).
-- The card puts it there as it draws the line (Card.member, Crew.card).
function Snooze.tick(ctx: C.ViewCtx, agent: C.Agent, line: any)
	local ttl = if agent.cache ~= nil then agent.cache.ttl else nil
	if ttl ~= nil and ttl > 0 then
		-- The tick sits on the cache line (lanes.css `has-wake`).
		line.p.class ..= " has-wake"
		line.c = line.c or {}
		table.insert(line.c, U.div("ar-wake-tick " .. Model.width_class(Snooze.alert_s(ctx, agent) / ttl), nil, "tick"))
	end
end

-- The panes of the idle tiers' first cards after the first tier: each draws a
-- firmer top edge (`is-tier-start`, Card.finish).
function Snooze.tier_starts(list: C.List, now: number): { [number]: boolean }
	local out: { [number]: boolean } = {}
	for ti, tier in Snooze.tiers(list, now) do
		local first = tier.agents[1]
		if ti > 1 and first ~= nil then
			out[first.pane] = true
		end
	end
	return out
end

-- The idle lane's rail, always shown in the agents view: a pip per card in
-- lane order, the warm tier's in a sleeve (lib/rail_tiers.luau); warm pips orange, past the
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
	local rows: { { agent: C.Agent, open: boolean, tone: string, left: number? } } = {}
	local warms: { boolean } = {}
	for _, tier in tiers do
		for _, agent in tier.agents do
			local open = agent.pane == ctx.ui.open
			if ctx.leaving == nil or not ctx.leaving[agent.pane] or open then
				local face = Model.idle_face(list, agent, ctx.now)
				local near = Snooze.alert_s(ctx, face)
				local left = Snooze.left(face, ctx.now)
				local tone = if left == nil then "mute" elseif left <= near then "due" else "warm"
				table.insert(rows, { agent = agent, open = open, tone = tone, left = left })
				-- The sleeve holds the pips with cache left, the warm and due
				-- ones: a snoozed card whose cache ran out (or is unknown)
				-- stays in its tier but out of the sleeve.
				table.insert(warms, left ~= nil)
			end
		end
	end
	local kids: { any } = {}
	for i, row in rows do
		local agent = row.agent
		local left = row.left
		local title = agent.title .. (if left ~= nil then " · cache " .. tostring(math.ceil(left / 60)) .. "m" else "")
		table.insert(kids, U.el("button", {
			key = "s" .. agent.pane,
			class = "ar-rail-pip is-t-" .. row.tone .. (if row.open then " is-open" else "") .. RailTiers.classes(warms, i),
			title = title,
			attrs = { ["aria-label"] = title, ["aria-pressed"] = tostring(row.open) },
			actions = if row.open then nil else { click = "head=" .. agent.pane },
		}, RailTiers.kids(warms[i], U.div("ar-rail-bar", nil, "bar"))))
	end
	if #kids == 0 then
		return nil
	end
	return U.div("ar-rail is-idle", kids, "rail")
end

-- Unlike the idle lane's alert (Snooze.due), a wake stays due if the roster
-- missed the whole alert interval. Use the planned timer, never the time
-- the summary was written: a draft can delay that write.
local function before_wake(agent: C.Agent, at: number, minutes: string): boolean
	local cache = agent.cache
	if cache == nil then return false end
	if cache.deadline ~= nil then return at < cache.deadline - wake_s(minutes, agent) end
	local deadline = cache.undo_until
	local floor = Idle.wake_floor(cache.compacts_at, deadline)
	if deadline == nil or floor == nil then return false end
	return at < deadline - math.max((tonumber(minutes) or 5) * 60, floor)
end

local function wake_due(ctx: C.ViewCtx, agent: C.Agent): boolean
	local cache = agent.cache
	if cache == nil then return false end
	if cache.deadline == nil then
		return cache.tone == "cold" and (agent.snoozed == true or (cache.compacts_at ~= nil and cache.undo_until ~= nil))
	end
	return ctx.now >= cache.deadline - Snooze.alert_s(ctx, agent)
end

-- Whether a card marked done was dismissed before its cache reached its wake
-- time, the moment `snooze_return` at `back` returns it at. One dismissed at
-- or after that moment, also again after it came back, stays done (user,
-- 2026-12-11: "i dismissed the REsET session twice but keeps coming back to
-- needs you?": each dismissal in its last 10 minutes came back at once). The
-- wake time is the one of the `snooze_alert` setting at the dismissal
-- (`dismissed_alert`), so a later change of the setting moves the return, not
-- the verdict. A dismissal stored without its time (before 0.378.3) counts as
-- before.
local function dismissed_before_wake(ctx: C.ViewCtx, agent: C.Agent): boolean
	local at = agent.dismissed_at
	return at == nil or before_wake(agent, at, agent.dismissed_alert or alert_min(ctx, agent))
end

-- The cards to wake into the queue: a snoozed card whose cache reached its
-- wake time, or went cold before it could (a snooze from before 0.83.0, or a
-- roster that was not running at the time: user, 2026-11-10, of a snoozed
-- card with no cache line and a grey pip, "can we always keep the cache line
-- with the warm row?"), always; a card marked done before that time, with
-- `snooze_return` at `back` (`dismissed_before_wake`). Once per spell: `woken`
-- holds pane -> the spell's `since`, which the caller records once the wake
-- went out (a wake refused while the list is stale is tried again; 0.83.3).
--
-- A crew's snoozed members wake by snooze group (Snooze.crew_wakes).
-- `waking`, the caller's, holds the groups whose wake has begun
-- (Snooze.group_key), so a member whose wake did not go out (a full outbox)
-- still wakes on a later pass.
function Snooze.to_wake(ctx: C.ViewCtx, woken: { [number]: number }, waking: { [string]: boolean }?, marks: any?): { number }
	local out: { number } = {}
	local list = ctx.list
	if list == nil then
		return out
	end
	local group_due: { [string]: boolean } = {}
	for _, crew in list.crews or {} do
		for key, due in Snooze.crew_wakes(ctx, list, crew, marks) do
			local at = tostring(crew.root) .. "/" .. key
			group_due[at] = due or (waking ~= nil and waking[at] == true)
		end
	end
	if waking ~= nil then
		-- A group none of whose members is snoozed any more is done waking.
		for at in waking do
			if group_due[at] == nil then
				waking[at] = nil
			end
		end
	end
	local back = ctx.settings.snooze_return == "back"
	for _, agent in list.agents do
		local fresh = woken[agent.pane] ~= agent.since
		if agent.crew ~= nil and agent.snoozed then
			if fresh and agent.dismissed and own_lane(agent) == "idle" and group_due[Snooze.group_key(agent)] then
				table.insert(out, agent.pane)
			end
			continue
		end
		if fresh and agent.dismissed and own_lane(agent) == "idle"
			and (agent.snoozed or (back and dismissed_before_wake(ctx, agent))) and wake_due(ctx, agent) then
			table.insert(out, agent.pane)
		end
	end
	return out
end

-- A snoozed crew member's group, as `to_wake`'s `waking` keys it: its crew's
-- root and its snooze group ("" for a snooze without one).
function Snooze.group_key(agent: C.Agent): string
	return tostring(agent.crew) .. "/" .. (agent.snooze_group or "")
end

type Group = { warm: boolean, due: boolean, earliest: number, targets: { [number]: boolean } }

-- Whether each snooze group of a crew's snoozed members wakes now, by group
-- id ("" for snoozes without one); empty when no member is snoozed. A group
-- wakes:
-- - when one of its warm members reaches its wake time;
-- - when one of its members woke (by hand, or a wake that went out before
--   this roster's), so the others come back with it;
-- - when a member needs you on a need that began after the group's snooze
--   (the card is back, so it comes back whole);
-- - when none of its members is warm any more and none is still to be
--   snoozed. Each member's snooze is its own action, maybe in another
--   window, so a cold member's snooze can land long before a warm one's; a
--   member of the group that still needs you on a need from before the snooze
--   is on its way until its action expires (TIME.action_expiry_s). A member
--   outside the group (one Focus hid) holds nothing up.
-- A member that was not warm enough to snooze on its own when it was snoozed
-- (it rode along with a warmer one) counts as cold: its wake time can already
-- have passed. A snooze that lands after its group came back is dropped
-- (window dismiss_agent).
function Snooze.crew_wakes(ctx: C.ViewCtx, list: C.List, crew: C.Crew, marks: any?): { [string]: boolean }
	local groups: { [string]: Group } = {}
	local sleeping: { [number]: boolean } = {}
	for _, pane in crew.members do
		local member = Model.by_pane(list.agents, pane)
		if member ~= nil and member.dismissed and member.snoozed and own_lane(member) == "idle" then
			sleeping[pane] = true
			local key = member.snooze_group or ""
			local g = groups[key]
			if g == nil then
				g = { warm = false, due = false, earliest = math.huge, targets = {} }
				groups[key] = g
			end
			local at = member.snoozed_at
			if at ~= nil then
				g.earliest = math.min(g.earliest, at)
			end
			for _, target in member.snooze_panes or {} do
				g.targets[target] = true
			end
			-- Only a member warm enough at snooze can trigger a missed wake.
			-- For older snoozes with no timestamp, count only a still-warm cache.
			local eligible = if at ~= nil then before_wake(member, at, ALERTS[1]) else Snooze.left(member, ctx.now) ~= nil
			if eligible then
				g.warm = true
				g.due = g.due or wake_due(ctx, member)
			end
		end
	end
	local out: { [string]: boolean } = {}
	for key, g in groups do
		-- A group a member woke with (`marks`: Contracts.CREW_WOKE_KEY, which
		-- outlasts that member's spell) is back.
		local woke = key ~= "" and type(marks) == "table" and type(marks[key]) == "number"
		local wakes, landing = g.due or woke, false
		local fresh = g.earliest ~= math.huge and ctx.now - g.earliest < C.TIME.action_expiry_s
		for _, pane in crew.members do
			local member = Model.by_pane(list.agents, pane)
			if wakes or member == nil or sleeping[pane] then
				continue
			end
			if key ~= "" and member.woke_group == key then
				wakes = true
			elseif not member.dismissed and own_lane(member) == "needs" then
				-- A later member's snooze may land after this new need.
				if g.earliest == math.huge or member.since > g.earliest then
					wakes = true
				end
				landing = landing or (fresh and g.targets[pane] == true)
			end
		end
		out[key] = wakes or (not g.warm and not landing)
	end
	return out
end

return Snooze
