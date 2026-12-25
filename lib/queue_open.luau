--!strict
-- Hyper+A's card in Simul (0.360.0, dev/queue-hotkey/PLAN.md). The window's
-- `queue-head` command shows the roster and asks it to open the head card of
-- Needs you; its `dismiss` command, with the roster in focus, asks that
-- roster to dismiss its open card that needs you, as `d` does there.
--
-- A card to open: the window cannot see the roster's cards, and a roster the
-- command has just opened has no list yet, so the window stores one request
-- per roster pane in kv `queue_open`. The block action carries the request
-- too: it can beat the background kv writer. If the block is not listening
-- yet, its tick reads kv every 250 ms. The request waits until
-- that roster's list holds the agent (a new head can reach the window a
-- second before the roster) and goes stale after `STALE_S`. The roster half
-- keeps the order of the last request it took per roster (`SEEN_KEY`), so
-- neither a reload nor a delayed write reopens an earlier card.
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

-- `at` is a sequence, not a clock. Keep its wire name so a window can
-- continue from old requests and marks. Only expiry uses wall time.
export type Request = { at: number, time: number, pane: number }

type Order = { time: number, at: number }

local function ordered(req: any): boolean
	return type(req) == "table" and type(req.time) == "number" and type(req.at) == "number"
end

local function valid(req: any): boolean
	return ordered(req) and type(req.pane) == "number"
end

-- Older hosts stored tostring(at) rather than a record.
local function mark(value: any): number?
	if type(value) == "string" then return tonumber(value) end
	return if ordered(value) then value.at else nil
end

-- A queued write may not have reached the daemon, and another writer can
-- replace the snapshot. Never issue the same sequence twice in this VM.
local issued = 0

-- After a restart either record can be ahead: the window may have saved
-- the request first, or the block may have acted on the event first.
function Q.put(raw: any, seen: any, roster: number, pane: number, now: number): { [string]: Request }
	local key = tostring(roster)
	local prior = if type(raw) == "table" then raw[key] else nil
	local saved = if type(seen) == "table" then seen[key] else nil
	issued = math.max(issued, mark(prior) or 0, mark(saved) or 0) + 1
	local out: { [string]: Request } = {}
	if type(raw) == "table" then
		for other, old in raw do
			if other ~= key and type(other) == "string" and valid(old) and now - old.time <= Q.STALE_S then
				out[other] = old
			end
		end
	end
	out[key] = { at = issued, time = now, pane = pane }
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
local taken: { [string]: Order } = {}
-- Input since a request began waiting for its agent cancels the request.
local waiting: { [string]: { at: number, rev: number } } = {}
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
		-- The tab you asked for, not the one the card followed its agent to.
		local follow = ui.crew_follow
		if agent ~= nil and agent.crew ~= nil then
			picks = picks or {}
			picks[agent.crew] = pane
			ui.crew_pick, ui.crew_follow = picks, nil
		end
		w.perform(roster, "row-open", tostring(pane))
		if ui.view == "agents" and C.open_pane(ui) == pane then
			return
		end
		if agent ~= nil and agent.crew ~= nil and ui.crew_pick ~= nil then
			ui.crew_pick[agent.crew], ui.crew_follow = before, follow
		end
	end
	w.jump(roster, pane)
end

-- Order before checking expiry: a clock change can make a newer request
-- expire before an older one. Never act on that older request instead.
local function newest(a: any, b: any): any
	if not valid(a) then return if valid(b) then b else nil end
	return if valid(b) and b.at > a.at then b else a
end

-- Act once, whether the request came by action or through the timer.
function Q.consume(target: any?, request: any?): boolean
	local w = wired
	if w == nil then
		return false
	end
	local now = w.now()
	if target ~= nil then
		target.queue_latest = newest(target.queue_latest, request)
	end
	local ok, raw = pcall(w.get, Q.KEY)
	if not loaded then
		local ok_seen, seen = pcall(w.get, Q.SEEN_KEY)
		if not ok_seen then return false end
		loaded = true
		if type(seen) == "table" then
			for key, order in seen do
				local at = mark(order)
				if type(key) == "string" and at ~= nil then
					taken[key] = if type(order) == "string" then { at = at, time = now } else order
				end
			end
		end
	end
	local acted, changed = false, false
	for pane, roster in w.rosters do
		local key = tostring(pane)
		local stored = if ok and type(raw) == "table" then raw[key] else nil
		local req = newest(stored, roster.queue_latest)
		roster.queue_latest = nil
		if roster.excess or req == nil then continue end
		local last = taken[key]
		if last ~= nil and req.at <= last.at then continue end
		local live = now - req.time <= Q.STALE_S
		local rev = roster.input_rev or 0
		local wait = waiting[key]
		if wait ~= nil and wait.at ~= req.at then
			wait = nil
		end
		-- Input since it began to wait: dropped.
		if live and wait ~= nil and wait.rev ~= rev then
			live = false
		end
		-- Not in this roster's list yet: wait for the next list, while fresh.
		if live and Model.by_pane(agents(roster), req.pane) == nil then
			roster.queue_latest = req
			waiting[key] = wait or { at = req.at, rev = rev }
			continue
		end
		waiting[key] = nil
		taken[key] = { time = req.time, at = req.at }
		changed = true
		if live then
			open(w, roster, req.pane)
			acted = true
		end
	end
	if changed then
		-- Another roster can still be starting after a reload. Keep its
		-- mark as long as the request could still open a card.
		for key, order in taken do
			local pane = tonumber(key)
			if pane == nil or (w.rosters[pane] == nil and now - order.time > Q.STALE_S) then
				taken[key] = nil
			end
		end
		pcall(w.set, Q.SEEN_KEY, taken)
	end
	return acted
end

-- The focused roster dismisses its open card that needs you, as `d` does:
-- not while a sheet or a project page takes the keys.
function Q.dismiss(roster: any)
	local w = wired
	local ui = roster.ui
	if w == nil or roster.excess or ui.sheet ~= nil or ui.page ~= nil or require("./modal")(roster) then
		return
	end
	local pane = C.open_pane(ui)
	local agent = if pane ~= nil then Model.by_pane(agents(roster), pane) else nil
	if agent == nil or agent.lane ~= "needs" or w.busy(roster) or not require("./focus_view").on_screen(roster, agent.pane) then
		w.notice(roster, "No card that needs you is open")
		return
	end
	w.perform(roster, "dismiss", tostring(pane))
end

-- Tests only: forget what was taken, as a new roster half would.
function Q.reset()
	wired, taken, waiting, loaded, issued = nil, {}, {}, false, 0
end

return Q
