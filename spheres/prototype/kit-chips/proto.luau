--!strict
-- PROTOTYPE (kit chips, 2026-12-18). The user, with a phone screenshot of a
-- Kit bundle in pick mode: "the tap an icon to multi-select is not obvious,
-- and having a radio and icon is too cluttered … the row-per-item is
-- defensible on desktop because it supports a matrix. here, it seems like it
-- would be better for a sub-heading for each kind … under which there is a
-- paragraph of chips". The designs:
--   0 today   a row per item, its kind icon the pick control
--   A chips   on a phone, each bundle has a heading per kind and a paragraph
--             of chips under it; a tap picks a chip, and the foot names the
--             one picked item with its verbs. The Mac keeps its table.
-- Delete this folder with the prototype.
local Bar = require("./protobar")

local P = {}

Bar.setup({
	name = "kit chips",
	kv = "proto_kit_chips",
	default = "chips",
	designs = {
		{ key = "today", letter = "0", label = "today: a row per item" },
		{ key = "chips", letter = "A", label = "kind headings, chips" },
	},
})

local enabled = Bar.enabled()

function P.chips(): boolean
	return enabled and Bar.design() == "chips"
end

function P.render(rerender: () -> ()): any?
	return if enabled then Bar.render(rerender) else nil
end

function P.resized(rerender: () -> ())
	if enabled then Bar.resized(rerender) end
end

function P.key(key: any, rerender: () -> ()): boolean
	return enabled and Bar.key(key, rerender)
end

function P.event(ev: any, rerender: () -> ()): boolean
	return enabled and ev.ev == "action" and Bar.act(ev.act, ev.value, rerender)
end

return P
