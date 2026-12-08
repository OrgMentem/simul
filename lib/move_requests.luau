-- Each tap publishes its own file. Only the elected window removes a file,
-- and only after its coordinator records that exact token in the move view.
local Requests = {}
local LEGACY = "folder_move_request_v1"
local writer, serial = nil, 0

local function dir(api) return api.plugin.data .. "/move-requests-v1" end
local function entries(api, root) return if api.fs.exists(root) then api.fs.list(root) else {} end

function Requests.put(api, record)
	local root, text = dir(api), api.json.encode(record)
	writer = writer or api.sha256(tostring({}) .. tostring(api.now()) .. tostring(math.random())):sub(1, 32)
	serial += 1
	local token = string.format("%010d-%017.0f-%s-%08x-%d", os.time(), api.now() * 1000, writer, serial, #text)
	api.fs.mkdir(root)
	api.fs.write(root .. "/" .. token, text)
	return token
end

local function read(api, root, token)
	local size = token:match("^%d+%-%d+%-%x+%-%x+%-(%d+)$")
	if not size then return nil end
	local path = root .. "/" .. token
	local ok, text = pcall(api.fs.read, path, tonumber(size))
	if not ok then
		if not api.fs.exists(path) then return nil end -- The coordinator acknowledged it after the listing.
		error(text, 0)
	end
	if #text ~= tonumber(size) then return nil end -- The writer has not finished.
	local record = api.json.decode(text)
	record.token = token
	return record
end

-- The final request from an older installation goes first. New writers never
-- use its single KV slot. Retire it under the same acknowledgement rule.
function Requests.receive(api, received)
	local next_request = api.kv.get(LEGACY)
	if next_request and next_request.token == received then
		next_request = nil
		require("./kv").shared(api, LEGACY, nil)
	end
	local root = dir(api)
	for _, token in entries(api, root) do
		if token == received then api.fs.remove(root .. "/" .. token)
		elseif not next_request then next_request = read(api, root, token) end
	end
	return next_request
end

function Requests.waiting(api)
	return api.kv.get(LEGACY) ~= nil or #entries(api, dir(api)) > 0
end

function Requests.pending(api, received)
	local pending = {}
	local function include(record)
		if not record or record.token == received or not record.id then return end
		if record.op ~= "retry" and record.op ~= "recover-open" then return end
		local row = pending[record.id] or {}
		row[record.change or record.op] = record.token
		pending[record.id] = row
	end
	include(api.kv.get(LEGACY))
	local root = dir(api)
	for _, token in entries(api, root) do if token ~= received then include(read(api, root, token)) end end
	return pending
end

return Requests
