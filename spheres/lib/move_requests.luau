-- One record per tap. Its directory names its state. Publish the new state
-- before retiring the old file; a reader always takes the furthest complete state.
local Requests = {}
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

local function capture(api, r, view)
	view = view or api.kv.get("folder_moves_v1") or {}
	local current = view.active or view.sheet
	if r.op == "kit-adoption" and not r.adoption_id then r.adoption_id, r.id = r.id, nil end
	if r.op == "kit-adoption" then
		local a = not view.active and current and current.plan and current.plan.adoption
		if a and a.id == r.adoption_id and r.generation == current.generation then
			r.adoption = { project = current.from, source = a.source }
			if a.phase == "undoing" then r.choice = "undo" end
		end
	end
	if not r.id and current and r.op ~= "open" then r.id = current.id or current.move_id end
	local matched = if current and current.id == r.id then current else api.kv.get("folder_move_parked_v1")
	if not matched or matched.id ~= r.id then
		matched = nil
		for _, row in view.records or {} do if row.id == r.id then matched = row; break end end
	end
	if matched and matched.plan then
		for _, row in matched.failed or {} do if row.id == r.change then r.label = row.label; break end end
		r.target = { plan = matched.plan.id, from = matched.from, to = matched.to, project = matched.project,
			outcome = matched.disk and matched.disk.outcome }
		if view.recovery and view.recovery.generation == r.generation and (not view.recovery.id or view.recovery.id == r.id) then
			if r.op == "rollback-retry" then r.target.rollback = matched.disk and matched.disk.rollback
			elseif r.op == "recover-confirm" then r.target.confirmation = matched.disk and matched.disk.recovery and matched.disk.recovery.confirmation end
		end
	end
	if not r.project then r.project = (r.target or r.ctx or current or {}).project end
	return r
end

function Requests.put(api, action)
	local r = capture(api, require("./kv").shallow(action))
	writer = writer or api.sha256(tostring({}) .. tostring(api.now()) .. tostring(math.random())):sub(1, 32)
	serial += 1
	local base = string.format("%010d-%017.0f-%s-%08x", os.time(), api.now() * 1000, writer, serial)
	r.id, r.state = r.id or base, "queued"
	local text, root = api.json.encode(r), dir(api)
	local token = base .. "-" .. #text
	api.fs.mkdir(root)
	api.fs.write(root .. "/" .. token, text)
	return token
end

local function lookup(api, root, name)
	for _, phase in { "archive", "rejected", "done", "writing", "running" } do
		local r = read(api, root .. "/" .. phase .. "/" .. name)
		if r then r.token = name; return r end
	end
	local size = slot(name)
	local r = if size then read(api, root .. "/" .. name, tonumber(size)) else nil
	if r then r.token, r.state = name, "queued"; return r end
	local old = api.kv.get(LEGACY)
	if old and key(api, old.token) == name then
		local view = api.kv.get("folder_moves_v1") or {}
		local queued = capture(api, require("./kv").shallow(old), view)
		queued.token, queued.id, queued.state = name, queued.id or name, "queued"
		if old.op == "retry" and view.received == old.token then
			-- Main saved the ack before starting Retry and left the tap in KV
			-- after it cleared the active Retry. Only that active Retry can carry on.
			local retry = view.retry
			if not retry or retry.id ~= old.id or retry.change ~= old.change then
				queued.state, queued.legacy_settled = "done", true
			elseif retry.attempt then
				queued.attempt = { legacy = true, previous_launch = retry.previous_launch, returned = retry.returned }
			end
		end
		return queued
	end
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
		if old and key(api, old.token) == name then require("./kv").shared(api, LEGACY, nil) end
	end
end

function Requests.update(api, r, state, reason)
	assert(state == "running" or state == "done" or (state == "rejected" and type(reason) == "string" and reason ~= ""))
	local root, name = dir(api), key(api, r.token)
	local prior = lookup(api, root, name)
	if not prior or prior.state == "rejected" or prior.state == "done" then return prior end
	if prior.state == "queued" and state ~= "running" then Requests.update(api, r, "running") end
	r.state, r.reason = state, reason
	local text = api.json.encode(if state == "running" then r else {
		token = r.token, id = r.id, op = r.op, change = r.change, state = state, reason = reason, project = r.project, label = r.label,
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

local function outstanding(api)
	local root, names = dir(api), {}
	local old = api.kv.get(LEGACY)
	if old then names[key(api, old.token)] = true end
	for _, name in entries(api, root) do if slot(name) then names[name] = true end end
	for _, name in entries(api, root .. "/running") do names[name] = true end
	return root, names
end

function Requests.receive(api, after)
	local root, names = outstanding(api)
	local first, next_row
	for name in names do
		local r = lookup(api, root, name)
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
	local _, names = outstanding(api)
	return next(names) ~= nil
end

function Requests.pending(api)
	local root, names = outstanding(api)
	local pending = {}
	for name in names do
		local r = lookup(api, root, name)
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
