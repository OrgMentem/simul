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

-- The tray's classes for the bubble and animation shown.
function P.tray_class(): string
	local _, d = pcall(Bar.design)
	local ok, m = pcall(Bar.second)
	return " is-emerge is-em-" .. tostring(d) .. " is-em-m-" .. (if ok and m ~= nil then m else "grow")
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

-- The context line rides up with the open bubble (round 4, the user: "the
-- ctx line should animate up with it"): the line and the bubble go into one
-- wrapper that slides up by the bubble's height while the bubble grows
-- (emerge.css `.ar-em-lift`). Runs after VCold.decorate, which looks for the
-- line at the top of the card. Only while the bubble is open: a mark's
-- pop-out hangs from the line's path, and it opens with the bubble hidden.
function P.lift(out: { any })
	local at_ctx, at_tray: number? = nil, nil
	for i, node in out do
		local p = node.p or {}
		if p.key == "ctx" then at_ctx = i end
		if p.key == "asks" and string.find(p.class or "", "is-emerge", 1, true)
			and not string.find(p.class, "is-folded", 1, true) and not string.find(p.class, "is-auto", 1, true) then
			at_tray = i
		end
	end
	if at_ctx == nil or at_tray == nil or (at_tray :: number) < at_ctx then return end
	local kids: { any } = {}
	for _ = at_ctx, at_tray :: number do
		table.insert(kids, table.remove(out, at_ctx))
	end
	table.insert(out, at_ctx, U.div("ar-em-lift", kids, "emlift"))
end

return P
