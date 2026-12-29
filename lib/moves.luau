--!strict
-- Panes an agent moved out of. Simul restarts an omp that is its pane's own
-- program in a new pane and closes the old one (lib/restart.luau
-- `Restart.DIRECT`): the agent keeps its omp session but gets a new pane
-- id. Simul keeps what it knows of an agent by pane id, so after such a
-- restart the card lost its classified reason, a crew worker that had
-- reported to its lead went to needs you, and the crew came apart (user,
-- 2026-11-29, 19 agents restarted from omp 19.2.1 to 19.3.0).
--
-- The window that ran the restart records the move here and moves the pane's
-- `since` spell (`simul.move_spell`). The host reads the record to carry the
-- links ledger to the new pane (`Links.publish`) and to read every pane id
-- that a feed or a transcript still gives for the old pane as the new pane
-- (`Moves.facts`): a lead's steers from its worker, a worker's envelope from
-- its lead, a message's `to`. Only the windows write the record (`Kv.shared`).
local C = require("./contracts")
local Kv = require("./kv")

local Moves = {}

Moves.KEY = "moves_v1"
-- How long a move counts: as long as an edge stays in the links ledger
-- (Links KEEP); a feed names a pane in its envelopes until the next turn.
Moves.KEEP_S = 86400
-- At most this many moves are kept, the newest.
Moves.LIMIT = 256
-- How long the host keeps what it knew of a pane that closed (host.luau
-- `Proc.parted`): a restart's new pane takes its reason, and the old pane
-- keeps its place in the links ledger while the restart runs.
Moves.PARTED_S = 120

-- Each moved pane's pane now.
export type Map = { [number]: number }

-- `session`: the omp session the agent ran (its id), when the restart knew it.
type Entry = { to: number, at: number, session: string? }

local function pane_id(value: any): boolean
	return type(value) == "number" and value > 0 and value % 1 == 0
end

-- The stored moves that still count at `now`, by old pane.
local function entries(raw: any, now: number): { [number]: Entry }
	local out: { [number]: Entry } = {}
	if type(raw) ~= "table" or raw.schema ~= 1 or type(raw.panes) ~= "table" then
		return out
	end
	for key, entry in raw.panes do
		local old = if type(key) == "string" then tonumber(key) else nil
		if old ~= nil and pane_id(old) and type(entry) == "table" and pane_id(entry.to) and entry.to ~= old
			and type(entry.at) == "number" and now - entry.at < Moves.KEEP_S and entry.at <= now + 60 then
			out[old] = { to = entry.to, at = entry.at,
				session = if type(entry.session) == "string" and entry.session ~= "" and #entry.session <= 200 then entry.session else nil }
		end
	end
	return out
end

-- The value to store once `old` moved to `new` at `now`, running `session`:
-- the moves that still count and this one, at most LIMIT, the newest.
function Moves.record(raw: any, old: number, new: number, now: number, session: string?): any
	local kept = entries(raw, now)
	kept[new] = nil
	kept[old] = { to = new, at = now, session = session }
	local order: { number } = {}
	for pane in kept do
		table.insert(order, pane)
	end
	table.sort(order, function(a: number, b: number): boolean
		if kept[a].at ~= kept[b].at then
			return kept[a].at > kept[b].at
		end
		-- A full ledger can have several moves in the cutoff second.
		if a == old or b == old then
			return a == old and b ~= old
		end
		return a < b
	end)
	local panes: { [string]: Entry } = {}
	for i, pane in order do
		if i > Moves.LIMIT then
			break
		end
		panes[tostring(pane)] = kept[pane]
	end
	return { schema = 1, panes = panes }
end

-- Each moved pane's pane now, from the stored value: a pane restarted twice
-- leads to its last pane; a cycle leads nowhere and is left out. With
-- `session_of` (the omp session a pane runs now, when known), a move whose
-- last pane runs another session than the move recorded (a `/new` or
-- `/resume` there) is left out too: that pane is another agent now. A session
-- that continues the recorded one (`session_of`'s second value, `forked_from`:
-- an edit of a sent message or a rewind) is the same agent. The second value
-- flags a destination with at least one mismatched move. A later move there
-- may still match: Links.publish checks each carried edge's own session.
function Moves.read(raw: any, now: number, session_of: ((number) -> (string?, { string }?))?): (Map, { [number]: boolean })
	local stored = entries(raw, now)
	local out: Map = {}
	local other: { [number]: boolean } = {}
	for old in stored do
		local at = old
		local seen: { [number]: boolean } = {}
		local sessions: { string } = {}
		while stored[at] ~= nil and not seen[at] do
			seen[at] = true
			local session = stored[at].session
			if session ~= nil then
				table.insert(sessions, session)
			end
			at = stored[at].to
		end
		if stored[at] == nil then
			local running: string?, before: { string }? = nil, nil
			if session_of ~= nil then
				running, before = session_of(at)
			end
			local same = true
			if running ~= nil then
				for _, session in sessions do
					if session ~= running and (before == nil or table.find(before, session) == nil) then
						same = false
					end
				end
			end
			if same then
				out[old] = at
			else
				other[at] = true
			end
		end
	end
	return out, other
end

-- Whether two maps hold the same moves.
function Moves.same(a: Map, b: Map): boolean
	for pane, to in a do
		if b[pane] ~= to then
			return false
		end
	end
	for pane in b do
		if a[pane] == nil then
			return false
		end
	end
	return true
end

local function moved_env(env: C.PromptEnv?, map: Map): C.PromptEnv?
	if env == nil or map[env.from_pane] == nil then
		return env
	end
	local out = Kv.shallow(env)
	out.from_pane = map[env.from_pane]
	return out
end

local function moved_envs(envs: { C.PromptEnv }?, map: Map): { C.PromptEnv }?
	if envs == nil then
		return nil
	end
	local out: { C.PromptEnv }? = nil
	for i, env in envs do
		local moved = moved_env(env, map) :: C.PromptEnv
		if moved ~= env then
			local list = out or Kv.shallow(envs)
			list[i] = moved
			out = list
		end
	end
	return out or envs
end

local function moved_hands(hands: { C.Hand }?, map: Map): { C.Hand }?
	if hands == nil then
		return nil
	end
	local out: { C.Hand }? = nil
	for i, hand in hands do
		local to = map[hand.to]
		if to ~= nil then
			local copy: any = Kv.shallow(hand)
			copy.to = to
			-- Links.reconcile marks the edge it makes, so it goes when this
			-- pane runs another session (Links.publish `others`).
			copy.moved = true
			local list = out or Kv.shallow(hands)
			list[i] = copy
			out = list
		end
	end
	return out or hands
end

-- `facts` with every pane id a moved pane's pane now: the envelopes' sender,
-- the messages' receiver and the lineage's parent pane. The same table when
-- none names a moved pane; else a copy that leaves the original facts intact.
function Moves.facts(facts: C.TurnFacts, map: Map): C.TurnFacts
	if next(map) == nil then
		return facts
	end
	local prompt_env = moved_env(facts.prompt_env, map)
	local steers = moved_envs(facts.steers, map)
	local hands = moved_hands(facts.handoffs, map)
	local lineage = facts.lineage
	if lineage ~= nil and map[lineage.parent_pane] ~= nil then
		local copy = Kv.shallow(lineage)
		copy.parent_pane = map[lineage.parent_pane]
		lineage = copy
	end
	if prompt_env == facts.prompt_env and steers == facts.steers and hands == facts.handoffs and lineage == facts.lineage then
		return facts
	end
	local out = Kv.shallow(facts)
	out.prompt_env, out.steers, out.handoffs, out.lineage = prompt_env, steers, hands, lineage
	return out
end

return Moves
