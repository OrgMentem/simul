--!strict
-- The host's side of the remote feed (omp/FEED.md §10): answers the Simul
-- window of another machine that shows this host's panes. Read-only. A
-- request names omp sessions by id and never a path: the files are the
-- session's own feed, its open form and the transcript that feed names.
-- Kept small: `tools/remote-package` ships it to hosts without the rest of
-- Simul.
local Deadline = require("./deadline")
local Reader = require("./transcript_reader")

local Service = {
	VERSION = 1,
	-- Sessions in one request, and the feed bytes in one answer: the rest say
	-- `later`, and the next request gets them.
	SESSIONS = 64,
	ANSWER_BYTES = 1048576,
	FEED_BYTES = 65536,
	ASK_BYTES = 262144,
	-- The reader's output cap and one kept to-do line, with room.
	READ_BYTES = 524288,
	-- One `ps` answers for a process this long. The reader on the other side
	-- trusts it for Feed.LIVE_S.
	LIVE_S = 30,
	READ_TIMEOUT_MS = 8000,
}

local function whole(v: any): boolean
	return type(v) == "number" and v % 1 == 0 and math.abs(v) < 2 ^ 53
end

local function session_ok(id: any): boolean
	return type(id) == "string" and #id <= 128 and string.match(id, "^[A-Za-z0-9.%-]+$") ~= nil and string.find(id, "..", 1, true) == nil
end

-- One write of one feed. A heartbeat moves `seq` alone and must count: its
-- `updated_at` keeps the feed fresh.
function Service.cursor(value: any): string?
	if type(value) ~= "table" or not whole(value.pid) or value.pid <= 0 or type(value.bound_at) ~= "number" or not whole(value.seq) then
		return nil
	end
	return string.format("%d:%.3f:%d", value.pid, value.bound_at, value.seq)
end

-- The transcript a feed names, only when it is that session's own file.
function Service.transcript(value: any, session: string): string?
	local file = if type(value) == "table" then value.session_file else nil
	if type(file) ~= "string" or #file > 4096 or string.sub(file, 1, 1) ~= "/" or string.find(file, "%c") ~= nil
		or string.find(file, "/../", 1, true) ~= nil or value.session_id ~= session
		or string.sub(file, -(#session + 7)) ~= "_" .. session .. ".jsonl" then
		return nil
	end
	return file
end

function Service.install(api: any): boolean
	local dir = api.getenv("SIMUL_FEED_DIR") or ((api.getenv("HOME") or "") .. "/.omp/run/simul")
	local alive: { [number]: { at: number, live: boolean } } = {}

	local function load(session: string): (string?, any)
		local ok, raw = pcall(api.fs.read, dir .. "/" .. session .. ".json", Service.FEED_BYTES)
		if not ok or type(raw) ~= "string" then return nil, nil end
		local decoded, value = pcall(api.json.decode, raw)
		if not decoded or type(value) ~= "table" or value.session_id ~= session then return nil, nil end
		return raw, value
	end

	local function feeds(ev: any, wanted: any): any
		local now = os.time()
		for pid, seen in alive do
			if now - seen.at >= Service.LIVE_S or seen.at > now then alive[pid] = nil end
		end
		local rows: { [string]: any } = {}
		local owner: { [string]: number } = {}
		local pids: { string } = {}
		local asked: { [number]: boolean } = {}
		local count, bytes = 0, 0
		for session, cursor in wanted do
			count += 1
			if count > Service.SESSIONS then break end
			if not session_ok(session) then continue end
			local raw, value = load(session)
			local at = Service.cursor(value)
			if raw == nil or at == nil then
				rows[session] = { gone = true }
				continue
			end
			local row: any = { cursor = at }
			if cursor ~= at then
				local ask = nil
				if type(value.ask_file) == "table" then
					local ok, text = pcall(api.fs.read, dir .. "/" .. session .. ".ask", Service.ASK_BYTES)
					ask = if ok and type(text) == "string" then text else nil
				end
				local size = #raw + (if ask ~= nil then #ask else 0)
				if bytes > 0 and bytes + size > Service.ANSWER_BYTES then
					row = { later = true }
				else
					bytes += size
					row.feed, row.ask = raw, ask
				end
			end
			rows[session] = row
			local pid = value.pid
			owner[session] = pid
			if alive[pid] == nil and not asked[pid] then
				asked[pid] = true
				table.insert(pids, string.format("%d", pid))
			end
		end
		local function answer(): any
			for session, pid in owner do
				local seen = alive[pid]
				if seen ~= nil then rows[session].live = seen.live end
			end
			return { v = Service.VERSION, now = os.time(), sessions = rows }
		end
		if #pids == 0 then return answer() end
		local started = pcall(api.process.run, { "/bin/ps", "-p", table.concat(pids, ","), "-o", "pid=" }, { timeout_ms = 2000 }, function(result: any)
			-- ps exits 1 when no process matched; any other failure proves nothing.
			if result.timed_out ~= true and (result.status == 0 or result.status == 1) and type(result.stdout) == "string" then
				local live: { [number]: boolean } = {}
				for token in string.gmatch(result.stdout, "%d+") do live[tonumber(token) :: number] = true end
				for pid in asked do alive[pid] = { at = os.time(), live = live[pid] == true } end
			end
			ev:reply(answer())
		end)
		return if started then nil else answer()
	end

	-- The next slice of a session's transcript, as this machine's own host
	-- half reads one (host.luau kick_extract).
	local function read(ev: any, data: any): any
		local failed = { v = Service.VERSION, status = 1, stdout = "" }
		if not session_ok(data.session) or not whole(data.offset) or data.offset < -1
			or (data.id ~= nil and (type(data.id) ~= "string" or string.match(data.id, "^%d+:%d+$") == nil)) then
			return failed
		end
		local _, value = load(data.session)
		local path = Service.transcript(value, data.session)
		if path == nil then return failed end
		local argv = Reader.argv({ path = path, offset = data.offset, id = data.id, size = 0 })
		Reader.sweep(api.process.run)
		local started = pcall(Deadline.run, api, argv, { timeout_ms = Service.READ_TIMEOUT_MS }, function(result: any)
			ev:reply({ v = Service.VERSION, status = result.status, timed_out = result.timed_out == true, stdout = result.stdout })
		end)
		return if started then nil else failed
	end

	return (pcall(api.on, "message", function(ev: any): any
		local data = ev.data
		if type(data) ~= "table" or (data.op ~= "remote_feed" and data.op ~= "remote_read") then return nil end
		if data.v ~= Service.VERSION then return { v = Service.VERSION, error = "version" } end
		if data.op == "remote_read" then return read(ev, data) end
		return feeds(ev, if type(data.sessions) == "table" then data.sessions else {})
	end))
end

return Service
