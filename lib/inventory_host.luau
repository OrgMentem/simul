--!nonstrict
local Inventory = require("./inventory")
local Window = require("./inventory_window")
local Kv = require("./kv")
local Host = {}
local DISCOVERY = "project_discovery_v1"
local EMPTY = { v = Inventory.VERSION, host = "local", rows = {}, repos = {}, gaps = { "Project inventory has not finished" } }
local states = setmetatable({}, { __mode = "k" })
local pending
local cached = {}
-- The last whole scan of any view, or false when there is none.
local newest

-- What a view shows until its first scan ends: the newest whole scan here, or
-- the one the worker saved before a reload. A saved pane counts only while Tern
-- still has it.
local function last_known(api, home)
	if newest == nil then
		newest = false
		local dir = api.getenv("XDG_CACHE_HOME")
		if not dir or dir == "" then dir = home .. "/.cache" end
		local ok, saved = pcall(function()
			return api.json.decode(api.fs.read(dir .. "/simul/project-inventory-last.json", 2000000))
		end)
		if ok and type(saved) == "table" and saved.v == Inventory.VERSION and type(saved.rows) == "table"
			and type(saved.repos) == "table" and saved.at then newest = saved end
	end
	if not newest then return nil end
	local open = {}
	for _, p in (Inventory.panes(api)) do
		if p.state ~= "exited" then open[p.pane] = true end
	end
	local snapshot = table.clone(newest)
	snapshot.rows = {}
	for i, row in newest.rows do
		if row.panes then
			row = table.clone(row)
			local panes = {}
			for _, p in row.panes do if open[p.pane] then table.insert(panes, p) end end
			row.panes = panes
		end
		snapshot.rows[i] = row
	end
	return snapshot
end

function Host.discovery(api)
	local ok, value = pcall(api.kv.get, DISCOVERY)
	return if ok and (value == "off" or value == "7" or value == "30") then value else Inventory.DEFAULT
end

function Host.set_discovery(api, value)
	if value ~= "off" and value ~= "7" and value ~= "30" then return end
	Kv.shared(api, DISCOVERY, value)
end

function Host.invalidate(ui, deep)
	local state = states[ui]
	if not state then return end
	state.key, state.deep = nil, deep or state.deep
	-- The next scan alone rereads what the worker cached; later passes reuse it.
	state.force, state.fresh = true, deep or state.fresh
end

local function start(api, home, req, key)
	local bun = "bun"
	for _, exe in { home .. "/.bun/bin/bun", home .. "/.local/bin/bun", "/opt/homebrew/bin/bun", "/usr/local/bin/bun" } do
		if api.fs.exists(exe) then bun = exe; break end
	end
	local scan = {}
	pending = scan
	local function finish(snapshot)
		if pending ~= scan then return end
		pending = nil
		local at = api.now()
		local next_scan = at + 20000
		if snapshot then
			-- A pass that stopped early goes on soon from the worker's cache; one
			-- that could not save it would only repeat itself.
			if #Inventory.lasting(snapshot.gaps) == #snapshot.gaps then newest = snapshot
			elseif not table.find(snapshot.gaps, "Project inventory cache") then next_scan = at + 3000 end
		else
			local old = cached[key]
			snapshot = table.clone(old and old.snapshot or last_known(api, home) or EMPTY)
			snapshot.gaps = { "Project inventory scan failed" }
			next_scan = at + 5000
		end
		cached[key] = { snapshot = snapshot, next = next_scan }
		for old_key, old in cached do
			if at - old.next > 40000 then cached[old_key] = nil end
		end
		for _, state in states do
			if state.key and state.wake then state.wake() end
		end
	end
	local ok = pcall(function()
		local env = {}
		for _, key in { "PI_CONFIG_DIR", "PI_CODING_AGENT_DIR", "OMP_PROFILE", "PI_PROFILE", "XDG_DATA_HOME", "XDG_CACHE_HOME", "OMP_SESSION_DIRS" } do
			env[key] = api.getenv(key)
		end
		api.process.run({ bun, api.plugin.dir .. "/tools/project-inventory.ts" }, {
			stdin = api.json.encode(req), env = env, timeout_ms = if req.deep then 7000 else 4000,
		}, function(result)
			if result.status == 0 then
				local decoded, snapshot = pcall(api.json.decode, result.stdout)
				if decoded and type(snapshot) == "table" and snapshot.v == Inventory.VERSION then finish(snapshot); return end
			end
			finish(nil)
		end)
	end)
	if not ok then
		-- Do not recursively render while a block is asking for its first result.
		api.timer(0, function() finish(nil) end)
	end
end

function Host.read(api, ctx, reg, home, text)
	local ui, now = ctx.ui, ctx.now_ms
	local state = states[ui]
	if not state then state = {}; states[ui] = state end
	state.wake = ctx.inventory_wake
	local spec_changed = state.text ~= text or state.home ~= home or state.roots_env ~= ctx.roots_env or state.seed ~= ctx.settings.project_root
	spec_changed = spec_changed or state.selected ~= ctx.inventory_selected
	if spec_changed or not state.key then
		local fixed, roots = Inventory.request(reg, home)
		if ctx.inventory_selected then
			table.insert(fixed, { path = ctx.inventory_selected, explicit = true })
		end
		-- The key names only what the scan reads, so an edit that keeps the
		-- scanned folders (a Hide, a bundle) projects the cached rows again.
		-- A callback never installs rows into a view; the next read must match
		-- its key.
		state.key = api.json.encode({ home, fixed, roots, state.deep or false })
		state.text, state.home, state.roots_env, state.seed = text, home, ctx.roots_env, ctx.settings.project_root
		state.selected = ctx.inventory_selected
		state.reg, state.fixed, state.roots = reg, fixed, roots
	end
	local key = state.key
	local cache = cached[key]
	if not ctx.inventory_fenced and not pending and (state.force or not cache or now >= cache.next) then
		state.force = nil
		local panes, gaps = Inventory.panes(api)
		Window.merge(api, panes, if state.deep then 16 else 5)
		pcall(Kv.shared, api, Window.REQUEST, now)
		start(api, home, { v = Inventory.VERSION, fixed = state.fixed, roots = state.roots, panes = panes, gaps = gaps, deep = state.deep, fresh = state.fresh }, key)
		state.fresh = nil
	end
	local snapshot = cache and cache.snapshot
	if not snapshot and not state.last then state.last = last_known(api, home) end
	if snapshot then
		state.last = snapshot
	elseif state.last then
		-- A new view or request (a placement, a projects folder) keeps the last
		-- rows until its own scan arrives. The gap keeps edits asking meanwhile.
		if state.waiting_for ~= state.last then
			state.waiting = table.clone(state.last)
			state.waiting.gaps, state.waiting_for = EMPTY.gaps, state.last
		end
		snapshot = state.waiting
	else
		snapshot = EMPTY
	end
	-- Git and session times are epoch seconds. Only scan deadlines use the monotonic clock.
	local seconds = os.time()
	local period = ctx.settings.discovery or "off"
	if state.snapshot ~= snapshot or state.period ~= period or state.applied_reg ~= state.reg or (state.expiry and seconds >= state.expiry) then
		state.snapshot, state.period, state.applied_reg = snapshot, period, state.reg
		local cards, paths, history, expiry = Inventory.project(snapshot, state.reg, home, period, seconds)
		-- Placements and folder auto-adds are policy evidence even before a scan
		-- arrives, or if the worker cannot open a folder.
		for _, fixed in state.fixed do
			if not paths[fixed.path] then paths[fixed.path] = {} end
		end
		state.cards, state.paths, state.history, state.expiry = cards, paths, history, expiry
	end
	return state.cards, state.paths, { host = snapshot.host, at = snapshot.at, gaps = snapshot.gaps,
		history = state.history, pending = cache == nil and pending ~= nil,
		-- No scan has answered yet: the lack of a project says nothing.
		unread = snapshot.at == nil }
end

return Host
