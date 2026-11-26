--!nonstrict
-- Run with: luau tests/subagents.test.luau
local Subagents = require("../lib/subagents")
local C = require("../lib/contracts")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function names(rows: { any }): string
	local out = {}
	for _, row in rows do
		table.insert(out, row.name .. ":" .. row.state)
	end
	return table.concat(out, ",")
end

local files = Subagents.parse_stat(table.concat({
	"1000 MapReader.jsonl",
	"1100 MapReader.md",
	"1200 FixTotals.jsonl",
	"1190 Probe.jsonl",
	"1150 FixTotals/FixTotals.Scout.jsonl",
	"1210 Tan-15c15297f0fdbcac.jsonl",
	"100 Old.jsonl",
	"120 Old.md",
	"500 Ancient.jsonl",
	"garbage line",
}, "\n"))
check("parse_stat: mtime and path per line, other lines dropped", files["MapReader.jsonl"] == 1000 and files["FixTotals/FixTotals.Scout.jsonl"] == 1150 and files["garbage line"] == nil)

local k1, n1 = Subagents.label("Tan-15c15297f0fdbcac.jsonl")
local k2, n2 = Subagents.label("FixTotals/FixTotals.Scout.jsonl")
local k3, n3 = Subagents.label("Probe.jsonl")
check("label: a /tan agent, a nested one and a plain one", k1 == "tan" and n1 == "tan bcac" and k2 == "nested" and n2 == "FixTotals › Scout" and k3 == "agent" and n3 == "Probe")

local rows = Subagents.rows({
	files = files,
	now = 1220,
	started = 900,
	working = true,
	tasks = { MapReader = "Find where the reader drops results" },
	ended = { ["Probe.jsonl"] = true },
	tools = { ["FixTotals.jsonl"] = { name = "bash", target = "npm test" }, ["MapReader.jsonl"] = { name = "read", target = "a.ts" } },
})
check("rows: this turn's agents of every kind, running first and newest first, old turns left out", names(rows) == "tan bcac:running,FixTotals:running,FixTotals › Scout:running,Probe:done,MapReader:done", names(rows))
local by: { [string]: any } = {}
for _, row in rows do
	by[row.name] = row
end
check("rows: a done agent keeps its task and drops its tool", by.MapReader.task == "Find where the reader drops results" and by.MapReader.tool == nil)
check("rows: a running agent shows its last tool", by.FixTotals.tool ~= nil and by.FixTotals.tool.target == "npm test" and by["tan bcac"].kind == "tan")

local idle = Subagents.rows({ files = files, now = 1220, started = 900, working = false })
check("rows: an idle agent's card keeps only agents still at work", names(idle) == "tan bcac:running,FixTotals:running,Probe:running,FixTotals › Scout:running", names(idle))
local later = Subagents.rows({ files = files, now = 1220 + Subagents.RECENT_S + 60, started = 900, working = false })
check("rows: an agent quiet past RECENT_S leaves an idle card", #later == 0)

local many: { [string]: number } = {}
for i = 1, C.LIMIT.subagents + 3 do
	many["A" .. i .. ".jsonl"] = 1000 + i
end
check("rows: at most LIMIT.subagents", #Subagents.rows({ files = many, now = 1100, started = 900, working = true }) == C.LIMIT.subagents)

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
			{ path = "Tan-abcdef.jsonl", state = "done", tool = { name = "bash" } },
		},
	}
	local fed = Subagents.feed_rows(feed)
	check("feed rows: starting maps to running without a file", fed[1].name == "Starting" and fed[1].state == "running" and fed[1].path == nil and fed[1].task == "Inspect")
	check("feed rows: nested and tan labels match directory rows", fed[2].kind == "nested" and fed[2].name == "FixTotals › Scout" and fed[2].tool.name == "read" and fed[3].name == "tan cdef" and fed[3].tool == nil)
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
	for i = 9, C.LIMIT.subagents do
		table.insert(feed.subagents, { name = "A" .. i, state = "starting" })
	end
	local capped = Subagents.merge_feed(feed, { { name = "Older", path = "Older.jsonl", state = "running" } }, { ["Older.jsonl"] = 850 })
	check("feed history: merged rows keep the card limit", #capped == C.LIMIT.subagents)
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

-- The record of the tails goes with a folder change or a failed read; what the
-- tails read stays, and an entry that held only a record goes.
do
	local cache = Subagents.cache(10)
	local done = Subagents.entry(cache, "/s/a/Done.jsonl")
	done.ended, done.tool, done.tailed = true, tool("x"), { mtime = 1000, at = 1005 }
	Subagents.entry(cache, "/s/a/Only.jsonl").tailed = { mtime = 1000, at = 1005 }
	Subagents.forget_reads(cache)
	check("forget_reads drops the records and keeps what the tails read", done.tailed == nil and done.ended == true and done.tool ~= nil and cache.entries["/s/a/Done.jsonl"] == done)
	check("and an entry that held only a record", cache.entries["/s/a/Only.jsonl"] == nil and cache.count == 1 and held_count(cache) == 1)
	done.tailed = { mtime = 1010, at = 1011 }
	Subagents.read_failed(cache, "/s/a/Done.jsonl")
	check("a failed read drops its record and keeps the result", done.tailed == nil and done.ended == true and cache.count == 1)
	Subagents.entry(cache, "/s/a/Fresh.jsonl").tailed = { mtime = 1000, at = 1005 }
	Subagents.read_failed(cache, "/s/a/Fresh.jsonl")
	check("and an entry that held only that record", cache.entries["/s/a/Fresh.jsonl"] == nil and cache.count == 1 and held_count(cache) == 1)
	Subagents.read_failed(cache, "/s/a/Nothing.jsonl")
	check("a failed read of a file with no entry makes none", cache.entries["/s/a/Nothing.jsonl"] == nil and cache.count == 1)
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
