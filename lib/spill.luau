--!strict
-- Long texts beside the outbox. The outbox is one kv value of at most
-- LIMIT.out_bytes, and every Tern process rewrites the whole kv.json, so a
-- send or a new agent's first message longer than that (a pasted prompt of a
-- hundred lines; user, 2026-11-25: "simul won't let me paste a large prompt")
-- goes in a file of its own: the record names the file (`payload.spill`) in
-- place of the text, and the window reads it back before it acts. The block
-- removes the file with the record; files a lost record left behind go after
-- a day (`Spill.out` prunes), as no record lives that long (TIME.action_expiry_s).

local C = require("./contracts")

local Spill = {}

-- The payload fields that may hold a long text: a send's or an answer's
-- `text`, a start's `prompt`.
local FIELDS = { "text", "prompt" }

-- The largest text a record carries this way.
Spill.MAX_BYTES = C.LIMIT.send_bytes

-- How long a file stays without its record.
Spill.KEEP_S = 86400

-- This VM's own mark in the names of the files it writes (here and
-- lib/pastes.luau): the app's copy of a roster runs beside the daemon's with
-- the same pane, and may share its generation, so a name it picks in the
-- same second must still differ. From a fresh table's address and the CPU
-- clock, which two processes do not share.
Spill.NONCE = string.format("%x%x", (tonumber(string.match(tostring({}), "(%x+)$") or "0", 16) or 0) % 4096, math.floor(os.clock() * 1000000) % 65536)

export type Fs = {
	read: (path: string, max_bytes: number?) -> string,
	write: (path: string, text: string) -> (),
	list: (path: string) -> { string },
	mkdir: (path: string) -> (),
	remove: (path: string) -> (),
	exists: (path: string) -> boolean,
}

export type Note = { field: string, path: string, bytes: number }

-- The files' folder: the plugin's data folder (`tern.plugin.data`), not
-- /tmp, so a file never goes while its record waits.
function Spill.dir(data: string): string
	return data .. "/outbox"
end

local NAME = "^send%-(%d+)%-%w+%-[%w%.]+%.txt$"

-- The note of a record whose text is in a file, or nil. Only a file of the
-- folder with a name `Spill.out` gives counts, so a record never makes the
-- window read another file.
local function note_of(payload: any, data: string): Note?
	local note = if type(payload) == "table" then payload.spill else nil
	if type(note) ~= "table" or type(note.field) ~= "string" or type(note.path) ~= "string" or type(note.bytes) ~= "number" then
		return nil
	end
	if table.find(FIELDS, note.field) == nil then
		return nil
	end
	local dir = Spill.dir(data) .. "/"
	local name = if string.sub(note.path, 1, #dir) == dir then string.sub(note.path, #dir + 1) else ""
	if string.match(name, NAME) == nil then
		return nil
	end
	return note :: any
end

-- Removes the files older than KEEP_S (their time is in their name).
local function prune(fs: Fs, dir: string, now: number)
	local ok, names = pcall(fs.list, dir)
	if not ok or type(names) ~= "table" then
		return
	end
	for _, name in names do
		local at = tonumber((string.match(name, NAME)))
		if at ~= nil and now - at > Spill.KEEP_S then
			pcall(fs.remove, dir .. "/" .. name)
		end
	end
end

-- Moves the record's longest text field into a file. Returns whether it did:
-- false for a record with no such text, a text over MAX_BYTES, or a failed
-- write (the record stays as it was).
function Spill.out(record: C.Action, fs: Fs, data: string, now: number): boolean
	local payload: any = record.payload
	if payload == nil or payload.spill ~= nil then
		return false
	end
	local field: string?, size = nil, 0
	for _, name in FIELDS do
		local value = payload[name]
		if type(value) == "string" and #value > size then
			field, size = name, #value
		end
	end
	if field == nil or size > Spill.MAX_BYTES then
		return false
	end
	local dir = Spill.dir(data)
	prune(fs, dir, now)
	-- A name no file has: the app's copy of this roster may spill a record
	-- of the same id in the same second, and each copy removes only its own.
	local path: string? = nil
	local ok = pcall(function()
		fs.mkdir(dir)
		for k = 0, 99 do
			local name = string.format("send-%d-%s-%s%s.txt", now, Spill.NONCE, record.id, if k == 0 then "" else "." .. k)
			if string.match(name, NAME) ~= nil and not fs.exists(dir .. "/" .. name) then
				path = dir .. "/" .. name
				break
			end
		end
		if path ~= nil then
			fs.write(path, payload[field])
		end
	end)
	if not ok or path == nil then
		return false
	end
	payload[field] = nil
	payload.spill = { field = field, path = path, bytes = size }
	return true
end

-- The record as the block made it: a copy with its text read back from its
-- file, or the record itself when it has none. Nil and why when the file is
-- not there as written.
function Spill.load(record: C.Action, read: ((path: string, max_bytes: number) -> string?)?, data: string): (C.Action?, string?)
	local payload: any = record.payload
	if payload == nil or payload.spill == nil then
		return record, nil
	end
	local note = note_of(payload, data)
	local text = if note ~= nil and read ~= nil then read(note.path, Spill.MAX_BYTES) else nil
	if note == nil or text == nil or #text ~= note.bytes then
		return nil, "the text to send is gone"
	end
	local copy = table.clone(record)
	local full = table.clone(payload)
	full.spill = nil
	full[note.field] = text
	copy.payload = full
	return copy, nil
end

-- Removes the record's file, if it has one.
function Spill.drop(record: C.Action, fs: Fs, data: string)
	local note = note_of(record.payload, data)
	if note ~= nil then
		pcall(fs.remove, note.path)
	end
end

return Spill
