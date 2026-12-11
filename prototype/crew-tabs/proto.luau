--!strict
-- PROTOTYPE (crew tabs, 2026-12-11). The user: "if members of a crew card run
-- from different projects we should probably show the project icon on their
-- tabs. proto", then of a first round of new tab layouts: "shouldnt we match
-- card headers?". Each design reuses the card header's project mark (its
-- tile with the reason or spinner badge on the corner, Card.head_parts).
--   0 today    today's tabs: the lane dot and the name
--   A every    every tab: the header's mark in place of the lane dot
--   B others   the header's mark on the tabs of members outside the lead's
--              project (the crew's title names that one); the dot on the rest
-- Every design draws today's tabs while all the members share one project,
-- and names the member's project in the tab's title.
--
-- Drawing: lib/v_crew.luau (`proto_crew_tabs`), styles in crew-tabs.css. The
-- fixture's `crew-projects` scenario (prototype/fixture.luau) puts LEAD's
-- workers in three projects. Delete this folder with the prototype.
local Bar = require("./protobar")

local P = {}

Bar.setup({
	name = "crew tabs",
	kv = "proto_crew_tabs",
	default = "all",
	designs = {
		{ key = "today", letter = "0", label = "today" },
		{ key = "all", letter = "A", label = "header mark on every tab" },
		{ key = "others", letter = "B", label = "header mark outside the lead's project" },
	},
})

local enabled = tern ~= nil and Bar.enabled()

function P.design(): string?
	return if enabled then Bar.design() else nil
end

function P.dock(dock: any?, rerender: () -> ()): any?
	return Bar.dock(dock, rerender)
end

function P.resized(rerender: () -> ())
	Bar.resized(rerender)
end

function P.key(key: any, rerender: () -> ()): boolean
	return Bar.key(key, rerender)
end

function P.event(ev: any, rerender: () -> ()): boolean
	return Bar.act(ev.act, ev.value, rerender)
end

return P
