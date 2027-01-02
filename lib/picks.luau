--!strict
-- A role or an effort that you pick on a card goes to Simul's omp extension
-- as a small file (omp/FEED.md §9.2), not as keys into the pane: a key goes to
-- whatever has the focus there, passes through the roles on the way, and
-- cannot go while a question is open. The extension changes the session in one
-- step and says in omp's feed what became of it.
--
-- Only for an omp on this machine whose fresh feed has `picks`. Another one (an
-- older extension, another host) gets omp's keys (lib/role_switch.luau).
local Feed = require("./feed")

local Picks = {}

-- How long omp may take a pick (s): less than the card waits for its result
-- (RoleSwitch.STEP_S), so none runs after the card gave up.
Picks.UNTIL_S = 10

-- `from_model`, `from_role`: what the card showed when you picked an effort.
export type Want = { role: string?, effort: string?, from_model: string?, from_role: string? }

-- What omp did with a pick: why not, or what it left the session on.
export type Result = { error: string?, model: string?, role: string?, effort: string? }

local count = 0
-- The picks whose file could not be written, until their card reads it.
local unwritten: { [string]: boolean } = {}

-- The decoded feed of `session` when its omp, in pane `pane`, takes picks. One
-- that names no pane can be another omp on the same session.
local function taker(api: any, session: string, pane: number, now: number): any?
	local value = Feed.read_file(api, session)
	return if value ~= nil and value.pane == pane and type(value.picks) == "table" and type(value.pid) == "number" and value.pid > 0 and value.pid % 1 == 0
		and Feed.live_facts(value, session, now, pane) ~= nil then value else nil
end

-- When the omp of `session` in pane `pane` bound it, if it takes picks now.
function Picks.bound(api: any, pane: number, session: string): number?
	local value = taker(api, session, pane, os.time())
	return if value ~= nil and type(value.bound_at) == "number" then value.bound_at else nil
end

-- Asks the omp of `session` in pane `pane` for `want`. The pick's id; nil when
-- that omp takes none, and why when the request could not be written.
function Picks.ask(api: any, pane: number, session: string, want: Want): (string?, string?)
	local now = os.time()
	local value = taker(api, session, pane, now)
	if value == nil then return nil end
	count += 1
	-- Other VMs of this machine write here too.
	local id = string.format("%d-%d-%d-%06x", pane, now, count, math.random(0, 0xffffff))
	local wrote, written = pcall(api.fs.write, string.format("%s/picks/%d/%015d-%06d-%s.json", Feed.dir(api), value.pid, now * 1000, count, id), api.json.encode({
		schema = 1, id = id, session = session, role = want.role, effort = want.effort, from_model = want.from_model, from_role = want.from_role, at = now, ["until"] = now + Picks.UNTIL_S,
	}))
	if not wrote then return nil, "Simul could not write its request" end
	-- Tern writes off-thread, and a failure comes later.
	if written ~= nil then
		written:next(function(_, err: any)
			if err ~= nil then unwritten[id] = true end
		end)
	end
	return id
end

-- At most 300 bytes of `text`, in whole characters.
local function brief(text: string): string
	local out = string.sub(text, 1, 300)
	while utf8.len(out) == nil and #out > 0 do out = string.sub(out, 1, -2) end
	return out
end

-- What omp did with the pick `id`; nil until it answered.
function Picks.result(api: any, pane: number, session: string, id: string): Result?
	if unwritten[id] then
		unwritten[id] = nil
		return { error = "Simul could not write its request" }
	end
	local value = taker(api, session, pane, os.time())
	for _, row in if value ~= nil then value.picks else {} do
		if type(row) == "table" and row.id == id then
			local function word(v: any): string? return if type(v) == "string" and #v <= 300 then v else nil end
			if row.error ~= nil then return { error = brief(tostring(row.error)) } end
			return { model = word(row.model), role = word(row.model_role), effort = word(row.effort_configured) }
		end
	end
	return nil
end

return Picks
