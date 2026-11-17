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
-- Designs (prototype bar, `[` `]`; kv `proto_emerge`):
--   now     today's tray: a "N questions:" head row, a kind chip and
--           "Optional" in each request's row; the ask button on a phone only
--   emerge  (A) on every screen the ask button is the fold: the tray has no
--           head row and grows out of the button as a speech bubble whose
--           tail points at it; each request's kind (with its number when
--           there are several) sits on its box's top-left edge; no
--           "Optional"
-- Gated by the classes `is-emerge` (tray) and `is-em` (quick row), emerge.css.

local U = require("../../lib/ui")
local Bar = require("./protobar")

local P = {}

Bar.setup({ name = "ask-emerge", kv = "proto_emerge", default = "emerge", designs = {
	{ key = "now", letter = "0", label = "today" },
	{ key = "emerge", letter = "A", label = "Speech bubble" },
} })

-- Off where Tern has no kv (the unit tests).
function P.on(): boolean
	local ok, d = pcall(Bar.design)
	return ok and d == "emerge"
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
	quick.p.class = (quick.p.class or "") .. " is-em"
	if not open then return end
	for _, kid in quick.c or {} do
		if kid.p ~= nil and kid.p.key == "asks" then
			kid.p.class = (kid.p.class or "") .. " is-em-open"
		end
	end
end

return P
