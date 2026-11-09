--!strict
-- Pure data and transitions for the new-agent form. The block owns effects.
local C = require("./contracts")
local Model = require("./model")
local Page = require("./v_page")
local TextEdit = require("./textedit")
local StartOptions = require("./start_options")

local NewAgent = {}

export type Project = {
	name: string, cwd: string, color: number, agents: { C.Agent },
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
	for _, project in Model.projects(ctx.list, ctx.now) do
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

function NewAgent.rows(ctx: C.ViewCtx, query: string): { Project }
	local rows: { Project } = {}
	local q = string.lower(query)
	for _, project in NewAgent.projects(ctx) do
		if q == "" or string.find(string.lower(project.name), q, 1, true) or string.find(string.lower(project.cwd), q, 1, true) then
			table.insert(rows, project)
		end
	end
	local first = string.sub(query, 1, 1)
	if #rows == 0 and (first == "/" or first == "~") then table.insert(rows, custom(query)) end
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
		options.worktree = not options.worktree
	elseif name == "model" then
		options.model = cycle(StartOptions.roles(extra.model_roles), options.model, direction or 1)
	elseif name == "thinking" then
		options.thinking = cycle(THINKING, options.thinking, direction or 1)
	end
end

function NewAgent.options(sheet: C.Sheet): { [string]: any }
	local extra = sheet :: any
	local options = extra.options or {}
	return {
		worktree = options.worktree == true,
		model = if options.model ~= nil and options.model ~= "default" then (extra.model_roles or {})[options.model] else nil,
		thinking = options.thinking or "auto",
	}
end

function NewAgent.select(sheet: C.Sheet, ctx: C.ViewCtx, cwd: string)
	local extra = sheet :: any
	if extra.pending ~= nil or NewAgent.project(ctx, cwd) == nil then return end
	extra.step = 2
	extra.form.cwd = cwd
	extra.field = "prompt"
	extra.error = nil
end

function NewAgent.back(sheet: C.Sheet, ctx: C.ViewCtx)
	local extra = sheet :: any
	if extra.pending ~= nil then return end
	extra.step = 1
	TextEdit.set(extra.filter, "")
	sheet.sel = 1
	for i, project in NewAgent.rows(ctx, "") do
		if project.cwd == extra.form.cwd then sheet.sel = i; break end
	end
	extra.field = "prompt"
end

-- `cwd` also seeds the step-one cursor; only an explicit direct entry skips it.
-- `prompt` fills the message (a project page's fix brief): nothing is sent.
function NewAgent.create(ctx: C.ViewCtx, cwd: string?, direct: boolean?, prompt: string?): C.Sheet
	local sheet: any = {
		kind = "new", sel = 1, cancel = false, step = 1, field = "prompt",
		filter = { text = "", cursor = 0 }, form = { cwd = cwd or "", prompt = { text = "", cursor = 0 } },
		options = { worktree = false, model = "default", thinking = "auto" },
		model_roles = ctx.model_roles or {},
		omp_keys = ctx.omp_keys,
	}
	NewAgent.back(sheet, ctx)
	if direct == true and cwd ~= nil and cwd ~= "" then NewAgent.select(sheet, ctx, cwd) end
	if prompt ~= nil then TextEdit.set(sheet.form.prompt, prompt) end
	return sheet
end

return NewAgent
