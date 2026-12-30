--!strict
-- A text sent from a card is for the omp session that the card showed. Tern
-- types it into the pane, and omp may have switched to another session by then
-- (`/new`, `/resume`, a branch). So before Tern types, Simul says to that omp
-- which session the text is for: a file beside omp's feed (FEED.md §4.17). In
-- another session Simul's omp extension keeps the text from omp and says so in
-- its receipt (`refused`), and the card says "its session changed" and keeps
-- the text.
--
-- Only for an omp on this machine whose fresh feed announces the guard; any
-- other gets the text as before.
local Feed = require("./feed")

local Guard = {}

-- How long omp may refuse the text (s): less than the wait for its receipt
-- (C.TIME.receipt_timeout_s), so a refusal always finds the card waiting.
Guard.UNTIL_S = 50

export type Want = { id: string, session: string, fp: string, loose: string?, pid: number? }

-- Whether the decoded feed file `value` is a fresh one of an omp in `pane`.
local function writes(value: any, pane: number, now: number): boolean
	return type(value) == "table" and value.schema == 1 and value.writer == "tern-radar-feed" and value.pane == pane
		and type(value.session_id) == "string" and Feed.fresh(value, now)
end

-- The process of the omp in `pane` that wrote the decoded feed file `value`;
-- nil for another's, a stale one, or an omp without the guard.
local function guarded(value: any, pane: number, now: number): number?
	if type(value) ~= "table" or value.guard ~= 1 or value.pane ~= pane or type(value.pid) ~= "number"
		or value.pid <= 0 or value.pid % 1 ~= 0 or type(value.session_id) ~= "string"
		or Feed.receipts(value, value.session_id, now, pane) == nil then
		return nil
	end
	return value.pid
end

-- The pane's newest feed file of this machine: omp's feed has the new
-- session's name some seconds before Tern does. `any_omp`: also of one that
-- keeps no text back. With Tern's current pid, a fresh file left by an
-- earlier process in the same pane cannot stand for the new one.
function Guard.by_pane(api: any, pane: number, now: number, any_omp: boolean?, pid: number?): any?
	local best: any = nil
	local dir = Feed.dir(api)
	local pattern = string.format("\"pane\":%d[^%%d]", pane)
	local ok, names = pcall(api.fs.list, dir)
	for _, name in if ok and type(names) == "table" then names else {} do
		if type(name) ~= "string" or string.match(name, "^[^%.].*%.json$") == nil then continue end
		-- Decoded only when it names the pane: a folder can hold many.
		local read, raw = pcall(api.fs.read, dir .. "/" .. name, 65536)
		if not read or type(raw) ~= "string" or string.find(raw, pattern) == nil then continue end
		local decoded, value = pcall(api.json.decode, raw)
		if decoded and (if any_omp then writes(value, pane, now) else guarded(value, pane, now) ~= nil)
			and (pid == nil or value.pid == pid) and (best == nil or value.updated_at > best.updated_at) then
			best = value
		end
	end
	return best
end

-- Says it for the text `want` to the omp of pane `pane`, whose decoded feed
-- file for the session Tern names is `value` (nil: none now). Returns the
-- function that takes it back (Tern did not type the text), and the session of
-- the feed that omp's receipt for it comes in; nil when that omp has no guard.
function Guard.expect(api: any, value: any, pane: number, want: Want): ((() -> ())?, string?)
	local now = os.time()
	local pid = guarded(value, pane, now)
	if pid == nil or (want.pid ~= nil and pid ~= want.pid) then
		value = Guard.by_pane(api, pane, now, false, want.pid)
		pid = if value ~= nil then value.pid else nil
	end
	if pid == nil then return nil, nil end
	local name = string.gsub(want.id, "[^%w]", "-")
	local file = string.format("%s/expect/%d/%015d-%s.json", Feed.dir(api), pid, now * 1000, name)
	local wrote = pcall(api.fs.write, file, api.json.encode({
		schema = 1, session = want.session, fp = want.fp, loose = want.loose, at = now, ["until"] = now + Guard.UNTIL_S,
	}))
	if not wrote then return nil, nil end
	return function()
		pcall(api.fs.remove, file)
	end, value.session_id
end

return Guard
