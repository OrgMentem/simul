--!nonstrict
-- Run with: luau tests/btw.test.luau
local Btw = require("../lib/btw")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- Where omp keeps a session's side questions.
check("dir: beside the session file", Btw.dir("/s/a/2026-11-04T09-43-28Z_01a1.jsonl") == "/s/a/2026-11-04T09-43-28Z_01a1/btw-history")
check("dir: no session, or not a session file, gives none", Btw.dir(nil) == nil and Btw.dir("/s/a/notes.txt") == nil)

-- Only records count, the newest names, at most MAX_FILES.
local names = { "entry-15c0ca80a5fb6653.json.lock", "entry-15c0ca80a5fb6653.json", "entry-15c0c9b2ab3b6650.json", "sessions", "entry-15c0c9b2ab3b6650.title" }
local newest = Btw.newest_names(names)
check("names: records only, oldest first", #newest == 2 and newest[1] == "entry-15c0c9b2ab3b6650.json" and newest[2] == "entry-15c0ca80a5fb6653.json")
local many = {}
for i = 1, Btw.MAX_FILES + 5 do
	table.insert(many, string.format("entry-%016x.json", i))
end
local capped = Btw.newest_names(many)
check("names: the newest MAX_FILES", #capped == Btw.MAX_FILES and capped[#capped] == string.format("entry-%016x.json", Btw.MAX_FILES + 5) and capped[1] == string.format("entry-%016x.json", 6))

-- A record from omp's JSON; anything else is none.
local raw = { id = "a1", question = "what is it about", answer = "A story.", status = "complete", createdAt = 1000000, updatedAt = 1005000, leafId = "x" }
local record = Btw.from(raw)
check("from: omp's fields, times in seconds", record ~= nil and record.question == "what is it about" and record.answer == "A story." and record.created == 1000 and record.updated == 1005)
check("from: a running record has no answer yet", Btw.from({ id = "a2", question = "q", status = "running", createdAt = 2000000 }).answer == "")
check("from: no id or question is no record", Btw.from({ question = "q" }) == nil and Btw.from({ id = "x" }) == nil and Btw.from("text") == nil)

-- The card shows the newest asked, not closed, still running or recent.
local old = Btw.from({ id = "old", question = "old", answer = "a", status = "complete", createdAt = 1000000, updatedAt = 1000000 })
local new = Btw.from({ id = "new", question = "new", answer = "b", status = "complete", createdAt = 2000000, updatedAt = 2000000 })
local stuck = Btw.from({ id = "run", question = "run", answer = "", status = "running", createdAt = 500000, updatedAt = 500000 })
check("pick: the newest asked", Btw.pick({ new, old }, nil, 2100).id == "new")
check("pick: a closed one gives way to the one before", Btw.pick({ new, old }, { new = true }, 2100).id == "old")
check("pick: an answer older than KEEP_S is gone", Btw.pick({ new, old }, nil, 2000 + Btw.KEEP_S + 1) == nil)
check("pick: a running one stays however old", Btw.pick({ stuck }, nil, 500 + Btw.KEEP_S * 3).id == "run")
check("pick: none", Btw.pick({}, nil, 0) == nil)

-- omp 18.19: a topic's follow-ups; the record is its latest turn.
local topic = Btw.from({ id = "t1", question = "first", answer = "one", status = "complete", createdAt = 1000000, updatedAt = 1001000,
	followUps = { { question = "second", answer = "", status = "running", createdAt = 3000000, updatedAt = 3000000 } } })
check("from: a follow-up is the record's latest turn, under the topic's id", topic ~= nil and topic.id == "t1" and topic.question == "second" and topic.status == "running" and topic.created == 3000)
local plain = Btw.from({ id = "t2", question = "only", answer = "a", status = "complete", followUps = {} })
check("from: an empty follow-up list leaves the first turn", plain ~= nil and plain.question == "only" and plain.answer == "a")

-- A finished turn with no text is told apart from an answer.
check("empty: complete with no text", Btw.empty(Btw.from({ id = "e", question = "q", answer = " \n", status = "complete" })))
check("empty: an answer, a running turn or an error is not", not Btw.empty(new) and not Btw.empty(stuck) and not Btw.empty(Btw.from({ id = "x", question = "q", answer = "", status = "complete", error = "boom" })))

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
