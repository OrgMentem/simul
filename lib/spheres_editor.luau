--!strict
-- Settings keeps the sphere source and regex, while Edit spheres owns
-- individual spheres. The new-project step keeps its sphere picker and
-- records the one used last in the spheres file (`editors.simul`).
-- This module keeps each roster's regex draft and new-project choice.

local C = require("./contracts")
local U = require("./ui")
local TextEdit = require("./textedit")
local NewFolder = require("./new_folder")
local J = require("./ojson")
local Spheres = require("./spheres")
local Store = require("./spheres_file")
local Rx = require("./rx")
local Walk = require("./walk")
local OmpAgent = require("./omp_agent")
local Setup = require("./project_setup")
local require = require("./once")(function(path: string): any return (require(path)) end)

local B = {}

B.MAX_MATCHES = 8
B.WALK_MS = 60000
local ROW = { spheres = 1000, mode = 1002, default = 1003, add = 1005, pattern = 1006 }

-- What one roster's screen holds now, by its `ui` table (each roster in the
-- host VM has its own; only the spheres file and walk caches are shared). Every
-- entry point takes the roster's `ui` (or a ctx that holds it) and makes its
-- state the current one, `B.S`; a callback that runs later (a write's end) keeps the state it started with.
export type State = {
	field: any, -- { buf, bad? }
	error: any, -- the last write's refusal: { why, row }
	saving: { [number | string]: number },
	sel: string?, -- the step's chosen sphere
	focus_names: { string }?, -- Focus when the step opened, even during a policy read
	setup: any, -- the other-folder step for this new project
	draft: string?, -- the pattern field's text, before ⏎
	rerender: () -> (), -- draws this roster again
}

local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
-- The open sheet's roster state, for the calls that get only the sheet
-- (a field's focus path, the name field's placeholder).
local by_sheet: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function fresh_state(): State
	return { field = nil, error = nil, saving = {}, sel = nil, setup = nil, draft = nil, rerender = function() end }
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

-- Without `tern` (the tests' plain `luau`), or after B.use: no spheres file,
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

-- The home folder Simul resolves `~` against. A sandbox may give it a fake
-- one under /tmp (SIMUL_SPHERES_HOME), so its shots show no real folder.
-- macOS spells /tmp as /private/tmp once a path is resolved.
function B.home(): string
	local api = t()
	if api == nil then
		return io and io.getenv("HOME") or ""
	end
	return Store.home(api.getenv)
end

local function get_io(): any
	if io == nil then
		io = if t() ~= nil then Store.io() else NO_IO
	end
	return io
end

-- For the tests: the spheres file's io (lib/spheres_file.luau Io).
function B.use(test_io: any)
	io = test_io
	Store.forget()
end

local function entries(ctx: C.ViewCtx): { any }
	return Store.seed_entries(ctx.settings.project_root, ctx.roots_env, B.home())
end

function B.view(ctx: C.ViewCtx): Store.View
	local s = ctx.ui and B.state(ctx.ui)
	return Store.view(get_io(), entries(ctx), B.home(), s and s.rerender)
end

-- Whether there is something at `path`.
function B.exists(path: string): boolean
	local fs = get_io().fs
	local ok, found = pcall(function() return fs.exists(path) end)
	return ok and found == true
end

-- What places the folder `path`, which need not exist yet, in its spheres.
function B.facts(path: string, reg: Spheres.SpheresFile): Spheres.ProjectFacts
	local from = get_io()
	return (Spheres.project_facts(path, nil, from.facts_fs or from.fs, reg))
end

local function short(path: string): string
	return Spheres.short(path, B.home())
end

local function norm(path: string): string?
	return Spheres.norm(path, B.home())
end

local function projects_folder_of(d: Spheres.Sphere): string?
	return d.projects_folder
end

-- Known projects ------------------------------------------------------------------------

-- The projects Simul knows (agents and Tern sessions), by folder.
function B.projects(ctx: C.ViewCtx?): { { name: string, cwd: string } }
	if ctx == nil then
		return {}
	end
	-- Spheres file checks describe all known projects, not the lens.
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
		if cwd ~= nil and cwd ~= home and not Spheres.under(home, cwd) then
			table.insert(out, { name = pr.name, cwd = cwd })
		end
	end
	return out
end

-- The known projects in `path`, by name.
function B.held(ctx: C.ViewCtx?, path: string): { string }
	local p = norm(path)
	local names: { string } = {}
	if p == nil then
		return names
	end
	for _, pr in B.projects(ctx) do
		if Spheres.under(pr.cwd, p) then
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
local function sessions_dir(): string?
	local api = t()
	local ok, v = pcall(function()
		return api.kv.get("sessions_dir")
	end)
	if ok and type(v) == "string" and v ~= "" then
		return v
	end
	local io = get_io()
	return OmpAgent.sessions(io.getenv, io.fs and io.fs.exists, B.home())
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

-- Simul's walk of the home folder, kept a minute (↻ walks again).
function B.walk(force: boolean?): Walk.Result
	local now = get_io().now()
	local home = B.home()
	if not force and walk_cache ~= nil and walk_cache.home == home and now - walk_cache.at < B.WALK_MS then
		return walk_cache.result
	end
	local result = Walk.run(walk_fs(), home)
	local sessions = sessions_dir()
	if sessions ~= nil then
		local api = t()
		Walk.sessions(walk_fs(), result, sessions, if api and api.runtime then api.runtime.os else nil)
	end
	walk_cache = { at = now, home = home, result = result }
	return result
end

-- The pattern ---------------------------------------------------------------------------

export type Check = { ok: boolean, error: string?, warns: { string }, matches: { string }, skipped: { string }, outside: { string } }

-- What a pattern matches in one walk, kept per walk (weak: a new walk drops
-- them) and pattern: the check runs on every draw, over up to 2000 folders.
-- At most SCAN_KEEP patterns per walk (each key typed is one).
local SCAN_KEEP = 32
type Scan = { error: string?, matches: { string }, skipped: { string } }
local scans: { [Walk.Result]: { n: number, by: { [string]: Scan } } } = setmetatable({}, { __mode = "k" }) :: any

local function scan(p: string, walk: Walk.Result): Scan
	local kept = scans[walk]
	if kept == nil then
		kept = { n = 0, by = {} }
		scans[walk] = kept
	end
	-- A path is shown from the home folder: the same walk read with another
	-- home (tests) is another scan.
	local key = B.home() .. "\0" .. p
	local hit = kept.by[key]
	if hit ~= nil then
		return hit
	end
	local out: Scan = { matches = {}, skipped = {} }
	local match, why = Rx.compile(p)
	if match == nil then
		out.error = "does not compile: " .. (why or "?")
	elseif match("/") then
		out.error = "matches / itself"
	else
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
	end
	if kept.n >= SCAN_KEEP then
		kept.n, kept.by = 0, {}
	end
	kept.n += 1
	kept.by[key] = out
	return out
end

-- What `pattern` matches in the walk and whether it may be used: it
-- compiles, it is not empty, it matches 1 to 8 folders; a git repository it
-- matches is skipped (a project is never a projects folder), and so is the home folder.
function B.check(ctx: C.ViewCtx?, pattern: string, walk: Walk.Result): Check
	local out: Check = { ok = false, warns = {}, matches = {}, skipped = {}, outside = {} }
	local p = trim(pattern)
	if p == "" then
		out.error = "enter a regex"
		return out
	end
	local found = scan(p, walk)
	if found.error ~= nil then
		out.error = found.error
		return out
	end
	out.matches, out.skipped = table.clone(found.matches), table.clone(found.skipped)
	if #out.matches == 0 then
		out.error = "matches no folder" .. (if #out.skipped > 0 then " (only projects or ~ itself, which are never projects folders)" else "")
		return out
	end
	if #out.matches > B.MAX_MATCHES then
		out.error = "too broad: matches " .. #out.matches .. " folders (at most " .. B.MAX_MATCHES .. ")"
		return out
	end
	if #out.skipped > 0 then
		table.insert(out.warns, "Skipped " .. #out.skipped .. " folder" .. (if #out.skipped == 1 then "" else "s") .. ": projects and ~ cannot be projects folders")
	end
	if walk.cut then
		table.insert(out.warns, "Scan stopped at " .. Walk.MAX .. " folders; some matches may be missing")
	end
	for _, pr in B.projects(ctx) do
		local inside = false
		for _, m in out.matches do
			local mp = norm(m)
			if mp ~= nil and pr.cwd ~= mp and Spheres.under(pr.cwd, mp) then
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

-- Writes one change to the spheres file; `row` is where a refusal shows.
function B.write(ctx: C.ViewCtx, row: number?, change: (tree: any) -> string?, after: ((ok: boolean) -> ())?, control: string?)
	local S = cur(ctx)
	local target = control or row or "background"
	S.saving[target] = (S.saving[target] or 0) + 1
	S.error = nil
	Store.change(get_io(), entries(ctx), B.home(), change, function(ok: boolean, why: string?)
		local remaining = S.saving[target] - 1
		S.saving[target] = if remaining > 0 then remaining else nil
		if not ok then
			S.error = { why = why or "not saved", row = row }
		end
		if after ~= nil then
			pcall(after, ok)
		end
		S.rerender()
	end)
end

-- The spheres --------------------------------------------------------------------------

-- The spheres a new project can go in: each with a projects folder that is not ~.
function B.spheres(view: Store.View): { Spheres.Sphere }
	local out: { Spheres.Sphere } = {}
	local home = B.home()
	for _, d in view.reg.spheres do
		local n = Spheres.projects_folder(d, home)
		if n ~= nil and n ~= home and n ~= "/" then
			table.insert(out, d)
		end
	end
	return out
end

local function find(list: { Spheres.Sphere }, name: string?): Spheres.Sphere?
	for _, d in list do
		if d.name == name then
			return d
		end
	end
	return nil
end

-- The step's default: the sphere used last, else the first.
local function default(view: Store.View, spheres: { Spheres.Sphere }): Spheres.Sphere?
	return find(spheres, view.last) or spheres[1]
end

-- The new-project step -------------------------------------------------------------------

local function chosen(view: Store.View, spheres: { Spheres.Sphere }): Spheres.Sphere?
	local S = B.S
	if S.sel == nil and S.focus_names and not view.link_issue then
		local focused: Spheres.Sphere? = nil
		for _, sphere in spheres do
			if table.find(S.focus_names, sphere.name) then
				if focused then focused = nil; break end
				focused = sphere
			end
		end
		local choice = focused or default(view, spheres)
		S.sel = if choice then choice.name else nil
		S.focus_names = nil
	end
	return find(spheres, S.sel) or default(view, spheres)
end

function B.begin(ui: any, ctx: C.ViewCtx?)
	local S = B.state(ui)
	S.sel, S.focus_names = nil, nil
	S.setup = nil
	-- Capture once on entry. Later polls must not change a draft's projects folder.
	if ctx ~= nil then
		local names = if ctx.focus_view ~= nil then ctx.focus_view.spheres else nil
		local view = B.view(ctx)
		S.focus_names = if names then table.clone(names) else {}
		chosen(view, B.spheres(view))
	end
end

function B.adding(ui: any): boolean
	return B.state(ui).setup ~= nil
end

function B.setup(ui: any): any
	if ui.sheet == nil or ui.sheet.kind ~= "new" or ui.sheet.naming ~= true then return nil end
	return B.state(ui).setup
end

function B.open_setup(ctx: C.ViewCtx, sheet: any, opts: any)
	local S = cur(ctx)
	if S.setup then S.setup.close(); return end
	local typed, cursor = sheet.filter.text, sheet.filter.cursor
	local name = NewFolder.slug(trim(typed))
	if name == "" then
		S.error = { row = ROW.add, why = "Name the project first" }
		return
	end
	local setup: any
	local function set_name(text: string)
		TextEdit.set(sheet.filter, text)
	end
	setup = Setup.open({
		ui = ctx.ui, project = name, home = B.home(), discovery = ctx.settings.discovery,
		view = function() return B.view(ctx) end,
		guard = function(view: Store.View)
			return if Setup.can_plan(view) then nil elseif view.link_issue then Store.link_text(view.link_issue) else view.readonly
		end,
		name_for = function(path: string, reg: any)
			return require("./sphere_edits").proposal(string.match(path, "([^/]+)$") or "", reg) or ""
		end,
		folders = (function()
			local by_folder, reg, home = {}, B.view(ctx).reg, B.home()
			for _, project in B.projects(ctx) do
				local parent = string.match(project.cwd, "^(.+)/[^/]+$")
				if parent and parent ~= home then by_folder[parent] = (by_folder[parent] or 0) + 1 end
			end
			local paths = {}
			for folder in by_folder do
				if not Spheres.find_projects_folder(reg.tree, folder, home) then table.insert(paths, folder) end
			end
			table.sort(paths, function(a, b) return by_folder[a] > by_folder[b] or by_folder[a] == by_folder[b] and a < b end)
			return table.move(paths, 1, math.min(4, #paths), 1, {})
		end)(),
		active = function() return ctx.ui.sheet == sheet and S.setup == setup end,
		render = S.rerender, focus = opts.focus, set_name = set_name,
		record = opts.record, outstanding = opts.outstanding,
		finish = function(path: string, sphere: string?, receipt: string?)
			S.setup = nil
			S.sel, S.error = sphere, nil
			sheet.bx_base = sphere
			sheet.bx_folder = path
			Store.forget()
			set_name(name)
			opts.finish(path, receipt)
		end,
		close = function()
			S.setup = nil
			set_name(typed)
			sheet.filter.cursor = cursor
		end,
	})
	S.setup, S.error = setup, nil
	set_name("")
	setup.pending = true
	require("./spheres_presence").check(t(), function(status: string)
		if not setup.active() then return end
		setup.pending = nil
		setup.can_create = status == "ready"
		-- Kit has the button for the two states of Spheres itself (lib/kit_view.luau).
		setup.unavailable = if status == "ready" then nil
			elseif status == "Install Spheres" then "To make a sphere here, install Spheres in Arena › Kit"
			elseif status == "Update Spheres" then "To make a sphere here, update Spheres in Arena › Kit"
			else status
		S.rerender()
	end)
end

export type Resolved = { cwd: string?, name: string?, sphere: Spheres.Sphere?, why: string, adding: string? }

function B.resolve(ctx: C.ViewCtx, extra: any): Resolved
	local S = cur(ctx)
	local view = B.view(ctx)
	local text = trim(extra.filter.text)
	if view.link_issue then return { why = Store.link_text(view.link_issue) } end
	if S.setup then return { why = "Choose a projects folder" } end
	if NewFolder.is_path(text) then
		local cwd, name = NewFolder.resolve(text, "~")
		return { cwd = cwd, name = name, why = "A path from / or ~ is used as typed" }
	end
	local spheres = B.spheres(view)
	local d = chosen(view, spheres)
	if d == nil then
		return { why = "No spheres" }
	end
	local why = if d.name == view.last then "The sphere you used last"
		elseif d == spheres[1] then "The first sphere"
		else "The sphere you picked"
	local name = NewFolder.slug(text)
	local root = short(norm(projects_folder_of(d) :: string) :: string)
	if name == "" then
		return { sphere = d, why = why }
	end
	return { cwd = root .. "/" .. name, name = name, sphere = d, why = why }
end

-- A pending or failed resolver read is not an empty policy.
function B.on(ctx: C.ViewCtx): boolean
	local view = B.view(ctx)
	return cur(ctx).setup ~= nil or view.link_issue ~= nil or #B.spheres(view) > 0
end

-- Return the projects folder for the message step, keep the setup step open,
-- or nudge the name field when it cannot lead to a projects folder.
function B.finish(ctx: C.ViewCtx, sheet: any): (string, string?)
	local S = cur(ctx)
	local extra = sheet :: any
	local view = B.view(ctx)
	if view.link_issue and not (S.setup and S.setup.recovery) then return "nudge", nil end
	if S.setup then
		Setup.submit(S.setup, trim(extra.filter.text))
		return "stay", nil
	end
	if extra.bx_folder ~= nil then return "message", extra.bx_folder end
	local d = chosen(view, B.spheres(view))
	if d == nil then
		return "nudge", nil
	end
	extra.bx_base = d.name
	return "message", short(norm(projects_folder_of(d) :: string) :: string)
end

-- A new project started in a sphere: it becomes the one used last.
function B.started(ctx: C.ViewCtx, extra: any)
	local name = extra.bx_base
	if type(name) ~= "string" or NewFolder.is_path(trim(extra.form and extra.form.fresh and extra.form.fresh.name or "")) then
		return
	end
	local view = B.view(ctx)
	if not (view.link_pending or view.link_retryable) and (not view.writable or view.last == name) then
		return
	end
	B.write(ctx, nil, function(tree: any): string?
		if Spheres.find(tree, name) == nil then
			return nil
		end
		Spheres.set_editor(tree, "last", name)
		return nil
	end)
end

function B.next_sphere(ctx: C.ViewCtx, step: number): boolean
	local S = cur(ctx)
	local view = B.view(ctx)
	local spheres = B.spheres(view)
	if #spheres == 0 or S.setup ~= nil then
		return false
	end
	local cur = chosen(view, spheres)
	local at = 1
	for i, d in spheres do
		if d == cur then
			at = i
		end
	end
	S.sel = spheres[(at - 1 + step) % #spheres + 1].name
	return true
end

function B.placeholder(sheet: any): string?
	local s = by_sheet[sheet]
	return if s and s.setup then (if s.setup.phase == "folder" then "Folder, like ~/clients" else "Sphere name") else nil
end

function B.next_title(sheet: any): string
	local state = by_sheet[sheet]
	local setup = state and state.setup
	if not setup then return "Next: the message (⏎)" end
	if setup.phase == "folder" then return "Choose the projects folder (⏎)" end
	if setup.recovery then return "Recover sphere creation (⏎)" end
	if setup.can_create == false then return "Choose Only for this project" end
	return if setup.plan then "Create sphere (⏎)" else "Review sphere (⏎)"
end

local function chip(key: string, label: string, act: string, class: string, title: string): any
	return U.keep_tap(U.el("button", { key = key, class = "ar-naf-pill " .. class, title = title }, { U.text("ar-naf-pill-t", label, "t") }), act)
end

-- The step's block over the name field (lib/v_new.luau `making`), or nil
-- when there are no spheres (the step is as it was).
function B.making(ctx: C.ViewCtx, extra: any): any?
	local S = cur(ctx)
	local view = B.view(ctx)
	local spheres = B.spheres(view)
	if view.link_issue and not (S.setup and S.setup.recovery) then
		return U.div("ar-naf-making ar-bx-making", {
			U.text("ar-naf-making-h", "New project", "h"),
			U.text("ar-set-h", Store.link_text(view.link_issue), "why"),
		}, "making")
	end
	if S.setup then return Setup.body(S.setup, true) end
	if #spheres == 0 and not Setup.can_plan(view) then
		return nil
	end
	local r = B.resolve(ctx, extra)
	local nudged = extra.nudge ~= nil and U.fresh(ctx.now, extra.nudge_at)
	local path: string
	local empty = false
	if r.cwd ~= nil then
		path = short(norm(r.cwd :: string) or (r.cwd :: string))
	else
		path = (if r.sphere ~= nil then short(norm(projects_folder_of(r.sphere) :: string) :: string) else "~") .. "/name"
		empty = true
	end
	local sel = chosen(view, spheres)
	local kids: { any } = {}
	for i, d in spheres do
		local projects_folder = short(norm(projects_folder_of(d) :: string) :: string)
		local on = sel ~= nil and d.name == sel.name
		table.insert(kids, chip("b" .. i, d.name, "bx-pick=" .. d.name, if on then "is-on" else "", projects_folder .. " · " .. U.plural(#B.held(ctx, projects_folder), "project", "projects") .. " · ⇥ next"))
	end
	if view.mode == "list" and Setup.can_plan(view) then
		table.insert(kids, chip("add", "Other folder…", "bx-add", "is-add", "Choose another projects folder"))
	end
	local lines: { any } = {
		U.text("ar-naf-making-h", "New project", "h"),
		U.text("ar-naf-making-path" .. (if empty then " is-empty" else "") .. (if nudged then " is-nudge" else ""), path, if nudged then "path" .. tostring(extra.nudge) else "path"),
		U.text("ar-set-h", U.sentence(r.why), "why"),
		U.div("ar-bx-chips", kids, "chips"),
	}
	if S.error ~= nil and S.error.row == ROW.add then
		table.insert(lines, U.text("ar-set-h ar-bx-bad", U.sentence(S.error.why), "err"))
	end
	return U.div("ar-naf-making ar-bx-making", lines, "making")
end

-- Fields (Settings › Projects, Spheres) ---------------------------------------------------------

-- The node path of a field (the sheet focuses it).
function B.field_path(): string
	return C.path_sheet_row(ROW.pattern, "settings") .. ".r.w.bxf-pattern.editor"
end

-- The path of the field with the typing, or nil.
function B.active_path(sheet: any): string?
	local s = by_sheet[sheet]
	local f = if s ~= nil then s.field else nil
	if f == nil or sheet == nil or sheet.kind ~= "settings" then
		return nil
	end
	return B.field_path()
end

function B.field_begin(ctx: C.ViewCtx)
	local S = cur(ctx)
	if S.field ~= nil then return end
	local text = S.draft or B.view(ctx).pattern
	-- `opened`: the text it opened on, and `kept` the draft then (B.leave).
	S.field = { buf = { text = text, cursor = utf8.len(text) or #text }, opened = text, kept = S.draft }
end

-- A key or an edit changed the field: the pattern's check follows each key.
local function field_changed()
	local S = B.S
	local f = S.field
	if f ~= nil then
		S.draft = f.buf.text
	end
end

-- Writes the pattern and the mode; with `matches`, also the spheres the
-- pattern makes (Sync spheres: the one step that changes the spheres list).
local function write_pattern(ctx: C.ViewCtx, pattern: string, matches: { string }?)
	local S = B.S
	B.write(ctx, ROW.pattern, function(tree: any): string?
		if matches ~= nil then
			Spheres.sync_pattern(tree, matches, B.home())
		end
		Spheres.set_editor(tree, "pattern", pattern)
		Spheres.set_editor(tree, "mode", "pattern")
		return nil
	end, function(ok: boolean)
		if ok and S.draft ~= nil and trim(S.draft) == pattern then
			S.draft = nil
		end
	end)
end

-- ⏎ in the pattern field saves the pattern, as any setting saves, and syncs
-- no sphere: Sync spheres does that (decision 35: the pattern names only
-- itself; the spheres it makes are a change of their own). A pattern that
-- cannot be used stays in the field, red, with its error. True when the
-- field closes.
function B.field_commit(ctx: C.ViewCtx): boolean
	local S = cur(ctx)
	local f = S.field
	if f == nil then
		return false
	end
	S.draft = f.buf.text
	local pattern = trim(f.buf.text)
	if pattern == B.view(ctx).pattern then
		S.draft, S.field = nil, nil
		return true
	end
	local c = B.check(ctx, f.buf.text, B.walk())
	if not c.ok then
		f.bad = c.error
		return false
	end
	write_pattern(ctx, pattern, nil)
	S.field = nil
	return true
end

-- The pattern field's typing ends without ⏎ (the sheet closes or changes
-- tab, a tap lands elsewhere): the pattern saves as ⏎ saves it. One that
-- cannot be used stays as the row's draft, which the row shows under its
-- error. Text the field opened on, untouched, saves nothing: another
-- window's newer pattern stays. Returns why it was not saved, else nil.
function B.leave(ctx: C.ViewCtx): string?
	local S = cur(ctx)
	local f = S.field
	if f ~= nil and f.opened ~= nil and trim(f.buf.text) == trim(f.opened) then
		S.field, S.draft = nil, f.kept
		return nil
	end
	if f == nil or B.field_commit(ctx) then
		return nil
	end
	S.field = nil
	return f.bad
end

-- A key while one of the page's fields has the typing (the roster asks
-- first). True when used.
function B.key(ctx: C.ViewCtx, key: any, focus: (path: string) -> ()): boolean
	local S = cur(ctx)
	local f = S.field
	-- Esc is the sheet's: it closes it, and the pattern saves (B.leave).
	if f == nil or key.name == "escape" or key.name == "esc" then
		return false
	end
	local result = (TextEdit.key :: any)(f.buf, key, false)
	f.bad = nil
	if result == "submit" then
		if B.field_commit(ctx) then
			focus("main.app")
		end
	elseif result == "changed" or result == "cut" then
		field_changed()
	end
	return true
end

-- The roster's key hook: a key for a spheres field of Settings › Projects, or ⇥ (⇧⇥)
-- over the spheres while a new project is named. True when used.
function B.roster_key(ctx: C.ViewCtx, sheet: any, key: any, focus: (path: string) -> ()): boolean
	local S = cur(ctx)
	if sheet.kind == "settings" then
		return S.field ~= nil and B.key(ctx, key, focus)
	end
	local plain = not key.alt and not key.ctrl and not key.meta
	if sheet.kind == "new" and sheet.step == 1 and sheet.naming == true and key.name == "tab" and plain then
		return B.next_sphere(ctx, if key.shift then -1 else 1)
	end
	return false
end

-- The roster that draws next after a write.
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
	if f == nil or ev.id ~= B.field_path() then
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
	if not string.match(id, "%.bxf%-pattern%.editor$") then
		if string.match(id, "%.keep%-") == nil then
			B.leave(ctx)
		end
		return nil
	end
	local view = B.view(ctx)
	if not view.writable or view.mode ~= "pattern" or S.saving[ROW.pattern] ~= nil then
		return nil
	end
	B.field_begin(ctx)
	return id
end


function B.act(ctx: C.ViewCtx, sheet: any, act: string, value: string?, open_new: (cwd: string, brief: string) -> ()): boolean
	local S = cur(ctx)
	B.leave(ctx)
	local view = B.view(ctx)
	if act == "bx-pick" then
		S.sel, S.focus_names = value, nil
		if sheet then sheet.bx_folder = nil end
	elseif act == "bx-start" then
		local file = view.path
		if file == nil then return true end
		local sessions = sessions_dir()
		local history = if sessions ~= nil then " and my omp sessions in `" .. sessions .. "`" else ""
		open_new(B.home(), "Help me organize my projects. Look at my folders under ~" .. history .. ". "
			.. "Suggest spheres. If you suggest folder moves, list them first. Move nothing until I agree.\n\n"
			.. "The spheres file is " .. file .. ". Use version 2, for example:\n"
			.. '{"version":2,"owner":"tools","spheres":[{"name":"work","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/shared"}]}]}\n\n'
			.. "New projects go in projects_folder. An extra folder goes in auto_adds. "
			.. "Keep all keys you do not change, including placements, lists, and editors. "
			.. "Do not write a file that does not have owner tools. When I approve the changes, make them with `simul edit` so it locks the file.")
	elseif not view.writable and act ~= "bx-walk" then
		return true
	elseif act == "bx-mode" then
		local mode = if value == "pattern" then "pattern" else "list"
		if mode ~= view.mode and S.saving[ROW.mode] == nil then
			B.write(ctx, ROW.mode, function(tree: any): string?
				Spheres.set_editor(tree, "mode", mode)
				return nil
			end)
		end
	elseif act == "bx-walk" then
		B.walk(true)
	elseif act == "bx-sync" then
		if S.saving[ROW.pattern] ~= nil then return true end
		local c = B.check(ctx, view.pattern, B.walk(true))
		if c.ok then
			write_pattern(ctx, view.pattern, c.matches)
		end
	else
		return false
	end
	return true
end

-- Settings › Projects, Spheres ------------------------------------------------------------------

local function row(k: number, class: string, kids: { any }): any
	return U.el("div", { key = "row-" .. k, class = "ar-set ar-bx-set " .. class }, kids)
end

local function edit_pattern(draft: string, off: boolean): any
	local S = B.S
	local f = S.field
	local active = f ~= nil
	local buf = if active then f.buf else { text = draft, cursor = 0 }
	local placeholder = "~/(code|work/[^/]+)"
	local kids: { any } = {
		U.text("ar-set-preview" .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then placeholder else buf.text, "preview"),
	}
	if not off then
		table.insert(kids, U.node("editor", { key = "editor", class = "ar-set-input", text = buf.text, cursor = TextEdit.cursor16(buf), placeholder = placeholder, maxLines = 1 }))
	end
	return U.div("ar-field ar-pref-field ar-bx-f is-mono" .. (if active then " is-active" else "") .. (if active and f.bad then " is-bad" else "") .. (if off then " is-off" else ""), kids, "bxf-pattern")
end

local function error_line(at: number): any?
	local S = B.S
	local e = S.error
	if e ~= nil and e.row == at then
		return U.text("ar-set-h ar-bx-bad", "Not saved: " .. e.why, "err")
	end
	return nil
end

-- A title alone never reaches a phone: ⓘ opens its text (lib/info.luau).
local function retained_info(ctx: C.ViewCtx, name: string, align: string?): any
	return require("./info").mark(ctx.ui, "retained:" .. name, "Why this sphere stays",
		{ "The pattern no longer matches this sphere. Simul keeps it because it has other settings or folders." }, { align = align })
end

local function pattern_page(ctx: C.ViewCtx, view: Store.View, body: { any })
	local S = B.S
	local walk = B.walk()
	local f = S.field
	local draft = if f ~= nil then f.buf.text else (S.draft or view.pattern)
	local c = B.check(ctx, draft, walk)
	local left: { any } = {
		U.text("ar-set-l", "Regex", "l"),
		U.div("ar-set-r", { edit_pattern(draft, not view.writable) }, "w"),
	}
	if S.saving[ROW.pattern] ~= nil then table.insert(left, U.wait_spinner("Saving spheres")) end
	if f ~= nil and f.bad then
		table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(f.bad), "bad"))
	elseif c.error ~= nil then
		table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(c.error), "err"))
	else
		table.insert(left, U.text("ar-set-h", "Matches " .. #c.matches .. (if #c.matches == 1 then " folder" else " folders"), "ok"))
		for i, w in c.warns do
			table.insert(left, U.text("ar-set-h", w, "w" .. i))
		end
	end
	if c.ok then
		local have = 0
		local chips: { any } = {}
		for j, m in c.matches do
			local d = if view.reg.tree ~= nil then Spheres.find_projects_folder(view.reg.tree, m, B.home()) else nil
			if d ~= nil then
				have += 1
			end
			local held = #B.held(ctx, m)
			local n = Walk.below(walk, norm(m) or m)
			table.insert(chips, U.el("span", {
				key = "m" .. j,
				class = "ar-chip" .. (if d ~= nil then " is-ok" else ""),
				title = m .. " · " .. U.plural(held, "project", "projects") .. " · " .. U.plural(n, "omp session", "omp sessions") .. (if d ~= nil then " · Sphere " .. tostring(J.get(d, "name")) else " · Not a sphere yet"),
				text = m .. " · " .. held .. " · " .. n,
			}))
		end
		table.insert(left, U.text("ar-set-h", "Folder · projects · omp sessions · colour marks existing spheres", "legend"))
		table.insert(left, U.div("ar-bx-chips", chips, "m"))
		-- The saved pattern's spheres differ from the list: new matches, or
		-- spheres it made that it no longer matches. Sync spheres is the one
		-- step that changes the list.
		local gone = 0
		local matched: { [string]: boolean } = {}
		for _, m in c.matches do
			local n = norm(m)
			if n ~= nil then matched[n] = true end
		end
		for _, d in view.reg.spheres do
			local folder = Spheres.projects_folder(d, B.home())
			if d.from == "pattern" and (folder == nil or not matched[folder]) then gone += 1 end
		end
		if trim(draft) == view.pattern and (have < #c.matches or gone > 0) and view.writable then
			local parts: { string } = {}
			if have < #c.matches then table.insert(parts, (#c.matches - have) .. " new") end
			if gone > 0 then table.insert(parts, gone .. " unmatched") end
			table.insert(left, U.el("button", { key = "sync", class = "ar-qa-link", actions = if S.saving[ROW.pattern] == nil then { click = "bx-sync" } else nil }, {
				U.text("ar-qa-link-t", table.concat(parts, ", ") .. " · Sync spheres", "t"),
			}))
		end
		if #c.outside > 0 then
			table.insert(left, U.text("ar-set-h", "Unmatched projects: " .. some(c.outside, 12), "out"))
		end
	end
	local err = error_line(ROW.pattern)
	if err ~= nil then
		table.insert(left, err)
	end
	local others: { string } = {}
	for _, d in view.reg.spheres do
		if Spheres.editor_value(view.reg.tree, "pattern-kept:" .. d.name) == true then
			table.insert(left, U.div("ar-set-r ar-bx-tip-line", {
				U.text("ar-set-l", d.name, "name"),
				retained_info(ctx, d.name, "start"),
			}, "retained-" .. d.name))
		elseif d.from ~= "pattern" then
			table.insert(others, d.name)
		end
	end
	if #others > 0 then
		table.insert(left, U.text("ar-set-h", "Other spheres: " .. some(others, 8), "others"))
	end
	table.insert(left, U.text("ar-set-h ar-bx-dialect", "Match the full path (~ is home) · . [a-z] [^/] \\w \\d * + ? ( | )", "dia"))
	table.insert(left, U.el("button", { key = "walk", class = "ar-qa-link", actions = { click = "bx-walk" } }, {
		U.text("ar-qa-link-t", "Scan again · " .. #walk.folders .. " folders, " .. Walk.DEPTH .. " levels" .. (if walk.cut then " (limit " .. Walk.MAX .. ")" else ""), "t"),
	}))
	table.insert(body, U.el("div", { key = "row-" .. ROW.pattern, class = "ar-set ar-bx-set ar-bx-rule" }, { U.div("ar-set-b ar-bx-col", left, "r") }))
end

-- The page's sphere controls (lib/v_sheets.luau).
function B.settings_page(ctx: C.ViewCtx, discovery: any?): { any }
	local S = cur(ctx)
	local view = B.view(ctx)
	local body: { any } = {}
	local why = if view.writable then nil else view.readonly or view.off or "The spheres file is off"
	local info = { "A sphere holds the projects for one part of your work and sets what agents get there." }
	if view.path ~= nil then
		table.insert(info, "Simul reads spheres from " .. short(view.path) .. "."
			.. (if not view.exists and view.writable then " Your first change creates the file." else ""))
	end
	local head = U.div("ar-set-b ar-bx-lab", {
		U.text("ar-set-l", "Spheres", "l"),
		require("./info").mark(ctx.ui, "spheres-file", "About spheres", info, { align = "start" }),
	}, "b")
	table.insert(body, row(ROW.spheres, "ar-bx-rule", {
		if why == nil then head else U.div("ar-set-b", { head, U.text("ar-set-h", "Read only: " .. why, "why") }, "read-only"),
		U.div("ar-set-r", {
			U.button("edit", "Edit spheres", "sph:open", { title = why or "Edit spheres in Projects" }),
			U.ibutton("agent", "sparkle", "Ask an agent to suggest spheres", if view.path then "bx-start" else nil, "ar-btn"),
		}, "r"),
	}))
	if discovery ~= nil then table.insert(body, discovery) end
	if view.writable then
		local saving_mode = S.saving[ROW.mode] ~= nil
		table.insert(body, row(ROW.mode, "ar-bx-rule", {
			U.div("ar-set-b", { U.text("ar-set-l", "Sphere source", "l") }, "b"),
			U.div("ar-set-r", { U.div("ar-choice-segments", {
				U.button("list", "List", if not saving_mode then "bx-mode=list" else nil, { class = "ar-choice" .. (if view.mode == "list" then " is-on" else ""), title = "Set spheres in Edit spheres" }),
				U.button("pattern", "Regex", if not saving_mode then "bx-mode=pattern" else nil, { class = "ar-choice" .. (if view.mode == "pattern" then " is-on" else ""), title = "Match folder paths with a regex" }),
			}, "seg"), if saving_mode then U.wait_spinner("Saving sphere source") else nil }, "r"),
		}))
		local err = error_line(ROW.mode)
		if err ~= nil then
			table.insert(body, err)
		end
	end
	if view.mode == "pattern" then
		pattern_page(ctx, view, body)
	end
	local d = default(view, B.spheres(view))
	table.insert(body, row(ROW.default, "ar-bx-rule", {
		U.div("ar-set-b", { U.text("ar-set-l", "New project's default sphere", "l") }, "b"),
		U.div("ar-set-r", { U.el("span", {
			key = "default", class = "ar-chip", text = if d ~= nil then d.name else "None",
			title = if d ~= nil then d.projects_folder else nil,
		}) }, "r"),
	}))
	return body
end

-- Repository discovery ---------------------------------------------------------------------------

-- Every explicit project folder and folder auto-add, even without a projects
-- folder on the sphere, for the Git walk; and, apart, the projects folders
-- of spheres whose `discover` is "folders" (each direct folder is a card).
-- A sphere set to "none" gives no root. The feed never walks home.
function B.layer_roots(view: Store.View, home: string): ({ string }, { string })
	local out: { string } = {}
	local folders: { string } = {}
	local seen: { [string]: boolean } = {}
	local function add(folder: string?)
		if folder ~= nil and folder ~= "/" and folder ~= home and not seen[folder] then
			seen[folder] = true
			table.insert(out, folder)
		end
	end
	for _, sphere in view.reg.spheres do
		if sphere.discover == "none" then continue end
		local projects = Spheres.projects_folder(sphere, home)
		if sphere.discover == "folders" then
			if projects ~= nil and projects ~= "/" and projects ~= home and table.find(folders, projects) == nil then
				table.insert(folders, projects)
			end
		else
			add(projects)
		end
		for _, match in sphere.auto_adds do
			if match.kind == "folder" then add(match.value) end
		end
	end
	table.sort(out)
	table.sort(folders)
	return out, folders
end

return B
