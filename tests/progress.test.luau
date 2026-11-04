-- Run with: luau tests/progress.test.luau
local C = require("../lib/contracts")
local Progress = require("../lib/progress")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function task(content: string, status: string, blocker: string?): any
	return { content = content, status = status, blocker = blocker }
end

local function details(phases: { any }): any
	return { op = "update", phases = phases, storage = "session" }
end

local function show(value: any): string
	if type(value) == "table" then
		local parts = {}
		for key, item in value do
			table.insert(parts, tostring(key) .. "=" .. show(item))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return tostring(value)
end

-- The phase that holds the in-progress task, counts over all phases, the current task.
do
	local p = Progress.from_details(
		details({
			{ name = "Investigate", tasks = { task("Reproduce", "completed"), task("Find the call", "completed") } },
			{ name = "Fix", tasks = { task("Change the mode", "in_progress"), task("Add a test", "pending") } },
			{ name = "Ship", tasks = { task("Open the pull request", "pending") } },
		}),
		false
	)
	check("in-progress: the phase that holds it", p ~= nil and p.phase == "Fix" and p.phase_i == 2 and p.phase_n == 3, show(p))
	check("in-progress: done and total over all phases", p ~= nil and p.done == 2 and p.total == 5, show(p))
	check("in-progress: the current task", p ~= nil and p.current == "Change the mode", show(p))
	check("without with_tasks there is no task list", p ~= nil and p.tasks == nil)
	check("no raw details field", p ~= nil and (p :: any).details == nil and (p :: any).phases == nil and (p :: any).op == nil)
end

-- The in-progress task can sit behind work done out of order: the phase with it wins.
do
	local p = Progress.from_details(
		details({
			{ name = "One", tasks = { task("a", "pending"), task("b", "completed") } },
			{ name = "Two", tasks = { task("c", "in_progress") } },
		}),
		false
	)
	check("the in-progress phase wins over an earlier phase with open tasks", p ~= nil and p.phase == "Two" and p.phase_i == 2 and p.current == "c", show(p))
end

-- No in-progress task: the first phase with an open task, its first open task.
do
	local p = Progress.from_details(
		details({
			{ name = "Done", tasks = { task("a", "completed") } },
			{ name = "Next", tasks = { task("b", "pending"), task("c", "pending") } },
		}),
		false
	)
	check("no in-progress task: first phase with an open task", p ~= nil and p.phase == "Next" and p.phase_i == 2, show(p))
	check("no in-progress task: the next open task is current", p ~= nil and p.current == "b" and p.done == 1 and p.total == 3, show(p))
end

-- Abandoned tasks count as done (omp counts them closed); blocked ones stay open.
do
	local p = Progress.from_details(
		details({ { name = "Deploy", tasks = { task("a", "abandoned"), task("b", "completed"), task("c", "blocked", "waiting for a login") } } }),
		false
	)
	check("abandoned counts as done, blocked as open", p ~= nil and p.done == 2 and p.total == 3, show(p))
	check("a blocked task is the current one when nothing else is open", p ~= nil and p.current == "c", show(p))
end

-- All done: the last phase, nothing current.
do
	local p = Progress.from_details(
		details({
			{ name = "One", tasks = { task("a", "completed") } },
			{ name = "Two", tasks = { task("b", "completed"), task("c", "abandoned") } },
		}),
		false
	)
	check("all done: the last phase", p ~= nil and p.phase == "Two" and p.phase_i == 2 and p.phase_n == 2, show(p))
	check("all done: done equals total, no current task", p ~= nil and p.done == 3 and p.total == 3 and p.current == nil, show(p))
end

-- No tasks: a valid, empty list.
do
	local none = Progress.from_details(details({}), false)
	check("no phases: zero of zero, no phase", none ~= nil and none.done == 0 and none.total == 0 and none.phase == nil and none.phase_n == nil, show(none))
	local empty = Progress.from_details(details({ { name = "Empty", tasks = {} } }), true)
	check("a phase without tasks: zero of zero, empty list", empty ~= nil and empty.total == 0 and empty.phase == "Empty" and empty.tasks ~= nil and #empty.tasks == 0, show(empty))
end

-- Anything that is not todo details gives nil.
do
	local bad: { [string]: any } = {
		boolean = false,
		string = "details",
		number = 5,
		["empty table"] = {},
		["no phases key"] = { op = "init" },
		["phases is a string"] = { phases = "not a list" },
		["phases is a map"] = { phases = { one = { name = "A", tasks = {} } } },
		["phase without a name"] = { phases = { { tasks = {} } } },
		["phase name is a number"] = { phases = { { name = 1, tasks = {} } } },
		["phase without tasks"] = { phases = { { name = "A" } } },
		["tasks is a map"] = { phases = { { name = "A", tasks = { x = task("a", "pending") } } } },
		["task without a status"] = { phases = { { name = "A", tasks = { { content = "x" } } } } },
		["task without content"] = { phases = { { name = "A", tasks = { { status = "pending" } } } } },
		["task is a string"] = { phases = { { name = "A", tasks = { "x" } } } },
	}
	for name, value in bad do
		check("malformed details give nil: " .. name, Progress.from_details(value, true) == nil)
	end
	check("a boolean gives nil", Progress.from_details(true, false) == nil)
end

-- The task list: text and status only, in order.
do
	local p = Progress.from_details(
		details({
			{ name = "One", tasks = { task("  first\n  task  ", "completed"), task("second", "in_progress") } },
			{ name = "Two", tasks = { task("third", "pending", nil) } },
		}),
		true
	)
	check("with_tasks lists every task in order", p ~= nil and p.tasks ~= nil and #p.tasks == 3 and p.tasks[1].text == "first task" and p.tasks[3].text == "third", show(p))
	check("a task has its text, status and phase and nothing else", p ~= nil and p.tasks ~= nil and p.tasks[2].status == "in_progress" and show(p.tasks[2]) == "{phase=One,status=in_progress,text=second}", show(p))
end

-- Caps: the count, the length, and what stays when the list is long.
do
	local many = {}
	for i = 1, 45 do
		table.insert(many, task("closed " .. i, "completed"))
	end
	for i = 1, 8 do
		table.insert(many, task("open " .. i, if i == 1 then "in_progress" else "pending"))
	end
	local p = Progress.from_details(details({ { name = "Big", tasks = many } }), true)
	check("the list is capped at LIMIT.todo_items", p ~= nil and p.tasks ~= nil and #p.tasks == C.LIMIT.todo_items, show(p))
	local last_open_kept = false
	local first_open_kept = false
	for _, t in (p :: any).tasks do
		if t.text == "open 8" then
			last_open_kept = true
		elseif t.text == "open 1" then
			first_open_kept = true
		end
	end
	check("a capped list keeps the open tasks and drops the oldest finished ones", last_open_kept and first_open_kept and (p :: any).tasks[1].text == "closed 24", show(p))
	check("done and total still count every task", p ~= nil and p.done == 45 and p.total == 53, show(p))

	local open_many = {}
	for i = 1, 40 do
		table.insert(open_many, task("open " .. i, "pending"))
	end
	local q = Progress.from_details(details({ { name = "Open", tasks = open_many } }), true)
	check("only open tasks over the cap: the first ones stay", q ~= nil and q.tasks ~= nil and #q.tasks == C.LIMIT.todo_items and q.tasks[1].text == "open 1" and q.tasks[C.LIMIT.todo_items].text == "open 30", show(q))
end

do
	local long = string.rep("x", C.LIMIT.todo_text + 50)
	local words = string.rep("\u{00e9}", C.LIMIT.step + 10)
	local p = Progress.from_details(details({ { name = words, tasks = { task(long, "in_progress") } } }), true)
	check("a task text is cut to LIMIT.todo_text characters", p ~= nil and p.tasks ~= nil and utf8.len(p.tasks[1].text) == C.LIMIT.todo_text and string.sub(p.tasks[1].text, -3) == "\u{2026}", show(p))
	check("the current task is cut to LIMIT.step characters", p ~= nil and p.current ~= nil and utf8.len(p.current) == C.LIMIT.step, show(p))
	check("the phase name is cut to LIMIT.step characters, never inside a character", p ~= nil and p.phase ~= nil and utf8.len(p.phase) == C.LIMIT.step, show(p))
end

-- Blocked reasons.
do
	local d = details({
		{
			name = "Deploy",
			tasks = {
				task("a", "blocked", "waiting for the registry login"),
				task("b", "blocked"),
				task("c", "pending", "ignored: not blocked"),
				task("d", "blocked", string.rep("y", C.LIMIT.need + 20)),
			},
		},
	})
	local reasons = Progress.blocked(d)
	check("blocked reasons: only blocked tasks with a reason", #reasons == 2 and reasons[1] == "waiting for the registry login", show(reasons))
	check("a blocked reason is cut to LIMIT.need characters", utf8.len(reasons[2]) == C.LIMIT.need, show(utf8.len(reasons[2])))
	check("no blocked reasons for malformed details", #Progress.blocked({ phases = "x" }) == 0 and #Progress.blocked(nil) == 0)
	local many = {}
	for i = 1, 20 do
		table.insert(many, task("t" .. i, "blocked", "reason " .. i))
	end
	check("blocked reasons are capped at LIMIT.options", #Progress.blocked(details({ { name = "X", tasks = many } })) == C.LIMIT.options)
end

-- Text helpers: invalid UTF-8 never survives, so the result always encodes.
do
	local clipped = Progress.clip("ok \255\254 bytes", 40)
	check("clip replaces bytes that are not UTF-8", utf8.len(clipped) ~= nil and string.find(clipped, "\255", 1, true) == nil, clipped)
	check("clip keeps short text", Progress.clip("short", 10) == "short")
	check("line collapses whitespace and trims", Progress.line("  a \n\t b  ", 10) == "a b")
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
