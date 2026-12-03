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
		out = out or Kv.shallow(values)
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
				items = items or Kv.shallow(snap.items)
				items[path], items[dest] = nil, n
			end
		end
		if items then
			result = result or Kv.shallow(list)
			result[i] = Kv.shallow(snap)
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

local FIELDS = { "primary", "logos", "pins", "colors", "display_names", "mark_kinds", "mark_icons" }

function Keys.capture(api, r)
	local rows, seen = {}, {}
	for _, row in r.project_rows or {} do
		if seen[row.cwd] then continue end
		seen[row.cwd] = true
		table.insert(rows, { cwd = row.cwd, name = row.name, fixed = row.fixed == true })
	end
	if not seen[r.from] and type(r.project) == "string" then
		table.insert(rows, { cwd = r.from, name = r.project, fixed = #(r.agents or {}) > 0 })
	end
	local settings = api.kv.get("settings") or {}
	local fields = {}
	for _, name in FIELDS do
		if type(settings[name]) == "table" then fields[name] = settings[name] end
	end
	return { rows = rows, fields = fields }
end

-- Assign all new names in one pass before using any of them as a settings key.
local function names_after(api, r, rows)
	local names, repos, anchors = {}, {}, {}
	for _, row in rows do
		local cwd = Keys.path(row.cwd, r.from, r.to) or row.cwd
		local base = project(api, cwd)
		if row.fixed then
			names[cwd] = base
			table.insert(anchors, { cwd = cwd, project = base })
		else
			table.insert(repos, { c = cwd, n = base })
		end
	end
	for _, row in Model.named_repos({ agents = anchors }, repos) do names[row.c] = row.n end
	local first, duplicate, changed, conflicts = {}, {}, {}, {}
	for _, row in rows do
		local name = names[Keys.path(row.cwd, r.from, r.to) or row.cwd]
		if not name then continue end
		if first[name] and first[name] ~= row.name then duplicate[name] = true end
		first[name] = row.name
	end
	for _, row in rows do
		local name = names[Keys.path(row.cwd, r.from, r.to) or row.cwd]
		if name and duplicate[name] then conflicts[row.name] = name
		elseif name ~= row.name then changed[row.name] = name end
	end
	return changed, conflicts, duplicate
end

local function settings(api, raw, r, issues)
	local image = r.key_image or Keys.capture(api, r)
	local names, conflicts, duplicates = names_after(api, r, image.rows)
	for name in duplicates do
		table.insert(issues, { id = "project-name:" .. name, kind = "state", file = r.to,
			why = "More than one project would use the name " .. name })
	end
	local result
	for _, field in FIELDS do
		local expected = image.fields[field] or {}
		local current = raw[field] or {}
		local moves, touched = {}, {}
		for old, value in expected do
			if conflicts[old] then continue end
			local dest = names[old] or old
			local path = if field == "primary" or field == "logos" then Keys.path(value, r.from, r.to) else nil
			if dest ~= old or path then moves[old] = { dest, path or value } end
		end
		local again = true
		while again do
			again = false
			for old, move in moves do
				local dest = move[1]
				if dest ~= old and expected[dest] ~= nil and (not moves[dest] or moves[dest][1] == dest) then
					conflict(issues, field, dest)
					moves[old], again = nil, true
				end
			end
		end
		if next(moves) == nil then continue end
		local desired = Kv.shallow(expected)
		for old, move in moves do desired[old] = nil; touched[old], touched[move[1]] = true, true end
		for _, move in moves do desired[move[1]] = move[2] end
		local initial, finished = true, true
		for key in touched do
			initial = initial and Kv.equal(current[key], expected[key])
			finished = finished and Kv.equal(current[key], desired[key])
		end
		if finished then continue end
		if not initial then
			for key in touched do
				if not Kv.equal(current[key], expected[key]) then conflict(issues, field, key) end
			end
			continue
		end
		local next_field = Kv.shallow(current)
		for key in touched do next_field[key] = desired[key] end
		result = result or Kv.shallow(raw)
		result[field] = next_field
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
			if next_projects then next_value = Kv.shallow(raw); next_value.projects = next_projects end
		elseif key == "probes_v1" and type(raw.projects) == "table" then
			for path in raw.projects do
				if Keys.under(path, r.from) then
					if not next_value then next_value = Kv.shallow(raw); next_value.projects = Kv.shallow(raw.projects) end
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
	local requests = Kv.shallow(api.kv.get("probe_requests") or {})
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
