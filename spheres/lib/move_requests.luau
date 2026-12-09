-- One record per tap. Its directory names its state. Publish the new state
-- before retiring the old file; a reader always takes the furthest complete state.
local Requests = {}
local Kv = require("./kv")
local VIEW = "folder_moves_v1"
local LEGACY = "folder_move_request_v1"
local writer, serial = nil, 0
local function dir(api) return api.plugin.data .. "/move-requests-v1" end
local function entries(api, path) return if api.fs.exists(path) then api.fs.list(path) else {} end
local function slot(name) return name:match("^%d+%-%d+%-%x+%-%x+%-(%d+)$") end
local function key(api, token)
	return if slot(token) or (#token == 68 and token:match("^old%-%x+$")) then token else "old-" .. api.sha256(token)
end
local function remove(api, file) if api.fs.exists(file) then api.fs.remove(file) end end

local function read(api, file, size)
	if not api.fs.exists(file) then return nil end
	-- A revision adds a CLI result to the original action. Tern checks file size
	-- before allocation and does not follow a final symlink on a bounded read.
	local original = tonumber(slot(file:match("([^/]+)$"))) or 0
	local ok, raw = pcall(api.fs.read, file, size or original + 16 * 1024 * 1024)
	if not ok then
		if not api.fs.exists(file) then return nil end
		error(raw, 0)
	end
	if not size then
		local length, text = raw:match("^(%d+)\n(.*)$")
		if not text or #text ~= tonumber(length) then return nil end
		raw = text
	elseif #raw ~= size then return nil end
	return api.json.decode(raw)
end

local function publish(api, root, state, name, text)
	local folder = root .. "/" .. state
	api.fs.mkdir(folder)
	api.fs.write(folder .. "/" .. name, #text .. "\n" .. text)
end

function Requests.identity(record)
	if not record then return nil end
	local id = record.id or record.move_id
	-- Older finished receipts have no generation. Their execution ID is immutable.
	return id, record.generation or id
end

function Requests.matches(record, request)
	local id, generation = Requests.identity(record)
	if not id or request.id ~= id then return false end
	if request.revision then
		return record.revision == request.revision and (not request.generation or request.generation == generation)
	end
	return request.generation == generation
end

local function capture(api, r, view)
	if not r.id then return r end
	view = view or Requests.upgrade(api, api.kv.get(VIEW) or {})
	local sheet = view.sheet
	if r.op == "kit-adoption" then
		local a = Requests.matches(sheet, r) and sheet.plan and sheet.plan.adoption
		if a and a.id == r.adoption_id and not r.adoption then r.adoption = { project = sheet.from, source = a.source } end
	end
	local recovery = r.op == "rollback-retry" or r.op == "recover-confirm"
	local function matches(row)
		if not row or row.resume_request then return false end
		if recovery then return row.id == r.id and Requests.matches(view.recovery, r) end
		return Requests.matches(row, r) or (r.op == "retry" and not r.generation and not r.revision and row.id == r.id)
	end
	local parked = api.kv.get("folder_move_parked_v1")
	local matched = if matches(sheet) then sheet elseif matches(view.active) then view.active elseif matches(parked) then parked else nil
	if not matched then
		for _, row in view.records or {} do if matches(row) then matched = row; break end end
	end
	if matched and matched.plan and not r.target then
		for _, row in matched.failed or {} do if row.id == r.change then r.label = row.label; break end end
		r.target = { plan = matched.plan.id, from = matched.from, to = matched.to, project = matched.project,
			outcome = matched.disk and matched.disk.outcome }
		if r.op == "rollback-retry" then r.target.rollback = matched.disk and matched.disk.rollback
		elseif r.op == "recover-confirm" then r.target.confirmation = matched.disk and matched.disk.recovery and matched.disk.recovery.confirmation end
	end
	if not r.project then r.project = (matched or r.ctx or {}).project end
	return r
end

function Requests.put(api, action)
	local r = capture(api, Kv.shallow(action))
	writer = writer or api.sha256(tostring({}) .. tostring(api.now()) .. tostring(math.random())):sub(1, 32)
	serial += 1
	local base = string.format("%010d-%017.0f-%s-%08x", os.time(), api.now() * 1000, writer, serial)
	if r.op == "open" and not r.id then r.id = base end
	r.state, r.binding_version = "queued", 1
	local text, root = api.json.encode(r), dir(api)
	local token = base .. "-" .. #text
	api.fs.mkdir(root)
	api.fs.write(root .. "/" .. token, text)
	return token
end

local function stored(api, root, name, old)
	for _, phase in { "archive", "rejected", "done", "writing", "running" } do
		local r = read(api, root .. "/" .. phase .. "/" .. name)
		if r then r.token = name; return r end
	end
	local size = slot(name)
	if size then
		local r = read(api, root .. "/" .. name, tonumber(size))
		if r then r.token, r.state = name, "queued" end
		return r
	end
	if old == nil then old = api.kv.get(LEGACY) end
	if old and key(api, old.token) == name then
		local r = Kv.shallow(old)
		r.token, r.state = name, "queued"
		return r, old.token
	end
end

local function outstanding(api, old)
	local root, names = dir(api), {}
	if old then names[key(api, old.token)] = true end
	for _, name in entries(api, root) do if slot(name) then names[name] = true end end
	for _, name in entries(api, root .. "/running") do names[name] = true end
	return root, names
end

local function consent(r)
	return r.op == "confirm" or r.op == "wait"
end

local function same_consent(sheet, r)
	return sheet and sheet.generation == r.generation and type(sheet.digest) == "string"
		and sheet.digest ~= "" and sheet.digest == r.digest
end

local function old_consent_id(api, view, sheet)
	local old = api.kv.get(LEGACY)
	local root, names = outstanding(api, old)
	local first, id
	for name in names do
		local r, legacy = stored(api, root, name, old)
		if not r or r.binding_version or (r.state ~= "queued" and r.state ~= "running")
			or not consent(r) or not same_consent(sheet, r) then continue end
		local candidate = r.id or (legacy and r.token)
		if not candidate or candidate == Requests.identity(view.active) then continue end
		local in_use
		for _, row in view.records or {} do
			if candidate == row.id then in_use = true; break end
		end
		if in_use then continue end
		if sheet.consent_token == name then return candidate end
		if not first or name < first then first, id = name, candidate end
	end
	return id
end

-- The phone and the elected window read the same upgrade. Only the window
-- persists it, after native discovery. Preserve the generations: a saved
-- cancel is keyed by generation. Never assign new IDs to native receipts.
function Requests.upgrade(api, view)
	local active, sheet = view.active, view.sheet
	local wait = active and active.phase == "waiting" and not Requests.identity(active)
	local draft = sheet and sheet.phase == "planned" and not Requests.identity(sheet)
	if not wait and not draft then return view end
	local out = Kv.shallow(view)
	if wait then
		out.active = Kv.shallow(active)
		out.active.move_id = "move-" .. api.sha256(active.generation)
	end
	if draft then
		out.sheet = Kv.shallow(sheet)
		out.sheet.move_id = old_consent_id(api, view, sheet) or "move-" .. api.sha256(sheet.generation)
	end
	return out
end

local function upgrade_action(api, r, legacy, view)
	local sheet = view.sheet
	local ack = legacy and view.received == legacy
	if r.op == "retry" and ack then
		-- 0.363.1 kept the last tap in KV after clearing the active Retry.
		local retry = view.retry
		if not retry or retry.id ~= r.id or retry.change ~= r.change then
			r.state, r.legacy_settled = "done", true
			return r
		elseif retry.attempt then
			r.attempt = { legacy = true, previous_launch = retry.previous_launch, returned = retry.returned }
		end
	elseif ack and not (consent(r) and same_consent(sheet, r)) then
		-- Do not open a new sheet or repeat an acknowledged stop. Consent
		-- can carry on only from its unchanged draft, after pane discovery.
		r.state, r.legacy_settled = "done", true
		return r
	end

	if r.op == "open" then
		r.id = r.id or r.token
	elseif consent(r) then
		if legacy and not r.id and same_consent(sheet, r) then r.id = Requests.identity(sheet) end
	elseif r.op == "cancel" or r.op == "longer" or r.op == "stop-run" or r.op == "maintenance" or r.op == "kit-adoption" then
		-- 0.364.0 supplied a tap's own ID for an id-less draft. These
		-- actions used the preview generation, not that synthetic ID.
		local target = if r.op == "cancel" then view.active or sheet else sheet
		local fallback = slot(r.token) and r.token:match("^(.*)%-%d+$")
		local adoption = target and target.plan and target.plan.adoption
		if target and target.generation == r.generation and ((legacy and not r.id) or (fallback and r.id == fallback))
			and (r.op ~= "kit-adoption" or (adoption and adoption.id == r.adoption_id)) then
			r.id = Requests.identity(target)
		end
	elseif r.id and not r.generation and not r.revision and (r.op == "retry" or r.op == "recover-open" or r.op == "mark") then
		local function matches(row) return row and row.id == r.id and not row.resume_request end
		local target = view.active
		if not matches(target) then target = api.kv.get("folder_move_parked_v1") end
		if not matches(target) then
			target = nil
			for _, row in view.records or {} do if matches(row) then target = row; break end end
		end
		local _, generation = Requests.identity(target)
		r.generation = generation
	end
	return if r.state == "running" then r else capture(api, r, view)
end

local function lookup(api, root, name, view, old)
	local r, legacy = stored(api, root, name, old)
	if not r or r.binding_version or (r.state ~= "queued" and r.state ~= "running") then return r end
	return upgrade_action(api, r, legacy, view or Requests.upgrade(api, api.kv.get(VIEW) or {}))
end

function Requests.get(api, token)
	return lookup(api, dir(api), key(api, token))
end

local function retire(api, root, name, phase)
	remove(api, root .. "/" .. name)
	remove(api, root .. "/writing/" .. name)
	if phase ~= "running" then remove(api, root .. "/running/" .. name) end
	if not slot(name) then
		local old = api.kv.get(LEGACY)
		if old and key(api, old.token) == name then Kv.shared(api, LEGACY, nil) end
	end
end

function Requests.update(api, r, state, reason)
	assert(state == "running" or state == "done" or (state == "rejected" and type(reason) == "string" and reason ~= ""))
	local root, name = dir(api), key(api, r.token)
	local prior = lookup(api, root, name)
	if not prior or prior.state == "rejected" or prior.state == "done" then return prior end
	if prior.state == "queued" and state ~= "running" then Requests.update(api, r, "running") end
	r.state, r.reason, r.binding_version = state, reason, 1
	local text = api.json.encode(if state == "running" then r else {
		token = r.token, id = r.id, generation = r.generation, revision = r.revision, op = r.op, change = r.change,
		state = state, reason = reason, project = r.project, label = r.label,
	})
	if state == "running" and prior.state == "running" then
		-- Tern has no rename. Restore any complete redo image before reusing its slot.
		local redo = read(api, root .. "/writing/" .. name)
		if redo then publish(api, root, "running", name, api.json.encode(redo)) end
		publish(api, root, "writing", name, text)
	end
	publish(api, root, state, name, text)
	retire(api, root, name, state)
	return r
end

function Requests.receive(api, after, view)
	local old = api.kv.get(LEGACY)
	local root, names = outstanding(api, old)
	local first, next_row
	for name in names do
		local r = lookup(api, root, name, view, old)
		if not r then continue end
		if r.state == "done" or r.state == "rejected" then
			if r.legacy_settled then
				publish(api, root, "done", name, api.json.encode({
					token = name, id = r.id, op = r.op, change = r.change, state = "done",
				}))
			end
			retire(api, root, name, r.state)
			continue
		end
		if not first or r.token < first.token then first = r end
		if after and r.token > after and (not next_row or r.token < next_row.token) then next_row = r end
	end
	return next_row or first
end

function Requests.waiting(api)
	local _, names = outstanding(api, api.kv.get(LEGACY))
	return next(names) ~= nil
end

function Requests.pending(api, view)
	local old = api.kv.get(LEGACY)
	local root, names = outstanding(api, old)
	local pending = {}
	for name in names do
		local r = lookup(api, root, name, view, old)
		if not r or (r.state ~= "queued" and r.state ~= "running") then continue end
		if r.id and (r.op == "retry" or r.op == "recover-open" or r.op == "rollback-retry" or r.op == "recover-confirm" or r.op == "retry-resume") then
			local row = pending[r.id] or {}
			row[r.change or r.op] = r.token
			pending[r.id] = row
		end
	end
	return pending
end

function Requests.rejections(api)
	local root, out = dir(api), {}
	for _, name in entries(api, root .. "/rejected") do
		local r = lookup(api, root, name)
		if r and r.state == "rejected" and not r.dismissed then table.insert(out, r) end
	end
	table.sort(out, function(a, b) return a.token < b.token end)
	return out
end

function Requests.dismiss(api, token)
	local root, name = dir(api), key(api, token)
	local r = lookup(api, root, name)
	if not r or r.state ~= "rejected" then return end
	r.dismissed = true
	publish(api, root, "archive", name, api.json.encode(r))
	remove(api, root .. "/rejected/" .. name)
end

return Requests
