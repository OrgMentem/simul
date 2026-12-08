--!strict
-- Hyper+A's card in Simul (0.360.0, dev/queue-hotkey/PLAN.md). The window's
-- `queue-head` command shows the roster and asks it to open the head card of
-- Needs you; its `dismiss` command, with the roster in focus, asks that
-- roster to dismiss its open card that needs you, as `d` does there.
--
-- A card to open: the window cannot see the roster's cards, and a roster the
-- command has just opened has no list yet, so the window stores one request
-- per roster pane in kv `queue_open` and sends the roster block `ACT` to look
-- now; the roster's tick looks too (every 250 ms). The request waits until
-- that roster's list holds the agent (a new head can reach the window a
-- second before the roster) and goes stale after `STALE_S`. The roster half
-- keeps the id of the request it took per roster (`SEEN_KEY`), so a request
-- opens its card once.
--
-- A dismissal is the event alone (`DISMISS_ACT`): it acts on the card open
-- in the focused roster when it arrives, or not at all.
--
-- Both halves load this module: the window builds the request (`put`), the
-- roster acts on it (`consume`, `dismiss`, after `wire`).

local C = require("./contracts")
local Model = require("./model")

local Q = {}

Q.KEY = "queue_open"
Q.SEEN_KEY = "queue_open_seen"
-- The block actions that make a roster look now, and dismiss its open card.
Q.ACT = "simul-queue"
Q.DISMISS_ACT = "simul-queue-dismiss"
Q.STALE_S = 15

-- `at`: the window's `tern.now()`, which tells one request from the next;
-- `time`: `os.time()`, for staleness; `pane`: the card to open.
export type Request = { at: number, time: number, pane: number }

local function fresh(req: any, now: number): boolean
	return type(req) == "table" and type(req.at) == "number" and type(req.pane) == "number"
		and type(req.time) == "number" and now - req.time <= Q.STALE_S
end

-- What the window stores: `raw` (the key's value now) with roster pane
-- `roster`'s request replaced by `req`, and stale requests dropped.
function Q.put(raw: any, roster: number, req: Request, now: number): { [string]: Request }
	local out: { [string]: Request } = {}
	if type(raw) == "table" then
		for key, old in raw do
			if type(key) == "string" and fresh(old, now) then
				out[key] = old
			end
		end
	end
	out[tostring(roster)] = req
	return out
end

-- What the roster half gives this module (roster.luau wires it once its
-- functions exist): its rosters by pane, its `perform` and `notice`, whether
-- a mode owns the roster's screen now (`busy`: Edit spheres, a project page's
-- edit), the jump to an agent's pane that ignores the roster's own Focus
-- choice (`jump`, as the window's pane jump did before 0.360.0), and
-- `tern.kv`'s calls.
export type Wiring = {
	rosters: { [number]: any },
	perform: (roster: any, act: string, value: string?) -> (),
	notice: (roster: any, text: string) -> (),
	busy: (roster: any) -> boolean,
	jump: (roster: any, pane: number) -> (),
	get: (key: string) -> any,
	set: (key: string, value: any) -> (),
	now: () -> number,
}

local wired: Wiring? = nil
-- The id (`tostring(at)`) of the request each roster took, by roster pane.
local taken: { [string]: string } = {}
-- A request that waits for its agent in the roster's list, by roster pane:
-- its id and the roster's input count (`input_rev`) when it began to wait.
-- Input since then cancels it, so a late list never undoes your own pick.
local waiting: { [string]: { id: string, rev: number } } = {}
local loaded = false

function Q.wire(w: Wiring)
	wired = w
end

local function agents(roster: any): { C.Agent }?
	return if roster.list ~= nil then roster.list.agents else nil
end

-- Opens `pane`'s card in `roster`'s Agents view. A crew's card shows the
-- member asked for, also its lead (`row-open` picks a member other than the
-- lead itself). When the card cannot show (a mode owns the screen, or the
-- roster's Focus choice hides the agent), you go to the agent's pane instead.
local function open(w: Wiring, roster: any, pane: number)
	local ui = roster.ui
	if not w.busy(roster) then
		local agent = Model.by_pane(agents(roster), pane)
		local picks = ui.crew_pick
		local before = if agent ~= nil and agent.crew ~= nil and picks ~= nil then picks[agent.crew] else nil
		if agent ~= nil and agent.crew ~= nil then
			picks = picks or {}
			picks[agent.crew] = pane
			ui.crew_pick = picks
		end
		w.perform(roster, "row-open", tostring(pane))
		if ui.view == "agents" and C.open_pane(ui) == pane then
			return
		end
		if agent ~= nil and agent.crew ~= nil and ui.crew_pick ~= nil then
			ui.crew_pick[agent.crew] = before
		end
	end
	w.jump(roster, pane)
end

-- Acts on each roster's request it has not taken yet. Returns true when a
-- roster opened a card.
function Q.consume(): boolean
	local w = wired
	if w == nil then
		return false
	end
	local ok, raw = pcall(w.get, Q.KEY)
	if not ok or type(raw) ~= "table" then
		return false
	end
	if not loaded then
		loaded = true
		local ok_seen, seen = pcall(w.get, Q.SEEN_KEY)
		if ok_seen and type(seen) == "table" then
			for key, at in seen do
				if type(key) == "string" and type(at) == "string" then
					taken[key] = at
				end
			end
		end
	end
	local now = w.now()
	local acted, changed = false, false
	for pane, roster in w.rosters do
		local key = tostring(pane)
		local req = raw[key]
		local id = if type(req) == "table" then tostring(req.at) else nil
		if roster.excess or id == nil or taken[key] == id then
			continue
		end
		local live = fresh(req, now)
		local rev = roster.input_rev or 0
		local wait = waiting[key]
		if wait ~= nil and wait.id ~= id then
			wait = nil
		end
		-- Input since it began to wait: dropped.
		if live and wait ~= nil and wait.rev ~= rev then
			live = false
		end
		-- Not in this roster's list yet: wait for the next list, while fresh.
		if live and Model.by_pane(agents(roster), req.pane) == nil then
			waiting[key] = wait or { id = id :: string, rev = rev }
			continue
		end
		waiting[key] = nil
		taken[key] = id :: string
		changed = true
		if live then
			open(w, roster, req.pane)
			acted = true
		end
	end
	if changed then
		local keep: { [string]: string } = {}
		for pane in w.rosters do
			keep[tostring(pane)] = taken[tostring(pane)]
		end
		taken = keep
		pcall(w.set, Q.SEEN_KEY, keep)
	end
	return acted
end

-- The focused roster dismisses its open card that needs you, as `d` does:
-- not while a sheet or a project page takes the keys.
function Q.dismiss(roster: any)
	local w = wired
	local ui = roster.ui
	if w == nil or roster.excess or ui.sheet ~= nil or ui.page ~= nil then
		return
	end
	local pane = C.open_pane(ui)
	local agent = if pane ~= nil then Model.by_pane(agents(roster), pane) else nil
	if agent == nil or agent.lane ~= "needs" then
		w.notice(roster, "No card that needs you is open")
		return
	end
	w.perform(roster, "dismiss", tostring(pane))
end

-- Tests only: forget what was taken, as a new roster half would.
function Q.reset()
	wired, taken, waiting, loaded = nil, {}, {}, false
end

return Q
