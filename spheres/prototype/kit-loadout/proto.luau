--!strict
-- PROTOTYPE (kit loadout, 2026-12-18). Question: should the phone's Kit lead
-- with what a session in the sphere gets, by kind, instead of the inventory
-- of each bundle? From the design critique of 0.434.3 (concept A, "Loadout").
--   0 today     0.435.0: bundles, a heading per kind, chips; Not loaded last
--   A loadout   on a phone: "Needs you" (the sphere's faults, other spheres'
--               faults, new learned skills) replaces the review badges; one
--               line names the bundles; then each kind's chips across bundles,
--               faults first, closed last; Not loaded last. The Mac keeps its
--               table.
-- Delete this folder with the prototype.
local Bar = require("./protobar")

local P = {}

Bar.setup({
	name = "kit loadout",
	kv = "proto_kit_loadout",
	default = "loadout",
	designs = {
		{ key = "today", letter = "0", label = "today: bundles" },
		{ key = "loadout", letter = "A", label = "loadout: needs you, then kinds" },
	},
})

local enabled = Bar.enabled()

function P.loadout(): boolean
	return enabled and Bar.design() == "loadout"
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
