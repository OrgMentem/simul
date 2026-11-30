--!nonstrict
-- Run with: luau tests/steps.test.luau
local Steps = require("../lib/steps")

local T = require("./helpers/check")
local check = T.check

local function words(command: string): string
	return Steps.words({ name = "bash", target = command })
end

-- Commands in plain words: what only sets the scene goes, the first command counts.
for _, case in {
	{ "ssh buildbox 'bash -s' -- 2.6.2 < scripts/probe.sh", "Working on buildbox" },
	{ "set +e; cd ~/@dev/pixel-forge && rg -n 'runs' src | head", "Searching the code" },
	{ "rumen-patrol --help 2>&1 | head -n 20; cat x", "Checking how rumen-patrol works" },
	{ "cd ios && xcodebuild -scheme Tern archive", "Building the project" },
	{ "AGENT=1 bash tests/run.sh", "Running tests" },
	{ "git commit -am x", "Saving changes" },
	{ "npm install", "Installing packages" },
	{ "curl -s https://api.github.com/repos/x", "Calling api.github.com" },
	{ "python3 scripts/gen.py", "Running gen.py" },
	{ "foo-cli --json", "Running foo-cli" },
} do
	check("words: " .. case[1], words(case[1]) == case[2], words(case[1]))
end
check("words: an edit names its file", Steps.words({ name = "edit", target = "/work/app/lanes.css" }) == "Editing lanes.css")
check("counts: commands and edits", Steps.count_words("bash", 3) == "3\u{a0}commands" and Steps.count_words("edit", 1) == "1\u{a0}edit")
check("counts: an unknown tool keeps its name", Steps.count_words("lsp", 2) == nil)

local function call(name: string, full: string, failed: boolean?, started: number?, ended: number?): any
	return { k = "call", name = name, target = full, full = full, failed = failed, started = started, ended = ended }
end

-- The lead: the newest heading or message, while at most two calls followed it.
local fresh = Steps.facts({ { k = "text", text = "I check the options first. Then I run it." }, call("read", "a", nil, 1, 2), call("bash", "x --help", nil, 3) })
check("facts: a message two calls back leads, its first sentence", fresh ~= nil and fresh.lead == "I check the options first.", fresh and fresh.lead)
local stale = Steps.facts({ { k = "text", text = "Old plan." }, call("read", "a", nil, 1, 2), call("read", "b", nil, 2, 3), call("bash", "ls", nil, 3) })
check("facts: a message three calls back does not lead", stale ~= nil and stale.lead == nil)
local raw = Steps.facts({ { k = "think", text = "I should look at the file." }, call("bash", "ls", nil, 3) })
check("facts: a thought with no heading does not lead", raw ~= nil and raw.lead == nil)
local head = Steps.facts({ { k = "think", text = "**Locating test boundaries**\n\nMore." }, call("grep", "x", nil, 3) })
check("facts: a thought heading leads", head ~= nil and head.lead == "Locating test boundaries")

-- Stuck, long and the outcome.
local test = "bun test cards"
local stuck = Steps.facts({
	call("edit", "/w/a.luau", nil, 1, 2), call("bash", test, true, 2, 3), call("bash", test, true, 3, 4), call("bash", test, true, 4, 5), call("bash", test, nil, 100),
})
check("facts: the running call's failed runs and start", stuck ~= nil and stuck.fails == 3 and stuck.since == 100 and stuck.files == 1 and stuck.tests == "fail")
check("signal: three failed runs are stuck", (Steps.signal(stuck, { name = "bash", target = test }, 110)) == "The same step failed 3 times · trying again")
local long = { since = 0 }
check("signal: not long before 5 min", Steps.signal(long, { name = "bash", target = "make" }, 299) == nil)
check("signal: long at 5 min", (Steps.signal(long, { name = "bash", target = "make" }, 300)) == "One step has run for 5 min · building the project")
check("signal: a helper call is never long", Steps.signal(long, { name = "task" }, 3600) == nil)
check("outcome: files and tests", Steps.outcome({ files = 2, tests = "pass" }) == "2 files changed · tests pass")
check("outcome: nothing to say", Steps.outcome({ lead = "x" }) == nil)

-- A running `wait` names what can wake it.
local subs = {
	{ name = "FixTotals", state = "running", tool = { name = "edit", target = "/w/steps.luau" }, started = 10 },
	{ name = "Scout", state = "done", started = 10, ended = 30 },
	{ name = "Old", state = "done", started = 1, ended = 5 },
}
local jobs = {
	{ id = "FixTotals", kind = "task", label = "FixTotals", status = "running" },
	{ id = "bg_1", kind = "bash", label = "Tests", status = "running", caption = "12 passed" },
}
local waits = Steps.waits(subs, jobs, nil, 20)
check("waits: a subagent's task job is not counted twice, an older end is left out", #waits.subagents == 2 and #waits.jobs == 1)
local line, note, bad = Steps.wait_lines(waits)
check("wait: subagents and jobs are counted", line == "Waiting for 1\u{a0}subagent and 1\u{a0}job", line)
check("wait: what is done, then what runs", note == "1 of 3 done · FixTotals: editing steps.luau" and not bad, note)
local one, one_note = Steps.wait_lines(Steps.waits({ subs[1] }, nil, nil, 20))
check("wait: one subagent is named, with its step", one == "Waiting for FixTotals" and one_note == "Editing steps.luau", one_note)
local _, failed, is_bad = Steps.wait_lines({ subagents = { { name = "A", state = "running" } }, jobs = { { label = "Build", status = "failed" } } })
check("wait: a failed job is bad", failed == "Build failed · waiting for the rest" and is_bad)
check("wait: a handoff reply", (Steps.wait_lines(Steps.waits(nil, nil, { { to = 3, at = 1, expects_reply = true } }, 20))) == "Waiting for a reply")
check("step: the wait line replaces a lead", Steps.step({ lead = "Waiting now.", waits = waits }, { name = "wait" }) == line)
check("signal: a wait is never long", Steps.signal(long, { name = "wait" }, 3600) == nil)

T.done()
