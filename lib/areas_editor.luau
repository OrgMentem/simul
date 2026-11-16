--!strict
-- Areas: the folders new projects go in, kept as the areas of the shared
-- agent-areas areas file (lib/areas.luau, lib/areas_file.luau). The user,
-- 2026-11-12: "the new agent feature really begs some form of base or
-- grouping of projects, I think, for most users. The current flat structure
-- is potentially going to overwhelm or frustrate users that are used to
-- having groupings in Claude and ChatGPT." Two places only (areas prototype,
-- rounds 3 to 5):
--   the new-project step, basic: the areas as pills, the one used last
--     chosen, the folder line following the pill, ⇥ the next one; in list
--     mode a small "+ folder" adds an area
--   settings › Areas: a mode switch,
--     list     one line per area: its name and its projects folder (its first
--              path), the projects it holds, ↑ ↓ to order, a trash with undo,
--              an add line
--     pattern  one pattern (lib/rx.luau) over Radar's own walk of the home
--              folder (lib/walk.luau), checked and previewed; ⏎ writes the
--              folders it matches as areas marked `"from": "pattern"`
--   and in both modes "ask your agent" (lib/areas_agent.luau).
-- The pattern, its description, retained-area reasons, the mode and the
-- area used last are Radar's own keys in the areas file (`editors.agent-radar`).
-- An areas file that is not Radar's to write (`"owner": "hand"`, another version, not JSON)
-- shows read only, with why. With no areas at all (no areas file and no
-- older folder to seed), the step stays as it was (one folder).
--
-- State: the areas file is the file; this module keeps only what is on the
-- screen now (the field with the typing, an undo, the last write's error,
-- the agent's run), in the host VM that draws the rosters.

local C = require("./contracts")
local U = require("./ui")
local TextEdit = require("./textedit")
local NewFolder = require("./new_folder")
local J = require("./ojson")
local Areas = require("./areas")
local Store = require("./areas_file")
local Rx = require("./rx")
local Walk = require("./walk")
local Agent = require("./areas_agent")

local B = {}

B.MAX_MATCHES = 8
B.WALK_MS = 60000
-- The settings rows' keys (the page has no row cursor: its controls take taps and fields).
B.FIRST = 1000
local ROW = { note = 1000, ro = 1001, mode = 1002, ask = 1003, add = 1005, pattern = 1006, foot = 1007, list = 1010 }

-- What one roster's screen holds now, by its `ui` table (each roster in the
-- host VM has its own; only the areas file and walk caches are shared). Every
-- entry point takes the roster's `ui` (or a ctx that holds it) and makes its
-- state the current one, `B.S`; a callback that runs later (a write's end,
-- the agent's answer) keeps the state it started with.
export type State = {
	field: any, -- { id, buf, bad? }
	removed: any, -- { node, at, name }
	replaced: any, -- an agent's list reply, to put back: { added, order, mode, count, note }
	error: any, -- the last write's refusal: { why, row }
	saving: boolean,
	sel: string?, -- the step's chosen area
	adding: boolean, -- the step's "+ folder"
	draft: string?, -- the pattern field's text, before ⏎
	agent: any, -- run, session, watch, from_pane, show_prompt, pane
	rerender: () -> (), -- draws this roster again
}

local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
-- The open sheet's roster state, for the calls that get only the sheet
-- (a field's focus path, the name field's placeholder).
local by_sheet: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function fresh_state(): State
	return { field = nil, removed = nil, replaced = nil, error = nil, saving = false, sel = nil, adding = false, draft = nil, agent = {}, rerender = function() end }
end

B.S = fresh_state()

-- The state of the roster whose `ui` this is; it becomes the current one.
function B.state(ui: any): State
	local s = states[ui]
	if s == nil then
		s = fresh_state()
		states[ui] = s
	end
	if ui.sheet ~= nil then
		by_sheet[ui.sheet] = s
	end
	B.S = s
	return s
end

local function cur(ctx: C.ViewCtx): State
	return B.state(ctx.ui)
end

local walk_cache: any = nil -- { at, home, result }
local io: any = nil

local function t(): any
	return tern
end

-- Without `tern` (the tests' plain `luau`), or after B.use: no areas file,
-- no disk; the views draw the "off" state.
local NO_IO = {
	getenv = function(_name: string): string?
		return nil
	end,
	fs = nil,
	run = function() end,
	now = function(): number
		return os.clock() * 1000
	end,
	plugin_dir = ".",
}

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") :: string
end

-- The home folder Radar resolves `~` against. A sandbox may give it a fake
-- one under /tmp (AGENT_RADAR_AREAS_HOME), so its shots show no real folder.
function B.home(): string
	local api = t()
	if api == nil then
		return io and io.getenv("HOME") or ""
	end
	local fake = api.getenv("AGENT_RADAR_AREAS_HOME")
	if fake ~= nil and api.getenv("AGENT_RADAR_FIXTURE") ~= nil and string.match(fake, "^/tmp/.") ~= nil then
		return fake
	end
	return api.getenv("HOME") or ""
end

local function get_io(): any
	if io == nil then
		io = if t() ~= nil then Store.io() else NO_IO
	end
	return io
end

-- For the tests: the areas file's io (lib/areas_file.luau Io).
function B.use(test_io: any)
	io = test_io
	Store.forget()
end

local function entries(ctx: C.ViewCtx): { any }
	return Store.seed_entries(ctx.settings.project_root, ctx.roots_env, B.home())
end

function B.view(ctx: C.ViewCtx): Store.View
	return Store.view(get_io(), entries(ctx), B.home())
end

local function short(path: string): string
	return Areas.short(path, B.home())
end

local function norm(path: string): string?
	return Areas.norm(path, B.home())
end

local function projects_folder_of(d: Areas.Area): string?
	return d.paths[1]
end

-- A folder as a projects folder takes it: `~/…` or a full path, not `~` or `/` itself,
-- no `.` or `..`. Returns it as written (trailing slashes gone), or nil and why.
function B.valid_path(text: string): (string?, string?)
	local typed = trim(text)
	if typed == "" then
		return nil, "empty"
	end
	if string.find(typed, "%c") ~= nil then
		return nil, "one line, no control characters"
	end
	if not (typed == "~" or string.sub(typed, 1, 2) == "~/" or string.sub(typed, 1, 1) == "/") then
		return nil, "a folder is ~/… or a full path from /"
	end
	local p = string.gsub(typed, "/+$", "")
	if string.find(p .. "/", "/%.%.?/") ~= nil then
		return nil, "no . or .. in a folder"
	end
	local n = norm(p)
	if p == "" or n == "/" then
		return nil, "not the top folder /"
	end
	if p == "~" or n == B.home() then
		return nil, "not the home folder itself: every folder in it would join this area"
	end
	return short(n :: string), nil
end

-- Known projects ------------------------------------------------------------------------

-- The projects Radar knows (agents and Tern sessions), by folder.
function B.projects(ctx: C.ViewCtx?): { { name: string, cwd: string } }
	if ctx == nil then
		return {}
	end
	-- Areas file checks and agent prompts describe all known projects, not the lens.
	if ctx.raw_list ~= nil then
		local raw = table.clone(ctx)
		raw.list = ctx.raw_list
		ctx = raw
	end
	local ok, list = pcall(function()
		return require("./new_agent").projects(ctx)
	end)
	if not ok then
		return {}
	end
	local home = B.home()
	local out = {}
	for _, pr in list do
		local cwd = norm(pr.cwd)
		if cwd ~= nil and cwd ~= home and not Areas.under(home, cwd) then
			table.insert(out, { name = pr.name, cwd = cwd })
		end
	end
	return out
end

-- The known projects under `path` (not the folder itself), by name.
function B.held(ctx: C.ViewCtx?, path: string): { string }
	local p = norm(path)
	local names: { string } = {}
	if p == nil then
		return names
	end
	for _, pr in B.projects(ctx) do
		if pr.cwd ~= p and Areas.under(pr.cwd, p) then
			table.insert(names, pr.name)
		end
	end
	table.sort(names)
	return names
end

local function some(names: { string }, max: number): string
	if #names <= max then
		return table.concat(names, ", ")
	end
	return table.concat(table.move(names, 1, max, 1, {}), ", ") .. " and " .. (#names - max) .. " more"
end

-- The walk ---------------------------------------------------------------------------------

-- omp's session folder (kv `sessions_dir`, as the host reads it).
local function sessions_dir(): string
	local api = t()
	local ok, v = pcall(function()
		return api.kv.get("sessions_dir")
	end)
	if ok and type(v) == "string" and v ~= "" then
		return v
	end
	return B.home() .. "/.omp/agent/sessions"
end

local NO_FS = {
	exists = function(_path: string): boolean
		return false
	end,
	list = function(_path: string): { string }
		return {}
	end,
}

local function walk_fs(): Walk.Fs
	return get_io().fs or NO_FS
end

-- Radar's walk of the home folder, kept a minute (↻ walks again).
function B.walk(force: boolean?): Walk.Result
	local now = get_io().now()
	local home = B.home()
	if not force and walk_cache ~= nil and walk_cache.home == home and now - walk_cache.at < B.WALK_MS then
		return walk_cache.result
	end
	local result = Walk.run(walk_fs(), home, os.time())
	Walk.sessions(walk_fs(), result, sessions_dir())
	walk_cache = { at = now, home = home, result = result }
	return result
end

-- The pattern ---------------------------------------------------------------------------

export type Check = { ok: boolean, error: string?, warns: { string }, matches: { string }, skipped: { string }, outside: { string } }

-- What `pattern` matches in the walk and whether it may be used: it
-- compiles, it is not empty, it matches 1 to 8 folders; a git repository it
-- matches is skipped (a project is never a projects folder), and so is the home folder.
function B.check(ctx: C.ViewCtx?, pattern: string, walk: Walk.Result): Check
	local out: Check = { ok = false, warns = {}, matches = {}, skipped = {}, outside = {} }
	local p = trim(pattern)
	if p == "" then
		out.error = "empty: describe where your projects live and ask your agent, or type a pattern"
		return out
	end
	local match, why = Rx.compile(p)
	if match == nil then
		out.error = "does not compile: " .. (why or "?")
		return out
	end
	if match("/") then
		out.error = "matches / itself"
		return out
	end
	for _, f in walk.folders do
		local s = short(f.path)
		if match(s) or match(f.path) then
			table.insert(if f.repo or f.depth == 0 then out.skipped else out.matches, s)
		end
	end
	table.sort(out.matches, function(a: string, b: string): boolean
		local la, lb = string.lower(a), string.lower(b)
		return if la ~= lb then la < lb else a < b
	end)
	if #out.matches == 0 then
		out.error = "matches no folder" .. (if #out.skipped > 0 then " (only projects or ~ itself, which are never projects folders)" else "")
		return out
	end
	if #out.matches > B.MAX_MATCHES then
		out.error = "too broad: matches " .. #out.matches .. " folders (at most " .. B.MAX_MATCHES .. ")"
		return out
	end
	if #out.skipped > 0 then
		table.insert(out.warns, "also matches " .. #out.skipped .. " folder" .. (if #out.skipped == 1 then "" else "s") .. " that cannot be a projects folder (a project, or ~ itself): skipped")
	end
	if walk.cut then
		table.insert(out.warns, "the walk stopped at " .. Walk.MAX .. " folders: a deeper folder may be missing")
	end
	for _, pr in B.projects(ctx) do
		local inside = false
		for _, m in out.matches do
			local mp = norm(m)
			if mp ~= nil and pr.cwd ~= mp and Areas.under(pr.cwd, mp) then
				inside = true
			end
		end
		if not inside then
			table.insert(out.outside, pr.name)
		end
	end
	out.ok = true
	return out
end

-- Writing ----------------------------------------------------------------------------------

-- Writes one change to the areas file; `row` is where a refusal shows.
function B.write(ctx: C.ViewCtx, row: number, change: (tree: any) -> string?, after: ((ok: boolean) -> ())?)
	local S = cur(ctx)
	S.saving = true
	S.error = nil
	Store.change(get_io(), entries(ctx), B.home(), change, function(ok: boolean, why: string?)
		S.saving = Store.busy()
		if not ok then
			S.error = { why = why or "not saved", row = row }
		end
		if after ~= nil then
			pcall(after, ok)
		end
		S.rerender()
	end)
end

-- The areas --------------------------------------------------------------------------

-- The areas a new project can go in: each with a projects folder that is not ~.
function B.areas(view: Store.View): { Areas.Area }
	local out: { Areas.Area } = {}
	local home = B.home()
	for _, d in view.reg.areas do
		local n = Areas.projects_folder(d, home)
		if n ~= nil and n ~= home and n ~= "/" then
			table.insert(out, d)
		end
	end
	return out
end

local function find(list: { Areas.Area }, name: string?): Areas.Area?
	for _, d in list do
		if d.name == name then
			return d
		end
	end
	return nil
end

-- The step's default: the area used last, else the first.
local function default(view: Store.View, areas: { Areas.Area }): Areas.Area?
	return find(areas, view.last) or areas[1]
end

-- The new-project step -------------------------------------------------------------------

function B.begin(ui: any, ctx: C.ViewCtx?)
	local S = B.state(ui)
	S.sel = nil
	S.adding = false
	-- Capture once on entry. Later polls must not change a draft's projects folder.
	if ctx ~= nil and ctx.settings.domain_focus then
		local names = if ctx.focus_view ~= nil then ctx.focus_view.areas else nil
		local view = B.view(ctx)
		local areas = B.areas(view)
		local focused: Areas.Area? = nil
		if names ~= nil then
			for _, area in areas do
				if table.find(names, area.name) ~= nil then
					if focused ~= nil then focused = nil; break end
					focused = area
				end
			end
		end
		local chosen = focused or default(view, areas)
		if chosen ~= nil then S.sel = chosen.name end
	end
end

function B.adding(ui: any): boolean
	return B.state(ui).adding
end

local function chosen(view: Store.View, areas: { Areas.Area }): Areas.Area?
	local S = B.S
	return find(areas, S.sel) or default(view, areas)
end

export type Resolved = { cwd: string?, name: string?, area: Areas.Area?, why: string, adding: string? }

function B.resolve(ctx: C.ViewCtx, extra: any): Resolved
	local S = cur(ctx)
	local view = B.view(ctx)
	local text = trim(extra.filter.text)
	if S.adding then
		local p, why = B.valid_path(text)
		if p == nil then
			return { why = if text == "" then "Type the folder's path" else why or "" }
		end
		return { why = "⏎ adds an area with this projects folder (settings › Areas keeps it) and chooses it", adding = p }
	end
	if NewFolder.is_path(text) then
		local cwd, name = NewFolder.resolve(text, "~")
		return { cwd = cwd, name = name, why = "A path from / or ~ is used as typed" }
	end
	local areas = B.areas(view)
	local d = chosen(view, areas)
	if d == nil then
		return { why = "No areas" }
	end
	local why = if d.name == view.last then "The area you used last"
		elseif d == areas[1] then "The first area"
		else "The area you picked"
	local name = NewFolder.slug(text)
	local root = short(norm(projects_folder_of(d) :: string) :: string)
	if name == "" then
		return { area = d, why = why }
	end
	return { cwd = root .. "/" .. name, name = name, area = d, why = why }
end

-- Whether the step shows areas: some area can take a new project, or the
-- areas file may be written (so "+ folder" can add the first).
function B.on(ctx: C.ViewCtx): boolean
	local view = B.view(ctx)
	return #B.areas(view) > 0
end

-- ⏎ in the name field. "stay" (a folder was added: still naming), the projects folder
-- path the name goes under (the caller runs NewAgent.finish_name with it),
-- or "nudge".
function B.finish(ctx: C.ViewCtx, sheet: any): (string, string?)
	local S = cur(ctx)
	local extra = sheet :: any
	local view = B.view(ctx)
	if S.adding then
		local r = B.resolve(ctx, extra)
		if r.adding == nil or not view.writable then
			return "nudge", nil
		end
		local path = r.adding :: string
		local have = Areas.find_projects_folder(view.reg.tree or Areas.fresh(), path, B.home())
		if have ~= nil and J.get(have, "projects_folder") == false then
			S.error = { row = ROW.add, why = "This area has no projects folder" }
			return "nudge", nil
		end
		if have ~= nil then
			S.sel = J.get(have, "name")
		else
			B.write(ctx, ROW.add, function(tree: any): string?
				local name, why = Areas.add(tree, path, B.home())
				if name ~= nil then
					S.sel = name
				end
				return why
			end)
		end
		S.adding = false
		TextEdit.set(extra.filter, "")
		return "stay", nil
	end
	local d = chosen(view, B.areas(view))
	if d == nil then
		return "nudge", nil
	end
	extra.bx_base = d.name
	return "message", short(norm(projects_folder_of(d) :: string) :: string)
end

-- A new project started in an area: it becomes the one used last.
function B.started(ctx: C.ViewCtx, extra: any)
	local name = extra.bx_base
	if type(name) ~= "string" or NewFolder.is_path(trim(extra.form and extra.form.fresh and extra.form.fresh.name or "")) then
		return
	end
	local view = B.view(ctx)
	if not view.writable or view.last == name then
		return
	end
	B.write(ctx, ROW.note, function(tree: any): string?
		if Areas.find(tree, name) == nil then
			return nil
		end
		Areas.set_editor(tree, "last", name)
		return nil
	end)
end

function B.next_area(ctx: C.ViewCtx, step: number): boolean
	local S = cur(ctx)
	local view = B.view(ctx)
	local areas = B.areas(view)
	if #areas == 0 or S.adding then
		return false
	end
	local cur = chosen(view, areas)
	local at = 1
	for i, d in areas do
		if d == cur then
			at = i
		end
	end
	S.sel = areas[(at - 1 + step) % #areas + 1].name
	return true
end

function B.placeholder(sheet: any): string?
	local s = by_sheet[sheet]
	return if s ~= nil and s.adding then "Path of the folder, e.g. ~/work/acme" else nil
end

local function chip(key: string, label: string, act: string, class: string, title: string): any
	return U.keep_tap(U.el("button", { key = key, class = "ar-naf-pill " .. class, title = title }, { U.text("ar-naf-pill-t", label, "t") }), act)
end

-- The step's block over the name field (lib/v_new.luau `making`), or nil
-- when there are no areas (the step is as it was).
function B.making(ctx: C.ViewCtx, extra: any): any?
	local S = cur(ctx)
	local view = B.view(ctx)
	local areas = B.areas(view)
	if #areas == 0 and not S.adding then
		return nil
	end
	local r = B.resolve(ctx, extra)
	local nudged = extra.nudge ~= nil and U.fresh(ctx.now, extra.nudge_at)
	local path: string
	local empty = false
	if S.adding then
		path = r.adding or "~/…"
		empty = r.adding == nil
	elseif r.cwd ~= nil then
		path = short(norm(r.cwd :: string) or (r.cwd :: string))
	else
		path = (if r.area ~= nil then short(norm(projects_folder_of(r.area) :: string) :: string) else "~") .. "/name"
		empty = true
	end
	local sel = if S.adding then nil else chosen(view, areas)
	local kids: { any } = {}
	for i, d in areas do
		local projects_folder = short(norm(projects_folder_of(d) :: string) :: string)
		local on = sel ~= nil and d.name == sel.name
		table.insert(kids, chip("b" .. i, d.name, "bx-pick=" .. d.name, if on then "is-on" else "", projects_folder .. " · " .. #B.held(ctx, projects_folder) .. " projects · ⇥ next"))
	end
	if view.mode == "list" and view.writable then
		table.insert(kids, chip("add", "+ Folder", "bx-add", "is-add" .. (if S.adding then " is-on" else ""), "Add an area (Settings › Areas keeps it)"))
	end
	local lines: { any } = {
		U.text("ar-naf-making-h", if S.adding then "Add an area" else "New project", "h"),
		U.text("ar-naf-making-path" .. (if empty then " is-empty" else "") .. (if nudged then " is-nudge" else ""), path, if nudged then "path" .. tostring(extra.nudge) else "path"),
		U.text("ar-set-h", U.sentence(r.why), "why"),
		U.div("ar-bx-chips", kids, "chips"),
	}
	if S.error ~= nil and S.error.row == ROW.add then
		table.insert(lines, U.text("ar-set-h ar-bx-bad", U.sentence(S.error.why), "err"))
	end
	return U.div("ar-naf-making ar-bx-making", lines, "making")
end

-- Fields (settings › Areas) ------------------------------------------------------------------

local function field_row(id: string): (number, string)
	local kind, n = string.match(id, "^(%a+)%-(%d+)$")
	if kind ~= nil then
		return ROW.list + (tonumber(n) :: number), ".r.pair.bxf-" .. id
	elseif id == "describe" then
		return ROW.ask, ".r.a.bxf-describe"
	end
	return ROW[id] or ROW.add, ".r.w.bxf-" .. id
end

-- The node path of a field (the sheet focuses it).
function B.field_path(id: string): string
	local row, rest = field_row(id)
	return C.path_sheet_row(row, "settings") .. rest .. ".editor"
end

-- The path of the field with the typing, or nil.
function B.active_path(sheet: any): string?
	local s = by_sheet[sheet]
	local f = if s ~= nil then s.field else nil
	if f == nil or sheet == nil or sheet.kind ~= "settings" then
		return nil
	end
	return B.field_path(f.id)
end

local function field_text(ctx: C.ViewCtx, id: string): string
	local S = B.S
	local view = B.view(ctx)
	local kind, n = string.match(id, "^(%a+)%-(%d+)$")
	if kind ~= nil then
		local d = view.reg.areas[tonumber(n) :: number]
		if d == nil then
			return ""
		end
		return if kind == "name" then d.name else (projects_folder_of(d) or "")
	elseif id == "pattern" then
		return S.draft or view.pattern
	elseif id == "describe" then
		return view.describe
	end
	return ""
end

function B.field_begin(ctx: C.ViewCtx, id: string)
	local S = cur(ctx)
	if S.field ~= nil and S.field.id == id then
		return
	end
	local text = field_text(ctx, id)
	S.field = { id = id, buf = { text = text, cursor = utf8.len(text) or #text } }
end

-- A key or an edit changed the field: the pattern's check follows each key.
local function field_changed()
	local S = B.S
	local f = S.field
	if f ~= nil and f.id == "pattern" then
		S.draft = f.buf.text
	end
end

-- Writes the pattern's folders, the pattern and the mode.
local function write_pattern(ctx: C.ViewCtx, pattern: string, matches: { string })
	local S = B.S
	B.write(ctx, ROW.pattern, function(tree: any): string?
		Areas.sync_pattern(tree, matches, B.home())
		Areas.set_editor(tree, "pattern", pattern)
		Areas.set_editor(tree, "mode", "pattern")
		return nil
	end, function(ok: boolean)
		if ok then
			S.draft = nil
		end
	end)
end

-- ⏎ in a field. True when the field closes.
function B.field_commit(ctx: C.ViewCtx): boolean
	local S = cur(ctx)
	local f = S.field
	if f == nil then
		return false
	end
	local view = B.view(ctx)
	local text = trim(f.buf.text)
	local kind, n = string.match(f.id, "^(%a+)%-(%d+)$")
	local home = B.home()
	if f.id == "describe" then
		S.field = nil
		if text ~= view.describe then
			B.write(ctx, ROW.ask, function(tree: any): string?
				Areas.set_editor(tree, "describe", if text ~= "" then text else nil)
				return nil
			end)
		end
		B.ask(ctx, text)
		return true
	elseif f.id == "add" then
		if text ~= "" then
			local p, why = B.valid_path(text)
			if p == nil then
				f.bad = why
				return false
			end
			B.write(ctx, ROW.add, function(tree: any): string?
				return (select(2, Areas.add(tree, p :: string, home)))
			end)
		end
	elseif kind == "name" then
		local d = view.reg.areas[tonumber(n) :: number]
		if d ~= nil and text ~= d.name then
			if not Areas.valid_name(text) then
				f.bad = "a name is 1 to 32 of a-z 0-9 - _, from a letter or a digit"
				return false
			end
			if find(view.reg.areas, text) ~= nil then
				f.bad = "another area is called " .. text
				return false
			end
			local old = d.name
			B.write(ctx, ROW.list + (tonumber(n) :: number), function(tree: any): string?
				local why = Areas.rename(tree, old, text)
				if why == nil and Areas.editor_value(tree, "last") == old then
					Areas.set_editor(tree, "last", text)
				end
				return why
			end)
		end
	elseif kind == "path" then
		local d = view.reg.areas[tonumber(n) :: number]
		if d ~= nil and text ~= (projects_folder_of(d) or "") then
			local p, why = B.valid_path(text)
			if p == nil then
				f.bad = why
				return false
			end
			local name = d.name
			B.write(ctx, ROW.list + (tonumber(n) :: number), function(tree: any): string?
				return Areas.set_projects_folder(tree, name, p :: string, home)
			end)
		end
	elseif f.id == "pattern" then
		S.draft = f.buf.text
		local c = B.check(ctx, f.buf.text, B.walk())
		if not c.ok then
			f.bad = c.error
			return false
		end
		write_pattern(ctx, trim(f.buf.text), c.matches)
	end
	S.field = nil
	return true
end

-- A key while one of the page's fields has the typing (the roster asks
-- first). True when used.
function B.key(ctx: C.ViewCtx, key: any, focus: (path: string) -> ()): boolean
	local S = cur(ctx)
	local f = S.field
	if f == nil then
		return false
	end
	local result = (TextEdit.key :: any)(f.buf, key, false)
	f.bad = nil
	if result == "submit" then
		if B.field_commit(ctx) then
			focus("main.app")
		end
	elseif result == "cancel" then
		S.field = nil
		focus("main.app")
	elseif result == "changed" or result == "cut" then
		field_changed()
	end
	return true
end

-- The roster's key hook: a key for a field of settings › Areas, or ⇥ (⇧⇥)
-- over the areas while a new project is named. True when used.
function B.roster_key(ctx: C.ViewCtx, sheet: any, key: any, focus: (path: string) -> ()): boolean
	local S = cur(ctx)
	if sheet.kind == "settings" then
		return S.field ~= nil and B.key(ctx, key, focus)
	end
	local plain = not key.alt and not key.ctrl and not key.meta
	if sheet.kind == "new" and sheet.step == 1 and sheet.naming == true and key.name == "tab" and plain then
		return B.next_area(ctx, if key.shift then -1 else 1)
	end
	return false
end

-- The roster that draws next after a write or the agent's answer.
function B.bind(roster: any)
	B.state(roster.ui).rerender = function()
		pcall(function()
			roster.cx:render()
		end)
	end
end

-- A phone keyboard's edit in the field with the typing. True when used.
function B.edit(ui: any, ev: any): boolean
	local S = B.state(ui)
	local f = S.field
	if f == nil or ev.id ~= B.field_path(f.id) then
		return false
	end
	local result = (TextEdit.native :: any)(f.buf, ev, true)
	if result == nil then
		return false
	end
	f.bad = nil
	if result == "submit" then
		return true
	end
	field_changed()
	return true
end

-- A focus event on one of the page's fields: it takes the typing. The path
-- to focus, or nil when the id is none of them (any field of the page then
-- stops typing).
function B.focus(ctx: C.ViewCtx, id: string): string?
	local S = cur(ctx)
	local which = string.match(id, "%.bxf%-([%w%-]+)%.editor$")
	if which == nil then
		if string.match(id, "%.keep%-") == nil then
			S.field = nil
		end
		return nil
	end
	local view = B.view(ctx)
	if not view.writable and which ~= "describe" then
		return nil
	end
	B.field_begin(ctx, which)
	return id
end

-- The agent ---------------------------------------------------------------------------------

local function known_extra(ctx: C.ViewCtx?, walk: Walk.Result): { Agent.Known }
	local paths: { string } = {}
	for _, pr in B.projects(ctx) do
		if walk.by_path[pr.cwd] == nil and not string.find(pr.cwd, "/%.") then
			table.insert(paths, pr.cwd)
		end
	end
	local counts = Walk.sessions(walk_fs(), walk, sessions_dir(), paths)
	local out: { Agent.Known } = {}
	for _, p in paths do
		local c = counts[p]
		table.insert(out, { path = p, sessions = if c ~= nil then c.n else 0, newest = if c ~= nil then c.newest else nil })
	end
	table.sort(out, function(a: Agent.Known, b: Agent.Known): boolean
		return a.path < b.path
	end)
	return out
end

function B.prompt(ctx: C.ViewCtx?, mode: string, reply: string?): string
	local walk = B.walk()
	return Agent.prompt(mode, walk, known_extra(ctx, walk), reply)
end

-- A reply into the areas file: a list replaces the areas' order and adds the
-- folders it names (the old list is kept for "put it back"); a pattern goes
-- into the field and, when it passes the check, is written. Nil, or why it
-- was refused.
function B.apply(ctx: C.ViewCtx, reply: any): string?
	local S = cur(ctx)
	if type(reply) ~= "table" then
		return "not a JSON object"
	end
	local view = B.view(ctx)
	if not view.writable then
		return view.readonly or "the areas file is read only"
	end
	if reply.mode == "list" or (reply.mode == nil and type(reply.list) == "table") then
		if type(reply.list) ~= "table" then
			return "a list reply with no list"
		end
		local good: { string } = {}
		local bad: { string } = {}
		for _, line in reply.list do
			local p = if type(line) == "string" then B.valid_path(line) else nil
			if p ~= nil and table.find(good, p) == nil then
				table.insert(good, p)
			elseif type(line) == "string" then
				table.insert(bad, line)
			end
		end
		if #good == 0 then
			return "no folder in the list is ~/… or a full path"
		end
		local home = B.home()
		local note = if #bad > 0 then "left out: " .. table.concat(bad, ", ") else nil
		local undo: any = nil
		B.write(ctx, ROW.ask, function(tree: any): string?
			-- The listed folders come first, in the reply's order; other areas
			-- stay after them. What the reply changed is kept, so "put the old
			-- list back" undoes only that: the areas it added, the order, the mode.
			local items = J.get(tree, "areas").items
			local order: { string } = {}
			for _, node in items do
				local name = J.get(node, "name")
				if type(name) == "string" then
					table.insert(order, name)
				end
			end
			local added: { string } = {}
			local front: { any } = {}
			for _, p in good do
				local node = Areas.find_projects_folder(tree, p, home)
				if node == nil then
					local name = Areas.add(tree, p, home)
					node = items[#items]
					if name ~= nil then
						table.insert(added, name)
					end
				end
				table.insert(front, node)
			end
			local rest: { any } = {}
			for _, node in items do
				if table.find(front, node) == nil then
					table.insert(rest, node)
				end
			end
			table.clear(items)
			for _, node in front do
				table.insert(items, node)
			end
			for _, node in rest do
				table.insert(items, node)
			end
			local mode = Areas.editor_value(tree, "mode")
			Areas.set_editor(tree, "mode", "list")
			undo = { added = added, order = order, mode = mode, count = #good, note = note }
			return nil
		end, function(ok: boolean)
			if ok then
				S.replaced = undo
			end
		end)
		return nil
	end
	if type(reply.pattern) ~= "string" then
		return "a pattern reply with no pattern"
	end
	S.draft = reply.pattern
	local c = B.check(ctx, reply.pattern, B.walk())
	if not c.ok then
		return c.error
	end
	write_pattern(ctx, trim(reply.pattern), c.matches)
	return nil
end

function B.ask(ctx: C.ViewCtx, describe: string)
	local S = cur(ctx)
	local view = B.view(ctx)
	if trim(describe) == "" or Agent.blocked() ~= nil or not view.writable then
		return
	end
	S.field = nil
	S.agent.from_pane = nil
	Agent.start(S.agent, view.mode, describe, B.prompt(ctx, view.mode, nil), function(reply: any): string?
		return B.apply(ctx, reply)
	end, function()
		S.rerender()
	end)
end

-- "continue in a pane": the payload of the window's `areas-pane` action, or
-- nil and why.
function B.pane(ctx: C.ViewCtx): (any?, string?)
	local S = cur(ctx)
	local req, why = Agent.pane(S.agent, function(reply: string): string
		local mode = if S.agent.session ~= nil then S.agent.session.mode else "list"
		return B.prompt(ctx, mode, reply)
	end)
	if req == nil then
		return nil, why
	end
	S.agent.pane = { at = os.time() }
	Agent.watch(S.agent, function(reply: any): string?
		return B.apply(ctx, reply)
	end, function()
		S.rerender()
	end)
	return req, nil
end

-- Acts --------------------------------------------------------------------------------------

-- The page's and the step's acts (`bx-…`). True when used. `make_pane`
-- queues the window's action for a pane (`areas-pane`).
function B.act(ctx: C.ViewCtx, sheet: any, act: string, value: string?, make_pane: (payload: any) -> boolean): boolean
	local S = cur(ctx)
	local view = B.view(ctx)
	if S.field ~= nil and string.sub(act, 1, 3) ~= "bx-" then
		S.field = nil
	end
	if act == "bx-pick" then
		S.sel = value
		S.adding = false
	elseif act == "bx-add" then
		S.adding = not S.adding
		if sheet ~= nil and (sheet :: any).filter ~= nil then
			TextEdit.set((sheet :: any).filter, "")
		end
	elseif not view.writable and act ~= "bx-prompt" and act ~= "bx-walk" then
		return true
	elseif act == "bx-mode" then
		local mode = if value == "pattern" then "pattern" else "list"
		if mode ~= view.mode then
			B.write(ctx, ROW.mode, function(tree: any): string?
				Areas.set_editor(tree, "mode", mode)
				return nil
			end)
		end
	elseif act == "bx-up" or act == "bx-down" then
		local d = view.reg.areas[tonumber(value or "") or 0]
		if d ~= nil then
			local name = d.name
			B.write(ctx, ROW.list, function(tree: any): string?
				Areas.move(tree, name, if act == "bx-up" then -1 else 1)
				return nil
			end)
		end
	elseif act == "bx-del" then
		local d = view.reg.areas[tonumber(value or "") or 0]
		if d ~= nil then
			local name = d.name
			B.write(ctx, ROW.list, function(tree: any): string?
				local retained = Areas.editor_value(tree, "pattern-kept:" .. name)
				local node, at = Areas.remove(tree, name)
				if node ~= nil then
					S.removed = { node = node, at = at, name = name, retained = retained }
				end
				return nil
			end)
		end
	elseif act == "bx-undo" then
		local removed = S.removed
		if removed ~= nil then
			S.removed = nil
			B.write(ctx, ROW.list, function(tree: any): string?
				local why = Areas.insert(tree, J.copy(removed.node), removed.at)
				if why == nil and removed.retained ~= nil then
					Areas.set_editor(tree, "pattern-kept:" .. removed.name, removed.retained)
				end
				return why
			end)
		end
	elseif act == "bx-restore" then
		local replaced = S.replaced
		if replaced ~= nil then
			S.replaced = nil
			B.write(ctx, ROW.ask, function(tree: any): string?
				-- Undo only the reply's own changes: the areas it added (unless
				-- another tool has given them keys since), the order of the
				-- areas that were there before (the others keep their places),
				-- and the mode. Keys and areas other tools wrote meanwhile stay.
				local items = J.get(tree, "areas").items
				for _, name in replaced.added do
					local node = Areas.find(tree, name)
					local own = node ~= nil
					if node ~= nil then
						for _, key in node.keys do
							if key ~= "name" and key ~= "paths" then
								own = false
							end
						end
					end
					if own and #J.get(node, "paths").items <= 1 then
						Areas.remove(tree, name)
					end
				end
				local was: { [string]: boolean } = {}
				for _, name in replaced.order do
					was[name] = true
				end
				local slots: { number } = {}
				for i, node in items do
					if was[J.get(node, "name")] then
						table.insert(slots, i)
					end
				end
				local ordered: { any } = {}
				for _, name in replaced.order do
					local node = Areas.find(tree, name)
					if node ~= nil then
						table.insert(ordered, node)
					end
				end
				for k, i in slots do
					items[i] = ordered[k]
				end
				if Areas.editor_value(tree, "mode") == "list" and replaced.mode ~= "list" then
					Areas.set_editor(tree, "mode", replaced.mode)
				end
				return nil
			end)
		end
	elseif act == "bx-agent" then
		B.ask(ctx, view.describe)
	elseif act == "bx-cancel" then
		Agent.cancel(S.agent)
	elseif act == "bx-pane" then
		local req, why = B.pane(ctx)
		if req ~= nil and not make_pane(req) then
			why = "busy: try again"
		end
		S.agent.pane_error = why
	elseif act == "bx-prompt" then
		S.agent.show_prompt = not S.agent.show_prompt
	elseif act == "bx-walk" then
		B.walk(true)
	elseif act == "bx-sync" then
		local c = B.check(ctx, view.pattern, B.walk(true))
		if c.ok then
			write_pattern(ctx, view.pattern, c.matches)
		end
	else
		return false
	end
	return true
end

-- Settings › Areas -----------------------------------------------------------------------------

B.PAGE = "Areas"

local function row(k: number, class: string, kids: { any }): any
	return U.el("div", { key = "row-" .. k, class = "ar-set ar-bx-set " .. class }, kids)
end

local function edit_field(id: string, placeholder: string, idle: string?, mono: boolean?, off: boolean?): any
	local S = B.S
	local f = S.field
	local active = f ~= nil and f.id == id
	local buf = if active then f.buf else { text = idle or "", cursor = 0 }
	local kids: { any } = {
		U.text("ar-set-preview" .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then placeholder else buf.text, "preview"),
	}
	if not off then
		table.insert(kids, U.node("editor", { key = "editor", class = "ar-set-input", text = buf.text, cursor = TextEdit.cursor16(buf), placeholder = placeholder, maxLines = 1 }))
	end
	return U.div("ar-field ar-pref-field ar-bx-f" .. (if mono then " is-mono" else "") .. (if active then " is-active" else "") .. (if active and f.bad then " is-bad" else "") .. (if off then " is-off" else ""), kids, "bxf-" .. id)
end

local function error_line(at: number): any?
	local S = B.S
	local e = S.error
	if e ~= nil and e.row == at then
		return U.text("ar-set-h ar-bx-bad", "Not saved: " .. e.why, "err")
	end
	return nil
end

local function held_line(ctx: C.ViewCtx, path: string, walk: Walk.Result?): any
	local held = B.held(ctx, path)
	local sess = ""
	if walk ~= nil then
		local n = Walk.below(walk, norm(path) or path)
		sess = " · " .. n .. (if n == 1 then " omp session" else " omp sessions")
	end
	if #held == 0 then
		return U.text("ar-set-h", "Holds no known project yet" .. sess, "held")
	end
	return U.text("ar-set-h", #held .. (if #held == 1 then " project: " else " projects: ") .. some(held, 6) .. sess, "held")
end

local function ask_block(ctx: C.ViewCtx, view: Store.View, body: { any })
	local S = B.S
	local st = S.agent
	Agent.check(function()
		S.rerender()
	end)
	local run = st.run
	local working = run ~= nil and run.state == "working"
	local blocked = Agent.blocked()
	local f = S.field
	local describe = if f ~= nil and f.id == "describe" then f.buf.text else view.describe
	local can = trim(describe) ~= "" and not working and blocked == nil
	local list = view.mode == "list"
	local button: any
	if working then
		button = U.el("button", { key = "go", class = "ar-btn ar-bx-agent is-cancel", title = "Stop your agent", actions = { click = "bx-cancel" } }, {
			U.node("spinner", { style = "starburst", tone = "accent" }),
			U.text("ar-btn-l", "Cancel", "l"),
		})
	else
		button = U.el("button", {
			key = "go",
			class = "ar-btn ar-bx-agent" .. (if can then " is-primary" else " is-off"),
			title = if blocked ~= nil then blocked elseif can then "Your omp, in the background, with Radar's prompt and your text; it has no tools: Radar's walk of your home folder is in its prompt" else "Describe your folders first",
			actions = if can and f == nil then { click = "bx-agent" } else nil,
		}, { U.icon("sparkle"), U.text("ar-btn-l", if list then "Fill it" else "Write it", "l") })
	end
	local ask: { any } = {
		U.text("ar-set-l", "Ask your agent", "l"),
		U.text("ar-set-h", "Describe where your projects live; your agent " .. (if list then "fills the list" else "writes the pattern") .. " from Radar's walk of your home folder (no hidden folders) and your omp session counts; it has no tools, so it reads nothing itself; ⏎ in the field asks too", "h"),
		U.div("ar-set-r", { edit_field("describe", "E.g. code in ~/code, client work in ~/work/<client>", describe), button }, "a"),
	}
	local function meta(r: any): string
		local parts: { string } = { (r.took or (os.time() - r.started)) .. " s" }
		if r.cost ~= nil then
			table.insert(parts, string.format("$%.3f", r.cost))
		end
		if r.model ~= nil then
			table.insert(parts, r.model)
		end
		if r.tools ~= nil then
			table.insert(parts, r.tools .. " tool calls")
		end
		return table.concat(parts, " · ")
	end
	if blocked ~= nil and not working then
		table.insert(ask, U.text("ar-set-h ar-bx-bad", U.sentence(blocked), "st"))
	elseif working then
		table.insert(ask, U.text("ar-set-h", "Your agent is reading Radar's list of your folders… " .. meta(run) .. string.format(" · stops at %d s or $%.2f", Agent.MAX_TIME_S, Agent.MAX_COST), "st"))
	elseif run ~= nil and run.state == "done" then
		table.insert(ask, U.text("ar-set-h", "From your agent: " .. (if run.reply ~= nil and type(run.reply.why) == "string" then run.reply.why else "done"), "st"))
		table.insert(ask, U.text("ar-set-h", meta(run), "meta"))
	elseif run ~= nil and run.state == "failed" then
		table.insert(ask, U.text("ar-set-h ar-bx-bad", U.sentence(run.why or "Failed"), "st"))
		table.insert(ask, U.text("ar-set-h", meta(run), "meta"))
	end
	if st.from_pane ~= nil then
		local fp = st.from_pane
		table.insert(ask, U.text("ar-set-h" .. (if fp.refused ~= nil then " ar-bx-bad" else ""), (if fp.refused ~= nil then "Your pane session's reply was refused: " .. fp.refused else "From your pane session: " .. tostring(fp.why or "updated")) .. " (" .. os.date("%H:%M:%S", fp.at) .. ")", "pane-st"))
	end
	local links: { any } = {}
	if st.session ~= nil and not working then
		table.insert(links, U.el("button", { key = "pane", class = "ar-btn ar-bx-pane", title = "Open this session in a tab to go on with your agent (it can only write its reply, and asks you first); Radar follows the reply", actions = { click = "bx-pane" } }, {
			U.icon("arrow-up"),
			U.text("ar-btn-l", if st.pane ~= nil then "Open the pane again" else "Continue in a pane", "l"),
		}))
	end
	table.insert(links, U.el("button", { key = "show", class = "ar-qa-link ar-bx-show", actions = { click = "bx-prompt" } }, {
		U.icon(if st.show_prompt then "chev-up" else "chev-r"),
		U.text("ar-qa-link-t", if st.show_prompt then "Hide the prompt your agent gets" else "Show the prompt your agent gets", "t"),
	}))
	table.insert(ask, U.div("ar-bx-chips", links, "links"))
	if st.pane_error ~= nil then
		table.insert(ask, U.text("ar-set-h ar-bx-bad", "No pane: " .. st.pane_error, "pane-err"))
	end
	local err = error_line(ROW.ask)
	if err ~= nil then
		table.insert(ask, err)
	end
	if st.show_prompt then
		local text = B.prompt(ctx, view.mode, nil) .. "\n\n— then, as the user's message —\n" .. (if trim(describe) ~= "" then describe else "(your text)")
		if run ~= nil and run.argv ~= nil then
			text ..= "\n\n— the command —\n" .. table.concat(run.argv, " ")
		end
		table.insert(ask, U.text("ar-bx-prompt", text, "prompt"))
	end
	table.insert(body, U.el("div", { key = "row-" .. ROW.ask, class = "ar-set ar-bx-set ar-bx-rule" }, { U.div("ar-set-b ar-bx-col", ask, "r") }))
end

local function retained_info(): any
	return U.ibutton("retained", "info", "The pattern no longer matches this area. It stays to keep its other keys or folders.", nil)
end

local function list_page(ctx: C.ViewCtx, view: Store.View, body: { any })
	local S = B.S
	local writable = view.writable
	if S.replaced ~= nil and writable then
		local rp = S.replaced
		table.insert(body, U.el("div", { key = "undo", class = "ar-qa-head is-undo" }, {
			U.text("ar-qa-head-t", "Your agent's list: " .. rp.count .. (if rp.count == 1 then " folder" else " folders") .. " first" .. (if rp.note ~= nil then " · " .. rp.note else ""), "t"),
			U.el("button", { key = "undo", class = "ar-qa-link", actions = { click = "bx-restore" } }, { U.text("ar-qa-link-t", "Put the old list back", "t") }),
		}))
	elseif S.removed ~= nil and writable then
		table.insert(body, U.el("div", { key = "undo", class = "ar-qa-head is-undo" }, {
			U.text("ar-qa-head-t", "Removed " .. S.removed.name, "t"),
			U.el("button", { key = "undo", class = "ar-qa-link", actions = { click = "bx-undo" } }, { U.text("ar-qa-link-t", "Undo", "t") }),
		}))
	end
	local areas = B.areas(view)
	local def = default(view, areas)
	local count = #view.reg.areas
	for n, d in view.reg.areas do
		local f = S.field
		local projects_folder = projects_folder_of(d)
		local left: { any } = {
			U.div("ar-set-r", {
				edit_field("name-" .. n, "Name", d.name, true, not writable),
				edit_field("path-" .. n, "~/…", projects_folder or "", true, not writable),
			}, "pair"),
		}
		if f ~= nil and (f.id == "name-" .. n or f.id == "path-" .. n) and f.bad then
			table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(f.bad), "bad"))
		elseif projects_folder == nil then
			table.insert(left, U.text("ar-set-h ar-bx-bad", "No valid folder: it matches nothing", "bad"))
		else
			table.insert(left, held_line(ctx, projects_folder, walk_cache and walk_cache.result))
		end
		local notes: { string } = {}
		if view.pending[d.name] then
			table.insert(notes, "From your new-projects folder setting or AGENT_RADAR_ROOTS: saved with your first change")
		elseif d.from == "pattern" then
			table.insert(notes, "Made by the pattern")
		elseif d.from == "seed" then
			table.insert(notes, "Brought from your older setting")
		end
		if #d.paths > 1 then
			table.insert(notes, "Also " .. table.concat(table.move(d.paths, 2, #d.paths, 1, {}), ", "))
		end
		if #d.grants > 0 or #d.limits > 0 then
			table.insert(notes, "omp: " .. (if #d.grants > 0 then "allow " .. table.concat(d.grants, ", ") else "") .. (if #d.grants > 0 and #d.limits > 0 then " · " else "") .. (if #d.limits > 0 then "deny " .. table.concat(d.limits, ", ") else ""))
		end
		if #notes > 0 then
			table.insert(left, U.text("ar-set-h", table.concat(notes, " · "), "notes"))
		end
		local err = error_line(ROW.list + n)
		if err ~= nil then
			table.insert(left, err)
		end
		local side: { any } = {}
		if Areas.editor_value(view.reg.tree, "pattern-kept:" .. d.name) == true then
			table.insert(side, retained_info())
		end
		if def ~= nil and def.name == d.name then
			table.insert(side, U.chip(if view.last == d.name then "Last used" else "Default", nil, "d"))
		end
		if writable then
			table.insert(side, U.ibutton("up", "arrow-up", "Move it up", if n > 1 then "bx-up=" .. n else nil, "ar-qa-move" .. (if n > 1 then "" else " is-off")))
			table.insert(side, U.ibutton("down", "arrow-down", "Move it down", if n < count then "bx-down=" .. n else nil, "ar-qa-move" .. (if n < count then "" else " is-off")))
			table.insert(side, U.ibutton("del", "trash", "Remove the area (the folder stays)", "bx-del=" .. n, "ar-qa-del"))
		end
		-- The controls go on a line of their own under the fields, so a phone
		-- keeps the fields wide.
		if #side > 0 then
			table.insert(left, U.div("ar-set-r", side, "side"))
		end
		table.insert(body, row(ROW.list + n, "ar-bx-rule" .. (if n == 1 then " is-first" else ""), {
			U.div("ar-set-b ar-bx-col", left, "r"),
		}))
	end
	if writable then
		local add_kids: { any } = { U.div("ar-set-r", { edit_field("add", "＋ Add an area: ~/… or /…", nil, true) }, "w") }
		local f = S.field
		if f ~= nil and f.id == "add" and f.bad then
			table.insert(add_kids, U.text("ar-set-h ar-bx-bad", U.sentence(f.bad), "bad"))
		end
		local err = error_line(ROW.add)
		if err ~= nil then
			table.insert(add_kids, err)
		end
		table.insert(body, row(ROW.add, "is-add", { U.div("ar-set-b ar-bx-col", add_kids, "r") }))
	end
	local outside: { string } = {}
	for _, pr in B.projects(ctx) do
		local inside = false
		for _, d in areas do
			local b = norm(projects_folder_of(d) :: string)
			if b ~= nil and pr.cwd ~= b and Areas.under(pr.cwd, b) then
				inside = true
			end
		end
		if not inside then
			table.insert(outside, pr.name)
		end
	end
	if #outside > 0 then
		table.insert(body, U.text("ar-set-h", "Known projects in no area (" .. #outside .. "): " .. some(outside, 12), "outside"))
	end
end

local function pattern_page(ctx: C.ViewCtx, view: Store.View, body: { any })
	local S = B.S
	local walk = B.walk()
	local f = S.field
	local draft = if f ~= nil and f.id == "pattern" then f.buf.text else (S.draft or view.pattern)
	local c = B.check(ctx, draft, walk)
	local left: { any } = {
		U.text("ar-set-l", "Pattern", "l"),
		U.div("ar-set-r", { edit_field("pattern", "A pattern, e.g. ~/(code|work/[^/]+)", draft, true, not view.writable) }, "w"),
	}
	if f ~= nil and f.id == "pattern" and f.bad then
		table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(f.bad), "bad"))
	elseif c.error ~= nil then
		table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(c.error), "err"))
	else
		table.insert(left, U.text("ar-set-h", "Valid: " .. #c.matches .. (if #c.matches == 1 then " folder" else " folders") .. (if trim(draft) ~= view.pattern then " · ⏎ writes them as areas" else ""), "ok"))
		for i, w in c.warns do
			table.insert(left, U.text("ar-set-h", w, "w" .. i))
		end
	end
	if c.ok then
		local have = 0
		local chips: { any } = {}
		for j, m in c.matches do
			local d = if view.reg.tree ~= nil then Areas.find_projects_folder(view.reg.tree, m, B.home()) else nil
			if d ~= nil then
				have += 1
			end
			local held = #B.held(ctx, m)
			local n = Walk.below(walk, norm(m) or m)
			table.insert(chips, U.el("span", {
				key = "m" .. j,
				class = "ar-chip" .. (if d ~= nil then " is-ok" else ""),
				title = m .. " · " .. held .. " known projects · " .. n .. " omp sessions" .. (if d ~= nil then " · area " .. tostring(J.get(d, "name")) else " · not in the areas file yet"),
				text = m .. " · " .. held .. " · " .. n,
			}))
		end
		table.insert(left, U.text("ar-set-h", "Each folder · known projects · omp sessions; in colour: an area already", "legend"))
		table.insert(left, U.div("ar-bx-chips", chips, "m"))
		if trim(draft) == view.pattern and have < #c.matches and view.writable then
			table.insert(left, U.el("button", { key = "sync", class = "ar-qa-link", actions = { click = "bx-sync" } }, {
				U.text("ar-qa-link-t", (#c.matches - have) .. " of these are not areas yet: write them", "t"),
			}))
		end
		if #c.outside > 0 then
			table.insert(left, U.text("ar-set-h", "Known projects it misses (" .. #c.outside .. "): " .. some(c.outside, 12), "out"))
		end
	end
	local err = error_line(ROW.pattern)
	if err ~= nil then
		table.insert(left, err)
	end
	local others: { string } = {}
	for _, d in view.reg.areas do
		if Areas.editor_value(view.reg.tree, "pattern-kept:" .. d.name) == true then
			table.insert(left, U.div("ar-set-r", {
				U.text("ar-set-l", d.name, "name"),
				retained_info(),
			}, "retained-" .. d.name))
		elseif d.from ~= "pattern" then
			table.insert(others, d.name)
		end
	end
	if #others > 0 then
		table.insert(left, U.text("ar-set-h", "Also areas, not from the pattern (list mode edits them): " .. some(others, 8), "others"))
	end
	table.insert(left, U.text("ar-set-h ar-bx-dialect", "The dialect: . [a-z] [^/] \\w \\d * + ? ( | ); the whole path must match; ~ is the home folder", "dia"))
	table.insert(left, U.el("button", { key = "walk", class = "ar-qa-link", actions = { click = "bx-walk" } }, {
		U.text("ar-qa-link-t", "Radar's walk: " .. #walk.folders .. " folders, " .. Walk.DEPTH .. " levels" .. (if walk.cut then ", cut at " .. Walk.MAX else "") .. " · walk again", "t"),
	}))
	table.insert(body, U.el("div", { key = "row-" .. ROW.pattern, class = "ar-set ar-bx-set ar-bx-rule" }, { U.div("ar-set-b ar-bx-col", left, "r") }))
end

-- The page's rows (lib/v_sheets.luau, page 3).
function B.settings_page(ctx: C.ViewCtx): { any }
	local S = cur(ctx)
	local view = B.view(ctx)
	local body: { any } = {}
	table.insert(body, U.el("div", { key = "note", class = "ar-qa-head" }, {
		U.text("ar-qa-head-t", "A new project goes in an area’s projects folder: the one you used last unless you pick another; the areas file also serves omp and your scripts; the repos layer reads every area with a projects folder", "t"),
	}))
	if view.path == nil or not view.writable then
		local why = view.readonly or view.off or "The areas file is off"
		table.insert(body, row(ROW.ro, "ar-bx-rule ar-bx-ro", {
			U.div("ar-set-b ar-bx-col", {
				U.text("ar-set-l", "Read only", "l"),
				U.text("ar-set-h", U.sentence(why), "why"),
				U.text("ar-set-h", "Edit " .. (if view.path ~= nil then short(view.path) else "the areas file") .. " yourself, or give it \"owner\": \"tools\" to let Radar change it", "how"),
			}, "r"),
		}))
	end
	if view.writable then
		table.insert(body, row(ROW.mode, "ar-bx-rule", {
			U.div("ar-set-b", {
				U.text("ar-set-l", "The areas are", "l"),
				U.text("ar-set-h", if view.mode == "list" then "The folders you type here, in order" else "The folders a pattern matches, written as areas on ⏎", "h"),
			}, "b"),
			U.div("ar-set-r", { U.div("ar-choice-segments", {
				U.button("list", "A list", "bx-mode=list", { class = "ar-choice" .. (if view.mode == "list" then " is-primary" else ""), title = "Type the folders" }),
				U.button("pattern", "A pattern", "bx-mode=pattern", { class = "ar-choice" .. (if view.mode == "pattern" then " is-primary" else ""), title = "The folders a pattern matches" }),
			}, "seg") }, "r"),
		}))
		local err = error_line(ROW.mode)
		if err ~= nil then
			table.insert(body, err)
		end
		ask_block(ctx, view, body)
	end
	if view.mode == "list" or not view.writable then
		list_page(ctx, view, body)
	else
		pattern_page(ctx, view, body)
	end
	local foot = "The areas file: " .. (if view.path ~= nil then short(view.path) else "off") .. (if not view.exists and view.path ~= nil then " (no file yet: your first change makes it)" else "") .. (if S.saving then " · saving…" else "")
	table.insert(body, U.text("ar-set-h", foot, "foot"))
	return body
end

-- The repos layer ---------------------------------------------------------------------------

-- Every area's folders, when it has a projects folder, `~` expanded, colon-separated (tools/layers.sh).
-- With no projects folders, return nil so the host uses the older roots, as the new-project step does.
function B.layer_roots(project_root: string?, roots: string?): string?
	local view = Store.view(get_io(), Store.seed_entries(project_root, roots, B.home()), B.home())
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, d in view.reg.areas do
		if d.no_projects_folder then continue end
		for _, p in d.paths do
			local n = norm(p)
			if n ~= nil and n ~= "/" and not seen[n] then
				seen[n] = true
				table.insert(out, n)
			end
		end
	end
	return if #out > 0 then table.concat(out, ":") else nil
end

return B
