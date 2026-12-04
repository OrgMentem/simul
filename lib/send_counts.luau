--!strict
-- Counts of your sends from Simul's cards (0.320.0; user, 2026-12-02,
-- "count first": which kinds of card the quick-action bar helps on, now
-- that omp's guess in the reply field does much of its work). A send counts
-- once under every quick-action state (C.WHEN) that held for its agent then,
-- so the states overlap and `turn` holds every idle send. Each count says
-- where the text came from: `guess` (omp's prediction, unedited), `action`
-- (a quick action), `option` (the agent's own option, or a sign-in's done)
-- or `typed` (any other text in the field, an edited guess too). A quick
-- action also counts its own sends, under its button text and text, so an
-- edit starts a new count.
--
-- What counts is a send Simul queued (the window can still refuse it), the
-- phone's too: a phone's card is this block. Dialog answers, the card menu's
-- commands and a crew's reminders do not count. kv `send_counts_v1` is
-- read, changed and written through Kv.shared, as `hints_learned` is: two
-- copies of the block that count at one moment can lose a count, never a
-- setting.
local C = require("./contracts")
local Kv = require("./kv")
local Pastes = require("./pastes")
local Quick = require("./quick")

local SendCounts = {}

SendCounts.KEY = "send_counts_v1"
SendCounts.SOURCES = { "guess", "action", "option", "typed" }
local SOURCE_SET: { [string]: boolean } = { guess = true, action = true, option = true, typed = true }
local NOUNS: { [string]: { string } } = {
	guess = { "guess", "guesses" }, action = { "action", "actions" }, option = { "option", "options" }, typed = { "typed", "typed" },
}

export type Row = { [string]: number }
export type Counts = { since: number, states: { [string]: Row }, actions: { [string]: number } }

-- A second fingerprint beside Pastes.digest's (FNV-1a, 32 bits), so two
-- texts of one length share a key only if both match by chance.
local function fnv(text: string): string
	local h = 2166136261
	for i = 1, #text do
		h = bit32.bxor(h, string.byte(text, i))
		-- h * 16777619 = h * 2^24 + h * 403, kept exact below 2^53.
		h = (bit32.lshift(h, 24) + h * 403) % 4294967296
	end
	return string.format("%08x", h)
end

-- The key a quick action counts under: its button text and fingerprints of
-- what it sends, so an edit of either starts a new count.
function SendCounts.id(a: C.QuickAction): string
	return a.label .. "|" .. Pastes.digest(a.prompt) .. ":" .. fnv(a.prompt)
end

local function count(n: any): number?
	return if type(n) == "number" and n >= 0 and n % 1 == 0 and n < 2 ^ 31 then n else nil
end

-- A saved value as counts; nil when it holds none.
local function read(raw: any): Counts?
	if type(raw) ~= "table" or count(raw.since) == nil then
		return nil
	end
	local out: Counts = { since = raw.since, states = {}, actions = {} }
	local states = if type(raw.states) == "table" then raw.states else {}
	for _, w in C.WHEN do
		local row = states[w.key]
		if type(row) == "table" then
			local r: Row = {}
			for _, s in SendCounts.SOURCES do
				r[s] = count(row[s]) :: number
			end
			out.states[w.key] = r
		end
	end
	if type(raw.actions) == "table" then
		for key, n in raw.actions do
			if type(key) == "string" and #key <= 4 * C.LIMIT.action_label + 32 and count(n) ~= nil then
				out.actions[key] = n
			end
		end
	end
	return out
end

-- The counts kv holds now, or nil: none yet, or a read that failed.
function SendCounts.read(api: any): Counts?
	local ok, raw = pcall(function() return api.kv.get(SendCounts.KEY) end)
	return if ok then read(raw) else nil
end

-- Counts one send to `agent`. `source` is where its text came from, `id` a
-- quick action's key (SendCounts.id) for an action, `actions` the list now:
-- the actions' counts keep only its keys, so they stay as many as it has. A
-- failed read writes nothing, so a read error never empties the counts.
function SendCounts.add(api: any, agent: C.Agent, source: string, id: string?, actions: { C.QuickAction }, now: number)
	if not SOURCE_SET[source] then
		return
	end
	local ok, raw = pcall(function() return api.kv.get(SendCounts.KEY) end)
	if not ok then
		return
	end
	local counts: Counts = read(raw) or { since = math.floor(now), states = {}, actions = {} }
	for _, w in C.WHEN do
		if Quick.holds(w.key, agent) then
			local row: Row = counts.states[w.key] or {}
			row[source] = (row[source] or 0) + 1
			counts.states[w.key] = row
		end
	end
	if source == "action" and id ~= nil then
		local kept: { [string]: number } = {}
		for _, a in actions do
			local key = SendCounts.id(a)
			kept[key] = counts.actions[key]
		end
		kept[id] = (counts.actions[id] or 0) + 1
		counts.actions = kept
	end
	pcall(Kv.shared, api, SendCounts.KEY, counts)
end

-- "6 guesses · 2 actions · 4 typed": one state's counts, zeros left out;
-- nil when it has none.
function SendCounts.summary(row: Row?): string?
	if row == nil then
		return nil
	end
	local parts: { string } = {}
	for _, s in SendCounts.SOURCES do
		local n = row[s]
		if n ~= nil and n > 0 then
			table.insert(parts, string.format("%d %s", n, NOUNS[s][if n == 1 then 1 else 2]))
		end
	end
	return if #parts > 0 then table.concat(parts, " · ") else nil
end

-- "Dec 2": the day counting began.
function SendCounts.day(since: number): string
	local text = string.gsub(os.date("%b %d", since) :: string, " 0", " ")
	return text
end

return SendCounts
