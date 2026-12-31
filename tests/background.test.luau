--!strict
-- Run with: luau tests/background.test.luau
local Background = require("../lib/background")
local T = require("./helpers/check")
local check = T.check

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
check("done after seen is done for now, at its mark", Background.done_at(done, 5, 1050) == 1100)
check("done before seen is spent", Background.done_at(done, 3, 1050) == nil)
check("no done store means not done", Background.done_at(nil, 5, 1050) == nil)
-- A Return takes the mark back, or the next poll reads the card done again.
local back = Background.unmark_done(done, 5, 1100)
check("unmark_done drops the pane's mark and keeps the others", back["5"] == nil and back["3"] == 1000 and Background.done_at(back, 5, 1050) == nil)
check("unmark_done with the judged dismissal drops that mark", Background.unmark_done(done, 5, 1100, 1100)["5"] == nil)
check("unmark_done with an earlier judged dismissal keeps a newer mark", Background.unmark_done(done, 5, 1100, 1090)["5"] == 1100)
check("the done key names the shared store", Background.DONE_KEY == "background_done")

-- A snooze sits beside the numbers: readers of numbers do not see it.
local snoozed = Background.mark_snooze({ ["5"] = 1000, ["3"] = 1000 }, 5, { at = 1100, alert = "5" }, 1100)
check("a snooze is no done mark", Background.done_at(snoozed, 5, nil) == nil and snoozed["3"] == 1000)
check("another pane's mark keeps the snooze", Background.snooze_of(Background.mark_done(snoozed, 3, 1200), 5) ~= nil)
check("a done replaces the snooze", Background.snooze_of(Background.mark_done(snoozed, 5, 1200), 5) == nil)
check("a wake judged before the snooze keeps it", Background.snooze_of(Background.unmark_done(snoozed, 5, 1200, 1090), 5) ~= nil)
check("a wake of the snooze drops it", Background.snooze_of(Background.unmark_done(snoozed, 5, 1200, 1100), 5) == nil)
check("a day-old snooze goes", Background.snooze_of(Background.mark_done(snoozed, 3, 1100 + 86400), 5) == nil)
local was_read = Background.mark_read(nil, 5, 900, 1000)
check("another card's mark a day later keeps a read", Background.was_read(Background.mark_done(was_read, 3, 1000 + 2 * 86400), 5, { since = 900 }))
check("a month-old read goes", not Background.was_read(Background.mark_done(was_read, 3, 1000 + 30 * 86400), 5, { since = 900 }))
check("a working pane is not snoozed", Background.snoozed(snoozed, 5, { working = true }) == nil)

-- A pane can spend its whole first turn parked. Its first listing alone
-- cannot distinguish that turn from another one in a reused pane.
do
	local simul = require("../lib/simul")
	local file = "/sessions/t_alpha.jsonl"
	local read = Background.mark_read(nil, 7, 100, 104, file)
	local function poll(before: any, now: number, row: any): any
		row.pane, row.state = 7, "idle"
		local states = { row }
		local tracked = simul.track(simul.since(before), states, now)
		return (Background.take_marks(tracked, states, read))
	end
	local first = poll({}, 120, { guessed = true, omp_session = "alpha", turn_at = 100 })
	check("a guess cannot match a read to the first listing", not first["7"].read)
	check("a turn from another session cannot date the named file",
		not poll(first, 123, { omp_session_file = file, omp_session = "beta", turn_at = 100 })["7"].read)
	local late = poll(first, 123, { omp_session = "alpha", turn_at = 102 })
	check("the exact session and turn keep a read from before the first listing", late["7"].read == true)
	local later = poll(late, 126, { omp_session = "alpha", turn_at = 103 })
	check("a newer reply before that listing is unread after reload", not later["7"].read)
	check("another window with an older parked list cannot revive it",
		not Background.was_read(read, 7, { since = 100, file = file }, later["7"]))
	check("a reused pane with the same quiet time does not inherit a read",
		not Background.was_read(read, 7, { since = 100, file = "/sessions/t_beta.jsonl" })
			and not poll(first, 123, { omp_session = "beta", turn_at = 100 })["7"].read)
	local work = { ["7"] = { state = "working", at = 80, seen = 90, program = "omp" } }
	local early = poll(work, 120, {})
	check("a tracked spell still takes the read before it has a session", early["7"].read == true)
	local reused = poll(early, 123, { omp_session = "beta", turn_at = 100 })
	check("an exact session that arrives late rules out the parked read", not reused["7"].read)
	check("a later guess cannot restore it", not poll(reused, 126, { guessed = true, omp_session = "alpha", turn_at = 100 })["7"].read)
	local restored = simul.since(reused)
	local beta = { since = 100, file = "/sessions/t_beta.jsonl" }
	local reread = Background.mark_read(read, 7, beta.since, 127, beta.file)
	check("rejecting the old session keeps a fresh read of the new session at the same quiet time",
		Background.was_read(reread, 7, beta, restored["7"]))
	local rows = { { pane = 7, state = "idle", omp_session = "beta", turn_at = 100 } }
	local tracked = simul.track(restored, rows, 130)
	local taken = Background.take_marks(tracked, rows, reread)
	check("the new session keeps its own read when listed again", taken["7"].read == true)
	local legacy = simul.since({ ["7"] = { state = "idle", at = 120, parked_read_turn = 100 } })
	check("an older rejection still rules out its sessionless read",
		not Background.was_read(Background.mark_read(nil, 7, 100, 104), 7, { since = 100 }, legacy["7"]))
	check("a remote pane with the same id does not take the read", not poll(work, 120, { remote = true })["7"].read)
end
Background.reset()

T.done()
