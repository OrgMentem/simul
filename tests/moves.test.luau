-- Run with: luau tests/moves.test.luau
-- The record of panes an agent moved out of (lib/moves.luau).
local Moves = require("../lib/moves")
local T = require("./helpers/check")
local check = T.check

do
	local raw = Moves.record(nil, 2, 3, 100)
	raw = Moves.record(raw, 3, 4, 200)
	local map = Moves.read(raw, 300)
	check("a pane restarted twice leads to its last pane", map[2] == 4 and map[3] == 4 and map[4] == nil)
	check("a move older than a day no longer counts", Moves.read(raw, 100 + Moves.KEEP_S)[2] == nil and Moves.read(raw, 100 + Moves.KEEP_S)[3] == 4)
	local cycle = Moves.read({ schema = 1, panes = { ["5"] = { to = 6, at = 1 }, ["6"] = { to = 5, at = 1 }, ["7"] = { to = 8, at = 1 } } }, 2)
	check("a cycle leads nowhere and is left out", cycle[5] == nil and cycle[6] == nil and cycle[7] == 8)
	local bad = Moves.read({ schema = 1, panes = { ["9"] = { to = 9, at = 1 }, ["x"] = { to = 2, at = 1 }, ["10"] = { to = 1.5, at = 1 }, ["11"] = { to = 12, at = 900 } } }, 2)
	check("bad and future moves read as absent", next(bad) == nil)
	check("a store from another schema reads as none", next((Moves.read({ schema = 2, panes = { ["1"] = { to = 2, at = 1 } } }, 2))) == nil)
	local full = nil
	for i = 1, Moves.LIMIT + 10 do
		full = Moves.record(full, i * 2, i * 2 + 1, i)
	end
	local count = 0
	for _ in full.panes do count += 1 end
	check("at most LIMIT moves are kept, the newest", count == Moves.LIMIT and full.panes["2"] == nil and full.panes[tostring((Moves.LIMIT + 10) * 2)] ~= nil)
	local tied = { schema = 1, panes = {} }
	for i = 1, Moves.LIMIT do
		tied.panes[tostring(i)] = { to = i + Moves.LIMIT, at = 100 }
	end
	local pane = Moves.LIMIT * 2
	local latest = Moves.read(Moves.record(tied, pane, pane + 1, 100), 100)
	check("a full second of restarts keeps the latest destination", latest[pane] == pane + 1 and latest[1] == Moves.LIMIT + 1)
	check("maps compare by their moves", Moves.same({ [1] = 2 }, { [1] = 2 }) and not Moves.same({ [1] = 2 }, { [1] = 3 }) and not Moves.same({}, { [1] = 2 }))
	local sessions = { [21] = "s1", [31] = "other" }
	local raw2 = Moves.record(Moves.record(nil, 20, 21, 100, "s1"), 30, 31, 100, "s3")
	local held = Moves.read(raw2, 101, function(pane) return sessions[pane] end)
	check("a move holds while its new pane runs the session it recorded", held[20] == 21)
	check("a new pane that runs another session now is another agent", held[30] == nil)
	check("a new pane whose session is not known yet keeps the move", Moves.read(raw2, 101, function() return nil end)[30] == 31)
	local forked, gone = Moves.read(raw2, 101, function(pane) return sessions[pane], if pane == 31 then { "s2", "s3" } else nil end)
	check("a new pane whose session continues the recorded one is the same agent", forked[30] == 31 and gone[31] == nil)
	local _, other = Moves.read(raw2, 101, function(pane) return sessions[pane] end)
	check("the pane that runs another session is named, so its carried edges go", other[31] == true and other[21] == nil)
end

do
	local env = { id = "a", from_pane = 2, from_title = "W", expects_reply = false }
	local facts = {
		at = 10, turn_started = 5,
		prompt_env = { id = "p", from_pane = 7, from_title = "LEAD", expects_reply = true },
		steers = { env, { id = "b", from_pane = 8, from_title = "X", expects_reply = false } },
		handoffs = { { to = 7, at = 6, id = "h" }, { to = 9, at = 7 } },
		lineage = { parent_session = "s7", parent_pane = 7, reports_to = "parent", spawn_id = "sp", at = 1 },
	}
	local locked = { __metatable = "protected" }
	local function protect(value)
		if type(value) == "table" then
			for _, child in value do protect(child) end
			setmetatable(value, locked)
		end
	end
	protect(facts)
	check("facts that name no moved pane are the same table", Moves.facts(facts, { [100] = 101 }) == facts and Moves.facts(facts, {}) == facts)
	local out = Moves.facts(facts, { [2] = 3, [7] = 4 })
	check("every pane id names the agent's pane now",
		out.prompt_env.from_pane == 4 and out.steers[1].from_pane == 3 and out.steers[2].from_pane == 8
			and out.handoffs[1].to == 4 and out.handoffs[2].to == 9 and out.lineage.parent_pane == 4)
	check("the facts given are left as they were",
		facts.prompt_env.from_pane == 7 and env.from_pane == 2 and facts.handoffs[1].to == 7 and facts.lineage.parent_pane == 7)
	check("parts that name no moved pane are shared", out.steers[2] == facts.steers[2] and out.handoffs[2] == facts.handoffs[2])
	check("a message read as going to the new pane says so", out.handoffs[1].moved == true and facts.handoffs[1].moved == nil and out.handoffs[2].moved == nil)
end

T.done()
