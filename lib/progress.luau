--!strict
-- To-do progress: normalizes an omp `todo` tool result's `details` into
-- `Progress` (lib/contracts.luau). omp's details are
-- `{ op, phases = { { name, tasks = { { content, status, blocker? } } } }, ... }`
-- with the statuses pending, in_progress, completed, abandoned and blocked
-- (packages/coding-agent/src/tools/todo.ts). Raw details never leave this
-- module: callers get normalized, capped values only.

local C = require("./contracts")

local Progress = {}

-- A task that is finished for the count, as omp counts it ("N/M done").
local CLOSED: { [string]: boolean } = { completed = true, abandoned = true }

-- At most `limit` characters of `text`; a cut ends in "…". Text that is not
-- valid UTF-8 loses its non-ASCII bytes first, so a cut never splits a
-- character and the result always encodes as JSON.
function Progress.clip(text: string, limit: number): string
	local chars = utf8.len(text)
	if chars == nil then
		-- Not valid UTF-8: only ASCII is left after this, so the next call measures it.
		return Progress.clip(string.gsub(text, "[\128-\255]", "?"), limit)
	end
	if chars <= limit then
		return text
	end
	if limit <= 1 then
		return string.sub(text, 1, (utf8.offset(text, limit + 1) or (#text + 1)) - 1)
	end
	return string.sub(text, 1, (utf8.offset(text, limit) or (#text + 1)) - 1) .. "…"
end

-- The last `limit` characters of `text`, and whether it was cut there. Text
-- that is not valid UTF-8 is cut by bytes.
function Progress.tail(text: string, limit: number): (string, boolean)
	local chars = utf8.len(text)
	if chars == nil then
		return string.sub(text, -limit), #text > limit
	end
	if chars <= limit then
		return text, false
	end
	return string.sub(text, utf8.offset(text, chars - limit + 1) :: number), true
end

-- One line of at most `limit` characters: runs of whitespace become one space.
function Progress.line(text: string, limit: number): string
	local flat = string.gsub(text, "%s+", " ")
	return Progress.clip(string.match(flat, "^ ?(.-) ?$") or flat, limit)
end

type Task = { content: string, status: string, blocker: string? }
type Phase = { name: string, tasks: { Task } }

-- The phases of a todo result's details, or nil when `details` is not shaped
-- like one: every phase needs a string name and a list of tasks, every task a
-- string `content` and a string `status`. An empty list is a valid (empty)
-- to-do list.
local function phases_of(details: any): { Phase }?
	if type(details) ~= "table" then
		return nil
	end
	local phases = details.phases
	if type(phases) ~= "table" then
		return nil
	end
	local count = 0
	for key in phases do
		if type(key) ~= "number" then
			return nil
		end
		count += 1
	end
	if count ~= #phases then
		return nil
	end
	for _, phase in phases do
		if type(phase) ~= "table" or type(phase.name) ~= "string" or type(phase.tasks) ~= "table" then
			return nil
		end
		local tasks = 0
		for key in phase.tasks do
			if type(key) ~= "number" then
				return nil
			end
			tasks += 1
		end
		if tasks ~= #phase.tasks then
			return nil
		end
		for _, task in phase.tasks do
			if type(task) ~= "table" or type(task.content) ~= "string" or type(task.status) ~= "string" then
				return nil
			end
		end
	end
	return phases :: { Phase }
end

-- At most Contracts.LIMIT.todo_items tasks in list order. When the list is
-- longer, finished tasks go first, oldest first, so the open work stays.
local function task_list(phases: { Phase }): { C.Task }
	local all: { C.Task } = {}
	for _, phase in phases do
		local name = Progress.line(phase.name, C.LIMIT.step)
		for _, task in phase.tasks do
			table.insert(all, { text = Progress.line(task.content, C.LIMIT.todo_text), status = task.status, phase = name })
		end
	end
	local excess = #all - C.LIMIT.todo_items
	if excess <= 0 then
		return all
	end
	local out: { C.Task } = {}
	for _, task in all do
		if excess > 0 and CLOSED[task.status] then
			excess -= 1
		else
			table.insert(out, task)
		end
	end
	while #out > C.LIMIT.todo_items do
		table.remove(out)
	end
	return out
end

-- nil when `details` is not a todo result; `tasks` only when `with_tasks`.
-- The phase shown is the one that holds the in-progress task, else the first
-- phase with an open task, else (all done) the last one. `done` counts
-- completed and abandoned tasks over all phases; `current` is the in-progress
-- task, else the first open one.
function Progress.from_details(details: any, with_tasks: boolean): C.Progress?
	local phases = phases_of(details)
	if phases == nil then
		return nil
	end
	local total, done = 0, 0
	local active: number? = nil
	local active_text: string? = nil
	local first_open: number? = nil
	local next_text: string? = nil
	for i, phase in phases do
		for _, task in phase.tasks do
			total += 1
			if CLOSED[task.status] then
				done += 1
			else
				if first_open == nil then
					first_open = i
				end
				if next_text == nil then
					next_text = task.content
				end
				if task.status == "in_progress" and active == nil then
					active = i
					active_text = task.content
				end
			end
		end
	end
	local out: C.Progress = { done = done, total = total }
	if #phases > 0 then
		local shown = active or first_open or #phases
		out.phase = Progress.line(phases[shown].name, C.LIMIT.step)
		out.phase_i = shown
		out.phase_n = #phases
	end
	local current = active_text or next_text
	if current ~= nil then
		out.current = Progress.line(current, C.LIMIT.step)
	end
	if with_tasks then
		out.tasks = task_list(phases)
	end
	return out
end

-- A list with every task closed. When it closed before the current turn's
-- prompt it is the last turn's plan, not this turn's progress: a working
-- card read it as "all 18 to-dos done · wrapping up" the moment the user
-- answered (2026-11-11). The readers drop such a list at the prompt.
function Progress.closed(progress: C.Progress?): boolean
	return progress ~= nil and progress.unavailable ~= true and progress.total > 0 and progress.done >= progress.total
end

-- The reasons of the blocked tasks of a todo result (omp's `blocker` text), at
-- most LIMIT.options of LIMIT.need characters, in list order. A blocked task
-- without a reason adds nothing. Empty when `details` is not a todo result.
function Progress.blocked(details: any): { string }
	local out: { string } = {}
	local phases = phases_of(details)
	if phases == nil then
		return out
	end
	for _, phase in phases do
		for _, task in phase.tasks do
			local blocker = task.blocker
			if task.status == "blocked" and type(blocker) == "string" and #out < C.LIMIT.options then
				local text = Progress.line(blocker, C.LIMIT.need)
				if text ~= "" then
					table.insert(out, text)
				end
			end
		end
	end
	return out
end

return Progress
