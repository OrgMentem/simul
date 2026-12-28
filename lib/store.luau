--!strict
-- Large shared values: one writer per key, two files, one small kv pointer.
-- Readers never scan slots. An envelope binds its key/revision to the pointer,
-- including when a delayed reader meets a slot reused by two later writes.
-- Pass the runtime API explicitly; new() gives tests an isolated reader cache.
local C = require("./contracts")
local Kv = require("./kv")
local Store = {}

local function integer(n: any): boolean
	return type(n) == "number" and n >= 0 and n < 9007199254740991 and n % 1 == 0
end

local function shape(key: string, value: any): boolean
	if type(value) ~= "table" then return false end
	if key == C.MERGED_KEY then
		if type(value.owner) ~= "string" or not integer(value.rev) or type(value.at) ~= "number" or type(value.windows) ~= "table" then return false end
		for window, entry in value.windows do
			if type(window) ~= "string" or type(entry) ~= "table" or type(entry.key) ~= "string"
				or not shape(C.list_key(0), entry.list) then return false end
		end
		return true
	end
	if key == C.VERSIONS_KEY then
		if value.v ~= 1 or type(value.panes) ~= "table" then return false end
		if value.latest ~= nil and type(value.latest) ~= "string" then return false end
		if value.bin ~= nil and type(value.bin) ~= "string" then return false end
		for pane, entry in value.panes do
			if tonumber(pane) == nil or type(entry) ~= "table" or type(entry.pid) ~= "number" or type(entry.argv) ~= "table" then return false end
			for _, arg in entry.argv do
				if type(arg) ~= "string" then return false end
			end
		end
		return true
	end
	if value.schema ~= C.SCHEMA or type(value.at) ~= "number" then return false end
	if key == C.TURNS_KEY then
		if type(value.panes) ~= "table" then return false end
		for pane, facts in value.panes do
			if tonumber(pane) == nil or type(facts) ~= "table" or type(facts.at) ~= "number" then return false end
			if facts.start_irc ~= nil and C.read_start_irc(facts.start_irc) == nil then return false end
			for _, field in { "turn", "text", "prompt_from" } do
				if facts[field] ~= nil and type(facts[field]) ~= "string" then return false end
			end
			for _, field in { "progress", "tool", "step", "handoff", "handoffs", "dialog", "reason", "feed", "last" } do
				if facts[field] ~= nil and type(facts[field]) ~= "table" then return false end
			end
		end
		return true
	elseif key == C.PAST_KEY then
		if type(value.dirs) ~= "table" then return false end
		for dir, sessions in value.dirs do
			if type(dir) ~= "string" or type(sessions) ~= "table" then return false end
			for _, session in sessions do
				if type(session) ~= "table" or type(session.file) ~= "string" or type(session.title) ~= "string" or type(session.at) ~= "number" then return false end
			end
		end
		return true
	elseif string.match(key, "^rewind_v2:") then
		return type(value.pane) == "number" and type(value.req) == "string" and (type(value.sf) == "string" or value.card == true)
			and type(value.rows) == "table" and type(value.earlier) == "number"
	elseif string.match(key, "^roster_v2:") or string.match(key, "^roster_winlist_v2:") then
		if type(value.window) ~= "string" or type(value.gen) ~= "string"
			or not integer(value.rev) or type(value.agents) ~= "table" or type(value.facts) ~= "table" then return false end
		for index, agent in value.agents do
			if not integer(index) or index < 1 or index > #value.agents or type(agent) ~= "table"
				or type(agent.pane) ~= "number" or type(agent.lane) ~= "string" or type(agent.state) ~= "string"
				or type(agent.since) ~= "number" or type(agent.title) ~= "string"
				or type(agent.project) ~= "string" or type(agent.cwd) ~= "string" then return false end
		end
		return true
	end
	return false
end

-- A roster list's key names its pane, and Tern never gives a pane id again: a
-- delete publishes the tombstone as for any key, then removes the other slot
-- file, which holds the old list. Its pointer, with its revision, and the small
-- tombstone file stay (`tools/kv-sweep.sh --stale-lists` removes them offline).
local function reclaimable(key: string): boolean
	-- A rewind page's turns (Contracts.rewind_key) go with their roster too.
	return string.match(key, "^roster_v2:%d+$") ~= nil or string.match(key, "^rewind_v2:%d+$") ~= nil
end

function Store.new(api: any): any
	local memo: { [string]: any } = {}
	local self = {}
	local function state(key: string): any
		if memo[key] == nil then memo[key] = { rev = 0, high = 0 } end
		return memo[key]
	end
	local function filename(key: string, slot: string): string
		local safe = string.gsub(key, "[^%w_-]", function(char)
			return string.format("%%%02x", string.byte(char))
		end)
		return "store-" .. safe .. "-" .. slot .. ".json"
	end
	local function pointer(key: string, raw: any): boolean
		return type(raw) == "table" and integer(raw.rev) and raw.rev > 0
			and (raw.file == filename(key, "A") or raw.file == filename(key, "B"))
	end
	-- Whether a reader takes `envelope` from `file` for `key`: its schema, key,
	-- file and revision, and a valid value or a bare tombstone.
	local function accepted(key: string, file: string, envelope: any): boolean
		if type(envelope) ~= "table" or envelope.schema ~= C.STORE_SCHEMA or envelope.key ~= key
			or envelope.file ~= file or not integer(envelope.rev) then return false end
		if envelope.deleted == true then return envelope.value == nil end
		local valid, ok = pcall(shape, key, envelope.value)
		return valid and ok
	end
	function self.get(key: string): any
		local held = state(key)
		local ok, raw = pcall(api.kv.get, C.store_key(key))
		if not ok or not pointer(key, raw) then return held.value end
		held.high = math.max(held.high, raw.rev)
		if raw.rev == held.rev and raw.file == held.file then return held.value end
		if raw.rev < held.rev then return held.value end
		local read_ok, text = pcall(api.fs.read, api.plugin.data .. "/" .. raw.file, C.LIMIT.store_bytes)
		if not read_ok or type(text) ~= "string" or #text > C.LIMIT.store_bytes then return held.value end
		local decode_ok, envelope = pcall(api.json.decode, text)
		if not decode_ok or not accepted(key, raw.file, envelope) or envelope.rev ~= raw.rev then return held.value end
		held.rev, held.file, held.value = raw.rev, raw.file, envelope.value
		return held.value
	end
	-- The highest revision either slot file holds for `key` (0 when neither
	-- has one). A writer reads it once per key, at its first write: its own
	-- count starts at 0, and a pointer that kv's lost update put back names an
	-- older revision than a slot file (and a reader) may already hold. Only an
	-- envelope a reader would take counts. Returns nil when a slot file exists
	-- but holds no such envelope.
	local function slot_high(key: string): number?
		local high = 0
		for _, slot in { "A", "B" } do
			local ok, rev = pcall(function(): number
				local file = filename(key, slot)
				local path = api.plugin.data .. "/" .. file
				if not api.fs.exists(path) then return 0 end
				local text = api.fs.read(path, C.LIMIT.store_bytes)
				assert(type(text) == "string" and #text <= C.LIMIT.store_bytes, "unreadable slot")
				local envelope = api.json.decode(text)
				assert(accepted(key, file, envelope), "invalid slot")
				return envelope.rev
			end)
			if not ok then return nil end
			high = math.max(high, rev)
		end
		return high
	end
	-- Writes raise on failure. Callers commit their semantic signature only on
	-- success. A failed pointer write leaves the old slot selected and reusable.
	function self.set(key: string, value: any)
		assert(value == nil or shape(key, value), "invalid stored value: " .. key)
		local held = state(key)
		-- A rolled-back pointer names the spare slot. Settle this writer's
		-- guard first, or a failed publication destroys the committed file.
		local pointer_key = C.store_key(key)
		local ok, raw = Kv.fresh(api, pointer_key)
		if not ok then error(raw, 0) end
		assert(raw == nil or pointer(key, raw), "invalid store pointer: " .. key)
		if not held.seeded then
			-- A slot whose revision cannot be read may hold one a reader has:
			-- jump to a time stamp, far above any counted revision, rather
			-- than risk reusing it. Not refused: a corrupt committed file must
			-- stay repairable by a new write. Left open: a second lost update
			-- and a second unreadable slot in the same second can still give
			-- the same stamp twice.
			held.high = math.max(held.high, slot_high(key) or os.time() * 1000)
			held.seeded = true
		end
		local rev = math.max(held.high, if raw ~= nil then raw.rev else 0) + 1
		assert(integer(rev), "store revision exhausted")
		local slot = if raw ~= nil and raw.file == filename(key, "A") then "B" else "A"
		local file = filename(key, slot)
		local text = api.json.encode({ schema = C.STORE_SCHEMA, key = key, rev = rev, file = file, value = value, deleted = if value == nil then true else nil })
		assert(#text <= C.LIMIT.store_bytes, "stored value exceeds byte limit")
		api.fs.write(api.plugin.data .. "/" .. file, text)
		Kv.set(api, pointer_key, { file = file, rev = rev })
		held.high = rev
		-- The old list goes; the slot the tombstone pointer names stays, so the
		-- revision goes on if a value is ever written again. A failed remove
		-- leaves the file for the offline sweep: the delete itself is done.
		if value == nil and reclaimable(key) then
			local other = filename(key, if slot == "A" then "B" else "A")
			pcall(function()
				local path = api.plugin.data .. "/" .. other
				if api.fs.exists(path) then api.fs.remove(path) end
			end)
		end
	end
	-- A cold reload must not treat an unreadable committed value as absent.
	function self.restore(key: string): any
		local value = self.get(key)
		local raw = api.kv.get(C.store_key(key))
		if raw ~= nil then
			assert(pointer(key, raw), "invalid store pointer: " .. key)
			local held = state(key)
			-- A rollback can leave us ahead of kv, but an older fallback cannot
			-- stand in for a newer commit that failed to load.
			assert(held.rev > raw.rev or (held.rev == raw.rev and held.file == raw.file), "cannot restore stored value: " .. key)
		end
		return value
	end
	return self
end

local runtimes: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
local function runtime(api: any): any
	if runtimes[api] == nil then runtimes[api] = Store.new(api) end
	return runtimes[api]
end
function Store.get(api: any, key: string): any
	return runtime(api).get(key)
end
function Store.set(api: any, key: string, value: any)
	runtime(api).set(key, value)
end
function Store.restore(api: any, key: string): any
	return runtime(api).restore(key)
end
return Store
