--!strict
-- PROTOTYPE (crew tabs, 2026-12-11). The user: "if members of a crew card run
-- from different projects we should probably show the project icon on their
-- tabs. proto".
--   0 today    today's tabs: the lane dot and the name
--   A every    the project's mark between the dot and the name, on every tab
--   B others   the mark only on the tabs of members outside the lead's
--              project (the crew's title names that one)
--   C lamp     the mark in place of the lane dot; the dot is its badge
--   D groups   the tabs grouped by project, one mark before each group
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
		{ key = "all", letter = "A", label = "mark on every tab" },
		{ key = "others", letter = "B", label = "mark outside the lead's project" },
		{ key = "lamp", letter = "C", label = "mark as the lamp" },
		{ key = "groups", letter = "D", label = "grouped by project" },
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
