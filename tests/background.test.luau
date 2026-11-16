--!strict
-- Run with: luau tests/background.test.luau
local Background = require("../lib/background")
local failures = 0
local function check(name: string, ok: boolean)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end

Background.reset()
local seen, needs = Background.note(7, 100, false, 90, "2")
check("first sighting sets seen without needing you", seen == 100 and not needs)
seen, needs = Background.note(7, 120, false, 110, "2")
check("quiet after seen needs you", seen == 100 and needs)
seen, needs = Background.note(7, 130, true, 130, "2")
check("working never needs you", seen == 100 and not needs)
seen, needs = Background.note(7, 140, false, 101, "2")
check("a quiet time a second past seen is the same spell, not a turn", seen == 100 and not needs)
check("done advances seen", Background.apply_done({ ["7"] = 150 }))
seen, needs = Background.note(7, 160, false, 140, "2")
check("done clears a finished turn's need", seen == 150 and not needs)
check("an older done never moves seen back", not Background.apply_done({ ["7"] = 120 }))
seen, needs = Background.note(7, 180, false, 170, "2")
check("a later quiet turn needs you again", seen == 150 and needs)
check("a done for a pane never seen changes nothing", not Background.apply_done({ ["99"] = 200 }))

-- A reload or another primary: every look merges the stored times, the later wins.
Background.reset()
Background.merge({ ["7"] = { seen = 80, window = "2" } })
seen, needs = Background.note(7, 100, false, 90, "2")
check("merge takes the stored seen time", seen == 80 and needs)
Background.merge({ ["7"] = { seen = 95, window = "2" } })
seen, needs = Background.note(7, 110, false, 90, "2")
check("a later stored time (another primary's done) wins", seen == 95 and not needs)
Background.merge({ ["7"] = { seen = 60, window = "2" } })
seen = Background.note(7, 120, false, 90, "2")
check("an earlier stored time never moves seen back", seen == 95)
Background.merge({ ["8"] = { seen = 10 } }, Background.PARKED)
seen, needs = Background.note(8, 130, false, 90, Background.PARKED)
check("a parked entry takes the given scope", seen == 10 and needs)

-- keep: only the scopes a look reached forget their missing panes.
Background.reset()
Background.merge({ ["7"] = { seen = 50, window = "2" }, ["9"] = { seen = 40, window = "16" } })
Background.note(10, 60, true, 60, Background.PARKED)
Background.keep({ [7] = true }, { ["2"] = true }, {})
seen = Background.note(9, 100, false, 90, "16")
check("a window the look did not reach keeps its restored times", seen == 40)
seen = Background.note(10, 100, true, 100, Background.PARKED)
check("a parked pane survives a closed windows' look", seen == 60)
Background.keep({}, { ["2"] = true }, {})
seen = Background.note(7, 110, false, 90, "2")
check("a pane missing from its window's look is forgotten", seen == 110)
Background.keep({ [7] = true, [9] = true }, {}, { ["16"] = true })
seen = Background.note(9, 120, false, 90, "16")
check("a window open again drops its panes", seen == 120)

local found = {
	["7"] = { working = false, since = 130 },
	["9"] = { working = true, since = 140 },
}
Background.refresh(found, 150)
check("refresh updates the stored rows from seen", found["7"].seen == 110 and found["7"].needs and found["9"].seen == 120 and not found["9"].needs)

-- The rosters' done store.
local done = Background.mark_done({ ["3"] = 1000, ["4"] = 1000 - 90000, x = "no" }, 5, 1100)
check("mark_done adds the pane and drops day-old and bad entries", done["5"] == 1100 and done["3"] == 1000 and done["4"] == nil and (done :: any).x == nil)
check("done after seen is done for now", Background.done_since(done, 5, 1050))
check("done before seen is spent", not Background.done_since(done, 3, 1050))
check("no done store means not done", not Background.done_since(nil, 5, 1050))
check("the done key names the shared store", Background.DONE_KEY == "background_done")
Background.reset()
if failures > 0 then error(tostring(failures) .. " checks failed") end
