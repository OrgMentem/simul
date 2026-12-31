--!strict
-- The spheres of agents and folders on this machine, from its spheres file,
-- folders, links and Git remotes. The Focus poll (lib/focus.luau), a roster
-- (lib/project_spheres.luau) and the answer to another host's window
-- (lib/remote_spheres.luau) read them here, each in a VM of its own.
-- Kept small: `tools/remote-package` ships it to hosts without the rest of
-- Simul.
local Spheres = require("./spheres")
local Store = require("./spheres_file")

local Membership = {}

local spheres_file_key: string? = nil
-- Sphere links resolve after the first read, so the policy can change while the text stays.
local policy_key: string? = nil
local policy_present = false
local which_cache: { [string]: { string } } = {}
type FolderHit = { names: { string }, counterpart: string?, source: string? }
local folder_cache: { [string]: FolderHit } = {}
local runtime_io: any = nil
local aliases = Store.path_cache()
local marker_aliases = Store.path_cache()
local config_input: Spheres.SpheresFile? = nil
local config_real: Spheres.SpheresFile? = nil
local config_paths: { string } = {}

local function aliases_changed()
	which_cache, folder_cache, config_real = {}, {}, nil
end

local function collect(reg: Spheres.SpheresFile, path: string?, now: number, batch: { string })
	if reg.present and path ~= nil and path ~= "" then Store.lookup_path(aliases, path, now, batch) end
end

local function marker_resolver(now: number, batch: { string }): (string) -> string?
	return function(path) return Store.lookup_path(marker_aliases, path, now, batch) end
end

local function folder_resolver(now: number, batch: { string }): (string) -> string?
	return function(path) return Store.lookup_path(aliases, path, now, batch) end
end

-- The spheres of a folder that is not known yet; no cache keeps it.
local UNKNOWN: { string } = {}

local function display(cwd: string, counterpart: string?, reg: Spheres.SpheresFile, fs: any, roots: { [string]: Spheres.RootFacts },
	marker_path: ((string) -> string?)?, folder_path: ((string) -> string?)?): { string }
	if #reg.spheres == 0 then return {} end
	local path = aliases.values[cwd] or cwd
	local primary = if counterpart then aliases.values[counterpart] or counterpart else nil
	local misses = fs and fs.misses
	local facts = Spheres.project_facts(path, primary, fs, reg, roots, marker_path, nil, folder_path)
	-- A checkout whose files are not read yet (lib/mount_fs.luau) has no sphere, so no focus hides it.
	if fs and fs.misses ~= misses then return UNKNOWN end
	return Spheres.display_names(facts, reg, reg.home)
end

-- Match on the host without reading macOS Focus or publishing a window list.
-- The window wraps this same matcher in its Focus poll. `remote`: the spheres
-- that an agent's own host names; one that this spheres file lacks counts as none.
function Membership.of(agents: { any }, io: any?, locals: { [number]: boolean }?, view: any?, home: string?,
	remote: ((agent: any) -> { string }?)?): (any, any, boolean)
	if io == nil then
		if runtime_io == nil then runtime_io = Store.io() end
		io = runtime_io
	end
	home = home or io.getenv("HOME") or ""
	view = view or Store.view(io, {}, home)
	local reg, key = view.reg, view.text
	local spheres_file_changed = key ~= spheres_file_key or view.effective_text ~= policy_key or reg.present ~= policy_present
	if spheres_file_changed then
		spheres_file_key, policy_key, policy_present = key, view.effective_text, reg.present
		which_cache, folder_cache = {}, {}
	end
	local spheres: { [number]: { string } } = {}
	local uncertain: { [number]: boolean }? = nil
	local used: { [string]: { string } } = {}
	local awaiting: { string } = {}
	local roots: { [string]: Spheres.RootFacts } = {}
	local runtime = io == runtime_io
	local fs = io.facts_fs or io.fs
	local now = if runtime then io.now() else 0
	local markers: { string } = {}
	local marker_path = if runtime then marker_resolver(now, markers) else nil
	if runtime then
		if config_input ~= reg or config_real == nil then
			config_paths = {}
			config_input, config_real = reg, Spheres.canonical(reg, function(path)
				table.insert(config_paths, path)
				return Store.lookup_path(aliases, path, now, awaiting)
			end)
		else
			for _, path in config_paths do Store.lookup_path(aliases, path, now, awaiting) end
		end
		reg = config_real :: Spheres.SpheresFile
	end
	local dynamic = reg.has_remotes or next(reg.markers) ~= nil
	for _, agent in agents do
		if locals ~= nil and locals[agent.pane] ~= true then
			local names = {}
			for _, name in (if remote ~= nil then remote(agent) else nil) or {} do
				for _, sphere in reg.spheres do
					if sphere.name == name then table.insert(names, name); break end
				end
				-- Only the first name can be the display sphere. An unknown
				-- one means Other, even if a later name exists here.
				if #names == 0 then break end
			end
			spheres[agent.pane] = names
		else
			if runtime then
				collect(reg, agent.cwd, now, awaiting)
				collect(reg, agent.home, now, awaiting)
			end
			-- The checkout source can miss a mount read before display starts.
			local misses = fs and fs.misses
			local source = if #reg.spheres > 0 then Spheres.checkout_source(aliases.values[agent.cwd or ""] or agent.cwd or "", fs, reg.home, roots,
				if runtime then folder_resolver(now, awaiting) else nil) else nil
			local anchor = (agent.cwd or "") .. "\0" .. (agent.home or "") .. "\0" .. (source or "")
			local hit = used[anchor] or (if dynamic then nil else which_cache[anchor])
			if hit == nil then
				hit = display(agent.cwd or "", agent.home, reg, fs, roots, marker_path,
					if runtime then folder_resolver(now, awaiting) else nil)
			end
			if hit == UNKNOWN or (fs and fs.misses ~= misses) then
				if uncertain == nil then uncertain = {} end
				uncertain[agent.pane] = true
			end
			spheres[agent.pane] = hit
			used[anchor] = hit
		end
	end
	for anchor, hit in used do if hit == UNKNOWN then used[anchor] = nil end end
	which_cache = used
	return { spheres = spheres, uncertain = uncertain, local_panes = locals, spheres_file = key, home = home, reg = reg, fs = fs,
		roots = roots, real = runtime, dynamic = dynamic, now = now, paths = awaiting, markers = markers }, io, spheres_file_changed
end

-- Poll-owned directories use the exact spheres file already read by poll.
function Membership.folders(snapshot: any, places: { any }, background: { any }, anchor: (string) -> string?, repos: { any }?)
	local out: { [string]: { string } } = {}
	local used: { [string]: FolderHit } = {}
	local marker_path = if snapshot.real then marker_resolver(snapshot.now, snapshot.markers) else nil
	for _, rows in { places, background, repos or {} } do
		for _, row in rows do
			local cwd = row.cwd or row.c
			if type(cwd) == "string" and out[cwd] == nil then
				local hit = if snapshot.dynamic then nil else folder_cache[cwd]
				local source = if snapshot.dynamic or #snapshot.reg.spheres == 0 then nil
					else Spheres.checkout_source(aliases.values[cwd] or cwd, snapshot.fs, snapshot.reg.home, snapshot.roots,
						if snapshot.real then folder_resolver(snapshot.now, snapshot.paths) else nil)
				if hit and hit.source ~= source then hit = nil end
				local counterpart = if hit then hit.counterpart else anchor(cwd)
				if snapshot.real then
					collect(snapshot.reg, cwd, snapshot.now, snapshot.paths)
					collect(snapshot.reg, counterpart, snapshot.now, snapshot.paths)
				end
				if hit then
					out[cwd] = hit.names
				else
					out[cwd] = display(cwd, counterpart, snapshot.reg, snapshot.fs, snapshot.roots, marker_path,
						if snapshot.real then folder_resolver(snapshot.now, snapshot.paths) else nil)
				end
				if not snapshot.dynamic and out[cwd] ~= UNKNOWN then used[cwd] = hit or { names = out[cwd], counterpart = counterpart, source = source } end
			end
		end
	end
	if not snapshot.dynamic then folder_cache = used end
	snapshot.folder_spheres = out
	if snapshot.real then
		-- The agents and these folders share one root cache and one probe batch.
		local paths, markers = snapshot.paths, snapshot.markers
		snapshot.paths, snapshot.markers = {}, {}
		Store.refresh_paths(runtime_io, aliases, paths, false, aliases_changed)
		Store.refresh_paths(runtime_io, marker_aliases, markers, true)
	end
end

-- Whether a look at a link has still to end, one that another call began too.
function Membership.waiting(): boolean
	return next(aliases.pending) ~= nil or next(marker_aliases.pending) ~= nil
end

return Membership
