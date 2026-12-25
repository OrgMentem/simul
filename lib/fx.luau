--!strict
-- What the roster marks for an animation that plays once (user, 2026-11-09,
-- C11: feedback is motion on an icon, not a notice). Stamps (tern.now() ms)
-- say what happened a moment ago; the view draws a one-shot class for each
-- while it is fresh (ctx.copied, ctx.started), and one render a moment later
-- drops the class, so a reload or an ordinary render plays nothing. It sits
-- in a module because roster.luau holds nearly all the top-level locals Luau
-- allows a file; its callers `require` it inside the function that needs it.

local Model = require("./model")

local Fx = {}

-- How long each mark is drawn: the copy's check pops and fades inside
-- COPIED_MS (cards.css `ar-copied`); a started agent's card drops in once.
Fx.COPIED_MS = 1800
Fx.STARTED_MS = 2500
-- How long the drop-in itself plays (cards.css `ar-g`, 320 ms): the
-- lanes' layout transition waits for it (lib/v_lanes.luau `hand_motion`).
Fx.DROP_MS = 340
-- How long a started agent may take to show in the list before its drop-in
-- is forgotten.
local STARTING_MS = 30000

-- One render after `ms`, so the class of a one-shot animation leaves its node
-- when the moment is over.
function Fx.render_later(roster: any, ms: number)
	tern.timer(ms, function()
		pcall(function()
			roster.cx:render()
		end)
	end)
end

-- A copy came from the row `origin` ("a<pane>" card or line, "g<pane>"
-- background row, "p<box>" project card, "s<box>" its past session line,
-- "q<pane>" the copy button under a card's prompt).
function Fx.copied(roster: any, origin: string)
	roster.copied_at[origin] = tern.now()
	Fx.render_later(roster, Fx.COPIED_MS + 100)
end

-- A menu entry's value is `<origin>|<text>` (lib/menus.luau); returns the
-- origin (nil for a bare value) and the text.
function Fx.origin(value: string): (string?, string)
	local origin, text = string.match(value, "^(%w+)|(.*)$")
	if origin ~= nil then
		return origin, text :: string
	end
	return nil, value
end

-- The new-agent form started `pane`: its card drops in once the list shows it
-- (in whatever lane it lands), at once when the list has it already. Here and in
-- `listed`: true for an agent that shows no card, as the shown spheres hide it.
function Fx.started(roster: any, pane: number): boolean
	if Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) ~= nil then
		roster.started_at[pane] = tern.now()
		Fx.render_later(roster, Fx.STARTED_MS + 100)
		return require("./focus_view").hidden(roster, pane)
	end
	roster.starting[pane] = tern.now()
	return false
end

-- A new list arrived (roster.luau `adopt`): a started agent that shows in it
-- for the first time drops in; one that never showed is forgotten.
function Fx.listed(roster: any, list: any): boolean
	if next(roster.starting) == nil then
		return false
	end
	local hidden = false
	local now = tern.now() :: number
	for _, agent in list.agents do
		if roster.starting[agent.pane] ~= nil then
			roster.starting[agent.pane] = nil
			roster.started_at[agent.pane] = now
			hidden = require("./focus_view").hidden(roster, agent.pane) or hidden
			Fx.render_later(roster, Fx.STARTED_MS + 100)
		end
	end
	for pane, at in roster.starting do
		if now - at > STARTING_MS then
			roster.starting[pane] = nil
		end
	end
	return hidden
end

local function live(stamps: { [any]: number }, ms: number): { [any]: boolean }?
	local now = tern.now() :: number
	local out: { [any]: boolean }? = nil
	for key, at in stamps do
		if now - at > ms then
			stamps[key] = nil
		else
			local found = out or {}
			found[key] = true
			out = found
		end
	end
	return out
end

-- The stamps (not just a flag) of the fresh ones: the mark's key follows the
-- stamp, so a second copy on the same row restarts the pop.
local function stamps_live(stamps: { [any]: number }, ms: number): { [any]: number }?
	local now = tern.now() :: number
	local out: { [any]: number }? = nil
	for key, at in stamps do
		if now - at > ms then
			stamps[key] = nil
		else
			local found = out or {}
			found[key] = at
			out = found
		end
	end
	return out
end

-- Sets ctx.copied, ctx.started and ctx.dropping from the stamps; the old
-- ones go.
function Fx.view(roster: any, ctx: any)
	ctx.copied = stamps_live(roster.copied_at, Fx.COPIED_MS)
	ctx.started = live(roster.started_at, Fx.STARTED_MS)
	ctx.dropping = live(roster.started_at, Fx.DROP_MS)
end

return Fx
