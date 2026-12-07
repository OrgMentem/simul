--!nonstrict
-- Run with: luau tests/recent_closed.test.luau
-- lib/recent_closed.luau, from Tern's panes: a session whose pane two settled
-- looks miss is a row (one miss, or a look after the open windows changed, is
-- not); one whose pane stays with no omp on it is a row after EXIT_S (an exit
-- in place), not before (a restart); a pane that runs another file closed
-- nothing; the value carries rows, live sessions and ids over a reload and a
-- Tern restart; seen and Clear marks by id; a session running again; KEEP_S,
-- MAX, failed writes and garbled values.
local RecentClosed = require("../lib/recent_closed")
local T = require("./helpers/check")
local check = T.check

local NONE = { seen = 0, cleared = 0 }
local function pane(p, file, exited)
	return { pane = p, file = file, exited = exited or false, title = "T" .. p, cwd = "/w/p" .. p }
end
local function omp(...)
	local out = {}
	for _, p in { ... } do table.insert(out, pane(p, "/s/" .. p)) end
	return out
end
local BG = 0
local ANSWERED = { ["3"] = true }
local INSPECTED = {}
local function bgs() return { gen = BG, answered = ANSWERED, inspected = INSPECTED } end
local function look(panes, now, marks, settled)
	local changed = RecentClosed.note(panes, marks or NONE, now, settled ~= false, bgs())
	local raw = RecentClosed.value()
	RecentClosed.stored(true)
	return changed, raw
end
-- Two looks at `now`: what a close needs.
local function looks(panes, now, marks)
	look(panes, now, marks)
	return look(panes, now, marks)
end
local function files(raw, marks, now)
	local out = {}
	for _, r in RecentClosed.rows(raw, marks or NONE, now or 0) do table.insert(out, r.file) end
	return table.concat(out, ",")
end

-- A pane Tern lists no more.
RecentClosed.restore(nil, 0)
check("a first look changes the value", (look(omp(1, 2), 10)))
local _, raw = look(omp(2), 12)
check("one look that misses a pane closed nothing", files(raw, nil, 12) == "")
_, raw = look(omp(2), 14)
local rows = RecentClosed.rows(raw, NONE, 14)
check("two settled looks that miss it closed its session", files(raw, nil, 14) == "/s/1", files(raw, nil, 14))
check("the row has its title, folder, close time and an id", rows[1].title == "T1" and rows[1].cwd == "/w/p1" and rows[1].at == 14 and rows[1].id == 1)
check("a look that changes nothing writes nothing", not RecentClosed.note(omp(2), NONE, 16, true, bgs()))

-- A miss, then the pane again: nothing closed.
RecentClosed.restore(nil, 0)
look(omp(1), 10)
look({}, 12)
_, raw = looks(omp(1), 14)
check("a pane one look missed closed nothing", files(raw, nil, 14) == "")

-- The open windows changed: those looks count no miss.
RecentClosed.restore(nil, 0)
look(omp(1, 2), 10)
look(omp(2), 12, nil, false)
_, raw = look(omp(2), 14, nil, false)
check("looks after the open windows changed count no miss", files(raw, nil, 14) == "")
look(omp(2), 16)
_, raw = look(omp(2), 18)
check("settled looks then do", files(raw, nil, 18) == "/s/1")

-- A closed window's pane: only a background look that answered for its window
-- is new evidence, once per look.
local function bgpane(win) return { pane = 7, file = "/s/7", exited = false, title = "T7", cwd = "/w", background = true, window = win } end
RecentClosed.restore(nil, 0)
local _, kept = look({ bgpane("3") }, 10)
RecentClosed.restore(kept, 11)
look({}, 12)
check("its first miss asks for a background look now, once", RecentClosed.take_ask() and not RecentClosed.take_ask())
_, raw = look({}, 14)
check("looks of one background look count one miss, also after a reload", files(raw, nil, 14) == "")
BG = 1
ANSWERED = {}
_, raw = look({}, 16)
check("a background look that got no answer for its window is no evidence", files(raw, nil, 16) == "")
BG = 2
ANSWERED = { ["3"] = true }
_, raw = look({}, 18)
check("a second background look that answered closes it", files(raw, nil, 18) == "/s/7", files(raw, nil, 18))
BG = 0

-- The closed window opens again, and the pane closes before an inspect saw it.
RecentClosed.restore(nil, 0)
look({ bgpane("3") }, 10)
INSPECTED = { [""] = true, ["3"] = true }
look({}, 12)
_, raw = look({}, 14)
check("a reopened window's inspects count misses for its pane", files(raw, nil, 14) == "/s/7", files(raw, nil, 14))
INSPECTED = {}

-- An exit in place, and a restart that resumes within EXIT_S.
RecentClosed.restore(nil, 0)
look(omp(1, 2), 10)
look({ pane(1, "/s/1", true), pane(2, nil) }, 20)
_, raw = look({ pane(1, "/s/1", true), pane(2, nil) }, 20 + RecentClosed.EXIT_S - 1)
check("a pane with no omp on its file is no row before EXIT_S", files(raw, nil, 60) == "")
look({ pane(1, "/s/1", true), pane(2, "/s/2") }, 20 + RecentClosed.EXIT_S - 1)
_, raw = look({ pane(1, "/s/1", true), pane(2, "/s/2") }, 20 + RecentClosed.EXIT_S)
check("after EXIT_S it is a row; a restart that resumed is not", files(raw, nil, 60) == "/s/1", files(raw, nil, 60))

-- A pane that runs another file (a handoff, a rewind).
RecentClosed.restore(nil, 0)
look(omp(1), 10)
_, raw = look({ pane(1, "/s/1b") }, 12)
look({ pane(1, "/s/1b") }, 12 + RecentClosed.EXIT_S)
check("a pane with a new file closed nothing", files(raw, nil, 12) == "")
_, raw = looks({}, 100)
check("and its new file closes with the pane", files(raw, nil, 100) == "/s/1b")

-- A reload: rows, ids and live sessions come back; a close during it shows
-- after the first looks.
RecentClosed.restore(nil, 0)
look(omp(1, 2, 3), 10)
_, raw = looks(omp(2, 3), 12)
RecentClosed.unload()
check("an unloaded VM writes nothing", not RecentClosed.note(omp(3), NONE, 20, true, bgs()) and RecentClosed.value() == nil)
RecentClosed.restore(raw, 100)
_, raw = looks(omp(3), 100)
rows = RecentClosed.rows(raw, NONE, 100)
check("a reload keeps the rows and finds a close during it", files(raw, nil, 100) == "/s/2,/s/1", files(raw, nil, 100))
check("the close during the reload has the look's time and the next id", rows[1].at == 100 and rows[1].id == 2 and rows[2].id == 1)

-- A Tern restart: new panes; one session resumed in a new pane.
RecentClosed.restore(raw, 200)
_, raw = looks({ pane(903, "/s/3"), pane(904, nil) }, 200)
check("after a restart, a session no pane runs stays a row; a resumed one is none", files(raw, nil, 200) == "/s/2,/s/1", files(raw, nil, 200))

-- A row goes when its session runs again anywhere.
_, raw = look({ pane(903, "/s/3"), pane(950, "/s/1") }, 204)
check("a session running again leaves the rows", files(raw, nil, 204) == "/s/2", files(raw, nil, 204))

-- Marks by id.
RecentClosed.restore(nil, 0)
look(omp(1, 2, 3), 10)
_, raw = looks(omp(2, 3), 12)
rows = RecentClosed.rows(raw, NONE, 12)
check("top gives the newest id", RecentClosed.top(rows, #rows) == 1 and RecentClosed.top({}, 5) == 0)
_, raw = looks(omp(3), 12)
check("Clear takes the rows up to its id, not a later one in the same second", files(raw, { seen = 1, cleared = 1 }, 12) == "/s/2")
_, raw = look(omp(3), 14, { seen = 1, cleared = 1 })
check("and the host drops them", #raw.rows == 1 and raw.rows[1].file == "/s/2")
check("marks of garbled values are zeros", RecentClosed.marks("x", nil).seen == 0 and RecentClosed.marks(nil, {}).cleared == 0)
check("marks of numbers are those", RecentClosed.marks(3, 2).seen == 3 and RecentClosed.marks(3, 2).cleared == 2)

-- A mark only grows, and is not written when it cannot be read.
local store, writes = {}, 0
local api = { kv = {
	get = function(k) if store.fail then error("no kv") end return store[k] end,
	set = function(k, v) writes += 1; store[k] = v end,
} }
check("a mark is written", RecentClosed.mark(api, "m", 5) and store.m == 5)
check("a lower mark is not, and the mark holds it", RecentClosed.mark(api, "m", 3) and store.m == 5)
store.fail = true
local before = writes
check("a mark that cannot be read is not written, and says so", not RecentClosed.mark(api, "m", 9) and writes == before)

-- A failed write is written again at the next look.
RecentClosed.restore(nil, 0)
RecentClosed.note(omp(1), NONE, 10, true, bgs())
RecentClosed.value()
RecentClosed.stored(false)
check("a look after a failed write writes again", RecentClosed.note(omp(1), NONE, 12, true, bgs()))
RecentClosed.stored(true)
check("and not after it was stored", not RecentClosed.note(omp(1), NONE, 14, true, bgs()))

-- KEEP_S and MAX.
RecentClosed.restore(nil, 0)
look(omp(1), 100)
_, raw = looks({}, 104)
check("a row shows for KEEP_S", files(raw, nil, 104 + RecentClosed.KEEP_S) == "/s/1")
check("and not after it", files(raw, nil, 105 + RecentClosed.KEEP_S) == "")
_, raw = look({}, 105 + RecentClosed.KEEP_S)
check("the host drops it then", #raw.rows == 0)
local many = {}
for i = 1, RecentClosed.MAX + 3 do
	table.insert(many, pane(i, "/m/" .. i))
end
RecentClosed.restore(nil, 0)
look(many, 10)
_, raw = looks({}, 12)
check("at most MAX rows", #raw.rows == RecentClosed.MAX, #raw.rows)

-- Garbled values.
RecentClosed.restore({ schema = 2, seq = 7, rows = { 3, { file = 3 }, { id = 5, file = "/s/ok", title = "t", cwd = "/", at = 5 } },
	live = { "x", { file = "/s/l", title = "t", cwd = "/", pane = 4 } } }, 10)
_, raw = look({ pane(4, "/s/l") }, 10)
check("a garbled entry is skipped, the valid ones kept", files(raw, nil, 10) == "/s/ok" and #raw.live == 1 and raw.seq == 7)
RecentClosed.restore({ schema = -1, rows = { { id = 1, file = "/s/1", title = "t", cwd = "/", at = 0 } } }, 0)
check("another schema restores nothing", #RecentClosed.value().rows == 0)
check("a resume finds a row's session", RecentClosed.lookup(raw, "/s/ok", 10) ~= nil and RecentClosed.lookup(raw, "/s/no", 10) == nil)

T.done()
