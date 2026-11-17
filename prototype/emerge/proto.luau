--!strict
-- PROTOTYPE (ask-emerge; throwaway; branch prototype/ask-emerge).
--
-- Ask (user, 2026-11-17, a phone shot of the open ask tray): "show the
-- panel emerge from the button, no '1 question' row (reclaim that vertical
-- row). move the kind pill top left onto the border and delete the
-- 'optional' pill - the question text will then be full width".
--
-- Designs (prototype bar, `[` `]`; kv `proto_emerge`):
--   now     today's tray: a "N questions:" head row, a kind chip and
--           "Optional" in each request's row
--   emerge  (A) on a phone the tray has no head row and grows out of the
--           ask button (scale from its corner); the button shows it is
--           open; each request's kind (with its number when there are
--           several) sits on its box's top-left edge; no "Optional"
-- Gated by the class `is-emerge` (emerge.css).

local U = require("../../lib/ui")
local Bar = require("./protobar")

local P = {}

Bar.setup({ name = "ask-emerge", kv = "proto_emerge", default = "emerge", designs = {
	{ key = "now", letter = "0", label = "today" },
	{ key = "emerge", letter = "A", label = "Emerge" },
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

-- Marks the quick row's ask button open while the tray shows.
function P.mark_open(quick: any)
	for _, kid in (quick and quick.c) or {} do
		if kid.p ~= nil and kid.p.key == "asks" then
			kid.p.class = (kid.p.class or "") .. " is-em-open"
		end
	end
end

return P
