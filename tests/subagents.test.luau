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

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
