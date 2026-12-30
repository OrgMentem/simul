--!strict
-- Roster projection. Stored lists, drafts and timers remain raw. The caller
-- prepares folder spheres on data changes; rendering only reads the cache.
--
-- Focus override decisions (brief 2b2b).
-- 1. Roster.focus_override: nil follows, {all=true} shows all,
--    {spheres={...}} chooses. Mac and phone share one record; another roster
--    has its own. The block state keeps it with the Focus identity it was
--    picked under (V.dump, V.load; 2026-11-25, 0.235.0): a reload gives it
--    back under that identity, and a Focus that changed meanwhile ends it
--    as a live change does. Nothing writes it to ui, kv, the focus file,
--    or a window half.
--    Search.refresh resolves Roster.focus_view before ANY projection. It holds
--    kind, spheres (nil means all), file, how, and unknown names separately
--    from the raw list. All returns that exact list, without copying it.
-- 2. A changed mode name (including none), or a changed direct spheres list,
--    ends the override. Spheres file mode-map edits do not: Choose must survive
--    editing the matrix. Direct names use the file's order, including unknown
--    names; metadata and looks do not change identity. A list with no focus
--    clears everything; the next starts at follow. Follow explicitly ends the override.
-- 3. A sphere toggle starts from the current view; plain All starts from every
--    spheres file sphere, then applies the toggle. No-sphere agents stay in every
--    view, Choose included (Contracts.in_view). An empty Choose set shows only
--    them, not All: unchecking the last sphere must not bring every agent back.
--    No sphere is never a selectable sphere.
-- 4. Counts use this roster's raw list, including all_windows' pane-deduped
--    merged list. Each hidden need counts once under its first out-of-view
--    spheres file sphere, else no sphere. Engagement keeps drawing its target but
--    does not change sphere membership or counts. Export elsewhere stays the
--    lease holder's own hidden needs under the file's view.
-- 5. An unmapped mode and a direct list with no known names both show all.
--    The resolved view keeps the file, how ("unmapped" or "spheres"), and the
--    unknown direct names for the later panel. Unknown names need poll metadata:
--    the resolved file view alone cannot distinguish two unknown direct lists.
-- Jumps within a roster read its resolved view; window/head jumps keep the
-- file's view. No jump changes the override. No controls or CSS in this brief.
-- 2b2c extends these actions with focus-choose: FocusControls.key's lens arrows pass
-- through All. All remembers the previous sphere set on focus_override;
-- Choose restores it, or takes every spheres file sphere when none was saved.
-- The override's existing lifetime clears this memory too. Never keep a
-- second view in ui, and never include no-sphere or stale spheres file names.
-- 2026-11-25 (0.234.0): the follow_focus setting (Contracts.Settings), on
-- by default. Off, nil means All, `f` swaps All and Choose (Choose takes the
-- set All remembered), and the identity leaves out the Focus, so All and
-- Choose last until the setting comes back on. Turning it on or off ends any
-- override. Since 0.244.0 the Spheres menu alone turns it: "Stop following
-- Focus" off, and "Follow Focus" on (roster.luau turns the setting on before
-- V.change, which refuses a follow while it is off).
-- A Focus change that ends All or Choose while following is on keeps it in
-- `roster.focus_ended` (memory only, like the override), so the Spheres menu
-- can offer "Stop following Focus" and V.stop can give that view back
-- (user, 2026-11-25, design E of prototype/follow-focus). Any pick, the
-- setting turning off, or a list with no Focus drops it.
local C = require("./contracts")
local Spheres = require("./spheres")
local Store = require("./spheres_file")
local Links = require("./links")
local V = {}

-- The follow_focus setting of this roster; nil reads as on.
function V.following(roster: any): boolean
	return roster.settings == nil or roster.settings.follow_focus ~= false
end

-- A rename made in this roster's Edit spheres. The chosen and remembered
-- names must match the agents of the list in hand, so they follow only when a
-- list reads the renamed file (V.resolve): until then, and for good when no
-- window is left to publish one, the old name stays. `roster.focus_renames`
-- holds the pending pairs in order: from, to, from, to.
function V.rename(roster: any, from: string, to: string)
	local pending = roster.focus_renames or {}
	local n = #pending
	if n > 0 and pending[n - 1] == to and pending[n] == from then
		pending[n], pending[n - 1] = nil, nil
	else
		table.insert(pending, from)
		table.insert(pending, to)
	end
	roster.focus_renames = if #pending > 0 then pending else nil
end

-- Applies each pending rename whose old name the list's file no longer holds,
-- or whose new one it does. A sphere that has gone ends its record this way too.
local function settle(roster: any, list: any)
	local pending = roster.focus_renames
	if pending == nil or list.focus_spheres_file == nil then return end
	local names = {}
	for _, sphere in Spheres.read(list.focus_spheres_file, list.focus_home).spheres do table.insert(names, sphere.name) end
	while pending[1] ~= nil do
		local from, to = pending[1], pending[2]
		if table.find(names, from) ~= nil and table.find(names, to) == nil then return end
		local function swap(chosen: { string }?): { string }?
			local at = if chosen ~= nil then table.find(chosen, from) else nil
			if chosen == nil or at == nil then return chosen end
			local out = table.clone(chosen)
			out[at] = to
			return out
		end
		local function follow(override: any)
			if override ~= nil then override.spheres, override.before = swap(override.spheres), swap(override.before) end
		end
		follow(roster.focus_override)
		follow(if roster.focus_ended ~= nil then roster.focus_ended.override else nil)
		table.remove(pending, 1)
		table.remove(pending, 1)
	end
	roster.focus_renames = nil
end

-- Called only by Search.refresh, before any roster projection.
function V.resolve(roster: any)
	local list = roster.list
	if list == nil or list.focus == nil then
		roster.focus_override, roster.focus_view, roster.focus_counts, roster.focus_ended = nil, nil, nil, nil
		roster.focus_renames = nil
		if roster.ui ~= nil then roster.ui.focus_panel, roster.ui.focus_cursor = nil, nil end
		-- A list with no Focus clears what a reload kept too; no list yet keeps it.
		if list ~= nil then roster.focus_restored = nil end
		return
	end
	local file = list.focus
	local follow = V.following(roster)
	local identity = "off"
	if follow then
		local parts = { if file.mode ~= nil then string.format("%q", file.mode) else "none", if file.direct ~= nil then "direct" else "mode" }
		for _, name in file.direct or {} do table.insert(parts, string.format("%q", name)) end
		identity = table.concat(parts, "|")
	end
	local previous = roster.focus_view
	-- The All or Choose the block state kept (V.load), at the first resolve.
	local restored = roster.focus_restored
	roster.focus_restored = nil
	if previous == nil and restored ~= nil then
		roster.focus_renames = restored.renames
		if restored.identity == identity then
			roster.focus_override = restored.override
		elseif follow and restored.identity ~= "off" then
			roster.focus_ended = { override = restored.override, mode = file.mode }
		end
	end
	if previous ~= nil and previous.identity ~= identity then
		if follow and previous.follow and roster.focus_override ~= nil then
			roster.focus_ended = { override = roster.focus_override, mode = file.mode }
		elseif roster.focus_ended ~= nil then
			-- Keep the choice available to restore, but name the current Focus.
			roster.focus_ended.mode = file.mode
		end
		roster.focus_override = nil
	end
	if not follow then roster.focus_ended = nil end
	settle(roster, list)
	local override = roster.focus_override
	local kind = if override == nil then (if follow then "follow" else "all") elseif override.all then "all" else "choose"
	local spheres = if override == nil then (if follow then file.mapped else nil) elseif override.all then nil else override.spheres
	roster.focus_view = { kind = kind, spheres = spheres, file = file, how = file.how, unknown = file.unknown, identity = identity, follow = follow }
end

function V.view(roster: any): { string }?
	return if roster.focus_view ~= nil then roster.focus_view.spheres else nil
end

function V.same(a: { string }?, b: { string }?): boolean
	if a == b then return true end
	if a == nil or b == nil or #a ~= #b then return false end
	for i, name in a do if b[i] ~= name then return false end end
	return true
end

-- The override for the block state (roster.luau `dump`), with the identity
-- it was picked under; nil when Simul follows. Before the first resolve the
-- record a reload gave back goes out again. `array` marks JSON arrays, so an
-- empty Choose stays a list.
function V.dump(roster: any, array: (any) -> any): any?
	local identity, override, renames = nil, roster.focus_override, roster.focus_renames
	if roster.focus_view ~= nil then
		identity = roster.focus_view.identity
	elseif roster.focus_restored ~= nil then
		identity, override, renames = roster.focus_restored.identity, roster.focus_restored.override, roster.focus_restored.renames
	end
	if identity == nil or override == nil then return nil end
	local function names(list: { string }?): any?
		return if list ~= nil then array(table.clone(list)) else nil
	end
	if override.all then return { identity = identity, all = true, before = names(override.before), renames = names(renames) } end
	return { identity = identity, spheres = names(override.spheres), renames = names(renames) }
end

-- The record V.dump saved, or nil when it is not one. V.resolve gives it back.
function V.load(saved: any): { identity: string, override: any, renames: { string }? }?
	local raw = if type(saved) == "table" then saved.focus else nil
	if type(raw) ~= "table" then return nil end
	local saved_identity: any = (raw :: any).identity
	if type(saved_identity) ~= "string" then return nil end
	local identity = saved_identity :: string
	local function names(list: any): { string }?
		if type(list) ~= "table" then return nil end
		local out = {}
		for _, name in ipairs(list) do
			if type(name) == "string" and name ~= "" then table.insert(out, name) end
		end
		return out
	end
	local renames = names(raw.renames)
	if renames ~= nil and (#renames == 0 or #renames % 2 ~= 0) then renames = nil end
	if raw.all == true then return { identity = identity, override = { all = true, before = names(raw.before) }, renames = renames } end
	local spheres = names(raw.spheres)
	if spheres then return { identity = identity, override = { spheres = spheres }, renames = renames } end
	return nil
end

-- "Stop following Focus" (lib/focus_controls.luau): after the roster turned
-- follow_focus off and resolved again, the All or Choose a Focus change
-- ended comes back. `ended` is the record the roster held before the switch.
function V.stop(roster: any, ended: any?)
	if ended == nil or V.following(roster) or roster.focus_view == nil then return end
	roster.focus_override = ended.override
	roster.focus_view = nil
end

-- No IO and no UI bindings. The roster refreshes once after a successful act.
function V.change(roster: any, act: string, name: string?): boolean
	if roster.focus_view == nil then return false end
	if act == "focus-follow" then
		-- The roster turns following on first (Settings has no switch).
		if not V.following(roster) then return false end
		roster.focus_override = nil
	elseif act == "focus-all" or (act == "focus-toggle-all" and roster.focus_view.kind ~= "all") then
		local before = if roster.focus_override ~= nil and roster.focus_override.all then roster.focus_override.before else V.view(roster)
		roster.focus_override = { all = true, before = if before ~= nil then table.clone(before) else nil }
	elseif act == "focus-toggle-all" then
		-- Off, nothing follows: `f` goes back to the spheres All remembered.
		if not V.following(roster) then return V.change(roster, "focus-choose") end
		roster.focus_override = nil
	elseif act == "focus-choose" then
		local cache = roster.focus_folders
		if cache == nil then return false end
		local current = if roster.focus_override ~= nil and roster.focus_override.all then roster.focus_override.before else V.view(roster)
		local spheres = {}
		for _, sphere in cache.reg.spheres do
			if current == nil or table.find(current, sphere.name) ~= nil then table.insert(spheres, sphere.name) end
		end
		roster.focus_override = { spheres = spheres }
	elseif act == "focus-sphere" then
		local cache = roster.focus_folders
		if cache == nil then return false end
		local known = false
		for _, sphere in cache.reg.spheres do if sphere.name == name then known = true; break end end
		if not known then return false end -- no-sphere and stale names are not Choose members
		local current = V.view(roster)
		local spheres = {}
		for _, sphere in cache.reg.spheres do
			local on = current == nil or table.find(current, sphere.name) ~= nil
			if sphere.name == name then on = not on end
			if on then table.insert(spheres, sphere.name) end
		end
		roster.focus_override = { spheres = spheres }
	else
		return false
	end
	roster.focus_ended = nil
	return true
end

-- What `C.card_on_screen` says of a card, for a pane of the roster: an open
-- card that the view hides is not on screen.
function V.on_screen(roster: any, pane: number): boolean
	return C.card_on_screen(roster.ui, pane) and not V.hidden(roster, pane)
end

-- The view's list holds copies of the agents (`V.list`). What you answer on a
-- card changes the dialog of the list's own agent, so each draw takes it from
-- there.
function V.dialogs(list: C.List?, raw: C.List?)
	if list == nil or raw == nil or list == raw then return end
	local dialogs: { [number]: C.Dialog } = {}
	for _, agent in raw.agents do
		if agent.dialog ~= nil then dialogs[agent.pane] = agent.dialog end
	end
	for _, agent in list.agents do
		local dialog = dialogs[agent.pane]
		if dialog ~= nil then agent.dialog = dialog end
	end
end

function V.hidden(roster: any, pane: number?): boolean
	local list, view = roster.list, V.view(roster)
	if view == nil or pane == nil or list == nil then return false end
	for _, a in list.agents do
		if a.pane == pane then return not C.in_view(a.spheres, view) end
	end
	return false
end

-- Only deliberate engagement pins a target. A merely selected/open card does
-- not pin itself forever. Native editing and dialog keys keep their node.
function V.engaged(ui: C.Ui): number?
	local sheet = ui.sheet
	if sheet ~= nil and sheet.pane ~= nil then return sheet.pane end
	return ui.editing or (if ui.ask_keys ~= nil then ui.ask_keys.pane else nil) or ui.choosing
end

function V.list(list: C.List?, view: { string }?, ui: C.Ui?): C.List?
	if list == nil or view == nil then return list end
	local pin = if ui ~= nil then V.engaged(ui) else nil
	-- Only an open crew card needs its lead. A worker shown on its own
	-- must not rejoin a hidden lead when its field takes focus.
	local pinned: { [number]: boolean }? = nil
	if pin ~= nil and ui ~= nil and ui.view == "agents" and ui.open ~= nil and ui.open ~= pin then
		-- Focus can split a crew below its original lead. Keep the chain
		-- up to the card that holds this field, and no lead above it.
		local parents = Links.parents(list.agents)
		local path: { [number]: boolean } = {}
		local at = parents[pin]
		while at ~= nil and not path[at] do
			path[at] = true
			if at == ui.open then pinned = path; break end
			at = parents[at]
		end
	end
	local out = table.clone(list)
	out.agents, out.places, out.background = {}, {}, {}
	out.background_more = nil -- the rows past the limit have no folder to match
	out.facts = table.clone(list.facts)
	local facts = out.facts
	facts.counts = { needs = 0, working = 0, idle = 0 }
	facts.context_warm, facts.context_hot, facts.outdated, facts.restartable = 0, 0, 0, 0
	facts.projects, facts.oldest_idle_s, facts.next_cold_s = 0, nil, nil
	local named = {}
	for _, a in list.agents do
		local page_pin = ui ~= nil and ui.page ~= nil and ui.page.edit ~= nil and ui.page.name == a.project
		if not C.in_view(a.spheres, view) and a.pane ~= pin and not (pinned and pinned[a.pane]) and not page_pin then continue end
		-- Crew projection mutates only these copies, never the raw rows.
		local copy = table.clone(a)
		if copy.own_lane ~= nil then copy.lane = copy.own_lane end
		copy.crew, copy.hidden_in_crew, copy.own_lane = nil, nil, nil
		table.insert(out.agents, copy);
		(facts.counts :: { [string]: number })[copy.lane] += 1
		named[copy.project] = true
		local thresholds = copy.context_thresholds
		if copy.context ~= nil and thresholds ~= nil then
			if copy.context >= thresholds.bad then facts.context_hot += 1
			elseif copy.context >= thresholds.warn then facts.context_warm += 1 end
		end
		if copy.omp ~= nil and copy.omp.outdated then
			facts.outdated += 1
			if copy.state == "idle" then facts.restartable += 1 end
		end
	end
	local folders = list.folder_spheres or {}
	for _, place in list.places or {} do
		local page_pin = ui ~= nil and ui.page ~= nil and ui.page.edit ~= nil and ui.page.name == place.name
		if C.in_view(folders[place.cwd], view) or page_pin then
			table.insert(out.places, place)
			named[place.name] = true
		end
	end
	for _, row in list.background or {} do
		if C.in_view(folders[row.cwd], view) or row.pane == pin then table.insert(out.background, row) end
	end
	for _ in named do facts.projects += 1 end
	local edges = {}
	for _, crew in list.crews or {} do
		for _, edge in crew.edges do table.insert(edges, edge) end
	end
	Links.project(out, edges)
	-- A crew keeps its place from the list in hand unless the member that
	-- gives it that place is in that crew there and not in this crew here
	-- (the focus hides it, or splits the crew). Arrival.hold's copy keeps the
	-- last row of a member coming in (its `crew` from before) or leaves a new
	-- one out, and the projection above counts neither.
	local row_crew: { [number]: number | false } = {}
	for _, a in list.agents do row_crew[a.pane] = a.crew or false end
	local crew_of: { [number]: number } = {}
	for _, crew in out.crews or {} do
		for _, member in crew.members do crew_of[member] = crew.root end
	end
	for _, crew in out.crews or {} do
		for _, from in list.crews or {} do
			local first = from.needs[1]
			if from.root == crew.root and first ~= nil and (crew_of[first] == crew.root or row_crew[first] ~= from.root) then crew.queue = from.queue end
		end
	end
	facts.others = V.others(list.facts.others, view)
	return out
end

-- All must preserve list identity, so the roster also carries these totals
-- outside the list. Window summaries themselves remain file-filtered.
function V.others(others: { C.Other }, view: { string }?): { C.Other }
	local out = {}
	for _, other in others do
		local copy = table.clone(other)
		if other.focus_agents ~= nil or view ~= nil then
			copy.needs, copy.working, copy.idle = 0, 0, 0
			C.count_rows(copy, other.focus_agents or {}, view)
		end
		table.insert(out, copy)
	end
	return out
end

-- Called by derive_search at list/past/layer changes, never ctx_of/render.
-- The spheres file travels with the list: a render cannot mix two spheres file reads.
function V.prepare(roster: any, past: any, layers: any)
	local list = roster.list
	if list == nil or roster.focus_view == nil then roster.focus_folders = nil; return end
	local cache = roster.focus_folders
	if cache == nil or cache.text ~= list.focus_spheres_file or cache.home ~= list.focus_home then
		cache = {
			text = list.focus_spheres_file, home = list.focus_home, reg = Spheres.read(list.focus_spheres_file, list.focus_home),
			spheres = {}, real = Store.path_cache(), markers = Store.path_cache(), config_paths = {}, facts_until = 0,
		}
		roster.focus_folders = cache
	end
	cache.dirty = nil
	cache.past, cache.layers = past, layers
	local spheres = table.clone(list.folder_spheres or {})
	local t: any = tern
	local io = if t then Store.io() else nil
	local fs = if io then io.facts_fs or io.fs else nil
	local now = if io then io.now() else 0
	local roots: { [string]: Spheres.RootFacts } = {}
	local paths: { string } = {}
	local markers: { string } = {}
	local check_at = nil :: number?
	local function lookup(resolved: Store.PathCache, path: string, batch: { string }): string?
		if io == nil then return nil end
		local real = Store.lookup_path(resolved, path, now, batch)
		local deadline = if resolved.pending[path] then now + Store.PATH_MS else resolved.until_at[path]
		check_at = math.min(check_at or math.huge, deadline)
		return real
	end
	local function resolve(path: string): string?
		return lookup(cache.real, path, paths)
	end
	local function marker_path(path: string): string?
		return lookup(cache.markers, path, markers)
	end
	if cache.canonical == nil then
		cache.config_paths = {}
		cache.canonical = Spheres.canonical(cache.reg, function(path)
			table.insert(cache.config_paths, path)
			return resolve(path)
		end)
	else
		for _, path in cache.config_paths do resolve(path) end
	end
	local reg = cache.canonical
	-- A remote or a marker file changes with no event: such facts last a while.
	if (reg.has_remotes or next(reg.markers) ~= nil) and now >= cache.facts_until then
		cache.spheres, cache.facts_until = {}, now + Store.PATH_MS
	end
	local function folder(cwd: string, anchor: string?)
		if spheres[cwd] ~= nil then return end
		local cwd_real, anchor_real, source = cwd, anchor, nil
		if #reg.spheres > 0 then
			cwd_real = resolve(cwd) or cwd
			if anchor ~= nil then anchor_real = resolve(anchor) or anchor end
			source = Spheres.checkout_source(cwd_real, fs, reg.home, roots, resolve)
		end
		local key = cwd .. "\0" .. (anchor or "") .. "\0" .. (source or "")
		local hit = cache.spheres[key]
		if hit == nil then
			local misses = fs and fs.misses
			local facts = Spheres.project_facts(cwd_real, anchor_real, fs, reg, roots, if io then marker_path else nil,
				nil, if #reg.spheres > 0 then resolve else nil)
			-- A checkout whose files are not read yet (lib/mount_fs.luau) has no sphere, and is asked again.
			if fs and fs.misses ~= misses then
				hit, check_at = {}, math.min(check_at or math.huge, now + 1000)
			else
				hit = Spheres.display_names(facts, reg, cache.home or "")
				cache.spheres[key] = hit
			end
		end
		spheres[cwd] = hit
	end
	for _, a in list.agents do
		-- Only a local pane can supply the sphere of a local history or
		-- repository folder. A remote pane keeps its own host's answer.
		if not a.sphere_local then continue end
		if a.cwd ~= "" then spheres[a.cwd] = a.spheres or {} end
		if a.home ~= nil then folder(a.home, nil) end
	end
	for cwd in past do folder(cwd, nil) end
	for _, repo in if layers ~= nil then layers.repos or {} else {} do folder(repo.c, nil) end
	cache.folders = spheres
	cache.check_at = check_at
	if io then
		Store.refresh_paths(io, cache.real, paths, false, function()
			cache.canonical, cache.spheres, cache.dirty = nil, {}, true
		end)
		Store.refresh_paths(io, cache.markers, markers, true, function()
			cache.spheres, cache.dirty = {}, true
		end)
	end
end

-- Refresh the folder cache without changing the roster's projection. The
-- caller needs to project again only if a folder's display sphere changed.
function V.refresh_folders(roster: any, now: number): boolean
	local cache = roster.focus_folders
	if cache == nil or (not cache.dirty and (cache.check_at or math.huge) > now) then return false end
	local previous = cache.folders
	V.prepare(roster, cache.past, cache.layers)
	local current = roster.focus_folders.folders
	for cwd, names in previous do
		if not V.same(names, current[cwd]) then return true end
	end
	for cwd in current do
		if previous[cwd] == nil then return true end
	end
	return false
end

function V.past(past: any, folders: any, view: { string }?, ui: C.Ui?): any
	if view == nil then return past end
	local out = {}
	local sheet = if ui ~= nil then ui.sheet else nil
	local pin = if sheet ~= nil and sheet.kind == "sessions" then (sheet :: any).cwd else nil
	for cwd, sessions in past do
		if C.in_view(if folders ~= nil then folders[cwd] else nil, view) or cwd == pin then out[cwd] = sessions end
	end
	return out
end

-- A project's page keeps its folder while an edit is open, just as places do.
function V.repos(repos: { C.LayerRepo }?, folders: any, view: { string }?, page: any?): { C.LayerRepo }?
	if view == nil or repos == nil then return repos end
	local out = {}
	for _, repo in repos do
		if C.in_view(if folders ~= nil then folders[repo.c] else nil, view) or (page and page.edit and page.name == repo.n) then
			table.insert(out, repo)
		end
	end
	return out
end

function V.layers(layers: any, folders: any, view: { string }?): any
	if view == nil or layers == nil then return layers end
	local out = table.clone(layers)
	out.repos = V.repos(layers.repos, folders, view, nil)
	return out
end

-- A hidden selection stays intact until actual input changes it. This check
-- uses raw existence, not projected existence, so a closed agent still repairs.
function V.keep_project(roster: any): boolean
	local list, ui = roster.list, roster.ui
	if V.view(roster) == nil or list == nil then return false end
	if V.hidden(roster, ui.cursor.projects) then return true end
	if ui.cursor_file ~= nil and roster.focus_past ~= nil then
		for _, sessions in roster.focus_raw_past or {} do
			for _, session in sessions do
				if session.file == ui.cursor_file then
					for _, shown in roster.focus_past do
						for _, row in shown do if row.file == ui.cursor_file then return false end end
					end
					return true
				end
			end
		end
	end
	return false
end

return V
