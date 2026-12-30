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
	{ "set +e; cd ~/Projects/demo-app && rg -n 'runs' src | head", "Searching the code" },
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
-- omp's agent:// calls: a write messages a subagent, a read takes its result.
for _, case in {
	{ "write", "agent://Access", "Messaging Access" },
	{ "write", "agent://all", "Messaging all subagents" },
	{ "write", "agent://Access/model", "Changing Access's settings" },
	{ "read", "agent://Access", "Reading Access's result" },
	{ "read", "agent://peers", "Checking other agents" },
	{ "write", "/work/agent.md", "Writing agent.md" },
	{ "write", "agent://Access?progress", "Messaging Access" },
	{ "write", "agent://Access/", "Messaging Access" },
	{ "write", "agent://12345/Access", "Messaging 12345/Access" },
	{ "write", "agent://12345/Access/effort", "Changing 12345/Access's settings" },
	{ "write", "agent://Access/model?x=1", "Changing Access's settings" },
	{ "read", "agent://12345/Access", "Reading 12345/Access's result" },
	{ "read", "agent://Parent.Child/reports/0", "Reading Parent.Child's result" },
} do
	local said = Steps.words({ name = case[1], target = case[2] })
	check("words: " .. case[1] .. " " .. case[2], said == case[3], said)
end
check("counts: a message to a subagent is a message, not an edit", Steps.count_kind({ name = "write", target = "agent://Access" }) == "agent_message"
	and Steps.count_words("agent message", 2) == "2\u{a0}messages" and Steps.count_kind({ name = "write", target = "a.ts" }) == "write")
check("receipts: only a plain delivery is routine", Steps.routine_receipt("Delivered to Access.") and not Steps.routine_receipt("Queued for Access (was parked; revived).")
	and not Steps.routine_receipt("Broadcast delivered to 1 of 2 peer(s).\n- A: delivered\n- B: failed — not running") and not Steps.routine_receipt(nil))
local function send(to: string, failed: boolean?, started: number, ended: number?): any
	return { k = "call", name = "write", target = "agent://" .. to, full = "Report back.", failed = failed, started = started, ended = ended }
end
local spread = Steps.facts({ send("A", true, 1, 2), send("B", true, 2, 3), send("C", true, 3, 4), send("D", nil, 100) })
check("facts: the same text failing for different agents is not one stuck step", spread == nil or spread.fails == nil)
local sent = Steps.facts({ send("A", nil, 1, 2), send("B", nil, 3) })
check("facts: a message is no changed file", sent == nil or sent.files == nil)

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
	{ id = "bg_1", kind = "bash", label = "Tests", command = "npm test", status = "running", caption = "12 passed" },
}
local waits = Steps.waits(subs, jobs, nil, 20)
check("waits: a subagent's task job is not counted twice, an older end is left out", #waits.subagents == 2 and #waits.jobs == 1)
local line, bad = Steps.wait_text(waits)
check("wait: how many subagents are done, then the newest step, with no name and no job", line == "1/2 · Editing steps.luau", line)
check("wait: work through subagents is told apart from a wait", Steps.helped(waits) and not Steps.helped(Steps.waits({ subs[2] }, { jobs[2] }, nil, 20)))
check("wait: work that runs is not bad", not bad)
check("wait: the tooltip names what runs, with its step", Steps.wait_tip(waits) == "At work\nTests: 12 passed\nFixTotals: editing steps.luau", Steps.wait_tip(waits))
check("wait: one subagent shows its step alone", (Steps.wait_text(Steps.waits({ subs[1] }, nil, nil, 20))) == "Editing steps.luau")
local function step_of(target: string): string
	return (Steps.wait_text(Steps.waits({ { name = "A", state = "running", tool = { name = "read", target = target } } }, nil, nil, 20)))
end
check("wait: a step has no line numbers", step_of("/w/a.luau:10-40,90:raw") == "Reading a.luau" and step_of("/w/a.luau:50") == "Reading a.luau" and step_of("/w/a.luau") == "Reading a.luau"
	and step_of("/w/a.luau:-12") == "Reading a.luau" and step_of("/w/a.luau:raw:10-40") == "Reading a.luau" and step_of("/w/draw") == "Reading draw", step_of("/w/a.luau:10-40,90:raw"))
check("wait: a step names no other agent", step_of("agent://Reviewer") == "Reading an agent's result", step_of("agent://Reviewer"))
check("wait: a subagent's own wait is no step", (Steps.wait_text(Steps.waits({ { name = "A", state = "running", tool = { name = "wait" } }, { name = "B", state = "running", tool = { name = "read", target = "a.luau" } } }, nil, nil, 20))) == "2 · Reading a.luau")
local early = Steps.waits({}, { { id = "Review", kind = "task", label = "Review", status = "running", started = 10 } }, nil, 20)
check("waits: a task with no subagent row yet is a subagent at work", Steps.helped(early) and #early.jobs == 0 and (Steps.wait_text(early)) == "1\u{a0}subagent", (Steps.wait_text(early)))
check("wait: subagents with no step yet are counted", (Steps.wait_text({ subagents = { { name = "A", state = "running" } }, jobs = {} })) == "1\u{a0}subagent"
	and (Steps.wait_text({ subagents = { { name = "A", state = "running" }, { name = "B", state = "done" } }, jobs = {} })) == "1/2\u{a0}subagents")
-- `wait` returns at each end: the next call still counts the same group.
local function count(rows: any, tasks: any): string
	return (Steps.wait_text(Steps.waits(rows, tasks, nil, 20)))
end
check("waits: a task and its row under another name count once", count({ { id = "Flaky", name = "Flaky", state = "running", started = 12 } }, { { id = "bg_2", agent = "Flaky", kind = "task", label = "/tan retries", status = "running", started = 12 } }) == "1\u{a0}subagent")
check("waits: a task and its row with no session yet count once", count({ { name = "task", job = "Review", state = "running", started = 12 } }, { { id = "Review", kind = "task", label = "Review", status = "running", started = 12 } }) == "1\u{a0}subagent")
check("waits: a task's own id names no other subagent", count({ { id = "bg_2", name = "bg_2", state = "running", started = 12 } }, { { id = "bg_2", agent = "Flaky", kind = "task", label = "/tan retries", status = "running", started = 12 } }) == "2\u{a0}subagents")
check("waits: a new run hides behind no row of an earlier one", count({ { name = "A", state = "done", started = 1, ended = 10 } }, { { id = "A", kind = "task", label = "A", status = "running", started = 23 } }) == "1\u{a0}subagent")
check("waits: an ended task beside its row counts once", count({ { id = "Flaky", name = "Flaky", state = "done", ended = 25 }, { name = "B", state = "running" } },
	{ { id = "bg_2", agent = "Flaky", kind = "task", label = "/tan retries", status = "completed", ended = 25 }, { id = "B", kind = "task", label = "B", status = "running", started = 5 } }) == "1/2\u{a0}subagents")
local tan = { { id = "Flaky", name = "Flaky", state = "done", ended = 25 } }
local tan_job = { { id = "bg_2", agent = "Flaky", kind = "task", label = "/tan retries", status = "failed", ended = 25 } }
check("waits: a failed task is told by its row, else by its job", count(tan, tan_job) == "1\u{a0}subagent failed" and count(nil, tan_job) == "Failed: /tan retries", count(tan, tan_job))
local beside = { tan[1], { id = "B", name = "B", state = "running" } }
check("waits: a failed task under another name does not count as done", count(beside, tan_job) == "2\u{a0}subagents", count(beside, tan_job))
local worst = Steps.wait_tip({ subagents = { { name = "A", state = "running" } }, jobs = { { name = "Build", status = "running" }, { name = "Lint", status = "failed" } } })
check("wait: what failed comes first in the tooltip", worst == "At work\nFailed: Lint\nBuild\nA", worst)
local members = { { name = "A", state = "running", started = 1 }, { name = "B", state = "done", started = 11, ended = 15 }, { name = "C", state = "done", started = 1, ended = 9 } }
local group = Steps.waits(members, { { id = "A", kind = "task", label = "A", status = "running", started = 10 } }, nil, 20)
check("waits: one of the same group that ended before this call is done; one from before this run began is left out", (Steps.wait_text(group)) == "1/2\u{a0}subagents", (Steps.wait_text(group)))
check("waits: with no job to say when the run began, only this call's ends count", (Steps.wait_text(Steps.waits(members, nil, nil, 20))) == "1\u{a0}subagent")
local failed, is_bad = Steps.wait_text({ subagents = {}, jobs = { { name = "Build", status = "failed" }, { name = "Lint", status = "running" } } })
check("wait: a failed job is bad", failed == "Failed: Build" and is_bad, failed)
local alone, alone_bad = Steps.wait_text({ subagents = {}, jobs = { { name = "Lint", status = "failed" } }, reply = true })
check("wait: a failure is told also when nothing runs", alone == "Failed: Lint" and alone_bad, alone)
local function job_line(job: any): string
	job.id, job.status = "bg_1", "running"
	if job.command == nil then job.command = job.label elseif job.command == false then job.command = nil end
	return (Steps.wait_text(Steps.waits(nil, { job }, nil, 20)))
end
local COMMAND = "cargo clean 2>&1 | tail -1; export JOBS=2; cargo build --release --..."
for _, case in {
	{ "a caption gives its first clause, not the command", { label = COMMAND, caption = "Builds the release, then polls it every 8s up to 2 min" }, "Builds the release" },
	{ "a caption with no clause stays whole", { label = COMMAND, caption = "Runs the tests" }, "Runs the tests" },
	{ "a number's comma ends no clause", { label = COMMAND, caption = "Reads 1,000 rows; then stops" }, "Reads 1,000 rows" },
	{ "a short command gives way to its caption", { label = "./deploy --staging", caption = "Deploys to staging" }, "Deploys to staging" },
	{ "a job's own name goes before its caption", { label = "Release build", command = "cargo build", caption = "Builds the release" }, "Release build" },
	{ "a job's own name stays with a shell sign in it", { label = "Run QA & lint", command = "npm run lint", caption = "Checks code, then exits" }, "Run QA & lint" },
	{ "a job's own name stays when its command starts with it", { label = "npm", command = "npm test", caption = "Runs the tests" }, "npm" },
	{ "a blank caption gives way to the command", { label = "npm test", caption = " \n " }, "npm test" },
	{ "a command that the feed cut is no name", { label = string.rep("a", 119) .. "…", command = string.rep("a", 200), caption = "Runs a" }, "Runs a" },
	{ "a job with no label shows no id", { label = "bg_1", command = false }, "1\u{a0}job" },
	{ "a job with no label gives way to its caption", { label = "bg_1", command = false, caption = "Checks changes" }, "Checks changes" },
	{ "two short commands on two lines are only a job", { label = "npm test npm start", command = "npm test\nnpm start" }, "1\u{a0}job" },
	{ "a job of an older feed, with no command, gives way to its caption", { label = "cargo test --workspace --all-features", command = false, caption = "Runs every test" }, "Runs every test" },
	{ "a long command with no caption is only a job", { label = COMMAND }, "1\u{a0}job" },
	{ "a short plain command names itself", { label = "npm test" }, "npm test" },
} :: { any } do
	check("wait: " .. case[1], job_line(case[2]) == case[3], job_line(case[2]))
end
check("wait: a blank caption adds nothing to the tooltip",
	Steps.wait_tip(Steps.waits(nil, { { id = "a", label = "npm test", command = "npm test", status = "running", caption = "" } }, nil, 20)) == "Waiting for\nnpm test")
local function broken(caption: string?): string
	return (Steps.wait_text(Steps.waits(nil, { { id = "a", label = COMMAND, command = COMMAND, status = "failed", caption = caption, ended = 30 }, { id = "b", label = "Lint", status = "running" } }, nil, 20)))
end
check("wait: a failed job is told by its caption, never its command", broken("Builds the release, then stops") == "Failed: Builds the release" and broken() == "Job failed", broken())
check("wait: no tooltip shows a command", not string.find(Steps.wait_tip(Steps.waits(nil, { { id = "a", label = COMMAND, command = COMMAND, status = "running" } }, nil, 20)), "cargo", 1, true))
-- A subagent's row says only that it stopped: its task job says it failed or
-- was cancelled, and neither counts as done.
local ended = { { name = "A", state = "done", ended = 25 }, { name = "B", state = "running" }, { name = "C", state = "done", ended = 26 } }
local function task_job(name, status) return { id = name, kind = "task", label = name, status = status, ended = 26 } end
local broke, broke_bad = Steps.wait_text(Steps.waits(ended, { task_job("A", "failed") }, nil, 20))
check("waits: a failed subagent is not counted done, and the work goes on", broke == "1/3\u{a0}subagents" and broke_bad == false, broke)
local lost, lost_bad = Steps.wait_text({ subagents = { { name = "A", state = "failed" }, { name = "B", state = "failed" } }, jobs = {} })
check("wait: failed subagents are told once none works", lost == "2\u{a0}subagents failed" and lost_bad == true, lost)
local dropped, dropped_bad = Steps.wait_text(Steps.waits(ended, { task_job("A", "cancelled") }, nil, 20))
check("waits: a cancelled subagent is not counted done", dropped == "1/2\u{a0}subagents" and dropped_bad == false, dropped)
local function gone(status) return { { id = "j", label = "Build", status = status, ended = 26 }, { id = "k", label = "Lint", status = "running" }, { id = "l", label = "Docs", status = "running" } } end
local cut = Steps.wait_text({ subagents = {}, jobs = gone("cancelled") })
check("wait: a cancelled job is not counted done", cut == "3\u{a0}jobs", cut)
local asked = Steps.waits(nil, nil, { { to = 3, at = 1, expects_reply = true } }, 20)
check("wait: a message reply, named by the caller", Steps.wait_text(asked) == "Reply" and Steps.wait_text(asked, "Reply from KEYS") == "Reply from KEYS")
check("wait: a reply from an agent that is gone, in the tooltip", Steps.wait_tip(asked) == "Waiting for a reply", Steps.wait_tip(asked))
check("wait: a reply stands after what runs", (Steps.wait_text(Steps.waits(nil, { jobs[2] }, nil, 20), "Reply from KEYS")) == "Tests · Reply from KEYS")
check("wait: a job is told by its data, not by its name", Steps.tells({ subagents = {}, jobs = { { name = "Waiting", status = "running" } } }) and not Steps.tells(asked)
	and not Steps.tells({ subagents = { { name = "A", state = "done" } }, jobs = { { name = "B", status = "completed" } } }))
check("wait: nothing known", (Steps.wait_text({ subagents = {}, jobs = {} })) == "Waiting" and Steps.wait_tip({ subagents = {}, jobs = {} }) == "Waiting")
local many: { any } = {}
for i = 1, 11 do many[i] = { name = "A" .. i, state = "running" } end
local tip = Steps.wait_tip({ subagents = many, jobs = {}, more_agents = 4 })
check("wait: a long tooltip ends with how many more", select(2, string.gsub(tip, "\n", "")) == 9 and string.sub(tip, -8) == "\n+7 more", tip)
local replied = Steps.wait_tip({ subagents = many, jobs = {}, more_agents = 4 }, "Reply from KEYS, NOTES")
check("wait: a long tooltip keeps the reply's names", select(2, string.gsub(replied, "\n", "")) == 9 and string.sub(replied, -31) == "\nReply from KEYS, NOTES\n+8 more", replied)
check("step: a waiting call leaves no step line", Steps.step({ lead = "Waiting now.", waits = waits }, { name = "wait" }) == nil)
check("signal: a wait is never long", Steps.signal(long, { name = "wait" }, 3600) == nil)

-- The latest test run is in the background: an earlier pass says nothing of it.
do
	local ran = call("bash", "bun test", nil, 1, 2)
	local later = call("bash", "bun test", nil, 3, 3)
	later.bg = "bg_1"
	local step = Steps.facts({ ran, later, call("read", "a", nil, 4, 5) })
	check("facts: a later test run in the background leaves the tests unknown", step == nil or step.tests == nil)
end

-- A test runner is a whole word, not part of one.
for _, case in {
	{ "python3 inspect.py", "Running inspect.py" },
	{ "bash latest.sh", "Running latest.sh" },
	{ "node contest.js", "Running contest.js" },
	{ "npm run test:unit", "Running tests" },
	{ "python3 test1.py", "Running tests" },
	{ "npm run test2", "Running tests" },
	{ "bash runtests.sh", "Running tests" },
	{ "python3 -m pytest -q", "Running tests" },
	{ "luau tests/steps.test.luau", "Running tests" },
	{ "set -euo pipefail; bun test | tail -3", "Running tests" },
} do
	check("words: " .. case[1], words(case[1]) == case[2], words(case[1]))
end

-- "tests pass" only when the command's status is the tests' own.
local function tests_of(command: string, failed: boolean?): string?
	local step = Steps.facts({ call("bash", command, failed, 1, 2) })
	return step and step.tests
end
for _, command in { "bun test", "cd app && bun test 2>&1", "bun test && echo ok", "set -o pipefail; bun test | tail -20", "bun test &> log.txt" } do
	check("tests pass: " .. command, tests_of(command) == "pass", tests_of(command))
end
for _, command in { "bun test 2>&1 | tail -20", "bun test || true", "bun test; echo done", "bun test\necho done", "bun test &", "nohup bun test > log 2>&1 &" } do
	check("no claim: " .. command, tests_of(command) == nil and tests_of(command, true) == nil, tests_of(command))
end
-- Behind pipefail a filter's own status can fail the line: only a stage that
-- passes its input on keeps the claim of a failure.
for _, command in { "set -o pipefail; bun test 2>&1 | grep -E 'fail|error'", "set -o pipefail; bun test | tail -20 | rg x" } do
	check("no failure claim: " .. command, tests_of(command, true) == nil, tests_of(command, true))
end
for _, command in { "set -o pipefail; bun test 2>&1 | tail -20", "set -o pipefail; bun test | cat", "set -o pipefail; bun test | tee log | tail -3" } do
	check("tests fail: " .. command, tests_of(command, true) == "fail", tests_of(command, true))
end
for _, command in { "bun test --grep 'o pipefail' | tail -3", "bun test | tee pipefail.log", "bun test | tail -3 # set -o pipefail" } do
	check("no claim without set -o pipefail: " .. command, tests_of(command) == nil, tests_of(command))
end
check("tests pass: set -e -o pipefail", tests_of("set -e -o pipefail; bun test | tail -3") == "pass")
check("tests fail: a plain failed run", tests_of("bun test", true) == "fail")
check("no claim: a chain that failed after its tests", tests_of("bun test && ./deploy.sh", true) == nil)

do
	local tested = call("bash", "bun test", nil, 1, 2)
	local wrote = call("write", "a.ts", nil, 3, 4)
	wrote.target = "a.ts"
	local after = Steps.facts({ tested, wrote })
	check("an edit after the tests drops the pass", after ~= nil and after.files == 1 and after.tests == nil, after and after.tests)
	local broke = Steps.facts({ call("bash", "bun test", true, 1, 2), wrote })
	check("a failure stays after an edit", broke ~= nil and broke.tests == "fail")
end

do
	local tested = call("bash", "bun test", nil, 1, 2)
	local skipped = call("write", "a.ts", nil, 3, 4)
	skipped.target, skipped.halt = "a.ts", "skipped"
	local kept = Steps.facts({ tested, skipped })
	check("a skipped edit changes no file and keeps the pass", kept ~= nil and kept.files == nil and kept.tests == "pass")
	local cut = call("bash", "bun test", nil, 3, 4)
	cut.halt = "stopped"
	local stopped = Steps.facts({ tested, cut })
	check("a stopped test run leaves the tests unknown", stopped == nil or stopped.tests == nil)
end

-- One call that edits several files.
do
	local edit: any = { k = "call", name = "edit", target = "src/a.ts", more = { "src/b.ts", "notes.md" }, started = 1, ended = 2 }
	local step = Steps.facts({ edit })
	check("every file of one call counts", step ~= nil and step.files == 3, step and step.files)
	check("the line names the first and how many more", Steps.words(edit) == "Editing a.ts and 2 more", Steps.words(edit))
end

do
	local Resend = require("../lib/resend")
	local function edit(halt: string?, more: { string }?): any
		return { k = "call", name = "edit", target = "a.ts", more = more, halt = halt, started = 1, ended = 2 }
	end
	local _, edits, unsure = Resend.counts({ items = { edit(nil, { "b.ts" }), edit("skipped") }, omitted = 0, whole = true }, nil)
	check("a rewind counts every file of an edit, and no skipped one", edits == 2 and not unsure, tostring(edits))
	local _, _, cut = Resend.counts({ items = { edit("stopped") }, omitted = 0, whole = true }, nil)
	check("a rewind is unsure of a cut edit", cut)
end

check("lead: e.g. does not end the sentence", (Steps.facts({ { k = "text", text = "Check the files, e.g. the config. Then stop." } }) :: any).lead == "Check the files, e.g. the config.")

T.done()
