--!strict
-- The `simul_message` tool between two hosts (omp/FEED.md §10.1), in the host
-- half of each: the same code runs on both. A window that shows the other host
-- carries what waits here to it and brings back what waits there
-- (lib/remote_window.luau `mail`); neither host opens a connection.
--
-- Beside the feeds, in `remote/`:
--   id                   this host's own name for the others: two can share a host name
--   peers/<host>~<window>.json   the agents there that one window shows
--   outbox/<host>/       messages of this host's omps (omp/simul-feed.ts):
--     <name>.json          waits; its sender can still take it back
--     <name>.json.sent     on its way: the other host can have it
--     <name>.json.done     what became of it, for its sender
--   seen/<host>/<session>~<id>/   a message that came from there, and what
--                        became of it, once for all: `msg` not in the inbox
--                        yet, `no` refused (why it was, or the message and
--                        beside it `why`), neither: it was put there
--   wake/<session>       when this host began to wake that omp: written before
--                        Tern gets the command, by one host half
--   .wake-lock           held while a script takes or releases a claim
-- More than one host half can run on a host (lib/primary.luau), and any of
-- them can stop at any step: so what they decide is in these files.
--
-- A pane number means nothing on another host, and a window has numbers of its
-- own for the panes there. So a message names omp sessions, and each host gives
-- every agent of another one a number that its omps use as a pane's
-- (`address`).
--
-- What a host sends is not trusted: a message is made anew from the fields
-- that an inbox takes, and it goes only to a session whose feed takes messages.
-- Kept small: `tools/remote-package` ships it to other hosts.
local Run = require("./history_run")

local Mail = {
	-- What a `remote_feed` answer says as `mail`.
	VERSION = 1,
	-- A body as the inbox takes it, with its escapes under its 1 MiB.
	BODY_BYTES = 262144,
	FILE_BYTES = 1048576,
	-- Messages in one exchange: the next one takes the rest.
	BATCH = 4,
	AGENTS = 200,
	-- The peers file is written again after so long: its age tells a sender
	-- whether a window still carries messages.
	PEERS_S = 20,
	-- The other host never said what became of a message that went.
	LOST_S = 600,
	-- A receiver takes one this much older still: the clocks differ, and an
	-- answer can wait in a window. Under the day that `seen` keeps ids.
	LATE_S = 1200,
	-- Tern's limit for a wake, and the start of the omp. As long again, each
	-- message for that omp gets the same answer; then another wake may begin.
	WAKE_S = 45,
	-- Rows that one exchange reads of a list from another host.
	ROWS = 64,
	FIRST = 2 ^ 52 + 2 ^ 51, -- omp/simul-feed.ts REMOTE_FIRST
	KINDS = { request = true, reply = true, message = true } :: { [string]: boolean },
}

local function id_ok(id: any): boolean
	return type(id) == "string" and #id <= 64 and string.match(id, "^[%w_-]+$") ~= nil
end
local function session_ok(id: any): boolean
	return type(id) == "string" and #id <= 128 and string.match(id, "^[%w][%w.%-]*$") ~= nil and string.find(id, "..", 1, true) == nil
end
local function line(value: any, limit: number): string
	local text = if type(value) == "string" then string.gsub(value, "%c+", " ") else ""
	if #text <= limit then return text end
	local to = limit
	while to > 0 and bit32.band(string.byte(text, to + 1), 0xC0) == 0x80 do to -= 1 end
	return string.sub(text, 1, to)
end

-- A host's name as a file name; two names never share one, and none starts
-- with a dot.
function Mail.folder(host: string): string
	local function code(c: string): string return string.format("_%02x", string.byte(c)) end
	return (string.gsub((string.gsub(host, "[^%w@.-]", code)), "^%.", code))
end

-- When a message was written, by its file's name; nil for any other name.
local function written(file: any): number?
	local ms = if type(file) == "string" and #file <= 200 then string.match(file, "^(%d+)%-%d+%-%d+%-[%w_-]+%.json$") else nil
	return if ms ~= nil then tonumber(ms) :: number / 1000 else nil
end

-- The number that stands on this host for the agent of `session` on `host`: the
-- same after a restart, and over every pane id that Tern gives out (from 2^52,
-- a host slot times 2^46 for the first hosts of a window).
function Mail.address(host: string, session: string): number
	local text = host .. "\n" .. session
	local a, b = 7, 11
	for i = 1, #text do
		local byte = string.byte(text, i)
		a = (a * 257 + byte) % 2147483629
		b = (b * 263 + byte) % 1048573
	end
	return Mail.FIRST + a * 2 ^ 20 + b
end

-- The fields of a message that another host takes; nil for no message.
function Mail.message(value: any): any?
	if type(value) ~= "table" or not id_ok(value.id) or not session_ok(value.from_session)
		or not session_ok(value.to_session) or Mail.KINDS[value.kind] == nil or type(value.expects_reply) ~= "boolean"
		or type(value.body) ~= "string" or #value.body > Mail.BODY_BYTES or (value.reply_to ~= nil and not id_ok(value.reply_to)) then
		return nil
	end
	return { id = value.id, from_session = value.from_session, from_title = line(value.from_title, 200), to_session = value.to_session,
		kind = value.kind, expects_reply = value.expects_reply, reply_to = value.reply_to, body = value.body }
end

-- Decides one message: puts it (stdin) into an inbox, or with no pid refuses it
-- (stdin: why). Exit 0: it is in the inbox, 7: it was so before this call, 6: it is refused, whoever did so
-- and when; 4: no live omp has that pid, 3: nothing could be written.
-- The folder in `seen` appears whole, with the message in it, so a call that
-- stops anywhere leaves a state that the next one ends. `mv` puts a folder
-- INTO one that is there: then another call came first. The renames of `msg`
-- have one winner.
Mail.POST = [==[
umask 077
root=$1 session=$2 name=$3 host=$4 id=$5 pid=$6
seen=$root/remote/seen/$host/$session~$id
stage=$root/remote/seen/$host/.$id.$$
box=$root/inbox/$session
there=7
settled() {
	[ -d "$seen" ] || return 0
	[ -e "$seen/msg" ] && return 0
	rm -rf "$stage"
	[ -e "$seen/no" ] && exit 6
	exit $there
}
mkdir -p "$stage" || exit 3
find "$root/remote/seen" -mindepth 2 -maxdepth 2 -type d -mmin +1440 -exec rm -rf {} + 2>/dev/null
if [ -n "$pid" ]; then part=msg; else part=no; fi
{ cat >"$stage/$part" && : >"$stage/key"; } || { rm -rf "$stage"; exit 3; }
settled
if [ -n "$pid" ]; then
	kill -0 "$pid" 2>/dev/null || { rm -rf "$stage"; exit 4; }
	mkdir -p "$box"
fi
[ -d "$seen" ] || mv -f "$stage" "$seen" 2>/dev/null
if [ -n "$pid" ]; then
	mv -f "$seen/msg" "$box/$name" 2>/dev/null && there=0
elif [ -e "$seen/msg" ]; then
	for own in "$stage" "$seen/${stage##*/}"; do ln "$own/no" "$seen/why" 2>/dev/null; done
	[ -e "$seen/why" ] && mv -f "$seen/msg" "$seen/no" 2>/dev/null
fi
rm -rf "$stage" "$seen/${stage##*/}"
[ -d "$seen" ] || exit 3
settled
exit 3
]==]

-- Stores what became of messages that went: a file and its answer, in turn. The
-- first answer stands. It is there, whole, before the message goes.
Mail.DONE = [==[
umask 077
cd "$1" || exit 1
shift
while [ $# -gt 1 ]; do
	if [ -e "$1.sent" ]; then
		printf %s "$2" >".$1.$$" && ln ".$1.$$" "$1.done" 2>/dev/null
		rm -f ".$1.$$"
		[ -e "$1.done" ] && rm -f "$1.sent"
	fi
	shift 2
done
exit 0
]==]

-- Gives this host its own name for the others, if it has none: the link has
-- one winner.
Mail.NAME = [==[
umask 077
mkdir -p "$1" || exit 1
printf %s "$2" >"$1/.id.$$" && ln "$1/.id.$$" "$1/id" 2>/dev/null
rm -f "$1/.id.$$"
]==]

-- Claims messages of an outbox: a rename has one winner, the sender that takes
-- its message back (it removes the file) or one host half.
Mail.CLAIM = [==[
cd "$1" || exit 1
shift
for file; do mv "$file" "$file.sent" 2>/dev/null; done
exit 0
]==]

-- Claims the wake of a session: exit 0 for the one call that may run it. `$3` is
-- what the caller read there; with anything else there, another call came
-- first. An empty `$4` releases that exact claim. The kernel holds the lock for as
-- long as this script runs and frees it however that ends; its file stays, so
-- no call can take away the lock of another one. A call that finds it held, for
-- any session, ends: its message comes again.
Mail.WAKE = [==[
umask 077
mkdir -p "$1" && cd "$1" || exit 3
exec 9>>../.wake-lock || exit 3
if command -v flock >/dev/null 2>&1; then
	flock -n 9
elif command -v perl >/dev/null 2>&1; then
	perl -MFcntl=:flock -e 'open(my $f, ">&=", 9) or exit 1; flock($f, LOCK_EX | LOCK_NB) or exit 1'
else
	exit 4
fi || exit 1
code=1
if [ "$(cat "./$2" 2>/dev/null)" = "$3" ]; then
	if [ -n "$4" ]; then
		printf %s "$4" >../.wake-next && mv -f ../.wake-next "./$2" && code=0
	else
		rm -f "./$2" && code=0
	fi
fi
exit $code
]==]

-- `tern`: the path of this host's Tern command line, nil when there is none.
-- `allowed`: whether you let agents of other hosts write to the ones here.
function Mail.install(api: any, tern: () -> string?, allowed: () -> boolean): boolean
	local root = Run.feed_dir(api)
	local dir = root .. "/remote"
	local serial = 0
	local wrote: { [string]: { at: number, text: string } } = {}
	-- When a message went last, in exchanges: the ones that wait longest go first.
	local offered: { [string]: number } = {}
	local exchanges = 0

	local function read(path: string): any?
		local ok, raw = pcall(api.fs.read, path, Mail.FILE_BYTES)
		if not ok or type(raw) ~= "string" then return nil end
		local decoded, value = pcall(api.json.decode, raw)
		return if decoded and type(value) == "table" then value else nil
	end
	local function run(argv: { string }, stdin: string?, done: (number?, string?) -> ())
		local started = pcall(api.process.run, argv, { stdin = stdin, timeout_ms = 10000 }, function(result: any)
			done(if result.timed_out == true then nil else result.status, result.stdout)
		end)
		if not started then done(nil) end
	end

	-- This host's own name for the others; no secret, it only has to differ.
	local function own_id(done: (string?) -> ())
		local function stored(): string?
			local ok, raw = pcall(api.fs.read, dir .. "/id", 100)
			return if ok and type(raw) == "string" and #raw == 14 and string.match(raw, "^%x+$") ~= nil then raw else nil
		end
		local id = stored()
		if id ~= nil then return done(id) end
		local seed = string.format("%s %.9f %.6f %d", tostring({}), os.clock(), api.now(), math.random(2 ^ 31 - 1))
		run({ "/bin/sh", "-c", Mail.NAME, "simul-mail", dir, string.format("%014x", Mail.address(tostring(os.time()), seed)) }, nil, function() done(stored()) end)
	end

	-- The agents of `host` that `window` shows, for this host's omps to read:
	-- a file a window, which they put together.
	local function peers(host: string, name: string, window: string, list: any)
		if type(list) ~= "table" then return end
		local now = os.time()
		local agents: { any } = {}
		for i = 1, math.min(#list, Mail.AGENTS) do
			local given = list[i]
			if type(given) == "table" and session_ok(given.session) then
				table.insert(agents, { pane = Mail.address(host, given.session), session = given.session, title = line(given.title, 200), state = line(given.state, 40), cwd = line(given.cwd, 1000) })
			end
		end
		local file = Mail.folder(host) .. "~" .. Mail.folder(line(window, 60)) .. ".json"
		local text = api.json.encode(api.json.array(agents))
		local last = wrote[file]
		if last ~= nil and last.text == text and now - last.at < Mail.PEERS_S and now >= last.at then return end
		api.fs.mkdir(dir .. "/peers")
		api.fs.write(dir .. "/peers/" .. file, api.json.encode({ at = now, host = name, agents = api.json.array(agents) }))
		wrote[file] = { at = now, text = text }
	end

	-- What became of messages that went from here. A sender removes the message
	-- before the answer, so a stop in between sends nothing again.
	local function settle(host: string, rows: { any }, done: () -> ())
		local folder = dir .. "/outbox/" .. Mail.folder(host)
		local argv = { "/bin/sh", "-c", Mail.DONE, "simul-mail", folder }
		local first = #argv
		for i = 1, math.min(#rows, Mail.ROWS) do
			local row = rows[i]
			if type(row) ~= "table" or written(row.file) == nil or not api.fs.exists(folder .. "/" .. row.file .. ".sent") then continue end
			offered[folder .. "/" .. row.file] = nil
			table.insert(argv, row.file)
			table.insert(argv, api.json.encode({ ok = row.ok == true, reason = if row.ok ~= true then line(row.reason, 300) else nil }))
		end
		if #argv == first then return done() end
		run(argv, nil, done)
	end

	-- The messages that wait here for `host`, and whether one of them goes for
	-- the first time. One that went before goes again until the other host says
	-- what became of it.
	local function waiting(host: string, done: ({ any }, boolean) -> ())
		if not allowed() then return done({}, false) end
		local folder = dir .. "/outbox/" .. Mail.folder(host)
		local function names(): { string }
			local listed, found = pcall(api.fs.list, folder)
			return if listed then found else {}
		end
		local function collect()
			local open: { string } = {}
			for _, name in names() do
				local file = string.match(name, "^(.+)%.sent$")
				if file == nil or written(file) == nil then continue end
				if api.fs.exists(folder .. "/" .. file .. ".done") then
					-- A host half stopped while it settled this one.
					pcall(api.fs.remove, folder .. "/" .. name)
				else
					table.insert(open, file)
				end
			end
			local function last(file: string): number return offered[folder .. "/" .. file] or 0 end
			table.sort(open, function(a, b) return if last(a) == last(b) then a < b else last(a) < last(b) end)
			exchanges += 1
			local out: { any } = {}
			local fresh = false
			local bad: { any } = {}
			for _, file in open do
				if #out >= Mail.BATCH then break end
				local message = Mail.message(read(folder .. "/" .. file .. ".sent"))
				if message == nil then
					table.insert(bad, { file = file, ok = false, reason = "it is no message that another host takes" })
					continue
				end
				fresh = fresh or last(file) == 0
				offered[folder .. "/" .. file] = exchanges
				message.file = file
				table.insert(out, message)
			end
			settle(host, bad, function() done(out, fresh) end)
		end
		local argv = { "/bin/sh", "-c", Mail.CLAIM, "simul-mail", folder }
		local first = #argv
		for _, name in names() do
			local file = string.match(name, "^(.+%.json)%.%a+$") or name
			local at = written(file)
			if at == nil then continue end
			-- Its sender waits seconds, not minutes: what is older has none.
			if math.abs(os.time() - at) > Mail.LOST_S then
				pcall(api.fs.remove, folder .. "/" .. name)
				offered[folder .. "/" .. file] = nil
			elseif name == file and #argv - first < Mail.BATCH then
				table.insert(argv, name)
			end
		end
		if #argv == first then return collect() end
		run(argv, nil, collect)
	end

	-- The command that wakes the hibernated pane of `session`, nil when it has
	-- none; then also whether every window answered. A Tern command sees one
	-- window's panes, so it looks in each.
	local function sleeping(session: string, done: ({ string }?, boolean) -> ())
		local cli = tern()
		if cli == nil then return done(nil, true) end
		local windows: { string | false } = { false }
		local complete = true
		local function look(i: number)
			local key = windows[i]
			if key == nil then return done(nil, complete) end
			local function argv(command: string): { string }
				local out = { cli, command }
				if key ~= false then
					table.insert(out, "--window")
					table.insert(out, key :: string)
				end
				return out
			end
			local inspect = argv("inspect")
			table.insert(inspect, "--json")
			run(inspect, nil, function(status, out)
				local decoded, info = pcall(api.json.decode, if status == 0 then out else "")
				if not decoded or type(info) ~= "table" or type(info.panes) ~= "table" then
					complete = false
					return look(i + 1)
				end
				if i == 1 then
					for _, client in if type(info.clients) == "table" then info.clients else {} do
						local other = if type(client) == "table" then client.window else nil
						if type(other) == "string" and table.find(windows, other) == nil then table.insert(windows, other) end
					end
				end
				for _, row in info.panes do
					if type(row) == "table" and row.hibernated == true and type(row.pane) == "number" and type(row.omp_session_file) == "string"
						and string.sub(row.omp_session_file, -(#session + 7)) == "_" .. session .. ".jsonl" then
						local command = argv("wake")
						table.insert(command, string.format("%d", row.pane))
						return done(command, true)
					end
				end
				look(i + 1)
			end)
		end
		look(1)
	end

	-- One message that came: into its session's inbox. `done` gets true when it
	-- was put there, false and why when it never will be, and nil when that is
	-- not known yet: the other host sends it again.
	local function post(host: string, name: string, window: string, given: any, done: (boolean?, string?) -> ())
		local message = Mail.message(given)
		if message == nil then return done(false, "it is no message that this host takes") end
		local session = message.to_session
		local waking = dir .. "/wake/" .. session
		local function decide(pid: string, text: string, answer: (number?) -> ())
			serial = (serial + 1) % 1000000
			local file = string.format("%015d-%07d-%06d-%s.json", os.time() * 1000, 0, serial, message.id)
			run({ "/bin/sh", "-c", Mail.POST, "simul-mail", root, session, file, Mail.folder(host), message.id, pid }, text, answer)
		end
		local function said(status: number?, why: string?)
			if status == 0 or status == 7 then return done(true) end
			if status ~= 6 then return done(nil) end
			local seen = dir .. "/seen/" .. Mail.folder(host) .. "/" .. session .. "~" .. message.id
			local ok, kept = pcall(api.fs.read, seen .. "/why", 300)
			if not ok then ok, kept = pcall(api.fs.read, seen .. "/no", 300) end
			done(false, if ok and type(kept) == "string" and kept ~= "" then kept else why or "its omp has ended")
		end
		-- Every copy of the message gets the first answer, so one that comes
		-- after a refusal starts nothing.
		local function refuse(why: string)
			-- With the switch off nothing is decided.
			if not allowed() then return done(nil) end
			decide("", why, function(status) said(status, why) end)
		end
		if math.abs(os.time() - (written(given.file) or 0)) > Mail.LATE_S then return done(false, "it came too late") end
		local function served(): any?
			local value = read(root .. "/" .. session .. ".json")
			return if value ~= nil and value.session_id == session and type(value.pid) == "number" and value.pid % 1 == 0 and value.pid > 1 then value else nil
		end
		local function held_claim(): string
			local ok, raw = pcall(api.fs.read, waking, 1000)
			return if ok and type(raw) == "string" then (string.gsub(raw, "\n+$", "")) else ""
		end
		local function release(held: string, next_step: () -> ())
			run({ "/bin/sh", "-c", Mail.WAKE, "simul-mail", dir .. "/wake", session, held, "" }, nil, next_step)
		end
		-- A successful post clears only the claim that preceded this feed.
		local prior = held_claim()
		local feed = served()
		local live = feed ~= nil
		-- Whether another omp has written the feed since this look at it.
		local function started(): boolean
			local value = served()
			return value ~= nil and (feed == nil or value.pid ~= feed.pid or value.bound_at ~= feed.bound_at)
		end
		-- The claim on this session's wake as it is on disk, "" for none, and how
		-- long ago it was made: nil when it counts no more.
		local function claim(): (string, number?)
			local raw = held_claim()
			if raw == "" then return "", nil end
			local decoded, held = pcall(api.json.decode, raw)
			if not decoded or type(held) ~= "table" or type(held.at) ~= "number" then return raw, nil end
			local since = os.time() - held.at
			return raw, if since >= 0 and since < 2 * Mail.WAKE_S then since else nil
		end
		local function asleep()
			local before, since = claim()
			if since ~= nil then
				if since < Mail.WAKE_S or started() then return done(nil) end
				return refuse("Tern hibernated it, and its omp did not start again")
			end
			sleeping(session, function(command, complete)
				if not allowed() then return done(nil) end
				if command == nil then
					-- The next copy of the message looks again.
					if not complete then return done(nil) end
					-- Another window can have begun the wake during the look: then its
					-- pane sleeps no more, and its omp has no feed yet. The claim goes
					-- only after that feed came, so it is read first.
					local _, begun = claim()
					if begun ~= nil or started() then return done(nil) end
					return refuse("its omp has ended")
				end
				-- Windows can claim in the same second, even for the same message.
				local owner = string.format("%s:%.9f:%d", line(window, 60), os.clock(), math.random(2 ^ 31 - 1))
				local mine = api.json.encode({ at = os.time(), owner = owner })
				run({ "/bin/sh", "-c", Mail.WAKE, "simul-mail", dir .. "/wake", session, before, mine }, nil, function(status)
					if status == 4 then return refuse("Simul needs flock or Perl on this host to wake the agent") end
					if status ~= 0 then return done(nil) end
					if not allowed() or started() then
						return release(mine, function() done(nil) end)
					end
					run(command, nil, function(woke)
						-- With no status the wake can still go on: the claim stays.
						if woke == nil or woke == 0 then return done(nil) end
						release(mine, function()
							if started() then return done(nil) end
							refuse("Tern hibernated it and could not wake it")
						end)
					end)
				end)
			end)
		end
		if live and feed.inbox ~= 2 then return refuse("its omp runs without a current Simul inbox; restart that omp") end
		local text = api.json.encode({ id = message.id, pid = if live then feed.pid else nil, from_pane = Mail.address(host, message.from_session), from_host = line(name, 100),
			from_title = message.from_title, kind = message.kind, expects_reply = message.expects_reply, reply_to = message.reply_to, body = message.body })
		-- An inbox refuses a larger file.
		if #text > Mail.FILE_BYTES then return refuse("it is too large") end
		-- With no feed the script still knows a message that was decided before;
		-- no omp has the pid 0x7fffffff.
		decide(string.format("%d", if live then feed.pid else 0x7fffffff), text, function(status)
			if status == 4 then return asleep() end
			if status == 0 and prior ~= "" then return release(prior, function() said(status) end) end
			said(status)
		end)
	end

	-- One exchange with `data.host`: takes what came, and answers with what
	-- became of it and what waits here.
	local function exchange(ev: any, data: any)
		local host, name = data.host, line(data.name, 100)
		local window = tostring(ev.window or "")
		local told, err = pcall(peers, host, name, window, data.peers)
		if not told then api.log.warn("simul: cannot write the agents of another host", tostring(err)) end
		local came = if type(data.deliver) == "table" then data.deliver else {}
		local done: { any } = {}
		local function step(i: number)
			local given = came[i]
			-- You can turn the switch off between two of them.
			if given == nil or i > Mail.BATCH or not allowed() then
				return waiting(host, function(out, fresh)
					own_id(function(id)
						ev:reply({ v = Mail.VERSION, id = id, fresh = fresh, done = api.json.array(done), deliver = api.json.array(out) })
					end)
				end)
			end
			post(host, name, window, given, function(ok, reason)
				if ok ~= nil and type(given) == "table" and written(given.file) ~= nil then table.insert(done, { file = given.file, ok = ok, reason = reason }) end
				step(i + 1)
			end)
		end
		settle(host, if type(data.done) == "table" then data.done else {}, function() step(1) end)
	end

	return (pcall(api.on, "message", function(ev: any): any
		local data = ev.data
		if type(data) ~= "table" or data.op ~= "remote_mail" then return nil end
		if not allowed() then return { v = Mail.VERSION, error = "off" } end
		if data.v ~= Mail.VERSION or type(data.host) ~= "string" or data.host == "" or #data.host > 100 then return { v = Mail.VERSION, error = "version" } end
		exchange(ev, data)
		return nil
	end))
end

return Mail
