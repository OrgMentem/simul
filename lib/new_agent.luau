--!strict
-- Pure data and transitions for the new-agent form. The block owns effects.
local C = require("./contracts")
local Model = require("./model")
local Page = require("./v_page")
local TextEdit = require("./textedit")
local StartOptions = require("./start_options")
local NewFolder = require("./new_folder")
local Past = require("./past")
local Spheres = require("./spheres")
local require = require("./once")(function(path: string): any return (require(path)) end)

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
	-- A sphere's projects folder no project holds: its name is the folder's,
	-- so a message never names it (`named_in`).
	sphere_folder: boolean?,
}

local function custom(cwd: string): Project
	return {
		name = string.match(cwd, "([^/]+)/?$") or cwd, cwd = cwd, color = 1,
		agents = {}, past = {}, needs = 0, working = 0, idle = 0, last = 0, custom = true,
	}
end

-- How much each start counts falls by e every two days. A replay of the user's
-- omp sessions (2026-11-24: 608 starts in 60 days, each ranked with only the
-- history before it) put the next start's project first 41 % of the time and
-- in the first six 76 %, against 33 % and 66 % for newest activity; it also
-- holds still while agents change state.
local DECAY = 2 * 86400

-- Every start of the project, live agents included, by that rule: a session's
-- start comes from its file's name, else its last write (or its state's).
local function started(agents: { C.Agent }, past: { C.PastSession }, now: number): number
	local score = 0
	for _, agent in agents do
		local at = (if agent.session_file ~= nil then Past.started(agent.session_file) else nil) or agent.since
		score += math.exp(-math.max(0, now - at) / DECAY)
	end
	for _, session in past do
		score += math.exp(-math.max(0, now - (Past.started(session.file) or session.at)) / DECAY)
	end
	return score
end

-- The spheres file a context carries: the roster's read of it, else this
-- poll's text read once (`memo`), with its home so `~` folders resolve.
local memo: { text: string?, home: string?, reg: Spheres.SpheresFile? } = {}
local function spheres_file(ctx: any): Spheres.SpheresFile
	if ctx.project_spheres ~= nil then return ctx.project_spheres.reg end
	if ctx.focus_spheres_file ~= nil then return ctx.focus_spheres_file end
	local list = ctx.raw_list or ctx.list
	local text = if list ~= nil then list.focus_spheres_file else nil
	local home = if list ~= nil then list.focus_home else nil
	if memo.reg == nil or memo.text ~= text or memo.home ~= home then
		memo = { text = text, home = home, reg = Spheres.read(text, home) }
	end
	return memo.reg :: Spheres.SpheresFile
end

-- The projects folder of each sphere, once each, with the sphere's name: a
-- place to start an agent above its projects. Only the form lists them; the
-- Projects view shows one only while a session runs there. Folders compare
-- by `Spheres.place_key` (/private/tmp is /tmp).
function NewAgent.sphere_folders(ctx: any): { { cwd: string, sphere: string } }
	local out: { { cwd: string, sphere: string } } = {}
	local reg = spheres_file(ctx)
	local seen: { [string]: boolean } = {}
	for _, sphere in reg.spheres do
		local folder = Spheres.projects_folder(sphere, reg.home)
		if folder ~= nil and not seen[Spheres.place_key(folder)] then
			seen[Spheres.place_key(folder)] = true
			table.insert(out, { cwd = folder, sphere = sphere.name })
		end
	end
	return out
end

-- The folders a list's agents, places and chosen repositories hold.
local function held_folders(list: C.List, repos: { C.LayerRepo }?): { [string]: boolean }
	local held: { [string]: boolean } = {}
	for _, agent in list.agents do
		-- The same path on another host is another folder.
		if agent.remote ~= nil then continue end
		if agent.cwd ~= "" then held[Spheres.place_key(agent.cwd)] = true end
		if agent.home ~= nil then held[Spheres.place_key(agent.home)] = true end
	end
	for _, place in list.places or {} do held[Spheres.place_key(place.cwd)] = true end
	for _, repo in repos or {} do held[Spheres.place_key(repo.c)] = true end
	return held
end

-- The projects, most started first (`started`), then newest activity, then by
-- name. A sphere's projects folder that no project holds is one more, with no
-- agents; a Focus hides it as it hides the folder.
function NewAgent.projects(ctx: C.ViewCtx): { Project }
	local out: { Project } = {}
	if ctx.list == nil then return out end
	local score: { [string]: number } = {}
	local taken: { [string]: boolean } = {}
	local function add(name: string, cwd: string, color: number, agents: { C.Agent }, needs: number, working: number, idle: number): Project
		local past: { C.PastSession } = if ctx.past ~= nil then ctx.past[cwd] or {} else {}
		local last = 0
		for _, agent in agents do last = math.max(last, agent.since) end
		for _, session in past do last = math.max(last, session.at) end
		score[cwd] = started(agents, past, ctx.now)
		taken[Spheres.place_key(cwd)] = true
		local project: Project = {
			name = name, cwd = cwd, color = color, agents = agents,
			label = if ctx.settings and ctx.settings.display_names then ctx.settings.display_names[name] else nil,
			needs = needs, working = working, idle = idle,
			last = last, past = past,
		}
		table.insert(out, project)
		return project
	end
	for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
		local cwd = Page.primary(ctx, project)
		if cwd == nil then
			for _, agent in project.agents do
				if agent.cwd ~= "" then cwd = agent.cwd; break end
			end
		end
		if project.name ~= "" and cwd ~= nil and cwd ~= "" then
			add(project.name, cwd, project.color, project.agents, project.needs, project.working, project.idle)
		end
	end
	-- Under a Focus, a folder a hidden project holds stays that project's
	-- (`outside` lists it for a search), and the folder's spheres decide. A
	-- chosen repository holds its folder always: `outside` leaves those out.
	local raw_list = (ctx :: any).raw_list
	local focus = (ctx :: any).focus_view
	local focused = raw_list ~= nil and raw_list ~= ctx.list
	local view = if focused and focus ~= nil then focus.spheres else nil
	local hidden = held_folders(if focused then raw_list else { agents = {} } :: any, (ctx :: any).raw_repo_projects)
	local folders: { [string]: { string } }? = (ctx :: any).focus_folders
	for _, root in NewAgent.sphere_folders(ctx) do
		local key = Spheres.place_key(root.cwd)
		local spheres = if folders ~= nil and folders[root.cwd] ~= nil then folders[root.cwd] else { root.sphere }
		if not taken[key] and not hidden[key] and C.in_view(spheres, view) then
			local name = string.match(root.cwd, "([^/]+)$") or root.cwd
			add(name, root.cwd, Model.color(name), {}, 0, 0, 0).sphere_folder = true
		end
	end
	table.sort(out, function(a: Project, b: Project): boolean
		if score[a.cwd] ~= score[b.cwd] then return score[a.cwd] > score[b.cwd] end
		if a.last ~= b.last then return a.last > b.last end
		local an, bn = string.lower(a.name), string.lower(b.name)
		return if an ~= bn then an < bn else a.cwd < b.cwd
	end)
	return out
end

-- The projects a Focus hides (the roster's raw list less `all`), in their
-- own order; none while every project is in view.
local function outside(ctx: C.ViewCtx, all: { Project }): { Project }
	local raw_list = (ctx :: any).raw_list
	if raw_list == nil or raw_list == ctx.list then return {} end
	local raw: any = table.clone(ctx)
	raw.list, raw.repo_projects = raw_list, nil
	local seen: { [string]: boolean } = {}
	for _, project in all do seen[Spheres.place_key(project.cwd)] = true end
	local out: { Project } = {}
	for _, project in NewAgent.projects(raw) do
		if not seen[Spheres.place_key(project.cwd)] then table.insert(out, project) end
	end
	return out
end

-- Whether `needle` starts a word of `hay` (both lower case): at its start or
-- after a character that is no letter or digit ("plug" in "tern-plugins").
local function starts_word(hay: string, needle: string): boolean
	local from = 1
	while true do
		local i = string.find(hay, needle, from, true)
		if i == nil then return false end
		if i == 1 or string.match(string.sub(hay, i - 1, i - 1), "%w") == nil then return true end
		from = i + 1
	end
end

-- How well a project answers a search `q` (lower case, not empty): 5 a typed
-- path that is its folder, 4 its name or display name starts with it, 3 a
-- word in one does, 2 one holds it, 1 only its folder does, which counts only
-- for a query with a `/` (`work` found every folder under /work); 0 no match.
-- A typed path (`path`) never matches a display name, so a label cannot
-- redirect it.
local function fit(project: Project, q: string, path: boolean): number
	local cwd = string.lower(project.cwd)
	local typed = string.gsub(q, "/+$", "")
	if path and cwd == (if typed == "" then "/" else typed) then return 5 end
	local names = { string.lower(project.name) }
	if not path and project.label ~= nil then table.insert(names, string.lower(project.label)) end
	local best = 0
	for _, name in names do
		if string.sub(name, 1, #q) == q then return 4 end
		if starts_word(name, q) then
			best = 3
		elseif best < 2 and string.find(name, q, 1, true) ~= nil then
			best = 2
		end
	end
	if best == 0 and string.find(q, "/", 1, true) ~= nil and string.find(cwd, q, 1, true) ~= nil then
		best = 1
	end
	return best
end

local function matches(project: Project, q: string, path: boolean): boolean
	return q == "" or fit(project, q, path) > 0
end

-- Whether `query` is a message typed too early: text that names no project and
-- no folder and is not a `/` or `~` path. The list then shows every project
-- and a pick moves the text into the message.
local function carries(pool: { { Project } }, query: string): boolean
	if string.match(query, "^%s*$") ~= nil or NewFolder.is_path(query) then return false end
	local q = string.lower(query)
	for _, projects in pool do
		for _, project in projects do
			if matches(project, q, false) then return false end
		end
	end
	return true
end

function NewAgent.carrying(ctx: C.ViewCtx, query: string): boolean
	local all = NewAgent.projects(ctx)
	return carries({ all, outside(ctx, all) }, query)
end

-- Whether `needle` stands as a word in `hay` (both lower case); three
-- letters at least, so `ui` or `go` in a sentence names nothing.
local function word_in(hay: string, needle: string): boolean
	if #needle < 3 then return false end
	local from = 1
	while true do
		local i, j = string.find(hay, needle, from, true)
		if i == nil or j == nil then return false end
		local before = if i > 1 then string.sub(hay, i - 1, i - 1) else ""
		local after = string.sub(hay, j + 1, j + 1)
		if string.match(before, "[%w_]") == nil and string.match(after, "[%w_]") == nil then return true end
		from = i + 1
	end
end

-- Match the project name as a word ("fix the release tests" names `release`).
-- A visible project wins over one Focus hides. For example, "archive and
-- gallery" picks `gallery` if Focus hides `archive`. Two matches at the
-- same level pick neither.
local function named_in(pool: { { Project } }, query: string): Project?
	local q = string.lower(query)
	for _, projects in pool do
		local found: Project? = nil
		for _, project in projects do
			if project.sphere_folder then continue end
			if word_in(q, string.lower(project.name)) or (project.label ~= nil and word_in(q, string.lower(project.label))) then
				if found ~= nil and (found :: Project).cwd ~= project.cwd then return nil end
				found = project
			end
		end
		if found ~= nil then return found end
	end
	return nil
end

-- The project a message typed into the search names: the pick is made (the
-- first card, and ⏎ takes it with the text to step 2).
function NewAgent.named(ctx: C.ViewCtx, query: string): Project?
	local all = NewAgent.projects(ctx)
	local pool = { all, outside(ctx, all) }
	return if carries(pool, query) then named_in(pool, query) else nil
end

-- The open form's sheet, also while it closes.
local function form_sheet(ctx: C.ViewCtx): any?
	local ui: any = (ctx :: any).ui
	if ui == nil then return nil end
	for _, sheet in { ui.sheet, ui.leaving } do
		if sheet ~= nil and sheet.kind == "new" then return sheet end
	end
	return nil
end

-- The rows in step 1's order: the project a message names; then those in
-- view before those a Focus hides (only a search lists them); then, for a
-- search, the best match (`fit`); then the project the form opened on
-- (`first`: the projects view's cursor), pinned projects, and the rest as
-- `projects` has them.
local function ordered(ctx: C.ViewCtx, rows: { Project }, named: Project?, hidden: { [string]: boolean }, fits: { [string]: number }): { Project }
	local sheet = form_sheet(ctx)
	local first: string? = if sheet ~= nil then sheet.first else nil
	local pins = if ctx.settings ~= nil then ctx.settings.pins else nil
	local place: { [string]: number } = {}
	for i, project in rows do place[project.cwd] = i end
	local function key(p: Project): { number }
		return {
			if named ~= nil and p.cwd == named.cwd then 1 else 0,
			if hidden[p.cwd] then 0 else 1,
			fits[p.cwd] or 0,
			if p.cwd == first then 1 else 0,
			if pins ~= nil and pins[p.name] == true then 1 else 0,
			-place[p.cwd],
		}
	end
	local keys: { [string]: { number } } = {}
	for _, project in rows do keys[project.cwd] = key(project) end
	local out = table.clone(rows)
	table.sort(out, function(a: Project, b: Project): boolean
		local ka, kb = keys[a.cwd], keys[b.cwd]
		for i = 1, #ka do
			if ka[i] ~= kb[i] then return ka[i] > kb[i] end
		end
		return false
	end)
	return out
end

-- A typed `~` path as the folder it names, for matching the projects'
-- folders (the spheres file's home); other text as it is.
local function expand(ctx: C.ViewCtx, query: string): string
	if query ~= "~" and string.sub(query, 1, 2) ~= "~/" then return query end
	local home = spheres_file(ctx).home
	if home == nil or string.sub(home, 1, 1) ~= "/" then return query end
	return home .. string.sub(query, 2)
end

-- One project of the list. Not the folder alone: an agent on another host
-- can have the same path in a project of another name.
local function card_id(project: Project): string
	return #project.cwd .. ":" .. project.cwd .. project.name
end

-- `rows` in the order the open list already shows (`keep_order`): another
-- agent's start must not move the cards under a scroll or a finger. A
-- project that comes later goes after them, but the one a message names
-- still leads: ⏎ takes it.
local function held(ctx: C.ViewCtx, query: string, rows: { Project }, named: Project?): { Project }
	local sheet = form_sheet(ctx)
	local shown = if sheet ~= nil then sheet.shown else nil
	if shown == nil or shown.query ~= query then return rows end
	local at: { [string]: number } = {}
	for i, id in shown.ids do at[id] = i end
	local count = #shown.ids
	for _, project in rows do
		local id = card_id(project)
		if at[id] == nil then
			count += 1
			at[id] = count
		end
	end
	if named ~= nil then at[card_id(named)] = 0 end
	table.sort(rows, function(a: Project, b: Project): boolean return at[card_id(a)] < at[card_id(b)] end)
	return rows
end

-- The list drew `rows`: they keep these places until the search changes or
-- the list opens again. A project that leaves keeps its place too, for a
-- refresh that brings it back. Returns each row's place: the card's key, so
-- Tern's scroll anchor stays on its project when another one leaves.
function NewAgent.keep_order(sheet: C.Sheet, rows: { Project }): { number }
	local extra = sheet :: any
	local query = extra.filter.text
	if extra.shown == nil or extra.shown.query ~= query then
		extra.shown = { query = query, ids = {} }
	end
	local ids = extra.shown.ids
	local at: { [string]: number } = {}
	for i, id in ids do at[id] = i end
	local places: { number } = {}
	for i, project in rows do
		local id = card_id(project)
		if at[id] == nil then
			table.insert(ids, id)
			at[id] = #ids
		end
		places[i] = at[id]
	end
	return places
end

function NewAgent.rows(ctx: C.ViewCtx, query: string): { Project }
	local rows: { Project } = {}
	local path = NewFolder.is_path(query)
	local q = string.lower(if path then expand(ctx, query) else query)
	local all = NewAgent.projects(ctx)
	local others = outside(ctx, all)
	local hidden: { [string]: boolean } = {}
	local fits: { [string]: number } = {}
	for _, project in all do
		if matches(project, q, path) then table.insert(rows, project) end
	end
	-- A search also finds the projects a Focus hides, after those in view.
	if q ~= "" then
		for _, project in others do
			if matches(project, q, path) then
				table.insert(rows, project)
				hidden[project.cwd] = true
			end
		end
		for _, project in rows do fits[project.cwd] = fit(project, q, path) end
	end
	-- A typed folder no project holds: its own card, after the matches in
	-- view (a path typed halfway names no folder yet, so ⏎ keeps the match).
	-- A folder in any case holds it, as macOS's usual volumes ignore case.
	-- The home folder (`~`), a folder of its own, leads unless a card in view
	-- is that folder.
	if path then
		local home = string.match(query, "^%s*~/?%s*$") ~= nil
		local input = string.match(query, "^%s*(.-)%s*$") :: string
		local typed = string.gsub(expand(ctx, input), "/+$", "")
		if typed == "" then typed = "/" end
		local exact = false
		for _, project in rows do
			if string.lower(project.cwd) == string.lower(typed) and not (home and hidden[project.cwd]) then exact = true; break end
		end
		if not exact and (#rows == 0 or home or NewFolder.resolve(query, "") ~= nil) then
			local card = custom(input)
			table.insert(rows, card)
			if home then fits[card.cwd] = 5 end
		end
	end
	local named: Project? = nil
	if #rows == 0 and carries({ all, others }, query) then
		rows = table.clone(all)
		fits = {}
		named = named_in({ all, others }, query)
		if named ~= nil and table.find(rows, named) == nil then table.insert(rows, named) end
	end
	return held(ctx, query, ordered(ctx, rows, named, hidden, fits), named)
end

function NewAgent.project(ctx: C.ViewCtx, cwd: string): Project?
	local all = NewAgent.projects(ctx)
	for _, projects in { all, outside(ctx, all) } do
		for _, project in projects do
			if project.cwd == cwd then return project end
		end
	end
	return if cwd ~= "" then custom(cwd) else nil
end

-- The folder the project list shows for the project that holds `cwd` among
-- its folders (a checkout other than its primary one, as a layer's line in
-- the projects view can be), else `cwd` itself: the list's seed.
function NewAgent.listed_cwd(ctx: C.ViewCtx, cwd: string): string
	for _, project in NewAgent.projects(ctx) do
		if project.cwd == cwd then return cwd end
	end
	if ctx.list == nil then return cwd end
	local canon = require("./probe").canon(cwd)
	for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
		if project.name ~= "" and table.find(Page.folders(ctx, project), canon) ~= nil then
			return Page.primary(ctx, project) or cwd
		end
	end
	return cwd
end

function NewAgent.clamp(cursor: number, count: number): number
	return math.clamp(cursor, 1, math.max(1, count))
end

-- Puts the cursor (`sheet.sel`) back on its project's card in `rows`, the
-- list as it is now: a project's place can change while the sheet is open
-- (one before it leaves), and ⏎ takes the project you see under the
-- cursor, as a tap takes its card's folder. `sel_mark` is where the cursor
-- was last seen: a cursor moved since then (an arrow, a search, `back`)
-- stays where it was put; a project gone from the list leaves it on its
-- neighbour. An empty list (a refresh that shows no projects yet) leaves the
-- cursor and its mark alone, so the same list back finds its project again.
-- Returns the cursor.
function NewAgent.sync(sheet: C.Sheet, rows: { Project }): number
	if #rows == 0 then return NewAgent.clamp(sheet.sel, 0) end
	local extra = sheet :: any
	local query = extra.filter.text
	local mark = extra.sel_mark
	if type(mark) == "table" and mark.sel == sheet.sel and mark.query == query then
		for i, project in rows do
			if project.cwd == mark.cwd then sheet.sel = i; break end
		end
	end
	sheet.sel = NewAgent.clamp(sheet.sel, #rows)
	local row = rows[sheet.sel]
	extra.sel_mark = if row ~= nil then { sel = sheet.sel, query = query, cwd = row.cwd } else nil
	return sheet.sel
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
		if extra.form.fresh == nil then
			options.worktree = not options.worktree
			-- A start refused for its worktree said to turn it off.
			extra.error = nil
		end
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

-- A move between the form's pages (the list, a new project's name, the
-- message): which way it went, and a count whose parity tells one move from
-- the next, so the page that comes in slides from that side each time
-- (lib/v_new.luau, new-agent.css `is-turn-*`).
local function turn(extra: any, dir: string)
	extra.turn = dir
	extra.turns = (extra.turns or 0) + 1
end

local function to_message(extra: any, cwd: string, fresh: any?)
	if extra.step ~= 2 then turn(extra, "fwd") end
	-- Back alone keeps the resume's claim. A different target takes the
	-- message for itself, even if you later pick the old folder again.
	if cwd ~= extra.form.cwd or fresh ~= nil then extra.late = nil end
	extra.step = 2
	extra.naming = nil
	extra.form.cwd = cwd
	extra.form.fresh = fresh
	extra.field = "prompt"
	extra.error = nil
end

-- What a pick from step 1 was, for lib/new_picks.luau: how the list was
-- used (`list` no search, `search`, `named` a message naming a project,
-- `message` a message and an arrow or a tap, `path` a typed folder), where
-- the picked card sat (`rank` of `of`), and whether the projects view's
-- cursor led the list (`cursor`).
local function pick_of(ctx: C.ViewCtx, extra: any, cwd: string): { [string]: any }
	local query = extra.filter.text
	local rows = NewAgent.rows(ctx, query)
	local rank: number? = nil
	for i, project in rows do
		if project.cwd == cwd then rank = i; break end
	end
	local how = if string.match(query, "^%s*$") ~= nil then "list"
		elseif NewAgent.named(ctx, query) ~= nil then "named"
		elseif NewAgent.carrying(ctx, query) then "message"
		elseif rank ~= nil and rows[rank].custom then "path"
		else "search"
	local cursor = extra.first ~= nil and rows[1] ~= nil and rows[1].cwd == extra.first
	return { how = how, rank = rank, of = #rows, cursor = if cursor then true else nil }
end

function NewAgent.select(sheet: C.Sheet, ctx: C.ViewCtx, cwd: string)
	local extra = sheet :: any
	if extra.pending ~= nil or NewAgent.project(ctx, cwd) == nil then return end
	if extra.step == 1 and extra.filter ~= nil then
		extra.pick = pick_of(ctx, extra, cwd)
		take_message(sheet, ctx)
	end
	to_message(extra, cwd, nil)
end

-- Back to step 1. A new project's message goes back to its name (the text as
-- typed); a temp's and a project's to the list, on the project.
function NewAgent.back(sheet: C.Sheet, ctx: C.ViewCtx)
	local extra = sheet :: any
	if extra.pending ~= nil then return end
	local fresh = extra.form.fresh
	extra.form.fresh = nil
	if extra.step ~= 1 or extra.naming == true then turn(extra, "back") end
	extra.step = 1
	extra.kit_list = nil
	-- Back at the list, the form is the launcher's: its ‹ shows step 1 again.
	extra.direct = nil
	extra.moved = nil
	TextEdit.set(extra.filter, "")
	sheet.sel, extra.sel_mark, extra.shown = 1, nil, nil
	for i, project in NewAgent.rows(ctx, "") do
		if project.cwd == extra.form.cwd then sheet.sel = i; break end
	end
	extra.field = "prompt"
	-- The folder that the start would make went with `fresh`.
	if fresh ~= nil then extra.form.cwd = "" end
	if fresh ~= nil and fresh.kind == "project" then
		extra.bx_folder, extra.bx_base = nil, nil
		extra.naming = true
		extra.searching = true
		TextEdit.set(extra.filter, fresh.name)
	end
end

-- Where the form opened from (0.250.0): the project page and the view
-- menu's layer list or layer sheet, which opening the form closes, and the
-- view under them. Leaving the form (Esc, ×, a start) puts them back
-- (`restore`; a start puts back no page, so the new agent's card shows as
-- it drops in). A form that opened at step 2 (a layer's draft, a page's
-- fix, a card's ＋) has no step 1 behind it: its ‹ and its ⌫ on an empty
-- message leave the form too (`leaves`). Before, ‹ showed the project list
-- and every exit the bare roster, so the page or layer you started from was
-- gone (user, 2026-11-26).
function NewAgent.origin(ui: any): any
	return { view = ui.view, page = ui.page, layers_open = ui.layers_open, layer_edit = ui.layer_edit }
end

-- Whether ‹ (or ⌫ on an empty message) leaves the form rather than showing
-- step 1: it opened at step 2 and leaving loses no typing (the message is
-- empty or still the one it opened with). A message you typed goes to step
-- 1 with ‹, as before, to move to another project. Nothing goes back while
-- a start is on its way.
function NewAgent.leaves(sheet: C.Sheet): boolean
	local extra = sheet :: any
	if extra.direct ~= true or extra.step ~= 2 or extra.pending ~= nil then return false end
	local text = extra.form.prompt.text
	return text == "" or text == extra.opened_with
end

-- What ‹ goes back to, for its label.
function NewAgent.back_label(sheet: C.Sheet): string
	local extra = sheet :: any
	if not NewAgent.leaves(sheet) then return "Back to the projects" end
	local origin = extra.origin or {}
	if origin.layer_edit ~= nil then return "Back to the layer" end
	if origin.layers_open ~= nil then return "Back to the layers" end
	if origin.page ~= nil then return "Back to " .. tostring(origin.page.name) end
	return if origin.view == "agents" then "Back to the agents" else "Back to the projects"
end

-- Puts back what the form closed, once its exit is over; returns the path
-- to reveal (the page's section the start came from), if any. `shows`:
-- whether a project of that name and folder is in the list now (a Focus
-- change or its last session's close while the form was up can take it
-- out). A page or a layer menu that opened since is kept, and the view must
-- be the one the form opened over: a project page belongs to it.
function NewAgent.restore(ui: any, sheet: C.Sheet, shows: (name: string, cwd: string?) -> boolean): string?
	local extra = sheet :: any
	local origin = extra.origin
	extra.origin = nil
	if origin == nil or ui.view ~= origin.view then return nil end
	local reveal: string? = nil
	if ui.page == nil and origin.page ~= nil and shows(origin.page.name, origin.page_cwd) then
		local page = origin.page
		page.confirm = nil
		if page.back_at ~= nil then
			reveal = "main.app.body.pg.scroll.cols.main." .. page.back_at
			page.back_at = nil
		end
		ui.page = page
	end
	if ui.layers_open == nil and ui.layer_edit == nil then
		ui.layers_open, ui.layer_edit = origin.layers_open, origin.layer_edit
	end
	return reveal
end

-- New project: the search becomes the name field.
function NewAgent.begin_name(sheet: C.Sheet, ctx: C.ViewCtx)
	local extra = sheet :: any
	if extra.pending ~= nil or extra.step ~= 1 or extra.naming == true then return end
	take_message(sheet, ctx)
	turn(extra, "fwd")
	extra.naming = true
	extra.searching = true
end

-- Back from the name field to the list.
function NewAgent.end_name(sheet: C.Sheet)
	local extra = sheet :: any
	if extra.naming == true then turn(extra, "back") end
	extra.naming = nil
	-- The bundles you chose (lib/new_kit.luau) go with the project.
	extra.bx_folder, extra.bx_base, extra.bundles = nil, nil, nil
	extra.searching = false
	extra.shown = nil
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
	extra.pick = { how = "project" }
	return true
end

-- Temp, no project: step 2 in a throwaway folder (`stamp`: MMDD-HHMMSS).
function NewAgent.begin_temp(sheet: C.Sheet, ctx: C.ViewCtx, stamp: string)
	local extra = sheet :: any
	if extra.pending ~= nil or extra.step ~= 1 then return end
	take_message(sheet, ctx)
	local cwd = NewFolder.temp(stamp)
	to_message(extra, cwd, { kind = "temp", cwd = cwd, name = "temp", git = false })
	extra.pick = { how = "temp" }
end

-- The first arrow over a message typed into the search only chooses a project
-- for it (the cursor lands on the first card); true when it did that and the
-- arrow is used up. A message that names a project has its pick already.
function NewAgent.first_arrow(sheet: C.Sheet, ctx: C.ViewCtx): boolean
	local extra = sheet :: any
	if extra.naming == true or not NewAgent.carrying(ctx, extra.filter.text) or extra.moved == extra.filter.text
		or NewAgent.named(ctx, extra.filter.text) ~= nil then return false end
	extra.moved = extra.filter.text
	sheet.sel, extra.sel_mark = 1, nil
	return true
end

-- Whether ⏎ may pick a project: not while the search holds a message that
-- names no project and no arrow has chosen one for it (⏎ would guess).
function NewAgent.may_pick(sheet: C.Sheet, ctx: C.ViewCtx): boolean
	local extra = sheet :: any
	return not NewAgent.carrying(ctx, extra.filter.text) or extra.moved == extra.filter.text
		or NewAgent.named(ctx, extra.filter.text) ~= nil
end

-- The card ⏎ would pick in `rows` (0: none), on its project (`sync`).
function NewAgent.cursor(sheet: C.Sheet, ctx: C.ViewCtx, rows: { Project }): number
	if not NewAgent.may_pick(sheet, ctx) then return 0 end
	return NewAgent.sync(sheet, rows)
end

-- `cwd` (the projects view's cursor) is step 1's first card and cursor; only
-- an explicit direct entry skips step 1.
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
	for _, project in NewAgent.projects(ctx) do
		if project.cwd == cwd then sheet.first = cwd end
	end
	-- `back` reads the order before this sheet is the open one, so the cursor
	-- goes to the first card, where `first` puts the project.
	NewAgent.back(sheet, ctx)
	if sheet.first ~= nil then sheet.sel = 1 end
	if direct == true and cwd ~= nil and cwd ~= "" then
		NewAgent.select(sheet, ctx, cwd)
		sheet.pick = { how = "direct" }
		sheet.direct = true
	end
	-- The form opens: no page came in from a side.
	sheet.turn, sheet.turns = nil, nil
	if prompt ~= nil then TextEdit.set(sheet.form.prompt, prompt) end
	-- The message it opened with: ‹ leaves while it is unchanged (`leaves`).
	sheet.opened_with = sheet.form.prompt.text
	return sheet
end

return NewAgent
