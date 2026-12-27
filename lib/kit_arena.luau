--!nonstrict
local Kit = require("./kit_state")
local View = require("./kit_view")
local Presence = require("./spheres_presence")
local Keys = require("./kit_keys")
local C = require("./contracts")
local Spheres = require("./spheres")
local Store = require("./spheres_file")
local Simul = require("./simul")
local require = require("./once")(function(path: string): any return (require(path)) end)
local Arena = {}
local HELP = "https://orgmentem.github.io/simul/install/#install-spheres"
-- Spheres answered "ready" in this VM. An install or update of Spheres
-- reloads every plugin, so the answer holds until the VM ends: later visits
-- open Kit at once and check Spheres beside it.
local ready = false

local function start_probes(roster)
	local ok, raw = pcall(require("./packed").cached, tern, "probes_v1")
	if not ok or type(raw) ~= "table" or raw.schema ~= 1 or type(raw.projects) ~= "table" or not next(raw.projects) then return nil end
	local list, snapshot = roster.list, roster.project_spheres
	local home = list and list.focus_home or Store.home(tern.getenv)
	local reg = snapshot and snapshot.reg or Spheres.read(list and list.focus_spheres_file, home)
	if #reg.spheres == 0 then return nil end
	local memberships = snapshot and snapshot.folders or list and list.folder_spheres
	local newest, roots, chosen = {}, {}, {}
	-- A sphere counts only the projects measured with its newest omp: another omp has another prompt and
	-- other tools, so an older start says nothing about a session now. A probe with no version is the oldest.
	local function by_omp(a, b) return Simul.version_compare(a.omp or "0.0.0", b.omp or "0.0.0") end
	local canonical
	for cwd, probe in raw.projects do
		if type(cwd) ~= "string" or type(probe) ~= "table" or type(probe.at) ~= "number"
			or probe.ok ~= true or probe.busy or type(probe.total) ~= "number" then continue end
		local path = Spheres.place_key(cwd)
		local previous = newest[path]
		if not previous or probe.at > previous.at or (probe.at == previous.at and cwd == path) then newest[path] = probe end
	end
	for path, probe in newest do
		local sphere = memberships and memberships[path]
		local name
		if sphere then
			name = sphere[1]
		else
			canonical = canonical or Spheres.canonical(reg, Spheres.place_key)
			local facts = Spheres.project_facts(path, nil, require("./mount_fs").of(tern), canonical, roots)
			name = Spheres.which(facts, canonical, home).display
		end
		if not name then continue end
		local prior_path = chosen[name]
		local prior = newest[prior_path]
		local order = if prior then by_omp(probe, prior) else 1
		if order > 0 or (order == 0 and (probe.total > prior.total or (probe.total == prior.total and (probe.at > prior.at
			or (probe.at == prior.at and path < prior_path))))) then chosen[name] = path end
	end
	if not next(chosen) then return nil end
	for sphere, path in chosen do
		local probe = newest[path]
		local baseline = probe.baseline
		-- Denies can make a project start below the empty-folder baseline.
		chosen[sphere] = { startTokens = probe.total, baseTokens = if type(baseline) == "number" and baseline <= probe.total then baseline else nil }
	end
	return chosen
end

function Arena.active(ui)
	return ui.view == "projects" and ui.arena_kit == true and ui.page == nil
end

function Arena.init(roster, saved, frame, ask)
	return Kit.init(roster.ui, tern, saved, {
		render = function() pcall(function() roster.cx:render() end) end,
		focus = function(path) frame(roster, nil, path) end,
		reveal = function(path, edge) frame(roster, { path }, nil, edge or "nearest") end,
		open = function(target) roster.cx:open(target) end,
		copy = function(text) roster.cx:copy(text) end,
		read_only = function()
			local view = require("./spheres_editor").view({ settings = roster.settings, roots_env = tern.getenv("SIMUL_ROOTS") })
			return require("./spheres_mode").reason(view) ~= nil
		end,
		check_write = function(done) Presence.check(tern, done) end,
		policy_changed = Store.forget_text,
		budget = function() return tostring(C.budget(roster.settings) or "off") end,
		start_probes = function() return start_probes(roster) end,
		projects = function()
			local paths, seen = {}, {}
			if not roster.list then return paths end
			-- The same primary folder as each project page. The New agent
			-- form would also offer roots that hold an entire sphere.
			local Page = require("./v_page")
			-- Kit includes projects outside Focus, with the names Projects assigned before filtering.
			local repos = if roster.repo_names then roster.repo_names.named else roster.repo_projects
			for _, project in require("./model").projects(roster.list, os.time(), repos) do
				local path = Page.primary(roster, project)
				if path and not seen[path] then
					seen[path] = true
					table.insert(paths, path)
				end
			end
			return paths
		end,
		-- Kit's ten-second tick goes into the perf summary as `cb.kit.tick`.
		timed = function(name, fn, ...)
			local Perf = require("./perf")
			if Perf.shared then return Perf.call(Perf.shared, name, fn, ...) end
			return fn(...)
		end,
		save = function() return pcall(function() roster.cx:save() end) end,
		ask = ask,
		-- The Kit folder's setup rows live in Settings › Projects › Kit (lib/kit_settings.luau).
		folder_settings = true,
	})
end

-- One Spheres check at a time; a newer one or leaving Kit drops the answer.
-- It installs this Simul's Spheres when that is absent or older
-- (Presence.ensure), but not once the request is stale or Kit is not shown.
local function check(st, ui)
	local request = {}
	st.presence_pending = request
	Presence.ensure(tern, function(status)
		if st.presence_pending ~= request then return end
		st.presence_pending, st.status = nil, status
		ready = status == "ready"
		if not Arena.active(ui) then return end
		if status == "ready" then st.install_error = nil; Kit.open(st, st.entry_sphere)
		elseif st.active then
			-- The early open was wrong: back to the page that says what Spheres needs.
			-- A form asked for from Settings waits for Spheres, as it did before the open.
			local asked = st.queued
			Kit.leave(st)
			Kit.enter(st)
			st.queued = asked
		end
		st.entry_sphere = nil
		st.callbacks.render()
	end, { live = function() return st.presence_pending == request and Arena.active(ui) end })
end

function Arena.select(roster, saved, frame, ask, sphere)
	local ui = roster.ui
	local st = Arena.init(roster, saved, frame, ask)
	st.callbacks.ask = ask
	ui.arena_kit = true
	Kit.enter(st)
	if st.active then Kit.open(st, sphere); return end
	if sphere then st.entry_sphere = sphere end
	if st.presence_pending then
		return
	end
	if ready then
		st.status, st.entry_sphere = "ready", nil
		Kit.open(st, sphere)
	else
		st.status = nil
	end
	check(st, ui)
end

function Arena.leave(ui, remember)
	local st = Kit.get(ui)
	if st then st.presence_pending, st.entry_sphere, st.install_error = nil, nil, nil; Kit.leave(st) end
	if not remember then ui.arena_kit = nil end
end

function Arena.save(ui) return Kit.save(Kit.get(ui)) end
-- Whether Kit holds typed text that `save` does not: a pasted source.
function Arena.unsaved(ui): boolean
	local st = Kit.get(ui)
	return st ~= nil and next(st.drafts) ~= nil
end

function Arena.resized(ui)
	local st = Kit.get(ui)
	if st then Kit.resized(st) end
end

function Arena.body(ui, cx)
	local st = Kit.get(ui)
	return if st then View.body(st, st.status, cx) else nil
end

function Arena.layer(ui)
	local st = Kit.get(ui)
	return View.sheet(st)
end

function Arena.event(roster, ev)
	if not Arena.active(roster.ui) or roster.ui.sheet then return false end
	local st = Kit.get(roster.ui)
	-- Edit spheres is the roster's page (roster.luau `perform`).
	if ev.ev == "action" and ev.act == "kit-new-sphere" then return false end
	if ev.ev == "action" and ev.act == "kit-help" then roster.cx:open(HELP); return true end
	if ev.ev == "action" and (ev.act == "kit-recheck" or ev.act == "kit-spheres-install") then
		if st and not st.active and not st.presence_pending then
			st.install_error = nil
			if ev.act == "kit-recheck" then
				check(st, roster.ui)
			else
				local request = {}
				st.presence_pending = request
				Presence.install(tern, function(err)
					if st.presence_pending ~= request then return end
					if not err then return check(st, roster.ui) end
					st.presence_pending, st.install_error, st.install_fails = nil, err, (st.install_fails or 0) + 1
					st.callbacks.render()
				end)
			end
			st.callbacks.render()
		end
		return true
	end
	return Kit.event(st, ev)
end

function Arena.key(ui, key)
	if not Arena.active(ui) or ui.sheet then return false end
	return Kit.key(Kit.get(ui), key, Keys.command(key))
end

return Arena
