-- Move only path data that Simul owns. Destination keys belong to their
-- existing owners; a conflict leaves both values alone.
local Kv = require("./kv")
local C = require("./contracts")
local Model = require("./model")
local Simul = require("../simul")
local Places = require("./places")
local Keys = {}
function Keys.canon(path)
	if type(path) ~= "string" then return path end
	if path == "/private/tmp" or path == "/private/var" or path:sub(1, 13) == "/private/tmp/" or path:sub(1, 13) == "/private/var/" then
		return path:sub(9)
	end
	return path
end

function Keys.under(path, root)
	path, root = Keys.canon(path), Keys.canon(root)
	return type(path) == "string" and type(root) == "string" and string.sub(root, 1, 1) == "/"
		and (path == root or string.sub(path, 1, #root + 1) == root .. "/")
end

function Keys.path(path, from, to)
	if type(to) ~= "string" or string.sub(to, 1, 1) ~= "/" or not Keys.under(path, from) then return nil end
	return to .. string.sub(Keys.canon(path), #Keys.canon(from) + 1)
end

local function conflict(issues, key, dest)
	table.insert(issues, { id = key .. ":" .. dest, file = dest, kind = "state", why = "The destination already has " .. key })
end

local function rekey(values, from, to, issues, key, item)
	local out
	for old, value in values do
		local dest = Keys.path(old, from, to)
		if dest == nil then continue end
		if values[dest] ~= nil or (out and out[dest] ~= nil) then conflict(issues, key, dest); continue end
		out = out or table.clone(values)
		out[old], out[dest] = nil, if item then item(value) else value
	end
	return out
end

local function history(list, from, to)
	local result
	for i, snap in list do
		local items
		for path, n in snap.items do
			local prefix, name = path:match("^(f:)(.*)$")
			local dest = Keys.path(name or path, from, to)
			if dest and prefix then dest = prefix .. dest end
			if dest and snap.items[dest] == nil then
				items = items or table.clone(snap.items)
				items[path], items[dest] = nil, n
			end
		end
		if items then
			result = result or table.clone(list)
			result[i] = table.clone(snap)
			result[i].items = items
		end
	end
	return result or list
end

local function project(api, dir)
	return Simul.project(dir, function(path) return api.fs.exists(path .. "/.git") end, function(path)
		local ok, text = pcall(api.fs.read, path .. "/.git", 4096)
		return if ok then text else nil
	end)
end

local function project_name(api, r)
	local repos, seen = {}, {}
	for _, path in r.projects or {} do
		if type(path) ~= "string" then continue end
		local dir = Keys.path(path, r.from, r.to) or path
		if seen[dir] then continue end
		seen[dir] = true
		table.insert(repos, { n = project(api, dir), c = dir })
	end
	if not seen[r.to] then table.insert(repos, { n = project(api, r.to), c = r.to }) end
	if #r.agents > 0 then return project(api, r.to) end
	for _, repo in Model.named_repos({ agents = {} }, repos) do
		if repo.c == r.to then return repo.n end
	end
	return project(api, r.to)
end

local function settings(api, raw, r, issues)
	local result
	local old_name, new_name = r.project, project_name(api, r)
	local function replace(field, name, dest, value)
		local values = raw[field]
		if name ~= dest and values[dest] ~= nil then conflict(issues, field, dest); return end
		result = result or table.clone(raw)
		if result[field] == values then result[field] = table.clone(values) end
		result[field][name] = nil
		result[field][dest] = value
	end
	for _, field in { "primary", "logos" } do
		for name, path in raw[field] or {} do
			local dest = Keys.path(path, r.from, r.to)
			if dest then replace(field, name, if name == old_name then new_name else name, dest) end
		end
	end
	if type(old_name) == "string" and old_name ~= new_name then
		for _, field in { "pins", "colors", "display_names", "mark_kinds", "mark_icons" } do
			local values = raw[field]
			if type(values) == "table" and values[old_name] ~= nil then replace(field, old_name, new_name, values[old_name]) end
		end
	end
	return result
end

function Keys.apply(api, r)
	local issues = {}
	for _, key in { C.RUN_CMDS_KEY, C.RUN_PINS_KEY, "probe_history_v1", "probes_v1", "settings" } do
		local raw = api.kv.get(key)
		if type(raw) ~= "table" then continue end
		local next_value
		if key == "settings" then
			next_value = settings(api, raw, r, issues)
		elseif key == "probe_history_v1" and type(raw.projects) == "table" then
			local next_projects = rekey(raw.projects, r.from, r.to, issues, key, function(value) return history(value, r.from, r.to) end)
			if next_projects then next_value = table.clone(raw); next_value.projects = next_projects end
		elseif key == "probes_v1" and type(raw.projects) == "table" then
			for path in raw.projects do
				if Keys.under(path, r.from) then
					if not next_value then next_value = table.clone(raw); next_value.projects = table.clone(raw.projects) end
					next_value.projects[path] = nil
				end
			end
		else
			next_value = rekey(raw, r.from, r.to, issues, key)
		end
		if next_value then Kv.shared(api, key, next_value) end
	end
	return issues
end

function Keys.request_probes(api, r)
	local requests = table.clone(api.kv.get("probe_requests") or {})
	requests[r.to] = os.time()
	Kv.shared(api, "probe_requests", requests)
end

-- Owner-only. Write and replace the window's cached copy in one callback.
function Keys.places(api, window, from, to)
	local key = C.places_key(window)
	local memory = Places.read_memory(api.kv.get(key))
	local changed = false
	for id, memo in memory do
		local dir = Keys.path(memo.cwd, from, to)
		if dir then
			memory[id] = { name = memo.name, project = project(api, dir), cwd = dir }
			changed = true
		end
	end
	if changed then Kv.set(api, key, Places.memory_value(memory)) end
	return memory
end

function Keys.view(ui, state, from, to)
	local function field(t, key)
		if t then t[key] = Keys.path(t[key], from, to) or t[key] end
	end
	field(ui, "page_cwd")
	field(ui.page, "cwd")
	field(ui.page, "primary")
	field(ui.sheet, "cwd")
	if ui.sheet then field(ui.sheet.form, "cwd") end
	field(state, "cursor_cwd")
	field(ui, "cursor_cwd")
	if type(ui.checks) == "table" then ui.checks = rekey(ui.checks, from, to, {}, "checks") or ui.checks end
end

return Keys
