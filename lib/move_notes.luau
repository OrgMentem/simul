--!nonstrict
-- A roster owns its request and delivery receipt. Only the daemon host,
-- never an app-side copy, can grant a reservation. These files stay out of
-- the competing whole-file kv writes.
local Notes = {}
local KEY = "folder_move_notes_v1"
local MAX = 16384
local daemon = false

function Notes.identify(text)
	local identity = require("./primary").parse_identity(text)
	daemon = identity ~= nil and identity.daemon
end

local function dir(api) return api.plugin.data .. "/move-notes-v1" end
local function file(api, kind, id) return dir(api) .. "/" .. kind .. "/" .. id end
local function slot_file(api, move, session)
	return file(api, "slots", api.sha256(move .. "\0" .. session))
end
local function safe(id) return type(id) == "string" and #id <= 160 and string.match(id, "^[%w][%w%.%-_]*$") ~= nil end
local function get(fs, path)
	if not fs.exists(path) then return nil end
	return fs.read(path, MAX)
end

local function note(api, session)
	local rows = api.kv.get(KEY)
	if type(rows) ~= "table" then return nil end
	local row = rows[session]
	return if type(row) == "table" and type(row.id) == "string" and type(row.from) == "string" and type(row.to) == "string" then row else nil
end

function Notes.request(api, id, session)
	local move = note(api, session)
	if not move then return false end
	if get(api.fs, slot_file(api, move.id, session)) == "done" then return false end
	assert(safe(id), "Invalid send id")
	api.fs.mkdir(dir(api) .. "/requests")
	api.fs.write(file(api, "requests", id), api.json.encode({ session = session, move = move.id }))
	return true
end

-- Nil is still waiting. An empty decision explicitly denies the note.
function Notes.decision(api, id)
	if not safe(id) then return nil end
	local raw = get(api.fs, file(api, "decisions", id))
	if not raw then return nil end
	local size, text = raw:match("^(%d+)\n(.*)$")
	return if text and tonumber(size) == #text then text else nil
end

function Notes.include(api, id)
	assert(safe(id), "Invalid send id")
	api.fs.mkdir(dir(api) .. "/included")
	api.fs.write(file(api, "included", id), "note")
end

function Notes.included(api, id)
	return safe(id) and get(api.fs, file(api, "included", id)) == "note"
end

function Notes.settle(api, id, delivered)
	if safe(id) and api.fs.exists(file(api, "requests", id)) then
		api.fs.mkdir(dir(api) .. "/receipts")
		local receipt = file(api, "receipts", id)
		local prior = get(api.fs, receipt)
		if prior ~= "delivered" and prior ~= "not delivered" then
			api.fs.write(receipt, if delivered and Notes.included(api, id) then "delivered" else "not delivered")
		end
	end
end

local function process(api, id)
	local fs = api.fs
	local request_file = file(api, "requests", id)
	local request = api.json.decode(fs.read(request_file, MAX))
	if type(request) ~= "table" or type(request.session) ~= "string" or type(request.move) ~= "string" then return end
	local slot = slot_file(api, request.move, request.session)
	local decision = file(api, "decisions", id)
	local receipt = file(api, "receipts", id)
	local status = get(fs, receipt)
	if status == "delivered" or status == "not delivered" then
		if get(fs, slot) == id then
			if status == "delivered" then fs.write(slot, "done") else fs.remove(slot) end
		end
		if fs.exists(decision) then fs.remove(decision) end
		local included = file(api, "included", id)
		if fs.exists(included) then fs.remove(included) end
		fs.remove(request_file)
		fs.remove(receipt)
		return true
	end
	if Notes.decision(api, id) ~= nil then return end
	local move = note(api, request.session)
	local text = ""
	if move and move.id == request.move then
		local held = get(fs, slot)
		if held == nil then fs.write(slot, id); held = id end
		if held ~= id and held ~= "done" then return false end
		if held == id then text = "Note: this project's folder moved from " .. move.from .. " to " .. move.to .. "." end
	end
	fs.write(decision, #text .. "\n" .. text)
	return true
end

-- Only the primary host calls this. A reload continues from the files. A
-- broken read must not turn a reservation into an empty slot.
function Notes.tick(api)
	if not daemon then return end
	local fs, root = api.fs, dir(api)
	if not fs.exists(root .. "/requests") then return end
	local ids = fs.list(root .. "/requests")
	if #ids == 0 then return end
	fs.mkdir(root .. "/slots")
	fs.mkdir(root .. "/decisions")
	local handled = 0
	for _, id in ids do
		if not safe(id) then continue end
		local ok, advanced = pcall(process, api, id)
		if ok and advanced then handled += 1 end
		if handled >= 12 then break end
	end
end

function Notes.start(api, identity, owns)
	Notes.identify(identity)
	if not daemon then return end
	local function poll()
		api.timer(250, poll)
		if owns() then pcall(Notes.tick, api) end
	end
	poll()
end

return Notes
