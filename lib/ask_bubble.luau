--!strict
-- The ask tray's motion (user, 2026-11-17, prototype ask-emerge A with
-- grow): a tap on the quick row's ask button grows the tray out of the
-- button as a speech bubble, and the context line rides up with it; a
-- second tap shrinks it back into the button.
--
-- Height does not animate in Tern, so the card must not reflow while the
-- bubble moves ("why accept those limits?"). For the motion's length the
-- line, a btw answer and the bubble draw as an overlay over the reply's foot
-- (Bubble.lift) that keeps the room the closed layout had; then the card
-- draws its plain layout, which looks the same (the reply keeps its scroll
-- top). A closing bubble draws on, shrinking, until its timer ends.
-- Styles: cards.css, "The ask bubble".

local require = require("./once")(function(path: string): any return (require(path)) end)
local Bubble = {}

local OPEN_MS, CLOSE_MS = 300, 220

-- Per pane, in this window: the motion running and its token (a later tap
-- takes over from an earlier one's timer).
local phases: { [number]: { name: string, token: number } } = {}
local token = 0

-- "opening", "closing" or nil.
function Bubble.phase(pane: number): string?
	local ph = phases[pane]
	return if ph ~= nil then ph.name else nil
end

-- Before the ask button's act (`ask-tray`) changes the tray: which way it
-- goes, and the timer that ends the motion and draws the card again. `st`:
-- the pane's ask state as Asks.state keeps it (nil when none yet).
function Bubble.toggle(pane: number, st: any?, render: () -> ())
	local hidden = st == nil or st.folded ~= false or st.auto == true
	token += 1
	local mine = token
	phases[pane] = { name = if hidden then "opening" else "closing", token = mine }
	tern.timer(if hidden then OPEN_MS else CLOSE_MS, function()
		local ph = phases[pane]
		if ph ~= nil and ph.token == mine then
			phases[pane] = nil
			render()
		end
	end)
end

-- Whether a tray node shows (open, or closing).
function Bubble.shown(tray: any): boolean
	local c = (tray.p and tray.p.class) or ""
	return string.find(c, "is-folded", 1, true) == nil and string.find(c, "is-auto", 1, true) == nil
end

-- Marks the quick row's ask button while the bubble is open.
function Bubble.mark(quick: any?, tray: any)
	local c = (tray.p and tray.p.class) or ""
	if quick == nil or not Bubble.shown(tray) or string.find(c, "is-closing", 1, true) ~= nil then
		return
	end
	for _, kid in quick.c or {} do
		if kid.p ~= nil and kid.p.key == "asks" then
			kid.p.class = (kid.p.class or "") .. " is-open"
		end
	end
end

-- A node's copy, for the spacer (the same keys under another parent).
local function copy(n: any): any
	if type(n) ~= "table" then
		return n
	end
	local c = {}
	for k, v in n do
		c[k] = copy(v)
	end
	return c
end

-- On a card with a tray, the card's children from the context line to the
-- bubble always become one wrapper (after CompactSheet.decorate, which looks for
-- the line at the card's top level), so the line keeps its place in the
-- tree: moved to another parent, Tern would draw it anew and its fill would
-- grow in from nothing, and no style stops that (user, 2026-11-17: "stop
-- the ctx line reanimating on open"). At rest the wrapper lays them out as
-- the card would; while the bubble opens or closes it is an overlay:
--   lift (in the card's flow, the room the line and a btw answer had)
--     spacer  hidden copies of the line and the btw answer, only for the
--             motion: keeps the room
--     holder  absolute, its foot on lift's foot, as tall as the bubble
--       rail  absolute, the holder's height, the card's colour: it slides
--             up by its own height (the bubble's), carrying
--         head  the real line and btw answer, just above the rail
--       the bubble
-- The rail covers the reply from the line down as it rises; below the
-- bubble's foot the quick row and the field draw over it. Styles:
-- cards.css, "The line, a btw answer and the bubble".
-- Per pane: whether the card's last drawing wrapped its line (ctx_path).
local lifted: { [number]: boolean } = {}

function Bubble.lift(out: { any }, pane: number)
	lifted[pane] = false
	local at_ctx, at_tray: number? = nil, nil
	for i, node in out do
		local p = node.p or {}
		if p.key == "ctx" then
			at_ctx = i
		elseif p.key == "asks" then
			at_tray = i
		end
	end
	if at_ctx == nil or at_tray == nil or (at_tray :: number) < at_ctx then
		return
	end
	-- Only the line and a btw answer ride; anything else between them (the
	-- compaction hit's anchor, CompactSheet.decorate) stays the card's child,
	-- as its styles measure against the card.
	local tray = table.remove(out, at_tray :: number)
	local head: { any } = {}
	local i = at_ctx :: number
	while i < (at_tray :: number) and out[i] ~= nil do
		local key = (out[i].p or {}).key
		if key == "ctx" or key == "btw" then
			table.insert(head, table.remove(out, i))
			at_tray = (at_tray :: number) - 1
		else
			i += 1
		end
	end
	local c = tray.p.class or ""
	local phase = if not Bubble.shown(tray) then nil
		elseif string.find(c, "is-opening", 1, true) then "is-opening"
		elseif string.find(c, "is-closing", 1, true) then "is-closing"
		else nil
	local U = require("./ui")
	local kids: { any } = {}
	if phase ~= nil then
		local spacer: { any } = {}
		for _, n in head do
			table.insert(spacer, copy(n))
		end
		table.insert(kids, U.div("ar-mk-spacer", spacer, "spacer"))
	end
	table.insert(kids, U.div("ar-mk-holder", {
		U.div("ar-mk-rail", { U.div("ar-mk-head", head, "head") }, "rail"),
		tray,
	}, "holder"))
	table.insert(out, at_ctx, U.div("ar-mk-lift" .. (if phase ~= nil then " " .. phase else ""), kids, "lift"))
	lifted[pane] = true
end

-- The context line's node path under the open card's path `card`, as the
-- card last drew it (render_main draws the cards before the roster's layer
-- asks): inside the wrapper (Bubble.lift), else the card's child.
function Bubble.ctx_path(card: string, pane: number): string
	return if lifted[pane] then card .. ".lift.holder.rail.head.ctx" else card .. ".ctx"
end

return Bubble
