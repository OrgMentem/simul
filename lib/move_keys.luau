-- Move only path data that Simul owns. Destination keys belong to their
-- existing owners; a conflict leaves both values alone.
-- Spheres also moves its own Kit choices. Load Simul-only modules at their use sites.
local Kv = require("./kv")
local Packed = require("./packed")
local Keys = table.clone(require("./move_paths"))
local require = require("./once")(function(path: string): any return (require(path)) end)

local function conflict(issues, key, dest)
	table.insert(issues, { id = key .. ":" .. dest, file = dest, kind = "state", why = "The destination already has " .. key })
end

local function rekey(values, from, to, issues, key, item, move_key)
	local out
	move_key = move_key or Keys.path
	for old, value in values do
		local dest, file = move_key(old, from, to)
		if dest == nil then continue end
		if values[dest] ~= nil or (out and out[dest] ~= nil) then conflict(issues, key, file or dest); continue end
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

local function project(api, dir, move)
	local Simul = require("./simul")
	local function disk(path)
		local old = move and Keys.path(path, move.to, move.from)
		return if old and api.fs.exists(old .. "/.git") then old else path
	end
	return Simul.project(dir, function(path) return api.fs.exists(disk(path) .. "/.git") end, function(path)
		local ok, text = pcall(api.fs.read, disk(path) .. "/.git", 4096)
		return if ok then text else nil
	end)
end

-- A project's image can be stored as `~/…` (lib/contracts.luau
-- `logo_path`): the full path, and the value after the move, short again when
-- it was and still can be.
local function image_full(api, value)
	local home = if api.getenv ~= nil then api.getenv("HOME") else nil
	return if type(home) == "string" and type(value) == "string" and value:sub(1, 2) == "~/" then home .. value:sub(2) else value, home
end
local function image_moved(api, value, r)
	local full, home = image_full(api, value)
	local to = Keys.path(full, r.from, r.to)
	return if to ~= nil and full ~= value and to:sub(1, #home + 1) == home .. "/" then "~" .. to:sub(#home + 1) else to
end

local FIELDS = { "primary", "logos", "pins", "colors", "display_names", "mark_kinds", "mark_icons" }

-- A repository's disambiguated key starts with its original name and an
-- opening parenthesis. A literal name can reserve that key too.
local function family(name)
	return name:match("^(.-) %(") or name
end

local function scoped_rows(api, r, fields)
	local candidates, names, rows = r.project_rows or {}, {}, {}
	local has_source = false
	for _, row in candidates do if Keys.canon(row.cwd) == Keys.canon(r.from) then has_source = true; break end end
	if not has_source and type(r.project) == "string" then
		candidates = Kv.shallow(candidates)
		table.insert(candidates, { cwd = r.from, name = r.project, fixed = #(r.agents or {}) > 0 })
	end
	-- A roster can still list the former checkout just after a move. If
	-- the destination does not exist, no row under it owns a rebase key.
	local destination_exists
	local function eligible(row)
		if not Keys.under(row.cwd, r.to) then return true end
		if destination_exists == nil then destination_exists = api.fs.exists(r.to .. "/.") end
		return destination_exists
	end
	for _, field in { "primary", "logos" } do
		for name, value in fields[field] or {} do
			if Keys.under(if field == "logos" then image_full(api, value) else value, r.from) then names[family(name)] = true end
		end
	end
	for _, row in candidates do
		if not eligible(row) then continue end
		if Keys.under(row.cwd, r.from) or Keys.under(row.cwd, r.to) then
			local base = project(api, row.cwd)
			local dest = Keys.path(row.cwd, r.from, r.to)
			names[family(row.name)], names[family(base)] = true, true
			if dest then names[family(project(api, dest, r))] = true end
		end
	end
	for _, row in candidates do
		if eligible(row) and names[family(row.name)] then
			table.insert(rows, { cwd = Keys.canon(row.cwd), name = row.name, fixed = row.fixed == true })
		end
	end
	table.sort(rows, function(a, b)
		if a.cwd ~= b.cwd then return a.cwd < b.cwd end
		if a.name ~= b.name then return a.name < b.name end
		return a.fixed and not b.fixed
	end)
	local n = 0
	for _, row in rows do
		if n == 0 or rows[n].cwd ~= row.cwd then n += 1; rows[n] = row end
	end
	for i = #rows, n + 1, -1 do rows[i] = nil end
	return rows
end

function Keys.capture(api, r)
	local settings = api.kv.get("settings") or {}
	local fields = {}
	for _, name in FIELDS do
		if type(settings[name]) == "table" then fields[name] = settings[name] end
	end
	return { rows = scoped_rows(api, r, fields), fields = fields }
end

-- Assign all new names in one pass before using any of them as a settings key.
local function names_after(api, r, rows)
	local Model = require("./model")
	local names, repos, anchors = {}, {}, {}
	for _, row in rows do
		local dest = Keys.path(row.cwd, r.from, r.to)
		local cwd = dest or row.cwd
		local base = if row.fixed and not dest then row.name else project(api, cwd)
		if row.fixed then
			names[cwd] = base
			table.insert(anchors, { cwd = cwd, project = base })
		else
			table.insert(repos, { c = cwd, n = base })
		end
	end
	local macos = api.runtime and api.runtime.os == "macos"
	for _, row in Model.named_repos({ agents = anchors }, repos, macos) do names[row.c] = row.n end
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
			local path = if field == "primary" then Keys.path(value, r.from, r.to) elseif field == "logos" then image_moved(api, value, r) else nil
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

-- kit_model.seen_key keeps the item kind and name (one file can hold several
-- servers). notice_key keeps the line. Stack suggestions have no path.
local function fault_key(old, path_fn, from, to)
	if type(old) ~= "string" or old:sub(1, 6) == "stack\t" then return nil end
	local prefix, path, suffix
	if old:sub(1, 7) == "secret\t" then
		prefix, path, suffix = old:match("^(secret\t)(/.*)(\t%d+)$")
	else
		prefix, path = old:match("^([^\t]+\t.-\t)(/.*)$")
	end
	local dest = path_fn(path, from, to)
	if dest then return prefix .. dest .. (suffix or ""), dest end
end

local function literal_path(path, from, to)
	if type(path) == "string" and (path == from or path:sub(1, #from + 1) == from .. "/") then
		return to .. path:sub(#from + 1)
	end
	return nil
end

local function kit_mover(fault, macos)
	local path_fn = if macos then Keys.path else literal_path
	if not fault then return path_fn end
	return function(key, from, to) return fault_key(key, path_fn, from, to) end
end

local function alternate(path)
	if type(path) ~= "string" then return nil end
	local short = Keys.canon(path)
	if short ~= path then return short end
	if path:sub(1, 4) ~= "/tmp" and path:sub(1, 4) ~= "/var" then return nil end
	local full = "/private" .. path
	return if Keys.canon(full) == path then full else nil
end

-- A Mac scan keeps the first spelling of a bundle. Write a new stamp and its Undo
-- to the existing key, even when the order of the bundles changed that spelling.
function Keys.kit_stored(records, fault, key, macos)
	if not macos or rawget(records, key) ~= nil then return key end
	local other = if fault then fault_key(key, alternate) else alternate(key)
	return if other and rawget(records, other) ~= nil then other else key
end

function Keys.kit_view(records, fault, macos)
	if not macos or next(records) == nil then return records end
	-- Only reads see the other spelling. Iteration, eviction and writes still see each choice once.
	return setmetatable(Kv.shallow(records), { __index = function(t, key)
		return rawget(t, Keys.kit_stored(t, fault, key, true))
	end })
end

-- Only older saved Undo records lack a choice id. For those, follow the newest
-- departure from each folder, stopping at a choice left behind by a conflict.
-- The move view lists completed moves newest first, then there may be one
-- more in progress that has already moved the keys.
function Keys.kit_undo(view, fault, records, key, applied, macos)
	local move_key = kit_mover(fault, macos)
	local moves = view.records or {}
	local function follow(r)
		if not (r and r.disk and r.disk.outcome == "success") then return false end
		local dest = move_key(key, r.from, (r.plan and r.plan.to) or r.to)
		if not dest then return false end
		key = Keys.kit_stored(records, fault, dest, macos)
		return true
	end
	if not follow(view.active) then
		for i, move in moves do
			if not follow(move) then continue end
			for j = i - 1, 1, -1 do
				if records[key] ~= nil then break end
				follow(moves[j])
			end
			if records[key] == nil then follow(view.active) end
			break
		end
	end
	if records[key] ~= nil and (applied == nil or records[key] == applied) then return key end
end

function Keys.kit(api, r)
	local issues = {}
	-- Store the physical destination. The next scan may list its short Mac spelling first.
	local to = (r.plan and r.plan.to) or r.to
	local macos = api.runtime and api.runtime.os == "macos"
	for _, key in { "kit_reviewed_v1", "kit_faults_left_v1" } do
		local records = Packed.raw(api, key)
		if type(records) ~= "table" then continue end
		local fault = key == "kit_faults_left_v1"
		local move_key = kit_mover(fault, macos)
		local moved = rekey(Keys.kit_view(records, fault, macos), r.from, to, issues, "a Kit review choice", nil, move_key)
		if moved then
			-- Older records have only the stamp. Move any identity with it.
			local ids = records["~ids"]
			if type(ids) == "table" then
				local next_ids = { serial = tonumber(ids.serial) or 0 }
				for old in records do
					local id = ids[old]
					if old == "~ids" or type(id) ~= "number" then continue end
					local dest = if moved[old] == nil then move_key(old, r.from, to) else old
					next_ids[dest] = id
				end
				moved["~ids"] = next_ids
			end
			Kv.shared(api, key, moved)
		end
	end
	return issues
end

function Keys.apply(api, r)
	local C = require("./contracts")
	local issues = Keys.kit(api, r)
	for _, key in { C.RUN_CMDS_KEY, C.RUN_PINS_KEY, "probe_history_v1", "probes_v1", "settings" } do
		-- A lost write of this window goes back first (Packed.raw, the read of a
		-- writer): the rekey builds on it. The probe keys may be packed
		-- (lib/packed.luau). A read that raises ends the step, so that it runs
		-- again.
		local packed = key == "probe_history_v1" or key == "probes_v1"
		local raw
		if packed then
			raw = Packed.read(api, key)
		else
			raw = Packed.raw(api, key)
		end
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
		if next_value then Kv.shared(api, key, if packed then Packed.pack(api, next_value) else next_value) end
	end
	return issues
end

function Keys.request_probes(api, r)
	local stored, why = Kv.change(api, "probe_requests", function(raw)
		local requests = raw or {}
		requests[r.to] = os.time()
		return requests
	end)
	if not stored then error(why, 0) end
	api.timer(0, require("./move_messages").probes)
end

-- Owner-only. Write and replace the window's cached copy in one callback.
function Keys.places(api, window, from, to)
	local Places = require("./places")
	local key = require("./contracts").places_key(window)
	local read, raw = Kv.fresh(api, key)
	if not read then error(raw, 0) end
	local memory = Places.read_memory(raw)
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
