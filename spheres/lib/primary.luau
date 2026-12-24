--!strict
-- Tern can keep an app-side host VM alive after the daemon reattaches. Elect
-- one publisher without disabling the other VM's block-local read models.
-- kv has no compare-and-set: new claims settle for two host ticks. A known
-- process successor or daemon replacing an app owner can take over at once.
-- Every side effect rechecks the lease; stale file copies still prevent a mutex.
local Kv = require("./kv")
local Primary = { KEY = "host_primary_v1", HEARTBEAT_S = 10, STALE_S = 30, SETTLE_S = 4 }
local runtimes: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

export type Identity = { pid: number, daemon: boolean }
type Lease = { w: string, at: number, since: number, pid: number?, daemon: boolean? }

-- One shell child reports its parent and ps confirms that pid and executable.
-- Reject partial, mismatched or unrelated output instead of guessing app/daemon.
function Primary.parse_identity(text: string): Identity?
	local parent, reported, command = string.match(text, "^PPID=(%d+)\r?\n%s*(%d+)%s+([^\r\n]+)%s*$")
	local pid = tonumber(parent)
	if pid == nil or pid <= 0 or pid > 2147483647 or tonumber(reported) ~= pid or command == nil then return nil end
	command = string.gsub(command, "%s+$", "")
	local args = string.match(command, "^.-/tern%s+(.+)$") or string.match(command, "^tern%s+(.+)$")
	if args == nil then
		if command ~= "tern" and not string.match(command, "/tern$") then return nil end
		args = ""
	end
	return { pid = pid, daemon = string.match(args, "^(%S+)") == "daemon" }
end

local function identified(raw: any): boolean
	return type(raw.pid) == "number" and raw.pid > 0 and raw.pid <= 2147483647
		and raw.pid % 1 == 0 and type(raw.daemon) == "boolean"
end
local function live(raw: any, now: number): boolean
	return type(raw) == "table" and type(raw.w) == "string" and raw.w ~= ""
		and type(raw.at) == "number" and type(raw.since) == "number"
		and raw.since <= raw.at and raw.at <= now and now - raw.at < Primary.STALE_S
end
local function before(a: Lease, b: Lease): boolean
	return a.since < b.since or (a.since == b.since and a.w < b.w)
end

function Primary.new(api: any, writer: string?): any
	assert(runtimes[api] == nil, "one primary elector per host VM")
	local id = writer or string.format("%x.%x.%x", os.time(), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
	local claim: Lease? = nil
	local ready_at: number? = nil
	local identity: Identity? = nil
	local self = {}
	local function read(): (boolean, any)
		return pcall(api.kv.get, Primary.KEY)
	end
	function self.identify(text: string): boolean
		identity = Primary.parse_identity(text)
		return identity ~= nil
	end
	function self.identified(): boolean
		return identity ~= nil
	end
	-- Whether this VM runs in the session daemon; false while unknown. A window
	-- without its daemon runs a host half of its own.
	function self.in_daemon(): boolean
		return identity ~= nil and identity.daemon
	end
	function self.owns(now: number?): boolean
		local at = now or os.time()
		local ok, held = read()
		local ours = ok and claim ~= nil and live(held, at) and live(claim, at)
			and held.w == id and held.since == claim.since
		if not ours then ready_at = nil end
		return ours and ready_at ~= nil and at >= ready_at
	end
	function self.tick(now: number?): boolean
		local at = now or os.time()
		local ok, held = read()
		if not ok then ready_at = nil; return false end
		if claim ~= nil and not live(claim, at) then claim, ready_at = nil, nil end
		local immediate = false
		local since = if claim then claim.since else at
		if live(held, at) and (claim == nil or held.w ~= id or held.since ~= claim.since) then
			ready_at = nil
			if identity ~= nil and identified(held) then
				if identity.pid == held.pid then
					-- A reload replaces the VM, not its process.
					immediate, since = true, held.since
				elseif identity.daemon and not held.daemon then
					immediate, since = true, at
				elseif not identity.daemon and held.daemon then
					claim = nil
					return false
				end
			end
			-- Same-kind/unknown contenders keep the original ordering. A
			-- newcomer cannot preempt a live holder just for its writer id.
			if not immediate and (claim == nil or not before(claim, held)) then claim = nil; return false end
		elseif live(held, at) and claim ~= nil then
			if ready_at == nil then ready_at = at + Primary.SETTLE_S end
			-- Learning our identity must reach the lease before a later reload,
			-- even when the ordinary heartbeat is not due yet.
			if at - claim.at < Primary.HEARTBEAT_S
				and (identity == nil or (held.pid == identity.pid and held.daemon == identity.daemon)) then
				return at >= ready_at
			end
		else
			ready_at = nil
		end
		local next_claim: Lease = { w = id, at = at, since = since,
			pid = if identity then identity.pid else nil,
			daemon = if identity then identity.daemon else nil }
		-- The lease's own recovery goes through election, not blind Kv.check
		-- repair: a rollback must not revive a defeated contender's stamp.
		Kv.shared(api, Primary.KEY, next_claim)
		claim = next_claim
		if immediate then ready_at = at
		elseif ready_at == nil then ready_at = at + Primary.SETTLE_S end
		return self.owns(at)
	end
	function self.protect(keys: { string })
		for _, key in keys do Kv.fence(api, key, self.owns) end
	end
	Kv.fence(api, Primary.KEY, function() return false end)
	runtimes[api] = self
	return self
end

-- Links.publish fails closed even if a caller forgets its outer host guard.
function Primary.owns(api: any, now: number?): boolean
	local owner = runtimes[api]
	return owner ~= nil and owner.owns(now)
end
return Primary
