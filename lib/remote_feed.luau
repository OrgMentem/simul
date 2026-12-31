--!strict
-- This machine's side of the remote feed (omp/FEED.md §10), in the host half:
-- what the windows relayed from the hosts they show, as sources for the host
-- half's transcript links. The host half then reads a remote session through
-- the same code as a local one; only the three disk reads (feed, form,
-- transcript) come from here.
--
-- What a host sends is not trusted. Its feed passes Feed.validate as a local
-- one does. A path from it becomes `remote:<path>`, which opens nothing here.
-- Its pane numbers belong to that host's Tern and can equal a local pane's,
-- so every one is removed (Remote.clean): a remote agent joins no crew.
local Far = require("./remote_history")
local Feed = require("./feed")
local Kv = require("./kv")
local Progress = require("./progress")
local RemoteClock = require("./remote_clock")
local Service = require("./remote_service")
local TranscriptReader = require("./transcript_reader")

local Remote = {
	-- A window that stopped relaying keeps its panes this long.
	WINDOW_S = 120,
	-- A clock further off than this is not corrected: every age on the card
	-- would be wrong by as much.
	SKEW_S = RemoteClock.SKEW_S,
	-- A transcript read that no window took, or brought back, by then failed.
	READ_MS = 12000,
	-- No answer is under way longer: a window waits 5 s for the host and 5 s
	-- for this half (lib/remote_window.luau SEND_MS).
	LATE_MS = 15000,
	PREFIX = "remote:",
	-- omp's own feeds nest 6 levels. Tern stores no value nested over 127.
	DEPTH = 16,
	-- A provider's or a model's name.
	NAME_BYTES = 200,
}

type Session = { cursor: string, raw: string, ask: string?, live: boolean?, live_at: number, at: number } -- `at`: when `raw` came (`api.now`)
type Read = { token: string, session: string, offset: number, id: string?, deadline: number, window: string?, done: (any) -> () }
-- The newest answer about a session: its place among those of `service` (nil:
-- an older package, which has only the host's clock), and when it came (`api.now`).
type Seen = { order: number, service: string?, at: number }
type Host = {
	windows: { [string]: { at: number, panes: { [number]: string } } },
	sessions: { [string]: Session },
	observed: { [string]: Seen },
	service: string?, -- the load of the host's service that answers now
	service_at: number?, -- last reply from that load, in api.now time
	retired: { [string]: number }, -- the ones before it, and when each went
	clock: RemoteClock.Clock,
	reader: any,
	read: Read?,
}
export type Row = { path: string, host: string, session: string, pane: number }

local function set(names: string): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for name in string.gmatch(names, "%S+") do out[name] = true end
	return out
end
-- The fields taken from a feed; every other goes. A new one belongs here only
-- when it means the same on this machine. Not here: that host's panes, commands,
-- prices and roles, what runs an omp on the file, and the receipts (the window
-- reads those: lib/remote_window.luau `file`).
local KEEP = set("schema writer session_id session_file cwd pid omp_version bound_at heartbeat_s updated_at seq rev changed_at written_at "
	.. "forked_from forked_copy inbox state state_since wait compacting retrying run step turn tree dialog ask_file tool tools tools_full_omitted "
	.. "todo jobs jobs_other subagents subagents_live usage cache context composer prediction sphere_policy idle_compaction "
	.. "model model_role cycle_role role_overrides effort effort_configured images spotlight keys")
local KEEP_TURN = set("started_at working work prompt prompt_id prompt_from guest start_irc say say_at needs_you last replies items items_omitted items_whole "
	.. "answers answers_at answers_after answers_timed_out answers_cancelled")

local function deeper(value: any, left: number): boolean
	if type(value) ~= "table" then return false end
	if left == 0 then return true end
	for _, item in value do
		if deeper(item, left - 1) then return true end
	end
	return false
end

local function only(value: any, names: { [string]: boolean })
	for name in value do
		if not names[name] then value[name] = nil end
	end
end

-- A decoded feed without what only means something on its own host; nil for
-- one that no omp wrote.
function Remote.clean(value: any, array: (any) -> any): any
	if type(value) ~= "table" or deeper(value, Remote.DEPTH) then return nil end
	if type(value.session_file) == "string" then value.session_file = Remote.PREFIX .. value.session_file end
	-- That host's omp settings are not this machine's: its slash commands,
	-- role order and prices stay there. Its own selectors for the roles go with
	-- the agent, over this machine's (FEED.md `role_overrides`).
	if type(value.roles) == "table" then
		local own: { [string]: any } = {}
		for role, model in value.roles do own[role] = model end
		if type(value.role_overrides) == "table" then
			for role, model in value.role_overrides do own[role] = model end
		end
		value.role_overrides = own
	end
	local last = value.compaction
	only(value, KEEP)
	value.compacted = if type(last) == "table" and type(last.id) == "string" and #last.id <= Remote.NAME_BYTES then Far.compaction_stamp(last) else nil
	for _, name in { "cache", "usage" } do
		local held = value[name]
		if type(held) == "table" then
			for _, field in { "provider", "model" } do
				if type(held[field]) == "string" and #held[field] > Remote.NAME_BYTES then value[name] = nil end
			end
		end
	end
	if type(value.subagents) == "table" then
		for _, row in value.subagents do
			if type(row) == "table" and type(row.file) == "string" then row.file = Remote.PREFIX .. row.file end
		end
	end
	local turn = value.turn
	if type(turn) == "table" then
		local env = turn.start_env
		-- Its sender's name stays: the prompt is still another agent's.
		if type(env) == "table" and turn.prompt_from == nil and type(env.from_title) == "string" and env.from_title ~= "" then
			turn.prompt_from = Progress.clip(env.from_title, 40)
		end
		only(turn, KEEP_TURN)
		turn.hands, turn.steers = array({}), array({})
	end
	return value
end

function Remote.new(api: any): any
	local self = {}
	local hosts: { [string]: Host } = {}
	-- A window can still hold the number of a read from before a reload.
	local load = string.format("%d.%d", os.time(), math.floor(api.now()))
	local tokens = 0

	local function skew(host: Host): number
		return host.clock.value or 0
	end

	-- The host's clock now, at most RemoteClock.MOVE_S ahead of it: behind it,
	-- a feed just written would read as one from the future.
	local function host_now(host: Host, now: number): number
		return now - skew(host) + RemoteClock.MOVE_S
	end

	local function live(held: Session?): boolean
		return held ~= nil and held.live == true and os.time() - held.live_at < Feed.LIVE_S
	end

	local function new_host(): Host
		local host = { windows = {}, sessions = {}, observed = {}, retired = {}, clock = RemoteClock.new(), read = nil } :: any
		host.reader = Feed.new({
			dir = "remote",
			read = function(path: string, limit: number): string
				local session, kind = string.match(path, "([^/]+)%.(%a+)$")
				local held = if session ~= nil then host.sessions[session] else nil
				local text = if held == nil then nil elseif kind == "json" then held.raw else held.ask
				if text == nil or #text > limit then error("not relayed") end
				return text
			end,
			decode = function(raw: string): any
				local value = api.json.decode(raw)
				-- The form file of an ask goes through here too (Feed's `ask`).
				if type(value) == "table" and value.writer == nil then return value end
				return Remote.clean(value, api.json.array)
			end,
			-- The host looked at its own processes: its answer stands for the
			-- `ps` a local feed gets, while it is recent.
			run = function(argv: { string }, _opts: any, done: (any) -> ())
				local wanted: { [string]: boolean } = {}
				for pid in string.gmatch(argv[3], "%d+") do wanted[pid] = true end
				local out: { string } = {}
				for _, held in host.sessions do
					local pid = string.match(held.cursor, "^(%d+):")
					if pid ~= nil and wanted[pid] and live(held) then
						table.insert(out, pid)
						wanted[pid] = nil
					end
				end
				done({ status = if #out > 0 then 0 else 1, stdout = table.concat(out, "\n"), stderr = "" })
			end,
		})
		return host
	end

	-- The remote panes the windows show now. A pane number that two hosts use
	-- names neither. Of two windows on one host the newer word counts: the
	-- older one can be a closed window's. Ages are in `api.now` time, which
	-- leaves out sleep: a Mac that wakes has not lost its windows.
	function self.panes(): { [number]: Row }
		local out: { [number]: Row } = {}
		local said: { [number]: number } = {}
		local now = api.now()
		Far.expire(now)
		local clash: { [number]: boolean } = {}
		for key, host in hosts do
			local wanted: { [string]: boolean } = {}
			for name, window in host.windows do
				if now - window.at > Remote.WINDOW_S * 1000 then
					host.windows[name] = nil
					continue
				end
				for pane, file in window.panes do
					local session = Feed.session_id(file) :: string
					wanted[session] = true
					local held = out[pane]
					if held ~= nil and held.host ~= key then clash[pane] = true end
					if held ~= nil and held.host == key and said[pane] >= window.at then continue end
					said[pane] = window.at
					out[pane] = { path = Remote.PREFIX .. file, host = key, session = session, pane = pane }
				end
			end
			for session in host.observed do
				if not wanted[session] then host.sessions[session], host.observed[session] = nil, nil end
			end
			if next(host.windows) == nil then
				local read = host.read
				hosts[key] = nil
				if read ~= nil then read.done({ status = 1, timed_out = true, stdout = "", stderr = "the host went" }) end
			end
		end
		for pane in clash do out[pane] = nil end
		for pane in Far.compacted do
			if out[pane] == nil then Far.compacted[pane] = nil end
		end
		return out
	end

	-- Once per tick, before `read`: takes in what was relayed.
	function self.poll(rows: { [number]: Row }, now: number)
		local paths: { [string]: { string } } = {}
		for _, row in rows do
			local list = paths[row.host] or {}
			paths[row.host] = list
			table.insert(list, row.path)
		end
		for key, host in hosts do
			host.reader:poll(paths[key] or {}, host_now(host, now), function(path: string): boolean
				local held = host.sessions[Feed.session_id(path) or ""]
				-- A negative result gates read directly. Do not cache it for
				-- another minute when the service can answer sooner.
				return live(held)
			end)
			local read = host.read
			if read ~= nil and api.now() >= read.deadline then
				host.read = nil
				read.done({ status = 1, timed_out = true, stdout = "", stderr = "no answer from the host" })
			end
		end
	end

	-- As Feed's reader: the fresh feed of a live omp and its change key.
	-- Move the times compared with this machine's clock on a copy. The
	-- reader reuses its decoded feed, and the turn still compares with the
	-- host's transcript.
	function self.read(row: Row, now: number): (any, string?)
		local host = hosts[row.host]
		if host == nil or math.abs(skew(host)) > Remote.SKEW_S then return nil, nil end
		-- The reader checks once a minute. A newer negative process check
		-- from the service supersedes its cached positive one immediately.
		if not live(host.sessions[row.session]) then return nil, nil end
		local value, key = host.reader:read(row.path, host_now(host, now))
		if value == nil then return nil, nil end
		Far.compacted[row.pane] = value.compacted
		local out: any = Kv.shallow(value)
		local by = skew(host)
		out.updated_at = math.min(now, value.updated_at + by)
		if type(value.state_since) == "number" then out.state_since = math.min(now, value.state_since + by) end
		if type(value.tree) == "table" then
			out.tree = Kv.shallow(value.tree)
			out.tree.raw_at = value.tree.at -- The history stamp must not move when the clock offset changes.
			out.tree.at = math.min(now, value.tree.at + by)
		end
		if by ~= 0 then
			if type(value.written_at) == "number" then out.written_at = value.written_at + by end
			-- Feed.settle compares the run with a receipt; Idle.at compares
			-- a settings change with the start of the local idle spell.
			if value.run.started_at ~= nil or value.run.ended_at ~= nil then
				out.run = Kv.shallow(value.run)
				if value.run.started_at ~= nil then out.run.started_at += by end
				if value.run.ended_at ~= nil then out.run.ended_at += by end
			end
			if value.idle_compaction ~= nil and value.idle_compaction.changed_at ~= nil then
				out.idle_compaction = Kv.shallow(value.idle_compaction)
				out.idle_compaction.changed_at += by
			end
			if type(value.cache) == "table" then
				out.cache = Kv.shallow(value.cache)
				out.cache.at = value.cache.at + by
			end
			-- The host republishes the cache only on a change or a heartbeat.
			if key ~= nil then key ..= ":" .. tostring(by) end
		end
		-- Its settings and keys are its own: no reader takes them for this machine's.
		out.remote = true
		return out, key
	end

	-- What this machine's clock shows more than the host's.
	function self.skew(row: Row): number
		local host = hosts[row.host]
		return if host ~= nil then skew(host) else 0
	end

	function self.ask(row: Row, call: string): string?
		local host = hosts[row.host]
		return if host ~= nil then host.reader:ask(row.path, call) else nil
	end

	-- Reads the next slice of a remote transcript: `done` gets what
	-- `tern.process.run` would give. One read a host at a time.
	function self.run(row: Row, state: TranscriptReader.ReadState, done: (any) -> ())
		local host = hosts[row.host]
		if host == nil or host.read ~= nil then error("the host cannot read now") end
		tokens += 1
		host.read = { token = load .. "." .. tokens, session = row.session, offset = state.offset, id = state.id,
			deadline = api.now() + Remote.READ_MS, done = done }
	end

	-- Whether `a` is an older write than `b`, or one of an older writer: a
	-- slow window can hand its answer over after another one's newer answer.
	-- Two panes can run one session: the older writer counts again once the
	-- newer one is silent (`silent`), as in Feed's reader.
	local function older(a: string, b: string, silent: boolean): boolean
		local bound, seq = string.match(a, "^%d+:([%d.]+):(%d+)$")
		local held, last = string.match(b, "^%d+:([%d.]+):(%d+)$")
		local x, y = tonumber(bound), tonumber(held)
		if x == nil or y == nil then return false end
		return (x < y and not silent) or (x == y and (tonumber(seq) :: number) < (tonumber(last) :: number))
	end

	local function wanted_of(host: Host): { [string]: boolean }
		local out: { [string]: boolean } = {}
		for _, window in host.windows do
			for _, file in window.panes do out[Feed.session_id(file) :: string] = true end
		end
		return out
	end

	local function started(service: string): number?
		local stamp = string.match(service, "^m(%d+%.%d+)%.")
		return tonumber(stamp)
	end

	local function take(host: Host, wanted: { [string]: boolean }, answer: any, now: number)
		if type(answer) ~= "table" or answer.v ~= Service.VERSION or type(answer.now) ~= "number" or type(answer.sessions) ~= "table" then return end
		local at = api.now()
		local service = if type(answer.service) == "string" and #answer.service <= 100 then answer.service else nil
		for id, left in host.retired do
			if at - left >= Remote.LATE_MS then host.retired[id] = nil end
		end
		if service ~= nil then
			local current = host.service
			if service ~= current then
				if host.retired[service] ~= nil then return end
				if current ~= nil then
					-- Another window can deliver the old load's first reply
					-- after the new one. A reboot resets the clock, so compare
					-- only while a late reply can still arrive.
					if host.service_at ~= nil and at - host.service_at < Remote.LATE_MS then
						local incoming, held = started(service), started(current)
						if incoming ~= nil and held ~= nil and incoming < held then return end
					end
					host.retired[current] = at
				end
				host.service = service
			end
			host.service_at = at
		end
		RemoteClock.note(host.clock, now - answer.now)
		-- Older services have only whole seconds, measured at reply time.
		-- Keep the order even after removal, but only for sessions still shown.
		local stamped = type(answer.snapshot) == "number"
		local order = if stamped then answer.snapshot else answer.now * 1000
		for session, row in answer.sessions do
			if not wanted[session] or type(row) ~= "table" then continue end
			local seen = host.observed[session]
			local held = host.sessions[session]
			local restarted = seen ~= nil and service ~= nil and service ~= seen.service
			if seen ~= nil and not restarted and order < seen.order then
				if service ~= nil then continue end
				-- An older package does not say that it restarted, and its clock
				-- can have gone back. The cursor tells: a removal of the held
				-- write, or another write (`older` below). Else wait until no
				-- late answer can come.
				local fits = held ~= nil and (held.cursor == row.cursor) == (row.gone == true)
				if not fits and at - seen.at < Remote.LATE_MS then continue end
			end
			if row.gone == true then
				if held == nil or held.cursor == row.cursor or restarted or (stamped and seen ~= nil and order > seen.order) then
					host.sessions[session], host.observed[session] = nil, { order = order, service = service, at = at }
				end
				continue
			end
			if held == nil and seen ~= nil and order == seen.order and not stamped and at - seen.at < Remote.LATE_MS then continue end
			if type(row.cursor) == "string" and held ~= nil and older(row.cursor, held.cursor, api.now() - held.at >= Feed.FRESH_S * 1000) then continue end
			if type(row.feed) == "string" and #row.feed <= Service.FEED_BYTES and type(row.cursor) == "string" then
				local ask = if type(row.ask) == "string" and #row.ask <= Service.ASK_BYTES then row.ask else nil
				-- The last look at the same process stands until the next one.
				local same = held ~= nil and string.match(held.cursor, "^%d+:") == string.match(row.cursor, "^%d+:")
				held = { cursor = row.cursor, raw = row.feed, ask = ask, live = if same then held.live else nil, live_at = if same then held.live_at else 0, at = api.now() }
				host.sessions[session] = held
			end
			-- An answer about another write than the held one proves nothing here.
			if held ~= nil and held.cursor == row.cursor then
				host.observed[session] = { order = order, service = service, at = at }
				if type(row.live) == "boolean" then held.live, held.live_at = row.live, now end
			end
		end
	end

	-- One message of a window's relay loop (lib/remote_window.luau): its
	-- panes, and what the host answered. The reply is the next request, so the
	-- cursors live here: a reload of this half asks for every feed again.
	function self.message(ev: any): any
		local data = ev.data
		if type(data) ~= "table" or (data.op ~= "remote_sync" and data.op ~= "remote_read_done" and data.op ~= "remote_pull") then return nil end
		if type(data.host) ~= "string" or data.host == "" or #data.host > 300 then return { sessions = {} } end
		local now = os.time()
		local host = hosts[data.host]
		local window = tostring(ev.window or "")
		-- Whether this window shows that session there (lib/remote_history.luau).
		local function owns(pane: number, session: string): boolean
			local held = if host ~= nil then host.windows[window] else nil
			local file = if held ~= nil then held.panes[pane] else nil
			return file ~= nil and Feed.session_id(file) == session
		end
		if data.op == "remote_pull" then
			if data.token ~= nil then Far.finish(window, data.token, data.answer) end
			return { request = Far.take(window, owns, api.now()) }
		end
		if data.op == "remote_read_done" then
			local read = if host ~= nil then host.read else nil
			if host ~= nil and read ~= nil and read.token == data.token and read.window == window then
				host.read = nil
				local result = data.result
				local good = type(result) == "table" and type(result.stdout) == "string" and #result.stdout <= Service.READ_BYTES and type(result.status) == "number"
				read.done(if good then { status = result.status, timed_out = result.timed_out == true, stdout = result.stdout, stderr = "" }
					else { status = 1, timed_out = true, stdout = "", stderr = "no answer from the host" })
			end
			return { ok = true }
		end
		if host == nil then
			host = new_host()
			hosts[data.host] = host
		end
		local panes: { [number]: string } = {}
		for key, file in if type(data.panes) == "table" then data.panes else {} do
			local pane = tonumber(key)
			if pane ~= nil and type(file) == "string" and #file <= 4096 and Feed.session_id(file) ~= nil then panes[pane] = file end
		end
		local name = window
		if data.up == false then
			Far.refuse(name, owns)
		elseif Far.waits(name, owns) then
			Far.refuse(name, function(pane: number, session: string): boolean
				local file = panes[pane]
				return owns(pane, session) and (file == nil or Feed.session_id(file) ~= session)
			end)
		end
		host.windows[name] = if next(panes) ~= nil then { at = api.now(), panes = panes } else nil
		local wanted = wanted_of(host)
		take(host, wanted, data.answer, now)
		local sessions: { [string]: string } = {}
		for session in wanted do
			local held = host.sessions[session]
			sessions[session] = if held ~= nil then held.cursor else ""
		end
		-- One window takes the read, and only one that reaches the host.
		local read = host.read
		if read ~= nil and data.up == false then
			if read.window == name then
				host.read = nil
				read.done({ status = 1, timed_out = true, stdout = "", stderr = "the host is offline" })
			end
			read = nil
		elseif read ~= nil and read.window ~= name then
			if read.window ~= nil and host.windows[read.window] ~= nil then
				read = nil
			else
				read.window, read.deadline = name, api.now() + Remote.READ_MS
			end
		end
		return { sessions = sessions, pull = if data.up ~= false and Far.waits(name, owns) then true else nil, read = if read ~= nil
			then { token = read.token, session = read.session, offset = read.offset, id = read.id } else nil }
	end

	pcall(api.on, "message", self.message)
	return self
end

return Remote
