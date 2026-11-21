--!strict
-- Pure data and transitions for the new-agent form. The block owns effects.
local C = require("./contracts")
local Model = require("./model")
local Page = require("./v_page")
local TextEdit = require("./textedit")
local StartOptions = require("./start_options")
local NewFolder = require("./new_folder")

local NewAgent = {}

-- Step 1's search on a narrow screen: the one row's field (lib/v_row.luau),
-- the field ＋ lays over its button, so the tap on ＋ raises the keyboard;
-- both sit in the row's `plus` box (`plus_box`).
NewAgent.ROW = "main.app.row.plus.new.field.editor"

export type Project = {
	name: string, cwd: string, color: number, agents: { C.Agent },
	label: string?,
	needs: number, working: number, idle: number, last: number,
	past: { C.PastSession }, custom: boolean?,
}

local function custom(cwd: string): Project
	return {
		name = string.match(cwd, "([^/]+)/?$") or cwd, cwd = cwd, color = 1,
		agents = {}, past = {}, needs = 0, working = 0, idle = 0, last = 0, custom = true,
	}
end

function NewAgent.projects(ctx: C.ViewCtx): { Project }
	local out: { Project } = {}
	if ctx.list == nil then return out end
	for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
		local cwd = Page.primary(ctx, project)
		if cwd == nil then
			for _, agent in project.agents do
				if agent.cwd ~= "" then cwd = agent.cwd; break end
			end
		end
		if project.name ~= "" and cwd ~= nil and cwd ~= "" then
			local past: { C.PastSession } = if ctx.past ~= nil then ctx.past[cwd] or {} else {}
			local last = 0
			for _, agent in project.agents do last = math.max(last, agent.since) end
			for _, session in past do last = math.max(last, session.at) end
			table.insert(out, {
				name = project.name, cwd = cwd, color = project.color, agents = project.agents,
				label = if ctx.settings and ctx.settings.display_names then ctx.settings.display_names[project.name] else nil,
				needs = project.needs, working = project.working, idle = project.idle,
				last = last, past = past,
			})
		end
	end
	table.sort(out, function(a: Project, b: Project): boolean
		if a.last ~= b.last then return a.last > b.last end
		local an, bn = string.lower(a.name), string.lower(b.name)
		return if an ~= bn then an < bn else a.cwd < b.cwd
	end)
	return out
end

local function matches(project: Project, q: string, path: boolean): boolean
	return q == "" or string.find(string.lower(project.name), q, 1, true) ~= nil
		or (not path and project.label ~= nil and string.find(string.lower(project.label), q, 1, true) ~= nil)
		or string.find(string.lower(project.cwd), q, 1, true) ~= nil
end

-- Whether `query` is a message typed too early: text that names no project and
-- no folder and is not a `/` or `~` path. The list then shows every project
-- and a pick moves the text into the message.
local function carries(all: { Project }, query: string): boolean
	if string.match(query, "^%s*$") ~= nil or NewFolder.is_path(query) then return false end
	local q = string.lower(query)
	for _, project in all do
		if matches(project, q, false) then return false end
	end
	return true
end

function NewAgent.carrying(ctx: C.ViewCtx, query: string): boolean
	return carries(NewAgent.projects(ctx), query)
end

function NewAgent.rows(ctx: C.ViewCtx, query: string): { Project }
	local rows: { Project } = {}
	local q = string.lower(query)
	local path = NewFolder.is_path(query)
	local all = NewAgent.projects(ctx)
	for _, project in all do
		if matches(project, q, path) then
			table.insert(rows, project)
		end
	end
	if #rows == 0 and path then table.insert(rows, custom(query)) end
	if #rows == 0 and carries(all, query) then return all end
	return rows
end

function NewAgent.project(ctx: C.ViewCtx, cwd: string): Project?
	for _, project in NewAgent.projects(ctx) do
		if project.cwd == cwd then return project end
	end
	return if cwd ~= "" then custom(cwd) else nil
end

function NewAgent.clamp(cursor: number, count: number): number
	return math.clamp(cursor, 1, math.max(1, count))
end

-- CSS chooses columns per client; the shared block cannot know both widths.
function NewAgent.move(cursor: number, direction: number, count: number): number
	return NewAgent.clamp(cursor + direction, count)
end

-- `now` is monotonic wall time in milliseconds (tern.now in the block).
-- Record every Backspace, including those that delete the final character.
function NewAgent.backspace(sheet: C.Sheet, now: number): boolean
	local extra = sheet :: any
	local previous = extra.backspace_at
	extra.backspace_at = now
	return extra.step == 2 and extra.form.prompt.text == ""
		and (previous == nil or now - previous >= 400)
end

local THINKING = { "auto", "off", "low", "medium", "high", "xhigh", "max" }
local function cycle(values: { string }, value: string, direction: number): string
	local at = table.find(values, value) or 1
	return values[(at - 1 + direction) % #values + 1]
end

function NewAgent.option(sheet: C.Sheet, name: string, direction: number?)
	local extra = sheet :: any
	if extra.step ~= 2 or extra.pending ~= nil then return end
	local options = extra.options
	if name == "worktree" then
		-- A new project's folder has no commit and a temp one no git: no worktree there.
		if extra.form.fresh == nil then options.worktree = not options.worktree end
	elseif name == "model" then
		options.model = cycle(StartOptions.roles(extra.model_roles, extra.model_cycle), options.model, direction or 1)
	elseif name == "thinking" then
		options.thinking = cycle(THINKING, options.thinking, direction or 1)
	elseif name == "git" then
		-- Not an omp option: whether the start runs `git init` in the new folder.
		local fresh = extra.form.fresh
		if fresh ~= nil and fresh.kind == "project" then fresh.git = not fresh.git end
	end
end

function NewAgent.options(sheet: C.Sheet): { [string]: any }
	local extra = sheet :: any
	local options = extra.options or {}
	local fresh = extra.form ~= nil and extra.form.fresh ~= nil
	return {
		worktree = options.worktree == true and not fresh,
		-- A role omp sets, or a model selector from the model picker (lib/new_model_pick.luau).
		model = if options.model ~= nil and options.model ~= "default"
				and ((extra.model_roles or {})[options.model] ~= nil or (string.find(options.model, "/", 1, true) ~= nil and C.model_selector(options.model)))
			then options.model else nil,
		thinking = options.thinking or "auto",
	}
end

-- A message typed into the search (see `carrying`) moves into the message;
-- the search is empty after it.
local function take_message(sheet: C.Sheet, ctx: C.ViewCtx)
	local extra = sheet :: any
	if NewAgent.carrying(ctx, extra.filter.text) then
		local text = string.match(extra.filter.text, "^%s*(.-)%s*$") :: string
		local prompt = extra.form.prompt
		TextEdit.set(prompt, if prompt.text == "" then text else prompt.text .. "\n" .. text)
	end
	TextEdit.set(extra.filter, "")
	extra.moved = nil
end

local function to_message(extra: any, cwd: string, fresh: any?)
	extra.step = 2
	extra.naming = nil
	extra.form.cwd = cwd
	extra.form.fresh = fresh
	extra.field = "prompt"
	extra.error = nil
end

function NewAgent.select(sheet: C.Sheet, ctx: C.ViewCtx, cwd: string)
	local extra = sheet :: any
	if extra.pending ~= nil or NewAgent.project(ctx, cwd) == nil then return end
	if extra.step == 1 and extra.filter ~= nil then take_message(sheet, ctx) end
	to_message(extra, cwd, nil)
end

-- Back to step 1. A new project's message goes back to its name (the text as
-- typed); a temp's and a project's to the list, on the project.
function NewAgent.back(sheet: C.Sheet, ctx: C.ViewCtx)
	local extra = sheet :: any
	if extra.pending ~= nil then return end
	local fresh = extra.form.fresh
	extra.form.fresh = nil
	extra.step = 1
	extra.moved = nil
	TextEdit.set(extra.filter, "")
	sheet.sel = 1
	for i, project in NewAgent.rows(ctx, "") do
		if project.cwd == extra.form.cwd then sheet.sel = i; break end
	end
	extra.field = "prompt"
	if fresh ~= nil and fresh.kind == "project" then
		extra.naming = true
		extra.searching = true
		TextEdit.set(extra.filter, fresh.name)
	end
end

-- New project: the search becomes the name field.
function NewAgent.begin_name(sheet: C.Sheet, ctx: C.ViewCtx)
	local extra = sheet :: any
	if extra.pending ~= nil or extra.step ~= 1 or extra.naming == true then return end
	take_message(sheet, ctx)
	extra.naming = true
	extra.searching = true
end

-- Back from the name field to the list.
function NewAgent.end_name(sheet: C.Sheet)
	local extra = sheet :: any
	extra.naming = nil
	extra.searching = false
	TextEdit.set(extra.filter, "")
end

-- ⏎ in the name field: step 2 in the folder the name makes (`root`: where a
-- plain name goes). False, and nothing changes, when the name makes none.
function NewAgent.finish_name(sheet: C.Sheet, root: string): boolean
	local extra = sheet :: any
	if extra.pending ~= nil or extra.step ~= 1 or extra.naming ~= true then return false end
	local cwd, name = NewFolder.resolve(extra.filter.text, root)
	if cwd == nil or name == nil then return false end
	local typed = string.match(extra.filter.text, "^%s*(.-)%s*$") :: string
	TextEdit.set(extra.filter, "")
	to_message(extra, cwd, { kind = "project", cwd = cwd, name = typed, git = true })
	return true
end

-- Temp, no project: step 2 in a throwaway folder (`stamp`: MMDD-HHMMSS).
function NewAgent.begin_temp(sheet: C.Sheet, ctx: C.ViewCtx, stamp: string)
	local extra = sheet :: any
	if extra.pending ~= nil or extra.step ~= 1 then return end
	take_message(sheet, ctx)
	local cwd = NewFolder.temp(stamp)
	to_message(extra, cwd, { kind = "temp", cwd = cwd, name = "temp", git = false })
end

-- The first arrow over a message typed into the search only chooses a project
-- for it (the cursor lands on the newest); true when it did that and the
-- arrow is used up.
function NewAgent.first_arrow(sheet: C.Sheet, ctx: C.ViewCtx): boolean
	local extra = sheet :: any
	if extra.naming == true or not NewAgent.carrying(ctx, extra.filter.text) or extra.moved == extra.filter.text then return false end
	extra.moved = extra.filter.text
	sheet.sel = 1
	return true
end

-- Whether ⏎ may pick a project: not while the search holds a message no arrow
-- has chosen a project for (⏎ would guess).
function NewAgent.may_pick(sheet: C.Sheet, ctx: C.ViewCtx): boolean
	local extra = sheet :: any
	return not NewAgent.carrying(ctx, extra.filter.text) or extra.moved == extra.filter.text
end

-- The card ⏎ would pick (0: none).
function NewAgent.cursor(sheet: C.Sheet, ctx: C.ViewCtx, count: number): number
	if not NewAgent.may_pick(sheet, ctx) then return 0 end
	return NewAgent.clamp(sheet.sel, count)
end

-- `cwd` also seeds the step-one cursor; only an explicit direct entry skips it.
-- `prompt` fills the message (a project page's fix brief): nothing is sent.
function NewAgent.create(ctx: C.ViewCtx, cwd: string?, direct: boolean?, prompt: string?): C.Sheet
	local sheet: any = {
		kind = "new", sel = 1, cancel = false, step = 1, field = "prompt",
		filter = { text = "", cursor = 0 }, form = { cwd = cwd or "", prompt = { text = "", cursor = 0 } },
		options = { worktree = false, model = "default", thinking = "auto" },
		model_roles = ctx.model_roles or {},
		model_cycle = ctx.model_cycle,
		omp_keys = ctx.omp_keys,
	}
	NewAgent.back(sheet, ctx)
	if direct == true and cwd ~= nil and cwd ~= "" then NewAgent.select(sheet, ctx, cwd) end
	if prompt ~= nil then TextEdit.set(sheet.form.prompt, prompt) end
	return sheet
end

return NewAgent
