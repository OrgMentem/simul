--!nonstrict
-- A roster owns its request and delivery receipt. Only the daemon host,
-- never an app-side copy, can grant a reservation. These files stay out of
-- the competing whole-file kv writes.
local require = require("./once")(function(path: string): any return (require(path)) end)
local Notes = {}
local KEY = "folder_move_notes_v1"
local MAX = 16384
local GRANT_S = 5
-- An inclusion that no ack settles (its roster closed or reloaded first, or
-- delivery stayed unconfirmed) keeps the slot, so the note does not go
-- twice. This long past its grant, the window refuses the send's record if it
-- never ran (Contracts.TIME.action_expiry_s), and omp rarely still holds it
-- queued: the slot comes back, as a note sent twice costs less than a note
-- that never goes again. The included marker stays, so a recall of a send
-- omp still holds puts the same text together (Reply.move_wire). Nothing
-- sweeps it: one small file stays for each send reclaimed this way, and it
-- blocks nothing, as the daemon walks only the requests.
Notes.RECLAIM_S = 3600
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

-- A reader must never accept text before its writer finishes the record.
local function read_text(fs, path)
	local raw = get(fs, path)
	if not raw then return nil end
	local size, text = raw:match("^(%d+)\n(.*)$")
	return if text and tonumber(size) == #text then text else nil
end

local function frame(text) return #text .. "\n" .. text end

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
	api.fs.write(file(api, "requests", id), api.json.encode({ session = session, move = move.id, expires = os.time() + GRANT_S }))
	return true
end

-- Nil is still waiting. An empty decision explicitly denies the note.
function Notes.decision(api, id)
	if not safe(id) then return nil end
	return read_text(api.fs, file(api, "decisions", id))
end

function Notes.include(api, id, text)
	assert(safe(id), "Invalid send id")
	if Notes.decision(api, id) ~= text then return false end
	local path = file(api, "included", id)
	api.fs.mkdir(dir(api) .. "/included")
	api.fs.write(path, frame(text))
	-- The host may revoke the grant while this VM is paused. Recheck it
	-- after publishing the marker and before putting the note on the wire.
	if Notes.decision(api, id) == text then return true end
	api.fs.remove(path)
	return false
end

function Notes.included(api, id)
	return if safe(id) then read_text(api.fs, file(api, "included", id)) else nil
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

-- A holder whose grant ran out with its note included: its outcome waits
-- for an ack or the reclaim, so a send meanwhile goes without the note now
-- rather than after the roster's whole wait. A holder this tick can resolve
-- (it has a receipt, or its reclaim is due) is not unsure: the new request
-- waits one tick and may get the note.
local function unsure(api, holder, now)
	local fs = api.fs
	local raw = get(fs, file(api, "requests", holder))
	local request = if raw then api.json.decode(raw) else nil
	if type(request) ~= "table" or type(request.expires) ~= "number" then return false end
	if now < request.expires or now >= request.expires + Notes.RECLAIM_S then return false end
	local receipt = get(fs, file(api, "receipts", holder))
	return receipt ~= "delivered" and receipt ~= "not delivered" and fs.exists(file(api, "included", holder))
end

local function process(api, id, now)
	local fs = api.fs
	local request_file = file(api, "requests", id)
	local request = api.json.decode(fs.read(request_file, MAX))
	if type(request) ~= "table" or type(request.session) ~= "string" or type(request.move) ~= "string" then return end
	local slot = slot_file(api, request.move, request.session)
	local decision = file(api, "decisions", id)
	local receipt = file(api, "receipts", id)
	local included = file(api, "included", id)
	local status = get(fs, receipt)
	local reclaimed = false
	if status ~= "delivered" and status ~= "not delivered" and type(request.expires) == "number" and now >= request.expires then
		-- Revoke first. An inclusion that passed its recheck has a marker
		-- now; an inclusion that starts later cannot pass its recheck.
		if fs.exists(decision) then fs.remove(decision) end
		if fs.exists(included) then
			if now < request.expires + Notes.RECLAIM_S then return false end
			reclaimed = true
		end
		status = "not delivered"
	end
	if status == "delivered" or status == "not delivered" then
		if get(fs, slot) == id then
			if status == "delivered" then fs.write(slot, "done") else fs.remove(slot) end
		end
		if fs.exists(decision) then fs.remove(decision) end
		if not reclaimed and fs.exists(included) then fs.remove(included) end
		fs.remove(request_file)
		if fs.exists(receipt) then fs.remove(receipt) end
		return true
	end
	if Notes.decision(api, id) ~= nil then return end
	local move = note(api, request.session)
	local text = ""
	if move and move.id == request.move then
		local held = get(fs, slot)
		if held == nil then fs.write(slot, id); held = id end
		if held ~= id and held ~= "done" and not unsure(api, held, now) then return false end
		if held == id then text = "Note: this project's folder moved from " .. move.from .. " to " .. move.to .. "." end
	end
	fs.write(decision, frame(text))
	return true
end

-- Only the primary daemon host writes grants. A reload continues from disk.
function Notes.tick(api, at)
	if not daemon then return end
	local fs, root = api.fs, dir(api)
	if not fs.exists(root .. "/requests") then return end
	local ids = fs.list(root .. "/requests")
	if #ids == 0 then return end
	fs.mkdir(root .. "/slots")
	fs.mkdir(root .. "/decisions")
	local handled = 0
	local now = at or os.time()
	for _, id in ids do
		if not safe(id) then continue end
		local ok, advanced = pcall(process, api, id, now)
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
