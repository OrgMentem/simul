--!strict
-- Run with: luau tests/primary.test.luau
local Primary = require("../lib/primary")
local Kv = require("../lib/kv")
local checks = 0
local function check(name: string, ok: boolean)
	assert(ok, name)
	checks += 1
	print("ok   " .. name)
end
local NOW = os.time()

local function process_output(pid: number, daemon: boolean): string
	local command = if daemon then "/Applications/Tern.app/Contents/Helpers/Tern Daemon.app/Contents/MacOS/tern daemon --socket /tmp/test.sock"
		else "/Applications/Tern.app/Contents/MacOS/tern --control /tmp/test.sock"
	return "PPID=" .. pid .. "\n  " .. pid .. " " .. command .. "\n"
end

-- Each process has its own cached WHOLE file. sync() represents Tern noticing
-- a file change; a set before sync overwrites unrelated keys with old values.
local function network(): any
	local disk: { [string]: any } = {}
	local writes = 0
	local net = {}
	function net.client(id: string, process: string?): any
		local view = table.clone(disk)
		local client: any = {}
		client.api = { kv = {
			get = function(key: string): any
				if client.unreadable then error("unreadable kv") end
				return view[key]
			end,
			set = function(key: string, value: any)
				view[key] = value
				disk = table.clone(view)
				writes += 1
			end,
		} }
		client.lease = Primary.new(client.api, id)
		if process ~= nil then assert(client.lease.identify(process)) end
		function client.sync() view = table.clone(disk) end
		function client.tick(at: number): boolean
			client.sync()
			return client.lease.tick(at)
		end
		return client
	end
	function net.value(): any return disk[Primary.KEY] end
	function net.writes(): number return writes end
	function net.rollback(value: any, stamp: any)
		disk[Primary.KEY], disk[Kv.stamp_key(Primary.KEY)] = value, stamp
	end
	return net
end

do
	local net = network()
	local a = net.client("a")
	check("acquisition does not publish on the claim's first tick", not a.tick(NOW))
	check("a single host becomes primary after settlement", a.tick(NOW + Primary.SETTLE_S))
	local count = net.writes()
	for n = Primary.SETTLE_S + 2, Primary.HEARTBEAT_S - 2, 2 do a.tick(NOW + n) end
	check("ordinary host ticks do not write heartbeats", net.writes() == count)
	a.tick(NOW + Primary.HEARTBEAT_S)
	check("one shared heartbeat every ten seconds", net.writes() == count + 2 and net.value().at == NOW + Primary.HEARTBEAT_S)
end

for _, order in { { "a", "b" }, { "b", "a" } } do
	local net = network()
	local first, second = net.client(order[1]), net.client(order[2])
	-- Both cached an empty file before either writes.
	first.lease.tick(NOW); second.lease.tick(NOW)
	for n = 2, 8, 2 do first.tick(NOW + n); second.tick(NOW + n) end
	first.sync(); second.sync()
	local a = if order[1] == "a" then first else second
	local b = if order[1] == "b" then first else second
	check("simultaneous claims converge to the lower id: " .. order[1], a.lease.owns(NOW + 8) and not b.lease.owns(NOW + 8))
	check("a losing lease guard cannot restore its old claim", #Kv.check(b.api, NOW + 8) == 0 and net.value().w == "a")
end

do
	local net = network()
	local a = net.client("b")
	a.tick(NOW); a.tick(NOW + 4)
	local b = net.client("a")
	check("a new lower-id host respects the established owner", not b.tick(NOW + 6) and net.value().w == "b")
	check("secondary waits while the old heartbeat is live", not b.tick(NOW + Primary.STALE_S - 1))
	check("expiry starts a new settled acquisition", not b.tick(NOW + Primary.STALE_S))
	check("secondary takes over when the primary disappears", b.tick(NOW + Primary.STALE_S + Primary.SETTLE_S))
	check("a paused former primary yields on return", not a.tick(NOW + Primary.STALE_S + Primary.SETTLE_S))
end

do
	local net = network()
	local a, b = net.client("a"), net.client("b")
	a.tick(NOW); a.tick(NOW + 4); b.tick(NOW + 4)
	-- A whole-file lost update rolls the lease and its stamp back to absent.
	net.rollback(nil, nil)
	a.sync(); b.sync()
	check("loss of the lease stops the former owner before its next tick", not a.lease.owns(NOW + 6))
	-- Again let both read the missing lease before either publishes its claim.
	a.lease.tick(NOW + 6); b.lease.tick(NOW + 6)
	for n = 8, 14, 2 do a.tick(NOW + n); b.tick(NOW + n) end
	a.sync(); b.sync()
	check("a lost lease converges without a lasting pair of primaries", a.lease.owns(NOW + 14) and not b.lease.owns(NOW + 14))
end

do
	local net = network()
	local a = net.client("a")
	a.tick(NOW); a.tick(NOW + 4)
	a.lease.protect({ "links_v1" })
	Kv.set(a.api, "links_v1", { rev = 1 })
	-- A delayed competing claim wins before the payload's guard expires.
	net.rollback({ w = "b", at = NOW + 5, since = NOW - 1 }, { w = "b", n = 1 })
	a.sync()
	-- Even an old, still-guarded payload cannot be repaired after demotion.
	a.api.kv.set("links_v1", nil)
	local count = net.writes()
	Kv.check(a.api, NOW + 6)
	check("demotion fences old payload repairs", net.writes() == count)
end

do
	local net = network()
	local a = net.client("a")
	a.tick(NOW); a.tick(NOW + 4)
	a.unreadable = true
	check("lease read failure fails closed", not a.lease.owns(NOW + 6) and not a.lease.tick(NOW + 6))
	a.unreadable = false
	check("a recovered read settles again before publishing", not a.tick(NOW + 8) and a.tick(NOW + 12))
end

do
	local daemon = Primary.parse_identity(process_output(62744, true))
	local app = Primary.parse_identity(process_output(50985, false))
	check("the parent probe identifies the daemon helper path with spaces", daemon ~= nil and daemon.pid == 62744 and daemon.daemon)
	check("the parent probe identifies an app process", app ~= nil and app.pid == 50985 and not app.daemon)
	local bare = Primary.parse_identity("PPID=42\n 42 /Applications/Tern.app/Contents/MacOS/tern\n")
	check("a Tern process without arguments is an app", bare ~= nil and not bare.daemon)
	local named = Primary.parse_identity("PPID=42\n 42 /Applications/Tern.app/Contents/MacOS/tern --title daemon\n")
	check("a daemon word in another argument does not identify the daemon", named ~= nil and not named.daemon)
	for _, bad in {
		"", "PPID=42\n", "PPID=42\n 43 /Applications/Tern.app/Contents/MacOS/tern daemon\n",
		"PPID=0\n 0 tern daemon\n", "PPID=42\n 42 /usr/bin/sleep 1\n",
		"PPID=42\n 42 tern daemon\nunexpected extra output\n",
	} do
		check("odd parent probe output stays unknown: " .. bad, Primary.parse_identity(bad) == nil)
	end
end

for _, daemon in { false, true } do
	local net = network()
	local output = process_output(42, daemon)
	local old = net.client("old", output)
	old.tick(NOW); old.tick(NOW + 4)
	local successor = net.client("new")
	check("a reload waits only while its process probe is pending", not successor.tick(NOW + 5))
	successor.lease.identify(output)
	check("a same-process reload takes over immediately: " .. tostring(daemon), successor.tick(NOW + 5))
	check("the successor publishes its process identity", net.value().pid == 42 and net.value().daemon == daemon and net.value().w == "new")
	old.sync()
	check("the predecessor no longer owns its successor's lease", not old.lease.owns(NOW + 5))
end

do
	local net = network()
	local app = net.client("a", process_output(11, false))
	app.tick(NOW); app.tick(NOW + 4)
	local daemon = net.client("z", process_output(22, true))
	check("a daemon immediately replaces an older app claim despite its higher writer id", daemon.tick(NOW + 6))
	check("the app contender cannot reclaim from a fresh daemon", not app.tick(NOW + 6))
	local newcomer = net.client("0", process_output(33, false))
	check("a new app also stands down for the daemon", not newcomer.tick(NOW + 8))
	daemon.tick(NOW + 16)
	check("daemon heartbeats keep the app secondary", not app.tick(NOW + 35))
	check("a gone daemon still expires after thirty seconds", not app.tick(NOW + 46))
	check("the app takes over a gone daemon after ordinary settlement", app.tick(NOW + 50))
end

for _, daemon in { false, true } do
	for _, order in { { "a", "b" }, { "b", "a" } } do
		local net = network()
		local first = net.client(order[1], process_output(11, daemon))
		local second = net.client(order[2], process_output(22, daemon))
		first.lease.tick(NOW); second.lease.tick(NOW)
		for n = 2, 8, 2 do first.tick(NOW + n); second.tick(NOW + n) end
		first.sync(); second.sync()
		local a = if order[1] == "a" then first else second
		local b = if order[1] == "b" then first else second
		check("same-kind contention retains the writer tie-break: " .. tostring(daemon) .. order[1],
			a.lease.owns(NOW + 8) and not b.lease.owns(NOW + 8))
	end
end

do
	local net = network()
	local daemon = net.client("z", process_output(22, true))
	daemon.tick(NOW); daemon.tick(NOW + 4)
	local unknown = net.client("a")
	check("an unanswered probe respects a fresh daemon lease", not unknown.tick(NOW + 6))
	check("an odd probe answer leaves identity unknown", not unknown.lease.identify("unavailable"))
	check("a failed probe still respects the live holder", not unknown.tick(NOW + 8))
	check("an unknown process can claim after expiry", not unknown.tick(NOW + 30) and unknown.tick(NOW + 34))
	check("an unknown claim does not invent process fields", net.value().pid == nil and net.value().daemon == nil)
end

do
	local net = network()
	local unknown = net.client("old")
	unknown.tick(NOW); unknown.tick(NOW + 4)
	local daemon = net.client("new", process_output(22, true))
	check("a daemon does not guess an unknown holder is an app", not daemon.tick(NOW + 6))
	check("an unknown holder keeps the ordinary expiry bound", not daemon.tick(NOW + 30) and daemon.tick(NOW + 34))
end

do
	local net = network()
	local host = net.client("a")
	host.tick(NOW); host.tick(NOW + 4)
	host.lease.identify(process_output(42, true))
	check("learning identity preserves current ownership", host.tick(NOW + 5))
	check("identity reaches the lease before the next heartbeat", net.value().pid == 42 and net.value().daemon == true and net.value().at == NOW + 5)
end

print(checks .. " checks passed")
