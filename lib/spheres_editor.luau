--!strict
-- Spheres: the folders new projects go in, kept as the spheres of Simul's
-- spheres file (lib/spheres.luau, lib/spheres_file.luau). The user,
-- 2026-11-12: "the new agent feature really begs some form of base or
-- grouping of projects, I think, for most users. The current flat structure
-- is potentially going to overwhelm or frustrate users that are used to
-- having groupings in Claude and ChatGPT." Two places only (spheres prototype,
-- rounds 3 to 5):
--   the new-project step, basic: the spheres as pills, the one used last
--     chosen, the folder line following the pill, ⇥ the next one; in list
--     mode a small "+ folder" adds a sphere
--   Settings › Projects, its Spheres group: a mode switch,
--     list     one line per sphere: its name and its projects folder (its first
--              path), the projects it holds, ↑ ↓ to order, a trash with undo,
--              an add line
--     pattern  one pattern (lib/rx.luau) over Simul's own walk of the home
--              folder (lib/walk.luau), checked and previewed; ⏎ writes the
--              folders it matches as spheres marked `"from": "pattern"`
-- The regex, retained-sphere reasons, the mode and the
-- sphere used last are Simul's own keys in the spheres file (`editors.simul`).
-- A spheres file that is not Simul's to write (`"owner": "hand"`, another version, not JSON)
-- shows read only, with why. With no spheres at all (no spheres file and no
-- older folder to seed), the step stays as it was (one folder).
--
-- State: the spheres file is the file; this module keeps only what is on the
-- screen now (the field with the typing, an undo, the last write's error,
-- the open repository lists), in the host VM that draws the rosters.

local C = require("./contracts")
local U = require("./ui")
local TextEdit = require("./textedit")
local NewFolder = require("./new_folder")
local J = require("./ojson")
local Spheres = require("./spheres")
local Store = require("./spheres_file")
local Rx = require("./rx")
local Walk = require("./walk")
local RP = require("./repo_projects")

local B = {}

B.MAX_MATCHES = 8
B.WALK_MS = 60000
-- The settings rows' keys (the page has no row cursor: its controls take taps and fields).
B.FIRST = 1000
local ROW = { agent = 1000, ro = 1001, mode = 1002, add = 1005, pattern = 1006, list = 1010 }
-- The sphere rows are `row-<LIST_ROW + n>`, in the `bx` drag list (Sheets.dragged).
B.LIST_ROW = ROW.list

-- What one roster's screen holds now, by its `ui` table (each roster in the
-- host VM has its own; only the spheres file and walk caches are shared). Every
-- entry point takes the roster's `ui` (or a ctx that holds it) and makes its
-- state the current one, `B.S`; a callback that runs later (a write's end) keeps the state it started with.
export type State = {
	field: any, -- { id, buf, bad? }
	removed: any, -- { node, at, name }
	error: any, -- the last write's refusal: { why, row }
	saving: { [number | string]: number },
	sel: string?, -- the step's chosen sphere
	adding: boolean, -- the step's "+ folder"
	draft: string?, -- the pattern field's text, before ⏎
	open: { [string]: boolean },
	switches: { [string]: any },
	rerender: () -> (), -- draws this roster again
}

local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
-- The open sheet's roster state, for the calls that get only the sheet
-- (a field's focus path, the name field's placeholder).
local by_sheet: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function fresh_state(): State
	return { field = nil, removed = nil, error = nil, saving = {}, sel = nil, adding = false, draft = nil, open = {}, switches = {}, rerender = function() end }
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
function B.home(): string
	local api = t()
	if api == nil then
		return io and io.getenv("HOME") or ""
	end
	local fake = api.getenv("SIMUL_SPHERES_HOME")
	if fake ~= nil and api.getenv("SIMUL_FIXTURE") ~= nil and string.match(fake, "^/tmp/.") ~= nil then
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

-- For the tests: the spheres file's io (lib/spheres_file.luau Io).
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
	return Spheres.short(path, B.home())
end

local function norm(path: string): string?
	return Spheres.norm(path, B.home())
end

local function projects_folder_of(d: Spheres.Sphere): string?
	return d.projects_folder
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
		return nil, "not the home folder itself: every folder in it would join this sphere"
	end
	return short(n :: string), nil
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

-- Simul's walk of the home folder, kept a minute (↻ walks again).
function B.walk(force: boolean?): Walk.Result
	local now = get_io().now()
	local home = B.home()
	if not force and walk_cache ~= nil and walk_cache.home == home and now - walk_cache.at < B.WALK_MS then
		return walk_cache.result
	end
	local result = Walk.run(walk_fs(), home)
	Walk.sessions(walk_fs(), result, sessions_dir())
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

function B.begin(ui: any, ctx: C.ViewCtx?)
	local S = B.state(ui)
	S.sel = nil
	S.adding = false
	-- Capture once on entry. Later polls must not change a draft's projects folder.
	if ctx ~= nil then
		local names = if ctx.focus_view ~= nil then ctx.focus_view.spheres else nil
		local view = B.view(ctx)
		local spheres = B.spheres(view)
		local focused: Spheres.Sphere? = nil
		if names ~= nil then
			for _, sphere in spheres do
				if table.find(names, sphere.name) ~= nil then
					if focused ~= nil then focused = nil; break end
					focused = sphere
				end
			end
		end
		local chosen = focused or default(view, spheres)
		if chosen ~= nil then S.sel = chosen.name end
	end
end

function B.adding(ui: any): boolean
	return B.state(ui).adding
end

local function chosen(view: Store.View, spheres: { Spheres.Sphere }): Spheres.Sphere?
	local S = B.S
	return find(spheres, S.sel) or default(view, spheres)
end

export type Resolved = { cwd: string?, name: string?, sphere: Spheres.Sphere?, why: string, adding: string? }

function B.resolve(ctx: C.ViewCtx, extra: any): Resolved
	local S = cur(ctx)
	local view = B.view(ctx)
	local text = trim(extra.filter.text)
	if S.adding then
		local p, why = B.valid_path(text)
		if p == nil then
			return { why = if text == "" then "Type the folder's path" else why or "" }
		end
		return { why = "⏎ adds a sphere with this projects folder (Settings › Projects keeps it) and chooses it", adding = p }
	end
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

-- Whether the step shows spheres: some sphere can take a new project, or the
-- spheres file may be written (so "+ folder" can add the first).
function B.on(ctx: C.ViewCtx): boolean
	local view = B.view(ctx)
	return #B.spheres(view) > 0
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
		local home = B.home()
		local have = Spheres.find_projects_folder(view.reg.tree, path, home)
		if have == nil then
			local folder = Spheres.norm(path, home)
			for _, sphere in view.reg.spheres do
				if sphere.projects_folder ~= nil then continue end
				for _, add in sphere.auto_adds do
					if add.kind == "folder" and add.value == folder then
						S.error = { row = ROW.add, why = "Set a projects folder for " .. sphere.name .. " in Settings" }
						return "nudge", nil
					end
				end
			end
		end
		if have ~= nil then
			S.sel = J.get(have, "name")
		else
			B.write(ctx, ROW.add, function(tree: any): string?
				local name, why = Spheres.add(tree, path, B.home())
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
	if not view.writable or view.last == name then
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
	if #spheres == 0 or S.adding then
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
	return if s ~= nil and s.adding then "Path of the folder, e.g. ~/work/acme" else nil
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
	if #spheres == 0 and not S.adding then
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
		path = (if r.sphere ~= nil then short(norm(projects_folder_of(r.sphere) :: string) :: string) else "~") .. "/name"
		empty = true
	end
	local sel = if S.adding then nil else chosen(view, spheres)
	local kids: { any } = {}
	for i, d in spheres do
		local projects_folder = short(norm(projects_folder_of(d) :: string) :: string)
		local on = sel ~= nil and d.name == sel.name
		table.insert(kids, chip("b" .. i, d.name, "bx-pick=" .. d.name, if on then "is-on" else "", projects_folder .. " · " .. #B.held(ctx, projects_folder) .. " projects · ⇥ next"))
	end
	if view.mode == "list" and view.writable then
		table.insert(kids, chip("add", "+ Folder", "bx-add", "is-add" .. (if S.adding then " is-on" else ""), "Add a sphere (Settings › Projects keeps it)"))
	end
	local lines: { any } = {
		U.text("ar-naf-making-h", if S.adding then "Add a sphere" else "New project", "h"),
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

-- A field's row, its group (the sphere rows sit in the `bx` drag list) and
-- its path inside the row.
local function folder_field(id: string): (number?, number?)
	local row_index, add_index = string.match(id, "^folder%-(%d+)%-(%d+)$")
	return tonumber(row_index), tonumber(add_index)
end

local function auto_adds(tree: any, name: string): any
	local adds = J.get(Spheres.find(tree, name), "auto_adds")
	return if J.is_arr(adds) then adds else nil
end

local function field_row(id: string): (number, string?, string)
	local row_index = folder_field(id)
	if row_index ~= nil then
		return ROW.list + row_index, "bx", ".r.folders.bxf-" .. id
	end
	local kind, n = string.match(id, "^(%a+)%-(%d+)$")
	if kind ~= nil then
		return ROW.list + (tonumber(n) :: number), "bx", ".r.pair.bxf-" .. id
	end
	return ROW[id] or ROW.add, nil, ".r.w.bxf-" .. id
end

-- The node path of a field (the sheet focuses it).
function B.field_path(id: string): string
	local row, group, rest = field_row(id)
	return C.path_sheet_row(row, "settings", group) .. rest .. ".editor"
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
	local row_index, add_index = folder_field(id)
	if row_index ~= nil and add_index ~= nil then
		local sphere = view.reg.spheres[row_index]
		local adds = if sphere then auto_adds(view.reg.tree, sphere.name) else nil
		local add = if adds then adds.items[add_index] else nil
		local value = if J.get(add, "kind") == "folder" then J.get(add, "value") else nil
		return if type(value) == "string" then value else ""
	end
	local kind, n = string.match(id, "^(%a+)%-(%d+)$")
	if kind ~= nil then
		local d = view.reg.spheres[tonumber(n) :: number]
		if d == nil then
			return ""
		end
		return if kind == "name" then d.name else (projects_folder_of(d) or "")
	elseif id == "pattern" then
		return S.draft or view.pattern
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
	local row_index, add_index = folder_field(id)
	if row_index ~= nil then
		local sphere = B.view(ctx).reg.spheres[row_index]
		if sphere ~= nil then
			S.field.sphere, S.field.add_index, S.field.before = sphere.name, add_index, text
		end
	end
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
local function write_pattern(ctx: C.ViewCtx, pattern: string, matches: { string }, control: string?)
	local S = B.S
	B.write(ctx, ROW.pattern, function(tree: any): string?
		Spheres.sync_pattern(tree, matches, B.home())
		Spheres.set_editor(tree, "pattern", pattern)
		Spheres.set_editor(tree, "mode", "pattern")
		return nil
	end, function(ok: boolean)
		if ok then
			S.draft = nil
		end
	end, control)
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
	if f.sphere ~= nil then
		if text ~= f.before then
			local p: string?, why: string?
			if text ~= "" then
				p, why = B.valid_path(text)
				if p == nil then
					f.bad = why
					return false
				end
			end
			local row_index = folder_field(f.id) :: number
			local name, index, before = f.sphere, f.add_index, f.before
			B.write(ctx, ROW.list + row_index, function(tree: any): string?
				local node = Spheres.find(tree, name)
				if node == nil then return "the sphere no longer exists" end
				local adds = auto_adds(tree, name)
				if index == 0 then
					if adds == nil then
						adds = J.arr()
						J.set(node, "auto_adds", adds)
					end
					local add = J.obj()
					J.set(add, "kind", "folder")
					J.set(add, "value", p)
					table.insert(adds.items, add)
				else
					local add = if adds then adds.items[index] else nil
					if J.get(add, "kind") ~= "folder" or J.get(add, "value") ~= before then
						return "the folder changed; edit it again"
					end
					if p ~= nil then J.set(add, "value", p) else table.remove(adds.items, index) end
				end
				return nil
			end, nil, "field")
		end
	elseif f.id == "add" then
		if text ~= "" then
			local p, why = B.valid_path(text)
			if p == nil then
				f.bad = why
				return false
			end
			B.write(ctx, ROW.add, function(tree: any): string?
				return (select(2, Spheres.add(tree, p :: string, home)))
			end, nil, "field")
		end
	elseif kind == "name" then
		local d = view.reg.spheres[tonumber(n) :: number]
		if d ~= nil and text ~= d.name then
			if not Spheres.valid_name(text) then
				f.bad = "Use 1–32 letters (a–z), digits, hyphens or underscores, starting with a letter or digit"
				return false
			end
			if find(view.reg.spheres, text) ~= nil then
				f.bad = "Sphere name already in use: " .. text
				return false
			end
			local old = d.name
			B.write(ctx, ROW.list + (tonumber(n) :: number), function(tree: any): string?
				local why = Spheres.rename(tree, old, text)
				if why == nil and Spheres.editor_value(tree, "last") == old then
					Spheres.set_editor(tree, "last", text)
				end
				return why
			end, nil, "field")
		end
	elseif kind == "path" then
		local d = view.reg.spheres[tonumber(n) :: number]
		if d ~= nil and text ~= (projects_folder_of(d) or "") then
			local p: string?, why: string?
			if text ~= "" then
				p, why = B.valid_path(text)
				if p == nil then
					f.bad = why
					return false
				end
			end
			local name = d.name
			B.write(ctx, ROW.list + (tonumber(n) :: number), function(tree: any): string?
				if p ~= nil then return Spheres.set_projects_folder(tree, name, p, home) end
				local node = Spheres.find(tree, name)
				if node == nil then return "the sphere no longer exists" end
				J.del(node, "projects_folder")
				Spheres.set_editor(tree, "pattern-kept:" .. name, nil)
				return nil
			end, nil, "field")
		end
	elseif f.id == "pattern" then
		S.draft = f.buf.text
		local c = B.check(ctx, f.buf.text, B.walk())
		if not c.ok then
			f.bad = c.error
			return false
		end
		write_pattern(ctx, trim(f.buf.text), c.matches, "field")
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
	if not view.writable or S.saving.field ~= nil then
		return nil
	end
	B.field_begin(ctx, which)
	return id
end

-- Keep paths out of Tern's dot-separated node IDs. Escape every non-alphanumeric byte.
local function switch_id(kind: string, value: string): string
	return "bxsw-" .. kind .. "-" .. (string.gsub(value, "[^%w]", function(c: string): string
		return string.format("_%02x", string.byte(c))
	end))
end

local function write_switch(ctx: C.ViewCtx, key: string, want: boolean): boolean
	local S = cur(ctx)
	local entry = S.switches[key]
	if entry == nil then return false end
	if S.saving[key] ~= nil or not B.view(ctx).writable then return true end
	B.write(ctx, ROW.list, function(tree: any): string?
		if Spheres.find(tree, entry.name) == nil then return "sphere no longer exists" end
		if entry.folder == nil then
			RP.set_sphere(tree, entry.name, want)
			return nil
		end
		local layers = ctx.layers
		if layers == nil then return "repository is no longer in the list" end
		for _, repo in layers.repos do
			if repo.c == entry.folder then
				RP.set_repo(tree, repo.c, want, RP.active(repo, ctx.now))
				return nil
			end
		end
		return "repository is no longer in the list"
	end, nil, key)
	return true
end

function B.change(ctx: C.ViewCtx, ev: any): boolean
	local key = type(ev.id) == "string" and string.match(ev.id, "%.(bxsw%-[%w_%-]+)%.sw$")
	return type(key) == "string" and type(ev.value) == "boolean" and write_switch(ctx, key, ev.value)
end

function B.act(ctx: C.ViewCtx, sheet: any, act: string, value: string?, open_new: (cwd: string, brief: string) -> ()): boolean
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
	elseif act == "bx-start" then
		local file = view.path
		if file == nil then return true end
		open_new(B.home(), "Help me organize my projects. Look at my folders under ~ and my omp sessions in ~/.omp/agent/sessions. "
			.. "Suggest spheres. If you suggest folder moves, list them first. Move nothing until I agree.\n\n"
			.. "The spheres file is " .. file .. ". Use version 2, for example:\n"
			.. '{"version":2,"owner":"tools","spheres":[{"name":"work","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/shared"}]}]}\n\n'
			.. "New projects go in projects_folder. An extra folder goes in auto_adds. "
			.. "Keep all keys you do not change, including placements, lists, and editors. "
			.. "Do not write a file that does not have owner tools. When I approve the changes, make them with `simul edit` so it locks the file.")
	elseif act == "bx-fold" and value ~= nil then
		S.open[value] = not S.open[value]
	elseif act == "bx-switch" and value ~= nil then
		local key, target = string.match(value, "^(.-):([01])$")
		return key ~= nil and write_switch(ctx, key, target == "1")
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
	elseif act == "bx-place" then
		-- A row dragged from place `from` to place `to` (Sheets.dragged), on
		-- the order this roster shows; a file that no longer has that order
		-- (a change saved meanwhile, here or in another window) refuses it
		-- (Spheres.place), rather than moving the sphere somewhere else.
		local from, to = string.match(value or "", "^(%d+):(%d+)$")
		local d = view.reg.spheres[tonumber(from) or 0]
		local target = view.reg.spheres[math.min(tonumber(to) or 0, #view.reg.spheres)]
		if d ~= nil and target ~= nil and d ~= target then
			local name, at = d.name, target.name
			local seen: { string } = {}
			for _, a in view.reg.spheres do table.insert(seen, a.name) end
			B.write(ctx, ROW.list, function(tree: any): string?
				return if Spheres.place(tree, name, at, seen) then nil else "the spheres changed meanwhile: drag it again"
			end)
		end
	elseif act == "bx-del" then
		local d = view.reg.spheres[tonumber(value or "") or 0]
		if d ~= nil then
			local name = d.name
			local control = "del:" .. name
			if S.saving[control] ~= nil then return true end
			local removed: any = nil
			B.write(ctx, ROW.list, function(tree: any): string?
				removed = nil
				local retained = Spheres.editor_value(tree, "pattern-kept:" .. name)
				local on = RP.read(tree).spheres[name]
				local last = Spheres.editor_value(tree, "last") == name
				local node, at, references = Spheres.remove(tree, name)
				if node ~= nil then
					if last then Spheres.set_editor(tree, "last", nil) end
					removed = { node = node, at = at, name = name, retained = retained, on = on, last = last, references = references }
				end
				return nil
			end, function(ok)
				if ok and removed ~= nil then S.removed = removed end
			end, control)
		end
	elseif act == "bx-undo" then
		local removed = S.removed
		if removed ~= nil then
			S.removed = nil
			local skipped = 0
			B.write(ctx, ROW.list, function(tree: any): string?
				local why, count = Spheres.insert(tree, J.copy(removed.node), removed.at, removed.references)
				skipped = count
				if why == nil and removed.on then RP.set_sphere(tree, removed.name, true) end
				if why == nil and removed.retained ~= nil then
					Spheres.set_editor(tree, "pattern-kept:" .. removed.name, removed.retained)
				end
				if why == nil and removed.last and Spheres.editor_value(tree, "last") == nil then
					Spheres.set_editor(tree, "last", removed.name)
				end
				return why
			end, function(ok)
				if not ok or skipped == 0 then return end
				local message = "Undo of " .. tostring(removed.name) .. " skipped " .. tostring(skipped)
					.. " inbound also_use references: no unique source"
				local warn: ((string) -> ())? = get_io().warn
				local api = t()
				if warn then warn(message)
				elseif api then api.log.warn("simul spheres: " .. message) end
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
	local n = if walk then Walk.below(walk, norm(path) or path) else 0
	local text = some(held, 6)
	if n > 0 then text ..= (if #held > 0 then " · " else "") .. U.plural(n, "omp session", "omp sessions") end
	return U.text("ar-set-h", if #held == 0 and n == 0 then "No projects or sessions" else text, "held")
end

local function repo_rows(ctx: C.ViewCtx, view: Store.View, sphere: Spheres.Sphere, choices: RP.Choices, left: { any })
	local S = B.S
	local repos = RP.of_sphere(sphere, if ctx.layers then ctx.layers.repos or {} else {}, B.home())
	local function switch(kind: string, label: string, hint: string, on: boolean, repo: C.LayerRepo?)
		local key = switch_id(kind, sphere.name) .. (if repo then switch_id("path", repo.c) else "")
		local pending = S.saving[key] ~= nil
		local active = view.writable and not pending
		local props: any = { key = "text", class = "ar-set-b" .. (if active then " is-action" else "") }
		if active then props.actions = { click = "bx-switch=" .. key .. (if on then ":0" else ":1") } end
		local kids = { U.el("div", props, { U.text("ar-set-l", label, "l"), U.text("ar-set-h", hint, "h") }) }
		if view.writable then
			S.switches[key] = { name = sphere.name, folder = if repo then repo.c else nil }
			table.insert(kids, if pending then U.wait_spinner("Saving sphere") else U.node("switch", { key = "sw", on = on, aria = label }))
		else
			table.insert(kids, U.chip(if on then "On" else "Off", nil, "state"))
		end
		table.insert(left, U.div("ar-bx-switch" .. (if repo then " is-repo" else ""), kids, key))
	end
	local active, included = 0, 0
	for _, repo in repos do
		if RP.active(repo, ctx.now) then active += 1 end
		if RP.included(choices, repo, ctx.now) then included += 1 end
	end
	local on = choices.spheres[sphere.name] == true
	-- No repository under it: a note, not a switch that can do nothing (one
	-- that is on stays, so it can go off).
	if #repos == 0 and not on then
		table.insert(left, U.text("ar-set-h", "No Git repositories", "repos"))
		return
	end
	switch("sphere", "Repositories as projects", string.format("%d of %d active in the last 30 days", active, #repos), on, nil)
	if not on or #repos == 0 then return end
	local open = S.open[sphere.name] == true
	table.insert(left, U.el("button", { key = "fold", class = "ar-qa-link", actions = { click = "bx-fold=" .. sphere.name } }, {
		U.icon(if open then "chev" else "chev-r"), U.text("ar-qa-link-t", string.format("%d of %d repositories included", included, #repos), "count"),
	}))
	if not open then return end
	-- A repository that agents or a Tern session already make a project
	-- says so: its switch only matters once that card goes.
	local carded: { [string]: boolean } = {}
	if ctx.list ~= nil then
		for _, p in require("./model").projects(ctx.list, ctx.now) do
			if p.cwd ~= nil then carded[p.cwd] = true end
		end
	end
	for _, repo in repos do
		local activity = if (repo.s or 0) > 0 then U.plural(repo.s :: number, "session", "sessions") .. (if repo.l then ", last " .. repo.l else "") else "no sessions"
		if repo.t > 0 then activity ..= " · last commit " .. require("./model").age(math.max(ctx.now - repo.t, 0)) end
		if carded[repo.c] then activity ..= " · already a project" end
		switch("repo", repo.n, short(repo.c) .. " · " .. activity, RP.included(choices, repo, ctx.now), repo)
	end
end

-- A title alone never reaches a phone: ⓘ opens its text (lib/info.luau).
local function retained_info(ctx: C.ViewCtx, name: string, align: string?): any
	return require("./info").mark(ctx.ui, "retained:" .. name, "Why this sphere stays",
		{ "The pattern no longer matches this sphere. Simul keeps it because it has other settings or folders." }, { align = align })
end

local function list_page(ctx: C.ViewCtx, view: Store.View, body: { any })
	local S = B.S
	local writable = view.writable
	if S.removed ~= nil and writable then
		table.insert(body, U.el("div", { key = "undo", class = "ar-qa-head is-undo" }, {
			U.text("ar-qa-head-t", S.removed.name, "t"),
			U.el("button", { key = "undo", class = "ar-qa-link", actions = { click = "bx-undo" } }, { U.text("ar-qa-link-t", "Undo", "t") }),
		}))
	end
	local spheres = B.spheres(view)
	local def = default(view, spheres)
	local choices = RP.read(view.reg.tree)
	-- The last walk only: a fresh walk of the home folder is too slow for a
	-- render (regex mode and ↻ walk; the counts follow them).
	local walk = if walk_cache ~= nil then walk_cache.result else nil
	-- The sphere rows sit in one list that Tern's `drag` reorders (a drop is
	-- `bx-drag`, Sheets.dragged turns it into `bx-place`); not while a field
	-- has the typing, whose row would move under it, nor while this roster's
	-- change is being saved (another window's is caught by Spheres.place).
	local still = not writable or S.field ~= nil or next(S.saving) ~= nil
	local rows: { any } = {}
	for n, d in view.reg.spheres do
		local f = S.field
		local projects_folder = projects_folder_of(d)
		local pair = {
			edit_field("name-" .. n, "Sphere name", d.name, true, not writable),
			edit_field("path-" .. n, "Projects folder: ~/…", projects_folder or "", true, not writable),
		}
		local left: { any } = {}
		if f ~= nil and f.bad and (f.id == "name-" .. n or f.id == "path-" .. n or folder_field(f.id) == n) then
			table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(f.bad), "bad"))
		elseif projects_folder == nil then
			table.insert(left, U.text("ar-set-h", "No projects folder", "held"))
		else
			table.insert(left, held_line(ctx, projects_folder, walk))
		end
		local notes: { string } = {}
		if view.pending[d.name] then
			table.insert(notes, "From configured project roots · Save to keep")
		elseif d.from == "pattern" then
			table.insert(notes, "Matches the pattern")
		elseif d.from == "seed" then
			table.insert(notes, "From previous settings")
		end
		if #notes > 0 then
			table.insert(left, U.text("ar-set-h", table.concat(notes, " · "), "notes"))
		end
		local err = error_line(ROW.list + n)
		if err ~= nil then
			table.insert(left, err)
		end
		local side: { any } = {}
		if Spheres.editor_value(view.reg.tree, "pattern-kept:" .. d.name) == true then
			table.insert(side, retained_info(ctx, d.name))
		end
		if def ~= nil and def.name == d.name then
			table.insert(side, U.chip(if view.last == d.name then "Last used" else "Default", nil, "d"))
		end
		if writable then
			local pending = S.saving["del:" .. d.name] ~= nil
			local label = if pending then "Removing sphere" else "Remove sphere, keep folder"
			local del = U.ibutton("del", "trash", label, if not pending then "bx-del=" .. n else nil, "ar-qa-del")
			if pending then del.c[1] = U.wait_glyph("trash", label, "g", true) end
			table.insert(side, del)
			table.insert(side, U.grip())
		end
		-- Let the controls wrap together so a phone keeps the fields wide.
		if #side > 0 then table.insert(pair, U.div("ar-set-r", side, "side")) end
		table.insert(left, 1, U.div("ar-set-r ar-bx-pair", pair, "pair"))
		local adds = auto_adds(view.reg.tree, d.name)
		local fields: { any } = {}
		for index, add in if adds then adds.items else {} do
			local value = J.get(add, "value")
			if J.get(add, "kind") == "folder" and type(value) == "string" then
				table.insert(fields, edit_field("folder-" .. n .. "-" .. index, "Folder auto-add", value, true, not writable))
			end
		end
		if writable then table.insert(fields, edit_field("folder-" .. n .. "-0", "Add a folder", nil, true)) end
		if #fields > 0 then table.insert(left, 2, U.div("ar-set-r ar-bx-pair", fields, "folders")) end
		if projects_folder ~= nil then repo_rows(ctx, view, d, choices, left) end
		table.insert(rows, row(ROW.list + n, "ar-bx-rule" .. (if n == 1 then " is-first" else ""), {
			U.div("ar-set-b ar-bx-col", left, "r"),
		}))
	end
	table.insert(body, U.el("div", { key = "bx", class = "ar-set-drag", drag = if still then nil else "bx-drag" }, rows))
	if S.saving[ROW.list] ~= nil then table.insert(body, U.wait_spinner("Saving spheres")) end
	if writable then
		local add_kids: { any } = { U.div("ar-set-r", { edit_field("add", "Add a sphere: ~/…", nil, true) }, "w") }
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
	-- Use the poll's display spheres only while they describe this file.
	-- The next poll reflects any edit that changes which projects are in Other.
	local list = ctx.raw_list or ctx.list
	local folders = ctx.focus_folders
	if list ~= nil and folders ~= nil and view.text == list.focus_spheres_file and #view.reg.spheres > 0 then
		local outside: { string } = {}
		for _, pr in B.projects(ctx) do
			local membership = folders[pr.cwd]
			if membership ~= nil and #membership == 0 then table.insert(outside, pr.name) end
		end
		if #outside > 0 then
			table.insert(body, U.text("ar-set-h", "Projects in Other: " .. some(outside, 12), "outside"))
		end
	end
end

local function pattern_page(ctx: C.ViewCtx, view: Store.View, body: { any })
	local S = B.S
	local walk = B.walk()
	local f = S.field
	local draft = if f ~= nil and f.id == "pattern" then f.buf.text else (S.draft or view.pattern)
	local c = B.check(ctx, draft, walk)
	local left: { any } = {
		U.text("ar-set-l", "Regex", "l"),
		U.div("ar-set-r", { edit_field("pattern", "~/(code|work/[^/]+)", draft, true, not view.writable) }, "w"),
	}
	if S.saving[ROW.pattern] ~= nil then table.insert(left, U.wait_spinner("Saving spheres")) end
	if f ~= nil and f.id == "pattern" and f.bad then
		table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(f.bad), "bad"))
	elseif c.error ~= nil then
		table.insert(left, U.text("ar-set-h ar-bx-bad", U.sentence(c.error), "err"))
	else
		table.insert(left, U.text("ar-set-h", "Matches " .. #c.matches .. (if #c.matches == 1 then " folder" else " folders") .. (if trim(draft) ~= view.pattern then " · Save to sync spheres" else ""), "ok"))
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
				title = m .. " · " .. held .. " projects · " .. n .. " omp sessions" .. (if d ~= nil then " · Sphere " .. tostring(J.get(d, "name")) else " · Not a sphere yet"),
				text = m .. " · " .. held .. " · " .. n,
			}))
		end
		table.insert(left, U.text("ar-set-h", "Folder · projects · omp sessions · colour marks existing spheres", "legend"))
		table.insert(left, U.div("ar-bx-chips", chips, "m"))
		if trim(draft) == view.pattern and have < #c.matches and view.writable then
			table.insert(left, U.el("button", { key = "sync", class = "ar-qa-link", actions = if S.saving[ROW.pattern] == nil then { click = "bx-sync" } else nil }, {
				U.text("ar-qa-link-t", (#c.matches - have) .. " new · Sync spheres", "t"),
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
		table.insert(left, U.text("ar-set-h", "Other spheres (edit in List): " .. some(others, 8), "others"))
	end
	table.insert(left, U.text("ar-set-h ar-bx-dialect", "Match the full path (~ is home) · . [a-z] [^/] \\w \\d * + ? ( | )", "dia"))
	table.insert(left, U.el("button", { key = "walk", class = "ar-qa-link", actions = { click = "bx-walk" } }, {
		U.text("ar-qa-link-t", "Scan again · " .. #walk.folders .. " folders, " .. Walk.DEPTH .. " levels" .. (if walk.cut then " (limit " .. Walk.MAX .. ")" else ""), "t"),
	}))
	table.insert(body, U.el("div", { key = "row-" .. ROW.pattern, class = "ar-set ar-bx-set ar-bx-rule" }, { U.div("ar-set-b ar-bx-col", left, "r") }))
end

-- The page's rows (lib/v_sheets.luau, page 3).
function B.settings_page(ctx: C.ViewCtx): { any }
	local S = cur(ctx)
	local view = B.view(ctx)
	local body: { any } = {}
	table.clear(S.switches)
	table.insert(body, row(ROW.agent, "ar-bx-rule", {
		U.div("ar-set-b", {
			U.text("ar-set-l", "Sphere setup", "l"),
			U.text("ar-set-h", "Open an agent to suggest spheres from your folders", "h"),
		}, "b"),
		-- Plain while a field is open: the foot's Save is then the one primary (kit C6).
		U.el("button", { key = "go", class = "ar-btn" .. (if not view.path then " is-off" elseif S.field ~= nil then "" else " is-primary"), actions = if view.path then { click = "bx-start" } else nil }, {
			U.icon("sparkle"), U.text("ar-btn-l", "New agent", "l"),
		}),
	}))
	if view.path == nil or not view.writable then
		local why = view.readonly or view.off or "The spheres file is off"
		table.insert(body, row(ROW.ro, "ar-bx-rule ar-bx-ro", {
			U.div("ar-set-b ar-bx-col", {
				U.text("ar-set-l", "Read only", "l"),
				U.text("ar-set-h", U.sentence(why), "why"),
				U.text("ar-set-h", "Edit " .. (if view.path ~= nil then short(view.path) else "the spheres file") .. " directly or set \"owner\": \"tools\" for Simul", "how"),
			}, "r"),
		}))
	end
	if view.writable then
		local saving_mode = S.saving[ROW.mode] ~= nil
		table.insert(body, row(ROW.mode, "ar-bx-rule", {
			U.div("ar-set-b ar-bx-lab", {
				U.text("ar-set-l", "Sphere source", "l"),
				require("./info").mark(ctx.ui, "spheres-file", "Spheres file",
					{ "Simul saves spheres in " .. short(view.path :: string) .. "." .. (if view.exists then "" else " Your first change creates the file.") }, { align = "start" }),
			}, "b"),
			U.div("ar-set-r", { U.div("ar-choice-segments", {
				U.button("list", "List", if not saving_mode then "bx-mode=list" else nil, { class = "ar-choice" .. (if view.mode == "list" then " is-on" else ""), title = "Enter each projects folder" }),
				U.button("pattern", "Regex", if not saving_mode then "bx-mode=pattern" else nil, { class = "ar-choice" .. (if view.mode == "pattern" then " is-on" else ""), title = "Match folder paths with a regex" }),
			}, "seg"), if saving_mode then U.wait_spinner("Saving sphere source") else nil }, "r"),
		}))
		local err = error_line(ROW.mode)
		if err ~= nil then
			table.insert(body, err)
		end
	end
	if view.mode == "list" then
		list_page(ctx, view, body)
	else
		pattern_page(ctx, view, body)
	end
	local err = error_line(ROW.list)
	if err then table.insert(body, err) end
	return body
end

-- Repository discovery ---------------------------------------------------------------------------

-- Every sphere's folders when it has a projects folder, `~` expanded, colon-separated (tools/layers.sh).
-- With no sphere folders, return nil so the host uses the older roots, as the new-project step does.
function B.layer_roots(project_root: string?, roots: string?): string?
	local home = B.home()
	local view = Store.view(get_io(), Store.seed_entries(project_root, roots, home), home)
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, d in view.reg.spheres do
		for _, folder in RP.folders(d, home) do
			if not seen[folder] then
				seen[folder] = true
				table.insert(out, folder)
			end
		end
	end
	return if #out > 0 then table.concat(out, ":") else nil
end

return B
