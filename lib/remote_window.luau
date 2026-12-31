--!strict
-- The window's side of the remote feed (omp/FEED.md §10). Only a window can
-- call another host, and only the host half draws cards, so this relays: it
-- asks the host what changed, hands the answer to this machine's host half,
-- and gets the next request back. It never decodes a feed on the way (a
-- window half has 50 ms a call); it keeps the newest one of each session for
-- the actions that read omp's receipts from it.
--
-- Short requests on a clock, not one held open: while a call waits, Tern
-- looks at it every 16 ms on the window's thread.
local Feed = require("./feed")
local Kv = require("./kv")
local Mail = require("./remote_mail")
local RemoteClock = require("./remote_clock")
local Service = require("./remote_service")

local Window = {
	STEP_MS = 1000, -- while an agent there works or waits
	IDLE_MS = 3000,
	MISSING_MS = 15000,
	OFFLINE_MS = 10000,
	SEND_MS = 5000,
	READ_MS = 10000,
	-- Between two looks for messages, and for a host half to write what came.
	MAIL_STEP_MS = 2000,
	MAIL_MS = 60000,
	MAIL_MORE = 8, -- exchanges that follow one at once
	-- The script there has 20 s (lib/history_run.luau).
	HISTORY_MS = 24000,
	-- Answers lost in a row before the card says so.
	LOST = 3,
	SKEW_S = RemoteClock.SKEW_S,
}

type Relay = {
	key: string, name: string, state: string, answered: boolean?, busy_until: number, due: number, lost: number,
	request: any?, reading: { token: string }?, clock: RemoteClock.Clock, gone: { [string]: boolean },
	generation: number, pending: { string },
	-- That host's id while it is connected, whether it sends conversations,
	-- and until when a request for one can be on its way.
	id: any?, history: boolean?, pulling: number, pull_round: number,
	-- The card keeps its pages while the next connection negotiates history.
	last_history: boolean?,
	-- Whether it takes messages, when the next look for some is, and what it
	-- answered that this machine's host half has not got yet.
	mail: boolean?, mail_due: number, mail_back: any?, mail_round: number,
}
type Known = { relay: Relay, session: string }

local relays: { [string]: Relay } = {}
local known: { [number]: Known } = {}
-- Includes remote panes without a usable session or a unique owner.
local away: { [number]: number } = {}
-- By host and session: two hosts can run copies of one session.
local kept: { [string]: { raw: string, cursor: string, relay: Relay, value: any?, skew: number? } } = {}

-- Whether what the host half stored for `pane` (`facts`: its `omp_session`) is
-- of the session that remote pane shows now. False for every local pane.
function Window.reads(pane: number, facts: any): boolean
	local row = known[pane]
	return row ~= nil and type(facts) == "table" and facts.omp_session == row.session
end

local function kept_key(relay: Relay, session: string): string
	return relay.key .. "\n" .. session
end

-- The facts the host half stored for a remote `pane`, with the turn's times in
-- this machine's time, which the window compares them with; nil when they are
-- not of the session it shows now. The same table for the same facts.
local shifted: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
function Window.facts(pane: number, facts: any): any?
	-- A local pane can have had this number and a copy of the same session.
	if not Window.reads(pane, facts) or type(facts.remote) ~= "table" then return nil end
	local by = facts.remote.skew
	if type(by) ~= "number" or by == 0 then return facts end
	local out = shifted[facts]
	if out == nil then
		out = Kv.shallow(facts)
		for _, name in { "turn_at", "turn_started" } do
			if type(out[name]) == "number" then out[name] += by end
		end
		if type(facts.step) == "table" and type(facts.step.since) == "number" then
			out.step = Kv.shallow(facts.step)
			out.step.since += by
		end
		shifted[facts] = out
	end
	return out
end

-- The host of a remote omp and how its feed does (Contracts.Remote); nil for
-- a local pane.
function Window.status(pane: number): { host: string, state: string, history: boolean? }?
	local row = known[pane]
	if row == nil then return nil end
	local relay = row.relay
	return { host = relay.name, state = if relay.state == "ready" and relay.gone[row.session] then "nofeed" else relay.state, history = relay.last_history }
end

local function host_key(host: any): string
	return if type(host.address) == "string" and host.address ~= "" then host.address else tostring(host.name)
end

-- The same for any agent: one the relay does not know (yet), or that is no
-- omp, still is another host's when that host lists its pane and this machine
-- does not. A pane that nobody lists just opened: nil.
function Window.where(cx: any, pane: number, hosts: { any }?): { host: string, state: string, history: boolean? }?
	if hosts == nil then
		local ok, rows = pcall(function() return cx.hosts:list() end)
		if not ok or type(rows) ~= "table" then return Window.status(pane) end
		hosts = rows
	end
	local owner: any = nil
	for _, host in hosts do
		if type(host.panes) == "table" and table.find(host.panes, pane) ~= nil then
			if host.kind ~= "remote" or owner ~= nil then return nil end
			owner = host
		end
	end
	if owner == nil then return nil end
	local row = known[pane]
	if row ~= nil and row.relay.key == host_key(owner) then return Window.status(pane) end
	return { host = tostring(owner.name), state = "ready" }
end

local function shift(rows: any, by: number)
	if type(rows) ~= "table" then return end
	for _, row in rows do
		if type(row) == "table" then
			row.key = row.at
			for _, name in { "at", "started_at", "done_at" } do
				if type(row[name]) == "number" then row[name] += by end
			end
		end
	end
end

-- The decoded feed file of the omp in `pane`, whose session is `session`, as
-- Feed.read_file, wherever it runs. A remote one's write, receipt and run
-- times use this machine's clock. The prompt keeps the writer's time until
-- `turn_started`. The pane decides, never the session alone: a host could name a
-- session of this machine's.
function Window.file(api: any, session: string, pane: number): any?
	local row = known[pane]
	if row == nil then return if away[pane] == nil then Feed.read_file(api, session) else nil end
	local held = if row.session == session then kept[kept_key(row.relay, session)] else nil
	if held == nil then return nil end
	local by = held.relay.clock.value or 0
	if math.abs(by) > Window.SKEW_S then return nil end
	if held.value == nil or held.skew ~= by then
		local ok, value = pcall(api.json.decode, held.raw)
		if not ok or type(value) ~= "table" then return nil end
		value.pane = nil
		if type(value.updated_at) == "number" then value.updated_at += by end
		for _, name in { "sends", "compactions", "handoffs", "side_runs" } do shift(value[name], by) end
		if type(value.run) == "table" and type(value.run.started_at) == "number" then value.run.started_at += by end
		held.value, held.skew = value, by
	end
	local value = held.value
	-- The host's clock has whole seconds: a fresh write can read as a moment ahead.
	if type(value.updated_at) == "number" then value.updated_at = math.min(value.updated_at, os.time()) end
	return value
end

-- Compare a fresh prompt with the card using the same clock correction.
-- The relay and host half can round the same sample in different seconds.
-- Leave the cached feed alone: another action can read it again.
function Window.turn_started(pane: number, value: any, facts: any): number?
	local started = if type(value.turn) == "table" then value.turn.started_at else nil
	if type(started) ~= "number" then return nil end
	local row = known[pane]
	if row == nil then return started end
	local by = if Window.reads(pane, facts) and type(facts.remote) == "table" then facts.remote.skew else nil
	return started + (if type(by) == "number" then by else row.relay.clock.value or 0)
end

local function refused(err: string): string?
	if string.find(err, "isn't running on this host", 1, true) or string.find(err, "has no `message` handler", 1, true) then return "missing" end
	if string.find(err, "too old", 1, true) then return "tern" end
	return nil
end

-- Takes in the answer to `asked` (the sessions of the request). Returns what
-- the host half gets of it: only those sessions, each at most its size.
local function take(relay: Relay, answer: any, asked: { [string]: string }, cursors: { [string]: string }): any?
	relay.lost, relay.answered = 0, true
	if type(answer) ~= "table" or answer.v ~= Service.VERSION or answer.error ~= nil or type(answer.sessions) ~= "table" or type(answer.now) ~= "number" then
		relay.history, relay.last_history, relay.mail = nil, nil, nil
		relay.state = "old"
		return nil
	end
	relay.history = if answer.history == Service.HISTORY then true else nil
	relay.last_history = relay.history
	relay.mail = if answer.mail == Mail.VERSION then true else nil
	RemoteClock.note(relay.clock, os.time() - answer.now)
	relay.state = if math.abs(relay.clock.value or 0) > Window.SKEW_S then "clock" else "ready"
	local rows: { [string]: any } = {}
	for session in asked do
		local row = answer.sessions[session]
		if type(row) ~= "table" then continue end
		if row.later == true then
			table.insert(relay.pending, session)
			continue
		end
		relay.gone[session] = if row.gone == true then true else nil
		if row.gone == true then
			kept[kept_key(relay, session)] = nil
			-- Older services have no snapshot order. Keep the host half's
			-- original cursor even if this window needed a full copy.
			rows[session] = { gone = true, cursor = cursors[session] }
			continue
		end
		local out: any = { cursor = row.cursor, live = row.live }
		if type(row.feed) == "string" and #row.feed <= Service.FEED_BYTES and type(row.cursor) == "string" then
			kept[kept_key(relay, session)] = { raw = row.feed, cursor = row.cursor, relay = relay }
			out.feed = row.feed
			out.ask = if type(row.ask) == "string" and #row.ask <= Service.ASK_BYTES then row.ask else nil
		end
		rows[session] = out
	end
	return { v = answer.v, now = answer.now, service = if type(answer.service) == "string" then answer.service else nil, snapshot = if type(answer.snapshot) == "number" then answer.snapshot else nil, sessions = rows }
end

-- Has the host read a transcript for the host half, once for each request.
local function fetch(cx: any, id: any, relay: Relay, read: any)
	if type(read) ~= "table" or (relay.reading ~= nil and read.token == relay.reading.token) then return end
	relay.reading = read
	cx.hosts:send(id, { op = "remote_read", v = Service.VERSION, session = read.session, offset = read.offset, id = read.id }, { timeout_ms = Window.READ_MS }):next(function(result: any, err: any, cx2: any)
		if relays[relay.key] ~= relay or relay.reading ~= read then return end
		local fits = err == nil and type(result) == "table" and type(result.stdout) == "string" and #result.stdout <= Service.READ_BYTES
		cx2.hosts:send("local", { op = "remote_read_done", host = relay.key, token = read.token, result = if fits
			then { status = result.status, timed_out = result.timed_out, stdout = result.stdout } else nil })
	end)
end

-- Brings the host half's requests for a conversation (lib/remote_history.luau)
-- to that host, one after the other: each answer gets the next request back.
local function pull(api: any, cx: any, relay: Relay, token: any?, answer: any?)
	relay.pull_round += 1
	local serial = relay.pull_round
	local function current(): boolean return relays[relay.key] == relay and relay.pull_round == serial end
	relay.pulling = api.now() + Window.SEND_MS
	cx.hosts:send("local", { op = "remote_pull", host = relay.key, token = token, answer = answer }, { timeout_ms = Window.SEND_MS }):next(function(reply: any, err: any, cx2: any)
		if not current() then return end
		local request = if err == nil and type(reply) == "table" then reply.request else nil
		if type(request) ~= "table" or relay.id == nil or not relay.history then
			relay.pulling = 0
			return
		end
		relay.pulling = api.now() + Window.HISTORY_MS + Window.SEND_MS
		cx2.hosts:send(relay.id, { op = "remote_history", v = Service.VERSION, session = request.session, run = request.run, unit = request.unit, files = request.files },
			{ timeout_ms = Window.HISTORY_MS }):next(function(got: any, lost: any, cx3: any)
			if not current() then return end
			pull(api, cx3, relay, request.token, if lost == nil then got else nil)
		end)
	end)
end

-- Looks for such requests now: a card that opened does not wait for the next round.
function Window.nudge(api: any, cx: any)
	for _, relay in relays do
		if relay.history and relay.id ~= nil and api.now() >= relay.pulling then pull(api, cx, relay) end
	end
end

-- Carries `simul_message` between this machine and `relay`'s host
-- (lib/remote_mail.luau): what waits here goes there, then what waits there
-- comes here, until neither has more. An answer that gets lost is no harm:
-- each side sends a message again until it knows what became of it. `ours`,
-- `theirs`: the agents of each side, `me`: this machine's name, `on`: whether
-- you still allow it, `left`: how many more exchanges may follow at once.
local function mail(api: any, cx: any, relay: Relay, me: string, ours: { any }, theirs: { any }, on: () -> boolean, left: number)
	relay.mail_round += 1
	local serial = relay.mail_round
	local function current(): boolean return relays[relay.key] == relay and relay.mail_round == serial end
	relay.mail_due = api.now() + Window.MAIL_MS
	local function over() relay.mail_due = api.now() + Window.MAIL_STEP_MS end
	-- This window can stop showing that host, or you allowing it, meanwhile.
	local function open(): boolean return relay.id ~= nil and relay.mail == true and on() end
	local function some(list: any): boolean return type(list) == "table" and next(list) ~= nil end
	local back = relay.mail_back or {}
	cx.hosts:send("local", { op = "remote_mail", v = Mail.VERSION, host = relay.key, name = relay.name, peers = theirs,
		done = back.done, deliver = back.deliver }, { timeout_ms = Window.MAIL_MS }):next(function(here: any, err: any, cx2: any)
		if not current() then return end
		if err ~= nil or type(here) ~= "table" or type(here.id) ~= "string" then return over() end
		relay.mail_back = nil
		if not open() then return over() end
		-- After the first exchange, only for something that did not go before.
		if left < Window.MAIL_MORE and not some(here.done) and here.fresh ~= true then return over() end
		relay.mail_due = api.now() + Window.MAIL_MS
		cx2.hosts:send(relay.id, { op = "remote_mail", v = Mail.VERSION, host = here.id, name = me, peers = ours,
			done = here.done, deliver = here.deliver }, { timeout_ms = Window.MAIL_MS }):next(function(there: any, lost: any, cx3: any)
			if not current() then return end
			if lost ~= nil or type(there) ~= "table" or there.error ~= nil then return over() end
			if not some(there.done) and not some(there.deliver) then return over() end
			relay.mail_back = { done = there.done, deliver = there.deliver }
			if left <= 0 or not open() then return over() end
			mail(api, cx3, relay, me, ours, theirs, on, left - 1)
		end)
	end)
end

-- Finish one pass over the wanted sessions before asking again for writes
-- that fit. `later` goes back on top, so a busy feed cannot fill every
-- answer. Keep only names from this pass; always use the current cursors.
local function batch(relay: Relay, sessions: { [string]: string }): { [string]: string }
	local asked: { [string]: string } = {}
	local pending = relay.pending
	local count = 0
	while #pending > 0 and count < Service.SESSIONS do
		local session = table.remove(pending) :: string
		if sessions[session] ~= nil then
			asked[session] = sessions[session]
			count += 1
		end
	end
	if count == 0 then
		for session, cursor in sessions do
			if count < Service.SESSIONS then
				asked[session] = cursor
				count += 1
			else
				table.insert(pending, session)
			end
		end
	end
	return asked
end

-- One round for one host: ask it, hand the answer over, keep the next request.
local function round(api: any, cx: any, id: any, relay: Relay, panes: { [string]: string }, every: number)
	-- From this round's start, less half a step: the loop's steps are never
	-- exactly STEP_MS apart.
	local start = api.now()
	relay.generation += 1
	local generation = relay.generation
	local function current(): boolean
		return relays[relay.key] == relay and relay.generation == generation
	end
	local function finish(ms: number)
		relay.busy_until, relay.due = 0, start + ms - Window.STEP_MS / 2
	end
	local function hand(cx2: any, answer: any, first: boolean?)
		cx2.hosts:send("local", { op = "remote_sync", host = relay.key, panes = panes, answer = answer, up = id ~= nil }, { timeout_ms = Window.SEND_MS }):next(function(request: any, err: any, cx3: any)
			if not current() then return end
			relay.request = if err == nil and type(request) == "table" and type(request.sessions) == "table" then request else nil
			-- The host half holds a feed only of a host that answered: this window
			-- can have reloaded since.
			for _, cursor in if relay.request ~= nil then relay.request.sessions else {} do
				if cursor ~= "" then relay.answered = true end
			end
			if relay.request ~= nil and id ~= nil then fetch(cx3, id, relay, relay.request.read) end
			if relay.request ~= nil and relay.request.pull and relay.history and id ~= nil and api.now() >= relay.pulling then pull(api, cx3, relay) end
			local soon = first and relay.request ~= nil and id ~= nil
			finish(if soon then 0
				elseif id == nil then Window.OFFLINE_MS
				elseif relay.state == "missing" or relay.state == "old" or relay.state == "tern" then Window.MISSING_MS
				else every)
		end)
	end
	relay.busy_until = start + 3 * Window.SEND_MS
	local request = relay.request
	if id == nil or request == nil then return hand(cx, nil, true) end
	-- The host half names the write it holds. This window needs that write too,
	-- for the receipts: a window that opened or reloaded since asks for it.
	local asked = batch(relay, request.sessions)
	for _, file in panes do
		local session = Feed.session_id(file) :: string
		local held = kept[kept_key(relay, session)]
		if asked[session] ~= nil and (held == nil or held.cursor ~= asked[session]) then asked[session] = "" end
	end
	cx.hosts:send(id, { op = "remote_feed", v = Service.VERSION, sessions = asked }, { timeout_ms = Window.SEND_MS }):next(function(answer: any, err: any, cx2: any)
		if not current() then return end
		if err ~= nil then
			local why = refused(tostring(err))
			relay.lost += 1
			if why ~= nil then
				relay.history, relay.last_history, relay.mail = nil, nil, nil
				relay.state = why
			elseif relay.lost >= Window.LOST then
				relay.state = if relay.answered then "silent" else "mute"
			end
			-- Tell the host half the panes are still shown, without an answer.
			relay.request = nil
			return finish(if why ~= nil then Window.MISSING_MS else every)
		end
		hand(cx2, take(relay, answer, asked, request.sessions))
	end)
end

-- `asks`: false when this Tern must hold no request open (Window.start); the
-- cards then say so. `mails`: whether to carry messages between the hosts,
-- too (the `remote_messages` setting).
function Window.step(api: any, cx: any, agents: { any }, asks: boolean?, mails: (() -> boolean)?)
	local seen: { [string]: boolean } = {}
	local shown: { [number]: Known } = {}
	local sessions: { [string]: boolean } = {}
	local local_host: any = nil
	local me = "this computer"
	local rows = cx.hosts:list()
	-- A pane number that this machine lists, or a second host, names no remote
	-- agent: whose it is cannot be told.
	local owners: { [number]: number } = {}
	for _, host in rows do
		if host.kind == "local" then local_host, me = host, tostring(host.name) end
		for _, pane in if type(host.panes) == "table" then host.panes else {} do
			owners[pane] = (owners[pane] or 0) + 1
		end
	end
	if local_host == nil then return end
	local local_panes = if type(local_host.panes) == "table" then local_host.panes else {}
	-- The omps of `panes` that a message can go to.
	local function side(panes: any, here: boolean): { any }
		local out: { any } = {}
		for _, agent in agents do
			local file = agent.omp_session_file
			-- A resumed file's name can hold another id than the session's own:
			-- of an omp here the feed says which.
			local session = if type(file) == "string" and agent.state ~= "exited" and owners[agent.pane] == 1 and table.find(panes, agent.pane) ~= nil
				then agent.omp_session or (if here then nil else Feed.session_id(file)) else nil
			if session == nil then continue end
			table.insert(out, { session = session, title = agent.name, state = agent.state, cwd = agent.cwd })
		end
		return out
	end
	local ours: { any }? = nil
	for _, host in rows do
		if host.kind ~= "remote" or type(host.panes) ~= "table" then continue end
		local here: { [number]: boolean } = {}
		for _, pane in host.panes do
			if owners[pane] == 1 then here[pane] = true end
		end
		local key = host_key(host)
		local relay = relays[key]
		local panes: { [string]: string } = {}
		local active = false
		for _, agent in agents do
			local file = agent.omp_session_file
			local session = if here[agent.pane] and agent.state ~= "exited" and type(file) == "string" then Feed.session_id(file) else nil
			if session == nil then continue end
			if relay == nil then
				relay = { key = key, name = tostring(host.name), state = "ready", busy_until = 0, due = 0, lost = 0, clock = RemoteClock.new(),
					gone = {}, generation = 0, pending = {}, pulling = 0, pull_round = 0, mail_due = 0, mail_round = 0 } :: any
				relays[key] = relay
			end
			panes[tostring(agent.pane)] = file
			shown[agent.pane] = { relay = relay :: Relay, session = session }
			sessions[kept_key(relay :: Relay, session)] = true
			active = active or agent.state == "working" or agent.state == "waiting_input"
		end
		if relay == nil or next(panes) == nil then continue end
		seen[key] = true
		relay.name = tostring(host.name)
		if asks == false then
			relay.state = "here"
			continue
		end
		local up = host.state == "connected"
		local id = if up then host.id else nil
		if relay.id ~= id then
			-- Invalidate both legs of the old round, even if Tern reused the
			-- host slot on reconnect or changed it between two steps.
			relay.id, relay.request, relay.reading = id, nil, nil
			-- Only the new connection can say which requests it accepts.
			relay.history, relay.mail = nil, nil
			-- An exchange from the old connection cannot hold up the new
			-- one or deliver its answer after a reconnect to the same slot.
			relay.pull_round += 1
			relay.mail_round += 1
			relay.pulling, relay.mail_due, relay.mail_back = 0, 0, nil
			relay.generation += 1
			table.clear(relay.pending)
			relay.state, relay.due, relay.lost, relay.busy_until = "ready", 0, 0, 0
		end
		if not up then relay.state = "offline" end
		local now = api.now()
		if now >= relay.busy_until and now >= relay.due then
			round(api, cx, if up then host.id else nil, relay, panes, if active then Window.STEP_MS else Window.IDLE_MS)
		end
		if mails ~= nil and mails() and up and relay.mail and now >= relay.mail_due then
			if ours == nil then ours = side(local_panes, true) end
			mail(api, cx, relay, me, ours, side(host.panes, false), mails, Window.MAIL_MORE)
		end
	end
	for _, pane in local_panes do owners[pane] = nil end
	known, away = shown, owners
	for key, relay in relays do
		if not seen[key] then
			relays[key] = nil
			-- Do not leave this window's old claim on a pane for WINDOW_S.
			if asks ~= false and relay.state ~= "here" then
				cx.hosts:send("local", { op = "remote_sync", host = key, panes = {}, up = false }, { timeout_ms = Window.SEND_MS })
			end
			continue
		end
		for session in relay.gone do
			if not sessions[kept_key(relay, session)] then relay.gone[session] = nil end
		end
	end
	for key in kept do
		if not sessions[key] then kept[key] = nil end
	end
end

-- The loop. `agents`: the window's newest list; `mails`: whether you let
-- agents of two hosts write to each other. The phone's window half has
-- no host half of its own to relay to.
function Window.start(api: any, agents: () -> { any }, mails: () -> boolean)
	if api.runtime.os == "ios" then return end
	-- Tern before 1.0.3 quits the window when a plugin unloads while another
	-- one's request to a host is open, and here one often is. This event came
	-- with 1.0.3; an older Tern raises for it.
	local asks = pcall(api.on, "review_changed", function() end)
	local warned = false
	local function loop(cx: any)
		api.timer(Window.STEP_MS, loop)
		if cx == nil then return end
		local ok, err = pcall(Window.step, api, cx, agents(), asks, mails)
		if not ok and not warned then
			warned = true
			api.log.warn("simul: cannot relay a remote feed", tostring(err))
		end
		if asks then
			local asked, why = pcall(require("./remote_spheres").step, api, cx, agents())
			if not asked and not warned then
				warned = true
				api.log.warn("simul: cannot ask for the spheres of another host", tostring(why))
			end
		end
	end
	api.timer(Window.STEP_MS, loop)
end

return Window
