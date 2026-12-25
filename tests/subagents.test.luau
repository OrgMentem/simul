--!nonstrict
-- Run with: luau tests/subagents.test.luau
local Subagents = require("../lib/subagents")
local C = require("../lib/contracts")

local T = require("./helpers/check")
local check = T.check

local function names(rows: { any }): string
	local out = {}
	for _, row in rows do
		table.insert(out, row.name .. ":" .. row.state)
	end
	return table.concat(out, ",")
end

-- What a read tail says of a file (Subagents.Entry).
local function seen(fields: { [string]: any }?): any
	local entry: { [string]: any } = { read = true, used = 0 }
	for k, v in fields or {} do
		entry[k] = v
	end
	return entry
end

local files = Subagents.parse_stat(table.concat({
	"1000 MapReader.jsonl",
	"1100 MapReader.md",
	"1200 FixTotals.jsonl",
	"1190 Probe.jsonl",
	"1150 FixTotals/FixTotals.Scout.jsonl",
	"1210 ReviewTangent.jsonl",
	"100 Old.jsonl",
	"120 Old.md",
	"500 Ancient.jsonl",
	"garbage line",
}, "\n"))
check("parse_stat: mtime and path per line, other lines dropped", files["MapReader.jsonl"] == 1000 and files["FixTotals/FixTotals.Scout.jsonl"] == 1150 and files["garbage line"] == nil)

local k1, n1 = Subagents.label("ReviewTangent.jsonl", "tan")
local k2, n2 = Subagents.label("FixTotals/FixTotals.Scout.jsonl")
local k3, n3 = Subagents.label("Probe.jsonl")
check("label: a /tan agent, a nested one and a plain one", k1 == "tan" and n1 == "ReviewTangent" and k2 == "nested" and n2 == "FixTotals › Scout" and k3 == "agent" and n3 == "Probe")

local rows = Subagents.rows({
	files = files,
	now = 1220,
	started = 900,
	working = true,
	tasks = { MapReader = "Find where the reader drops results" },
	tans = { ["ReviewTangent.jsonl"] = true },
	reads = {
		["Probe.jsonl"] = seen({ ended = true, end_at = 1185 }),
		["FixTotals.jsonl"] = seen({ tool = { name = "bash", target = "npm test" } }),
		["MapReader.jsonl"] = seen({ tool = { name = "read", target = "a.ts" } }),
		["ReviewTangent.jsonl"] = seen(),
		["FixTotals/FixTotals.Scout.jsonl"] = seen(),
	},
})
check("rows: this turn's agents of every kind, running first and newest first, old turns left out", names(rows) == "ReviewTangent:running,FixTotals:running,FixTotals › Scout:running,Probe:done,MapReader:done", names(rows))
local by: { [string]: any } = {}
for _, row in rows do
	by[row.name] = row
end
check("rows: a done agent keeps its task and drops its tool", by.MapReader.task == "Find where the reader drops results" and by.MapReader.tool == nil)
check("rows: a running agent shows its last tool", by.FixTotals.tool ~= nil and by.FixTotals.tool.target == "npm test" and by["ReviewTangent"].kind == "tan")

local running = {
	["ReviewTangent.jsonl"] = seen(),
	["FixTotals.jsonl"] = seen(),
	["Probe.jsonl"] = seen(),
	["FixTotals/FixTotals.Scout.jsonl"] = seen(),
}
local idle = Subagents.rows({ files = files, now = 1220, started = 900, working = false, tans = { ["ReviewTangent.jsonl"] = true }, reads = running })
check("rows: an idle agent's card keeps only agents still at work", names(idle) == "ReviewTangent:running,FixTotals:running,Probe:running,FixTotals › Scout:running", names(idle))

-- omp's own files in the session folder are no agents (user, 2026-12-09: a
-- "changes" row ran for ever: omp's journal of every edit).
do
	check("agent_file: omp's journal and other reserved names are no agent", not Subagents.agent_file("changes.jsonl") and not Subagents.agent_file("mcp.jsonl") and Subagents.agent_file("Changes2.jsonl"))
	check("agent_file: a nested file only as <parent>/<parent>.<name>", Subagents.agent_file("Fix/Fix.Scout.jsonl") and not Subagents.agent_file("local/notes.jsonl") and not Subagents.agent_file("Fix/Other.Scout.jsonl"))
	local listed = { ["changes.jsonl"] = 1210, ["local/notes.jsonl"] = 1205, ["Probe.jsonl"] = 1200 }
	local journal, due = Subagents.rows({ files = listed, now = 1220, started = 900, working = true, reads = { ["changes.jsonl"] = seen(), ["local/notes.jsonl"] = seen(), ["Probe.jsonl"] = seen() } })
	check("rows: the journal shows no row and is never read", names(journal) == "Probe:running" and #due == 1 and due[1].path == "Probe.jsonl", names(journal))
end

-- A file no tail has read shows no row: its state would be a guess (user,
-- 2026-12-09: old agents flashed as running and the names kept changing).
do
	local listed = { ["Old.jsonl"] = 1000, ["Old.md"] = 900, ["New.jsonl"] = 1100, ["Read.jsonl"] = 1150, ["Done.jsonl"] = 1050, ["Done.md"] = 1048 }
	local reads = { ["Read.jsonl"] = seen({ tailed = { mtime = 1140, at = 1141 } }) }
	local shown, due = Subagents.rows({ files = listed, now = 1200, started = 900, working = true, reads = reads })
	check("rows: only known states show; a .md as new as its file says done", names(shown) == "Read:running,Done:done", names(shown))
	local order = {}
	for _, file in due do
		table.insert(order, file.path)
	end
	check("rows: due are the unread files newest first, then the changed ones", table.concat(order, ",") == "New.jsonl,Old.jsonl,Read.jsonl", table.concat(order, ","))
	reads["Read.jsonl"].tailed = { mtime = 1150, at = 1160 }
	local _, settled = Subagents.rows({ files = { ["Read.jsonl"] = 1150 }, now = 1200, started = 900, working = true, reads = reads })
	check("rows: a file unchanged since its read is not due", #settled == 0)
end

-- A finished row stays KEEP_S after its last reply, as in the feed: omp's
-- session_exit 420 s later changes the file but not the end.
do
	local reads = { ["Gate.jsonl"] = seen({ ended = true, end_at = 1000, tailed = { mtime = 1420, at = 1430 } }) }
	local look = { files = { ["Gate.jsonl"] = 1420, ["Gate.md"] = 1000 }, now = 1000 + Subagents.KEEP_S, started = 900, working = true, reads = reads }
	local kept = Subagents.rows(look)
	check("rows: a finished row stays KEEP_S after its last reply, with that end", names(kept) == "Gate:done" and kept[1].ended == 1000, names(kept))
	look.now += 1
	check("rows: then it leaves", #Subagents.rows(look) == 0)
	-- A last reply longer than the tail: the exit says it ended but no reply
	-- time came with it, so the .md's time counts, not the exit's.
	reads["Gate.jsonl"] = seen({ ended = true, tailed = { mtime = 1420, at = 1430 } })
	look.now = 1000 + Subagents.KEEP_S + 1
	check("rows: with no reply time, a finished row leaves KEEP_S after its .md", #Subagents.rows(look) == 0)
end
local later = Subagents.rows({ files = files, now = 1220 + Subagents.RECENT_S + 60, started = 900, working = false })
check("rows: an agent quiet past RECENT_S leaves an idle card", #later == 0)

local many: { [string]: number } = {}
local many_reads: { [string]: any } = {}
for i = 1, C.LIMIT.subagents + 3 do
	many["A" .. i .. ".jsonl"] = 1000 + i
	many_reads["A" .. i .. ".jsonl"] = seen()
end
check("rows: every agent, the card draws what fits", #Subagents.rows({ files = many, now = 1100, started = 900, working = true, reads = many_reads }) == C.LIMIT.subagents + 3)

local argv = Subagents.argv("/s/x", 1000, 1000 + 125)
check("argv: sh with the folder and the minutes to look back", argv[1] == "/bin/sh" and argv[5] == "/s/x" and argv[6] == "4", argv[6])
check("since: a working agent's turn, else RECENT_S", Subagents.since(100, true, 10000) == 100 and Subagents.since(100, false, 10000) == 10000 - Subagents.RECENT_S and Subagents.since(9990, true, 10000) == 10000 - Subagents.RECENT_S)
local under = Subagents.parse_stat("1000 /s/x/A.jsonl\n1001 /s/x/A/A.B.jsonl\n", "/s/x")
check("parse_stat: find's paths become relative to the folder", under["A.jsonl"] == 1000 and under["A/A.B.jsonl"] == 1001)

do
	local feed = { subagents = {
		{ path = "FlakyRetryTest.jsonl", agent = "tan", state = "done" },
		{ path = "FlakyRetryTask.jsonl", agent = "task", invocation = "task", state = "running" },
		{ path = "Tan-abcdef.jsonl", agent = "tan", invocation = "task", state = "running" },
		{ path = "RetryAgain.jsonl", agent = "tan", depth = 1, state = "running" },
	} }
	local rows = Subagents.feed_rows(feed)
	check("feed: a named tangent keeps its name and kind after it finishes", rows[1].name == "FlakyRetryTest" and rows[1].kind == "tan" and rows[1].state == "done")
	check("feed: a similar task name or a task definition named tan does not make a tangent", rows[2].kind == "agent" and rows[3].kind == "agent" and rows[3].name == "Tan-abcdef" and rows[4].kind == "agent")

	local history = Subagents.rows({
		files = { ["FlakyRetryTest.jsonl"] = 1001, ["FlakyRetryTask.jsonl"] = 1000, ["Tan-abc.jsonl"] = 999 },
		tasks = { ["Tan-abc"] = "An ordinary task" },
		tans = { ["FlakyRetryTest.jsonl"] = true }, working = false, now = 1002,
		reads = { ["FlakyRetryTest.jsonl"] = seen(), ["FlakyRetryTask.jsonl"] = seen(), ["Tan-abc.jsonl"] = seen() },
	})
	check("history: only the file named in a dispatch is a tangent", history[1].kind == "tan" and history[1].name == "FlakyRetryTest" and history[2].kind == "agent")
	check("history: a task call outweighs an old-looking filename", history[3].kind == "agent" and history[3].name == "Tan-abc")
end

do
	local feed = {
		bound_at = 900,
		turn = { started_at = 1000 },
		subagents = {
			{ name = "Starting", state = "starting", task = "Inspect" },
			{ path = "FixTotals/FixTotals.Scout.jsonl", state = "running", tool = { name = "read", target = "a.ts" } },
			{ path = "ReviewTangent.jsonl", agent = "tan", state = "done", tool = { name = "bash" } },
		},
	}
	local fed = Subagents.feed_rows(feed)
	check("feed rows: starting maps to running without a file", fed[1].name == "Starting" and fed[1].state == "running" and fed[1].path == nil and fed[1].task == "Inspect")
	check("feed rows: nested and tan labels match directory rows", fed[2].kind == "nested" and fed[2].name == "FixTotals › Scout" and fed[2].tool.name == "read" and fed[3].name == "ReviewTangent" and fed[3].tool == nil)
	check("feed history: a current-process turn needs no directory scan", not Subagents.feed_history(feed))
	feed.turn.started_at = 800
	check("feed history: pre-bind turn retains historical discovery", Subagents.feed_history(feed))
	local merged = Subagents.merge_feed(feed, {
		{ name = "Wrong", path = "FixTotals/FixTotals.Scout.jsonl", state = "done" },
		{ name = "Older", path = "Older.jsonl", state = "running" },
	}, { ["FixTotals/FixTotals.Scout.jsonl"] = 1000, ["Older.jsonl"] = 850 })
	check("feed history: live rows win and older rows survive", #merged == 4 and merged[2].state == "running" and merged[4].name == "Older")
	feed.turn.started_at = 1000
	for i = 4, 8 do
		table.insert(feed.subagents, { name = "A" .. i, state = "starting" })
	end
	check("feed history: size-guard boundary retains discovery", Subagents.feed_history(feed))
	for i = 9, 12 do
		table.insert(feed.subagents, { name = "A" .. i, state = "starting" })
	end
	local all = Subagents.merge_feed(feed, { { name = "Older", path = "Older.jsonl", state = "running" } }, { ["Older.jsonl"] = 850 })
	check("feed history: every feed row and older row is kept", #all == 13 and all[13].name == "Older", tostring(#all))
	feed.subagents_live, feed.bound_at = 11, 900
	local late = Subagents.merge_feed(feed, { { name = "Late", path = "Late.jsonl", state = "running" } }, { ["Late.jsonl"] = 1000 })
	check("feed history: a whole live list takes no running folder row", #late == 12, tostring(#late))
end

-- What the tails read: one map by the file's full path, bounded, the least
-- recently used out first. The daemon lives for days, and every subagent file
-- of every card ever opened used to leave an entry for good.
local function tool(name: string)
	return { name = name, target = name, full = name }
end
local function held_count(cache: Subagents.Cache): number
	local n = 0
	for _ in cache.entries do
		n += 1
	end
	return n
end

do
	local cache = Subagents.cache()
	check("the cap is far above any listing", cache.cap == Subagents.CACHE_CAP and Subagents.CACHE_CAP == 2000)
	check("a lookup of a file nobody stored makes no entry", Subagents.lookup(cache, "/s/a/One.jsonl") == nil and cache.count == 0 and held_count(cache) == 0)
	local held = Subagents.entry(cache, "/s/a/One.jsonl")
	held.tool, held.ended, held.tailed = tool("bash"), true, { mtime = 1000, at = 1005 }
	local again = Subagents.lookup(cache, "/s/a/One.jsonl")
	check("an entry holds the last tool, the end and the record of the tail", again == held and again.tool ~= nil and again.tool.name == "bash" and again.ended == true and again.tailed ~= nil and again.tailed.mtime == 1000)
	check("storing a file again finds its entry", Subagents.entry(cache, "/s/a/One.jsonl") == held and cache.count == 1)
end

-- The cap holds after many distinct files, and the newest stay.
do
	local cache = Subagents.cache(50)
	for i = 1, 5000 do
		Subagents.entry(cache, "/s/f/Run" .. i .. ".jsonl").ended = true
	end
	check("the cap holds after many distinct files", cache.count == 50 and held_count(cache) == 50, cache.count .. "/" .. held_count(cache))
	check("the files that stay are the newest, the oldest went first", cache.entries["/s/f/Run5000.jsonl"] ~= nil and cache.entries["/s/f/Run4951.jsonl"] ~= nil and cache.entries["/s/f/Run4950.jsonl"] == nil and cache.entries["/s/f/Run1.jsonl"] == nil)
end

-- A file used since the others survives the eviction, whether it was looked up
-- or stored again; an unused one goes in the order it was last used.
do
	local cache = Subagents.cache(3)
	for _, name in { "A", "B", "C" } do
		Subagents.entry(cache, name).ended = true
	end
	Subagents.lookup(cache, "A")
	Subagents.entry(cache, "D")
	check("a looked-up entry survives, the least recently used goes first", cache.entries["A"] ~= nil and cache.entries["B"] == nil and cache.entries["C"] ~= nil and cache.entries["D"] ~= nil and cache.count == 3)
	Subagents.entry(cache, "E")
	check("and then the next one", cache.entries["A"] ~= nil and cache.entries["C"] == nil and cache.entries["D"] ~= nil and cache.entries["E"] ~= nil)
	Subagents.entry(cache, "A")
	Subagents.entry(cache, "F")
	check("an entry stored again survives as well", cache.entries["A"] ~= nil and cache.entries["D"] == nil and cache.entries["E"] ~= nil and cache.entries["F"] ~= nil)
	Subagents.entry(cache, "G")
	Subagents.entry(cache, "H")
	check("one nobody uses goes in the end", cache.entries["A"] == nil and cache.count == 3 and held_count(cache) == 3)
	-- A lookup of a file that has no entry makes none, so listing many files uses up nothing.
	for i = 1, 100 do
		Subagents.lookup(cache, "/s/never/" .. i)
	end
	check("a lookup of a file nobody stored makes no entry, so no listing fills the map", cache.count == 3 and held_count(cache) == 3 and cache.entries["H"] ~= nil)
end

-- A failed read drops the record of its tail and keeps what earlier tails
-- read; an entry that held only that record goes.
do
	local cache = Subagents.cache(10)
	local done = Subagents.entry(cache, "/s/a/Done.jsonl")
	done.ended, done.tool, done.read, done.tailed = true, tool("x"), true, { mtime = 1010, at = 1011 }
	Subagents.read_failed(cache, "/s/a/Done.jsonl")
	check("a failed read drops its record and keeps the result", done.tailed == nil and done.ended == true and done.tool ~= nil and cache.count == 1)
	Subagents.entry(cache, "/s/a/Fresh.jsonl").tailed = { mtime = 1000, at = 1005 }
	Subagents.read_failed(cache, "/s/a/Fresh.jsonl")
	check("and an entry that held only that record", cache.entries["/s/a/Fresh.jsonl"] == nil and cache.count == 1 and held_count(cache) == 1)
	Subagents.read_failed(cache, "/s/a/Nothing.jsonl")
	check("a failed read of a file with no entry makes none", cache.entries["/s/a/Nothing.jsonl"] == nil and cache.count == 1)
end

T.done()
