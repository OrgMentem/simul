--!strict
-- PROTOTYPE (ask-emerge; throwaway; branch prototype/ask-emerge).
--
-- Ask (user, 2026-11-17, a phone shot of the open ask tray): "show the
-- panel emerge from the button, no '1 question' row (reclaim that vertical
-- row). move the kind pill top left onto the border and delete the
-- 'optional' pill - the question text will then be full width". Round 2:
-- "cant it connect to the button like a speech bubble? and why different on
-- mac? the numbered button is the open/close fold".
--
-- Round 3: "Next ›" joins "Your call on all" at the bubble's foot; variants
-- of the bubble (designs) and of the animation (second axis).
--
-- Designs (prototype bar, `[` `]`; kv `proto_emerge`):
--   now      today's tray: a "N questions:" head row, a kind chip and
--            "Optional" in each request's row; the ask button on a phone only
--   tail     (A) a speech bubble whose pointed tail touches the button
--   stem     (B) a neck as wide as the button's middle joins the bubble's
--            foot to the button, which takes the bubble's edge colour
--   thought  (C) two dots of falling size lead from the bubble to the button
-- Every bubble: the ask button is the fold on every screen; no head row (its
-- links sit at the foot); each request's kind (with its number when there
-- are several) sits on its box's top-left edge; no "Optional".
-- Animation (second axis, `-` `=`; kv `proto_emerge_anim`):
--   grow    (a) scales up out of the button, a soft spring
--   pop     (b) the same, faster, with an overshoot
--   unfurl  (c) unrolls upward from its foot
--   rise    (d) fades in and slides up a little; no scale
-- Gated by the classes `is-emerge is-em-<design> is-em-m-<animation>` (tray)
-- and `is-em` (quick row), emerge.css.

local U = require("../../lib/ui")
local Bar = require("./protobar")

local P = {}

Bar.setup({ name = "ask-emerge", kv = "proto_emerge", default = "tail", designs = {
	{ key = "now", letter = "0", label = "today" },
	{ key = "tail", letter = "A", label = "Tail" },
	{ key = "stem", letter = "B", label = "Stem" },
	{ key = "thought", letter = "C", label = "Thought dots" },
}, second = { name = "motion", kv = "proto_emerge_anim", default = "grow", designs = {
	{ key = "grow", letter = "a", label = "Grow" },
	{ key = "pop", letter = "b", label = "Pop" },
	{ key = "unfurl", letter = "c", label = "Unfurl" },
	{ key = "rise", letter = "d", label = "Rise" },
} } })

-- Off where Tern has no kv (the unit tests).
function P.on(): boolean
	local ok, d = pcall(Bar.design)
	return ok and d ~= nil and d ~= "now"
end

-- Opening and closing (round 5, the user: "why accept those limits?"). Height
-- does not animate in Tern, so the card must not reflow while the bubble
-- moves: for the length of the motion the line and the bubble draw as an
-- overlay over the reply's foot (P.lift), with the old layout's room kept;
-- then the card draws the plain layout, which looks the same. A closing
-- bubble draws on, shrinking, until its timer ends.
local OPEN_MS, CLOSE_MS = 300, 220
local phases: { [number]: { name: string, token: number } } = {}
local token = 0

function P.phase(pane: number): string?
	local ph = phases[pane]
	return if ph ~= nil then ph.name else nil
end

-- Before the ask button's act: which way it goes, and the timer that ends
-- the motion and draws the card again.
function P.toggle(roster: any, value: string?)
	local pane = tonumber(value)
	if pane == nil or not P.on() then return end
	local st = (roster.ui.asks or {})[tostring(pane)]
	local hidden = st == nil or st.folded ~= false or st.auto == true
	token += 1
	local mine = token
	phases[pane] = { name = if hidden then "opening" else "closing", token = mine }
	tern.timer(if hidden then OPEN_MS else CLOSE_MS, function()
		local ph = phases[pane]
		if ph ~= nil and ph.token == mine then
			phases[pane] = nil
			pcall(function() roster.cx:render() end)
		end
	end)
end

-- The tray's classes for the bubble, the animation and the motion's phase.
function P.tray_class(pane: number): string
	local _, d = pcall(Bar.design)
	local ok, m = pcall(Bar.second)
	local ph = P.phase(pane)
	return " is-emerge is-em-" .. tostring(d) .. " is-em-m-" .. (if ok and m ~= nil then m else "grow")
		.. (if ph ~= nil then " is-em-" .. ph else "")
end

function P.bar(roster: any): any
	return Bar.render(function() pcall(function() roster.cx:render() end) end)
end

function P.resized(roster: any)
	Bar.resized(function() pcall(function() roster.cx:render() end) end)
end

function P.key(roster: any, key: any): boolean
	if roster.ui.editing ~= nil or roster.ui.sheet ~= nil then return false end
	return Bar.key(key, function() pcall(function() roster.cx:render() end) end)
end

-- The kind chip on the box's edge: the number goes in it when the tray
-- lists several requests.
function P.edge_chip(chip: any, n: number, many: boolean): any
	if not many then return chip end
	return U.el("span", { key = "g", class = "ar-em-edge" }, { U.text("ar-em-n", tostring(n), "n"), chip })
end

-- Gates the quick row (its ask button shows on every screen) and marks the
-- button open while the tray shows.
function P.mark(quick: any, open: boolean)
	if quick == nil or quick.p == nil then return end
	local _, d = pcall(Bar.design)
	quick.p.class = (quick.p.class or "") .. " is-em is-em-" .. tostring(d)
	if not open then return end
	for _, kid in quick.c or {} do
		if kid.p ~= nil and kid.p.key == "asks" then
			kid.p.class = (kid.p.class or "") .. " is-em-open"
		end
	end
end

-- A node's copy, for the spacer (the same keys under another parent).
local function copy(n: any): any
	if type(n) ~= "table" then return n end
	local c = {}
	for k, v in n do c[k] = copy(v) end
	return c
end

-- While the bubble opens or closes (round 4, the user: "the ctx line should
-- animate up with it"; round 5: no reflow while it moves), runs after
-- VCold.decorate, which looks for the line at the top of the card:
--   emlift (in the card's flow, the room the line and a btw answer had)
--     spacer  hidden copies of the line and the btw answer: keeps the room
--     holder  absolute, its foot on emlift's foot, as tall as the bubble
--       rail  absolute, the holder's height, the card's colour: it slides
--             up by its own height (= the bubble's), carrying
--         head  the real line and btw answer, just above the rail
--       the bubble
-- The rail's colour covers the reply from the line down as it rises; the
-- part below the bubble's foot sits under the quick row and the field.
-- Outside the motion the card draws the plain layout, which looks the same.
function P.lift(out: { any })
	local at_ctx, at_tray: number? = nil, nil
	for i, node in out do
		local p = node.p or {}
		if p.key == "ctx" then at_ctx = i end
		local c = p.class or ""
		if p.key == "asks" and (string.find(c, "is-em-opening", 1, true) or string.find(c, "is-em-closing", 1, true))
			and not string.find(c, "is-folded", 1, true) and not string.find(c, "is-auto", 1, true) then
			at_tray = i
		end
	end
	if at_ctx == nil or at_tray == nil or (at_tray :: number) < at_ctx then return end
	local head: { any } = {}
	for _ = at_ctx, (at_tray :: number) - 1 do
		table.insert(head, table.remove(out, at_ctx))
	end
	local tray = table.remove(out, at_ctx)
	local spacer: { any } = {}
	for _, n in head do table.insert(spacer, copy(n)) end
	local phase = if string.find(tray.p.class, "is-em-opening", 1, true) then "is-em-opening" else "is-em-closing"
	table.insert(out, at_ctx, U.div("ar-em-lift " .. phase, {
		U.div("ar-em-spacer", spacer, "spacer"),
		U.div("ar-em-holder", {
			U.div("ar-em-rail", { U.div("ar-em-head", head, "head") }, "rail"),
			tray,
		}, "holder"),
	}, "emlift"))
end

return P
