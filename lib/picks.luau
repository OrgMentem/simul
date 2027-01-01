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

export type Want = { role: string?, effort: string? }

local count = 0

-- The decoded feed of `session` when its omp, in pane `pane`, takes picks.
local function taker(api: any, session: string, pane: number, now: number): any?
	local value = Feed.read_file(api, session)
	return if value ~= nil and type(value.picks) == "table" and type(value.pid) == "number" and value.pid > 0 and value.pid % 1 == 0
		and Feed.live_facts(value, session, now, pane) ~= nil then value else nil
end

-- Asks the omp of `session` in pane `pane` for `want`. The pick's id; nil when
-- that omp takes none.
function Picks.ask(api: any, pane: number, session: string, want: Want): string?
	local now = os.time()
	local value = taker(api, session, pane, now)
	if value == nil then return nil end
	count += 1
	-- Other VMs of this machine write here too.
	local id = string.format("%d-%d-%d-%06x", pane, now, count, math.random(0, 0xffffff))
	local wrote = pcall(api.fs.write, string.format("%s/picks/%d/%015d-%06d-%s.json", Feed.dir(api), value.pid, now * 1000, count, id), api.json.encode({
		schema = 1, id = id, session = session, role = want.role, effort = want.effort, at = now, ["until"] = now + Picks.UNTIL_S,
	}))
	return if wrote then id else nil
end

-- Whether omp answered the pick `id`, and why it did not do it (nil: it did).
function Picks.result(api: any, pane: number, session: string, id: string): (boolean, string?)
	local value = taker(api, session, pane, os.time())
	for _, row in if value ~= nil then value.picks else {} do
		if type(row) == "table" and row.id == id then
			return true, if type(row.error) == "string" then string.sub(row.error, 1, 300) else nil
		end
	end
	return false, nil
end

return Picks
