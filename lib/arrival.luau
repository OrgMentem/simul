--!strict
-- An agent ends its turn while you look at the needs-you lane (0.99.0;
-- user, 2026-11-11 and 12, prototype/landing, design F with a 6 s hold):
--
-- * The new card shows in the tone of its reason (the colour its pill and its
--   pip have, Palette.mark), never the accent, which says which card has the
--   keys. A sheen crosses its header and its class's badge (or a dot) lands on
--   its mark; its pip grows and rings twice.
-- * A banner half the lane wide on the header of the card under the open one
--   opens it: on the left for a card that landed above the open card, on the
--   right for one below ("if it is on the left side it would be above the
--   active card and if it's on the right it would be below"). The header makes
--   room for it (its own title and pill keep the other half) and the banner
--   comes out of a divider in the card's tone, with the hold's line along its
--   foot. Both sides can show at once; on one side the oldest shows and newer
--   ones wait (+N). With no card under the open one the banners hang above the
--   open card's context line; with no card open, at the lane's foot.
-- * A card that lands right under the open card is the next card itself: no
--   banner ("perhaps there should be no split"); its header takes an edge and
--   a wash in its tone, the hold's line and `new` before its pill.
-- * A flourish by class: fire (omp's question or a wait, cache warm), sparkle
--   (a classified decide, tell or sign in, or an offer), tick (done), shake
--   (failed, not drawn, blocked).
--
-- The tap guard ("how can we avoid an accidental mispress?"): a finger on its
-- way cannot stop, so a tap does what the screen showed half a second before.
-- While the thumb moves (a tap or key within QUIET_MS) a card that would come
-- into the needs-you lane keeps its last place (Arrival.hold), so the cards,
-- the headers next to the open card and the rail hold still ("should the
-- guard be applied to the rail as well?"). A banner shows only on a still
-- lane, and its hold starts then. It takes taps ARM_MS after it shows (its
-- hit sphere comes then; a tap before it reaches what is under the banner),
-- keeps its card while it shows, and takes taps through its way out and
-- TAIL_MS after. Hidden or moved, it waits for a still lane again.
--
-- Tern moves transform and opacity only, so every motion is a move, a scale or
-- a fade (arrival.css). Each animation sits on a node keyed by the arrival's
-- stamp, so a carousel roll does not play it again; the stamps live in the
-- roster only, so a reload plays nothing.

local C = require("./contracts")
local Model = require("./model")
local Moves = require("./moves")
local Palette = require("./palette")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Arrival = {}

-- The hold (the user: "F/6s"), the way out after it (arrival.css), and the tap
-- guard's times: still lane, arming, the hit sphere's tail, how long a landing
-- may wait to show its banner, and how long a card may wait for a still thumb.
local HOLD_MS = 6000
local OUT_MS = 440
local QUIET_MS = 1000
local ARM_MS = 500
local TAIL_MS = 300
local WAIT_MS = 20000
local HOLD_MAX_MS = 20000
-- How long a card may be missing from the lists and still come back as the
-- same card (Arrival.returned): a Tern window that opens again (an update
-- relaunches it) lists some agents only from its second poll.
local RETURN_MS = 60000
-- How long a restart's mark counts while it runs (window.luau
-- RESTART_SETTLE_S), in seconds.
local RESTART_S = 120

local SIDES = { "l", "r" }

-- A pane as the last list that listed it showed it (Arrival.remember): its
-- lane, and for a card in the needs-you lane what it stands for (Model.face:
-- a crew's card stands for one member): that agent, when its state began,
-- when its turn began, the question it asks and the id of omp's ask drawer
-- (`ask_id`, new for each ask; nil when the list carries no drawer). `gen`:
-- that list; `gone`: the first list that left it out; `live`: it then had a
-- landing whose banner had not run.
type Seen = {
	lane: C.Lane,
	face: number?,
	since: number?,
	turn: number?,
	ask: string?,
	ask_id: any?,
	gen: number,
	gone: number?,
	live: boolean?,
	own: boolean?, -- it changed lanes as an arrival (Arrival.echo): no restart's card now
}

-- One roster's arrivals (Roster.arrival), all stamps tern.now() ms.
export type State = {
	landed: { [number]: number }, -- pane -> it came into the needs-you lane
	shown: { [number]: { at: number, host: string, side: string } }, -- the banners on screen
	owned: { [number]: number }, -- the landings shown in place as the next card itself
	spent: { [number]: boolean }, -- the landings whose banner ran its hold: never again
	ghosts: { [number]: { side: string, till: number } }, -- hit spheres kept a moment after a list change moved their banner
	held_key: string?, -- the list key Arrival.hold last took in with a card kept out
	held_since: number?,
	input_at: number, -- the last tap, key, roll, or the lane coming into view
	open_seen: number?,
	looking_seen: string?, -- the surface (surface_of) at the last view
	due: { [number]: boolean }, -- the renders asked for, by 50 ms slot
	lanes: { [number]: Seen }, -- by pane
	lanes_gen: number, -- the lists Arrival.remember took
	-- The first list Arrival.remember took: tern.now() ms and epoch s.
	first: { ms: number, s: number }?,
}

function Arrival.new(): State
	return {
		landed = {},
		shown = {},
		owned = {},
		spent = {},
		ghosts = {},
		held_key = nil,
		held_since = nil,
		input_at = -math.huge,
		open_seen = nil,
		looking_seen = nil,
		due = {},
		lanes = {},
		lanes_gen = 0,
		first = nil,
	}
end

-- One render just after the 50 ms slot of `t` (tern.now() ms) ends, asked for
-- once per slot, so every deadline in the slot has passed when it runs.
local function render_at(roster: any, s: State, t: number)
	local slot = math.floor(t / 50)
	if s.due[slot] then
		return
	end
	s.due[slot] = true
	tern.timer(math.max(0, math.floor((slot + 1) * 50 - (tern.now() :: number))) + 10, function()
		s.due[slot] = nil
		pcall(function()
			roster.cx:render()
		end)
	end)
end

-- Every tap's event and every key (roster.luau): input for the tap guard.
function Arrival.touch(roster: any)
	roster.arrival.input_at = tern.now() :: number
end

-- roster.luau note_arrivals: `pane` came into the needs-you lane at `at`: a
-- new landing, whatever an earlier one of the same agent left. Renders follow
-- at its hold's end and after its way out.
function Arrival.note(roster: any, pane: number, at: number)
	local s: State = roster.arrival
	s.landed[pane], s.shown[pane], s.owned[pane], s.spent[pane] = at, nil, nil, nil
	render_at(roster, s, at + HOLD_MS)
	render_at(roster, s, at + HOLD_MS + OUT_MS + 60)
end

-- The id of the drawer omp draws for `dialog`'s ask, or nil.
local function ask_id(dialog: C.Dialog?): any?
	return if dialog ~= nil and type(dialog.tree) == "table" then dialog.tree.id else nil
end

-- What the needs-you card of `agent` stands for in `list`, into `seen`.
local function mark(seen: Seen, list: C.List, agent: C.Agent)
	local face = Model.face(list, agent)
	seen.face, seen.since, seen.turn = face.pane, face.since, face.turn_started
	seen.ask = if face.dialog ~= nil then face.dialog.question else nil
	seen.ask_id = ask_id(face.dialog)
end

-- roster.luau note_arrivals: whether `agent`, now in the needs-you lane of
-- `view` (the list as the roster shows it), comes back after lists left it
-- out for at most RETURN_MS as the same card: in the lane, for the same agent
-- in the same state, turn and ask, with no banner left to show. It gets no
-- landing (user, 2026-12-01: after a Tern update each card in the lane got
-- its banner again). Any other card lands as before.
function Arrival.returned(roster: any, view: C.List, agent: C.Agent, at: number): boolean
	local seen = (roster.arrival :: State).lanes[agent.pane]
	if seen == nil or seen.gone == nil or seen.live or seen.lane ~= "needs" or at - (seen.gone :: number) > RETURN_MS then
		return false
	end
	local face = Model.face(view, agent)
	local id = ask_id(face.dialog)
	return seen.face == face.pane and seen.since == face.since and seen.turn == face.turn_started
		and seen.ask == (if face.dialog ~= nil then face.dialog.question else nil)
		and (seen.ask_id == nil or id == nil or seen.ask_id == id)
end

-- roster.luau note_arrivals, after the landings: each agent of `list` (the
-- whole list taken in) as Arrival.returned compares it, and as `view` shows
-- it where `view` shows it (a crew's card under a Focus view stands for a
-- member the view keeps). A pane the list leaves out keeps what it had, with
-- the time of the first list without it, until RETURN_MS after that.
function Arrival.remember(roster: any, list: C.List, view: C.List, at: number)
	local s: State = roster.arrival
	if s.first == nil then
		s.first = { ms = at, s = os.time() }
	end
	s.lanes_gen += 1
	local gen = s.lanes_gen
	for _, agent in list.agents do
		local seen: Seen = s.lanes[agent.pane] or { lane = agent.lane, gen = gen }
		s.lanes[agent.pane] = seen
		seen.lane, seen.gen, seen.gone, seen.live = agent.lane, gen, nil, nil
		if agent.lane == "needs" then
			mark(seen, list, agent)
		end
	end
	if view ~= list then
		for _, agent in view.agents do
			local seen = s.lanes[agent.pane]
			if seen ~= nil and seen.gen == gen then
				seen.lane = agent.lane
				if agent.lane == "needs" then
					mark(seen, view, agent)
				end
			end
		end
	end
	for pane, seen in s.lanes do
		if seen.gen ~= gen then
			if seen.gone == nil then
				seen.gone, seen.live = at, s.landed[pane] ~= nil and not s.spent[pane]
			elseif at - (seen.gone :: number) > RETURN_MS then
				s.lanes[pane] = nil
			end
		end
	end
end

-- What Arrival.echo needs to know of restarts, read from `tern.kv` once per
-- list and only when a card changes lanes: each pane a restart in a new pane
-- moved an agent to in the last RESTART_S, with the panes it left
-- (Moves.read follows a chain), and whether a restart in a new pane runs now
-- (a mark in window.luau RESTARTS_KEY with `split` and no `done`).
type Restarts = { from: { [number]: { number } }, running: boolean }

local function restarts(memo: { r: Restarts? }): Restarts
	local known = memo.r
	if known ~= nil then
		return known
	end
	local now = os.time()
	local from: { [number]: { number } } = {}
	local ok_moves, raw_moves = pcall(tern.kv.get, Moves.KEY)
	local recent: { [string]: any } = {}
	if ok_moves and type(raw_moves) == "table" and type(raw_moves.panes) == "table" then
		for key, entry in raw_moves.panes do
			if type(entry) == "table" and type(entry.at) == "number" and now - entry.at < RESTART_S then
				recent[key] = entry
			end
		end
	end
	for old, new in (Moves.read({ schema = if ok_moves and type(raw_moves) == "table" then raw_moves.schema else nil, panes = recent }, now)) do
		local olds = from[new] or {}
		table.insert(olds, old)
		from[new] = olds
	end
	local running = false
	local ok_marks, marks = pcall(tern.kv.get, "restarts")
	if ok_marks and type(marks) == "table" then
		for _, mark in marks do
			if type(mark) == "table" and mark.split == true and type(mark.began) == "number" and mark.done == nil and now - mark.began < RESTART_S then
				running = true
				break
			end
		end
	end
	local out = { from = from, running = running }
	memo.r = out
	return out
end

-- roster.luau note_arrivals: whether `agent`, now in a lane the last list did
-- not show it in (in `view`, the list as the roster shows it), comes back to
-- it rather than arrives. Such a card gets no landing and no count pop.
-- Three cases:
--
-- * Lists left it out for a moment: in the needs-you lane as
--   Arrival.returned says, in another lane when it left from that lane at
--   most RETURN_MS ago.
-- * The roster began a moment ago (user, 2026-12-14: "i just updated the
--   daemon and all the cards gave banners again"). The roster runs in Tern's
--   session daemon, so a renewal of the daemon starts it again with nothing
--   remembered, and the window's lists of that moment leave out the idle
--   panes the renewal shows as exited for a few seconds. So for RETURN_MS
--   after its first list, a card no list of this roster showed, whose spell
--   and turn began before that list, was there before the roster and comes
--   back.
-- * A restart moved it (user, 2026-12-12: "after restart older omp i get
--   animations for every restarted agent? rail, banner, headers"). Simul
--   restarts an omp that is its pane's own program in a new pane, one agent
--   after the other (lib/restart.luau DIRECT): the new pane shows while the
--   old one still does, and once the restart ends the new pane takes the old
--   pane's spell (`simul.move_spell`), which puts it in the needs-you lane
--   when the old card was there. So a pane no list showed before that comes
--   while a restart runs, or that a restart moved an agent to, is no
--   arrival; nor is a moved card that comes into the lane its old pane was
--   in the needs-you lane only with the same spell (`since`) and no
--   banner left to show, until the new pane changes lanes as an arrival
--   (`own`). An agent you start while a restart in a new pane runs gets
--   no landing or count pop either: no list says which new pane is which.
--
-- `memo`: a table kept for one list (`restarts`).
function Arrival.echo(roster: any, view: C.List, agent: C.Agent, at: number, memo: { r: Restarts? }): boolean
	local s: State = roster.arrival
	local lane = agent.lane
	local seen = s.lanes[agent.pane]
	if lane == "needs" then
		if Arrival.returned(roster, view, agent, at) then
			return true
		end
	elseif seen ~= nil and seen.gone ~= nil and seen.lane == lane and at - (seen.gone :: number) <= RETURN_MS then
		return true
	end
	local first = s.first
	if seen == nil and first ~= nil and at - first.ms <= RETURN_MS then
		local face = if lane == "needs" then Model.face(view, agent) else agent
		if face.since < first.s and (face.turn_started == nil or face.turn_started < first.s) then
			return true
		end
	end
	local r = restarts(memo)
	local olds = r.from[agent.pane]
	if seen == nil and (r.running or olds ~= nil) then
		return true
	end
	if olds ~= nil and not (seen ~= nil and seen.own) then
		local since = if lane == "needs" then Model.face(view, agent).since else nil
		for _, old in olds do
			local was = s.lanes[old]
			if was ~= nil and was.lane == lane and (was.gone == nil or at - (was.gone :: number) <= RETURN_MS)
				and (lane ~= "needs" or (not was.live and was.since == since)) then
				return true
			end
		end
		-- Only once the move is known: omp's start can move the new pane
		-- between lanes before the restart records it.
		if seen ~= nil then
			seen.own = true
		end
	end
	return false
end

-- Whether the needs-you lane is on screen with nothing typed or open over it.
local function looking_of(ui: C.Ui): boolean
	return ui.view == "agents" and ui.lane == "needs" and ui.editing == nil and ui.sheet == nil
		and ui.search_open ~= true and ui.page == nil
end

-- The arrival banner setting (contracts.luau `arrival_banner`): `everywhere`,
-- `lane` (Needs you only) or `off`.
local function mode_of(ctx: C.ViewCtx): string
	return C.read_choice("arrival_banner", ctx.settings.arrival_banner)
end

-- Nothing typed or open over the view: no field, sheet, Find, project-page
-- edit or Kit search.
local function calm_of(ui: C.Ui): boolean
	if ui.editing ~= nil or ui.sheet ~= nil or ui.search_open == true then
		return false
	end
	if ui.page ~= nil and ui.page.edit ~= nil then
		return false
	end
	if ui.view == "projects" and (ui :: any).arena_kit == true and ui.page == nil then
		local kit: any = require("./kit_state").get(ui)
		if kit ~= nil and kit.find == true then
			return false
		end
	end
	return true
end

-- Where a banner can show now (user, 2026-12-12: "banners only show when in
-- needs you. id like to extend this to other screens, and make
-- configurable"): `lane` (the needs-you lane with the keys), `lanes` (the
-- agents view with the cursor in another lane: the needs-you column of a
-- wide window shows the lane banners, and a narrow one, which shows one
-- lane, the away banner; arrival.css knows which), `away` (Arena, Kit or a
-- project page: the away banner), or nil. Only `everywhere` has the last
-- two, and never over a field, a sheet, Find or an edit.
local function surface_of(ctx: C.ViewCtx): string?
	local ui = ctx.ui
	local mode = mode_of(ctx)
	if mode == "off" then
		return nil
	end
	if looking_of(ui) then
		return "lane"
	end
	if mode ~= "everywhere" or not calm_of(ui) then
		return nil
	end
	return if ui.view == "agents" and ui.page == nil then "lanes" else "away"
end

-- The root class of `tern_banners` (contracts.luau): `is-tern-quiet` hides
-- Tern's agent banners and needs-you cards (base.css), only while the
-- roster is the focused pane of the tab shown, which the block cannot see.
function Arrival.root_class(ctx: C.ViewCtx): string
	return if C.read_choice("tern_banners", ctx.settings.tern_banners) == "hide" then " is-tern-quiet" else ""
end

-- The title without the icon omp puts before it (a private-use glyph).
local function short_title(title: string): string
	local ok, code = pcall(function(): number
		return utf8.codepoint(title, 1)
	end)
	if ok and type(code) == "number" and ((code >= 0xE000 and code <= 0xF8FF) or code >= 0xF0000) then
		local rest = string.sub(title, (utf8.offset(title, 2) or (#title + 1)) :: number)
		return string.match(rest, "^%s*(.-)$") or rest
	end
	return title
end

-- The arrival's flourish, or nil: by the reason's kind and group, and for a
-- question by its cache (`now` in epoch seconds).
local function flourish_of(agent: C.Agent, now: number): string?
	local reason = agent.reason
	if reason == nil then
		return nil
	end
	local kind = reason.kind
	if kind == "failed" or kind == "undrawn" or kind == "blocked" then
		return "shake"
	elseif kind == "done" then
		return "tick"
	elseif kind == "dialog" or kind == "waiting" or kind == "midturn" then
		local _, tone = Model.clock(agent.cache, now)
		return if tone == "warm" or tone == "expiring" then "fire" else nil
	elseif kind == "offers" then
		return "spark"
	elseif kind == "asks" then
		local group = Palette.group(reason)
		return if group == nil or group == "decide" or group == "tell" or group == "sign_in" then "spark" else nil
	end
	return nil
end

-- The landings to draw this render (ctx.arrival), or nil. `items`: every card
-- that came into the queue and is not the open card, by pane (`out` once its
-- hold is over, `gone` after its way out; `own` while it is the next card
-- itself, `own_out` and `own_gone` on the clock that started then). `side.l`
-- (above the open card) and `side.r` (below): the landing whose banner shows
-- (`ban`, `armed` once it takes taps, `ban_out` on its way out); `count`: how
-- many wait behind it. `next`: the card under the open one, which holds the
-- banners. Moves the banners on and asks for the renders their steps need.
function Arrival.view(roster: any, ctx: C.ViewCtx): any?
	local s: State = roster.arrival
	local now = tern.now() :: number
	local ui = ctx.ui
	-- `looking` draws the lane banners, `away` the away banner alone
	-- (surface_of).
	local mode = mode_of(ctx)
	local surface = surface_of(ctx)
	local looking = surface == "lane" or surface == "lanes"
	local away = surface == "away"
	-- A roll moves every header under the finger, and so does the lane coming
	-- into view or another surface: each counts as input.
	local by_input = false
	local seen_key = (surface or "-") .. ":" .. ui.view .. ":" .. ui.lane
	if ui.open ~= s.open_seen or seen_key ~= s.looking_seen then
		s.open_seen, s.looking_seen = ui.open, seen_key
		s.input_at = math.max(s.input_at, now)
		by_input = true
	end
	local list = ctx.visible or ctx.list
	if list == nil or (next(s.landed) == nil and next(s.ghosts) == nil) then
		return nil
	end
	-- A card folded on its way out (a close waiting for its undo, a
	-- dismissal, a send waiting for its ack) is out of the lane here: its
	-- landing and banner go, and the next card under the open one is the next
	-- one still in the lane (user, 2026-11-15: a closed card's banner stayed,
	-- and a tap on it took the close back).
	local cards: { C.Agent } = {}
	for _, agent in Model.lane(list, "needs") do
		local pane = agent.pane
		if (ctx.held == nil or ctx.held[pane] == nil) and (ctx.leaving == nil or ctx.leaving[pane] ~= true) then
			table.insert(cards, agent)
		end
	end
	local index: { [number]: number } = {}
	local open_at: number? = nil
	for i, agent in cards do
		index[agent.pane] = i
		if agent.pane == ui.open then
			open_at = i
		end
	end
	local below = if open_at ~= nil then cards[(open_at :: number) + 1] else nil
	local host = if away then "away" elseif below ~= nil then tostring(below.pane) elseif open_at ~= nil then "anchor" .. tostring(ui.open) else "foot"
	local items: { [number]: any } = {}
	local side: { [string]: any } = {}
	local waiting: { [string]: { any } } = { l = {}, r = {}, a = {} }
	local any = false
	for pane, at in s.landed do
		local i = index[pane]
		local ban = s.shown[pane]
		local own_at = s.owned[pane]
		local over = if ban ~= nil then now - ban.at > HOLD_MS + OUT_MS + TAIL_MS
			elseif own_at ~= nil then now - own_at > HOLD_MS + OUT_MS
			else now - at > math.max(WAIT_MS, HOLD_MS + OUT_MS)
		-- Over, opened, or no longer a card of the lane (it left the queue, or a
		-- filter hides it): the landing goes.
		if pane == ui.open or over or i == nil then
			s.landed[pane], s.shown[pane], s.owned[pane], s.spent[pane] = nil, nil, nil, nil
		else
			local agent = cards[i]
			local d = if open_at ~= nil then i - (open_at :: number) else nil
			local sd = if away then "a" elseif d ~= nil and d < 0 then "l" else "r"
			-- The next card marked in place; under `everywhere` only while
			-- the needs-you lane has the keys, since elsewhere the card is
			-- out of sight and the away banner names it.
			local own = below ~= nil and below.pane == pane and (surface == "lane" or mode ~= "everywhere")
			if own and own_at == nil then
				own_at = now
				s.owned[pane] = now
				render_at(roster, s, now + HOLD_MS)
				render_at(roster, s, now + HOLD_MS + OUT_MS + 60)
			end
			-- Hidden, or its header moved, or it changed sides: back to waiting
			-- (never for a landing shown in place, and never once its banner ran
			-- its hold: one on its way out would come back with a new hold).
			if ban ~= nil and (own or not (looking or away) or ban.host ~= host or ban.side ~= sd) then
				-- Moved by a list change, not by input, from one next card's
				-- header to another's (the same place under the open card): its
				-- hit sphere stays there a moment, so a tap on its way opens it.
				if looking and not own and not by_input and now - ban.at >= ARM_MS
					and tonumber(ban.host) ~= nil and below ~= nil then
					s.ghosts[pane] = { side = ban.side, till = now + ARM_MS }
					render_at(roster, s, now + ARM_MS)
				end
				if now - ban.at >= HOLD_MS then
					s.spent[pane] = true
				end
				s.shown[pane], ban = nil, nil
			end
			-- A crew's card arrives for the member it stands for (Model.face):
			-- its tone, flourish and banner word are that member's.
			local face = Model.face(list, agent)
			local item = {
				pane = pane,
				at = at,
				agent = agent,
				face = face,
				tone = Palette.mark(ctx.settings.palette, face.reason).tone,
				fl = flourish_of(face, ctx.now),
				out = now - at >= HOLD_MS,
				gone = now - at > HOLD_MS + OUT_MS,
				own = own,
				owned_at = own_at,
				own_out = own_at ~= nil and now - own_at >= HOLD_MS,
				own_gone = own_at ~= nil and now - own_at > HOLD_MS + OUT_MS,
				ban = ban,
				armed = ban ~= nil and now - ban.at >= ARM_MS,
				ban_out = ban ~= nil and now - ban.at >= HOLD_MS,
			}
			items[pane] = item
			any = true
			if ban ~= nil then
				side[sd] = item
			elseif own_at == nil and not s.spent[pane] then
				table.insert(waiting[sd], item)
			end
		end
	end
	local ghosts: { any } = {}
	for pane, g in s.ghosts do
		if now >= g.till or pane == ui.open or not looking or below == nil or index[pane] == nil then
			s.ghosts[pane] = nil
		else
			table.insert(ghosts, { pane = pane, side = g.side })
		end
	end
	if not any and #ghosts == 0 then
		return nil
	end
	-- One banner a side, the oldest landing first, on a still lane only.
	local quiet = now - s.input_at >= QUIET_MS
	local count: { [string]: number } = { l = 0, r = 0, a = 0 }
	for _, sd in if away then { "a" } else SIDES do
		local queue = waiting[sd]
		table.sort(queue, function(a: any, b: any): boolean
			return a.at < b.at or (a.at == b.at and a.pane < b.pane)
		end)
		if side[sd] == nil and #queue > 0 and (looking or away) then
			if quiet then
				local first = table.remove(queue, 1)
				first.ban = { at = now, host = host, side = sd }
				s.shown[first.pane] = first.ban
				side[sd] = first
				render_at(roster, s, now + ARM_MS)
				render_at(roster, s, now + HOLD_MS)
				render_at(roster, s, now + HOLD_MS + OUT_MS + TAIL_MS + 60)
			else
				render_at(roster, s, s.input_at + QUIET_MS)
			end
		end
		count[sd] = #queue
	end
	return {
		items = items,
		side = side,
		count = count,
		ghosts = ghosts,
		next = if below ~= nil then below.pane else nil,
		open = open_at ~= nil,
		looking = looking,
		surface = surface,
	}
end

-- Whether `L` draws banners (or a moved banner's hit sphere) on the card with
-- `pane` (the next card).
local function hosts(L: any, pane: number): boolean
	return L.looking == true and L.next == pane and (L.side.l ~= nil or L.side.r ~= nil or #L.ghosts > 0)
end

-- The class of a card a landing touches: `ar-ld-lit` draws it at full strength
-- over the carousel's fade (the new card; the next card while it holds a
-- banner), `ar-k` takes it back over the way out; on the next card
-- `ar-ld-host` (its header holds the banners) and `ar-ld-split-l`, `-r` (the
-- header makes room for each banner until the hold ends).
function Arrival.card_class(ctx: C.ViewCtx, agent: C.Agent, d: number?): string
	local L = ctx.arrival
	-- A landing in another lane has no carousel distance, but it must
	-- still stand out when that lane is dim or compact.
	if L == nil or d == 0 then
		return ""
	end
	local touched, lit = false, false
	local item = L.items[agent.pane]
	if item ~= nil then
		local own_on = item.own and not item.own_gone
		if not item.gone or own_on then
			touched, lit = true, not item.out or (own_on and not item.own_out)
		end
	end
	local class = ""
	if hosts(L, agent.pane) then
		class ..= " ar-ld-host"
		for _, sd in SIDES do
			local b = L.side[sd]
			if b ~= nil then
				touched, lit = true, lit or not b.ban_out
				if not b.ban_out then
					class ..= " ar-ld-split-" .. sd
				end
			end
		end
	end
	if touched then
		class ..= if lit then " ar-ld-lit" else " ar-ld-dim"
	end
	return class
end

-- The line that runs out over the hold.
local function time_line(key: string): any
	return U.div("ar-ld-time", { U.div("ar-ld-run", nil, "run") }, key)
end

-- The flourish on a new card's mark (nil: its class has none): `where` "go"
-- in a banner (fire burns behind the tile), "head" on its header (a badge).
local function flourish(item: any, where: string, key: string, extra: string?): any?
	local fl = item.fl
	if fl == nil then
		return nil
	end
	local kids: { any } = {}
	if fl == "fire" and where == "go" then
		kids = {
			U.div("ar-ld-tongue is-l", nil, "l"),
			U.div("ar-ld-tongue is-r", nil, "r"),
			U.div("ar-ld-tongue is-m", nil, "m"),
			U.div("ar-ld-tongue is-core", nil, "core"),
			U.div("ar-ld-ember is-1", nil, "e1"),
			U.div("ar-ld-ember is-2", nil, "e2"),
			U.div("ar-ld-ember is-3", nil, "e3"),
		}
	elseif fl == "fire" then
		kids = { U.div("ar-ld-disc", { U.icon("flame") }, "disc") }
	elseif fl == "tick" then
		kids = { U.div("ar-ld-ring", nil, "ring") }
		for i = 1, 6 do
			table.insert(kids, U.div("ar-ld-cw is-" .. i, { U.div("ar-ld-cd", nil, "d") }, "c" .. i))
		end
		table.insert(kids, U.div("ar-ld-disc", { U.icon("check") }, "disc"))
	elseif fl == "spark" then
		kids = { U.div("ar-ld-star is-mk", nil, "star") }
	elseif fl == "shake" then
		kids = { U.div("ar-ld-disc", { U.text("ar-ld-bang", "!", "t") }, "disc") }
	end
	return U.div("ar-ld-fl is-" .. fl .. " at-" .. where .. (extra or ""), kids, key)
end

-- A banner's mark: the project's tile over its flourish.
local function mark_of(ctx: C.ViewCtx, item: any): any?
	local kids: { any } = {}
	local fl = flourish(item, "go", "fl")
	if fl ~= nil then
		table.insert(kids, fl)
	end
	local agent = item.agent
	local tile = U.tile(agent.project, ctx.logos, nil, ctx.settings)
	if tile ~= nil then
		table.insert(kids, U.el("span", { class = "ar-hd-tile is-c" .. tostring(U.tile_color(agent.project, ctx.settings)), key = "mark" }, { tile }))
	end
	if #kids == 0 then
		return nil
	end
	return U.div("ar-ld-mk", kids, "mk")
end

-- The banner of landing `b` on side `sd`, then its hit sphere once armed. The
-- banner takes no taps; the hit sphere lies over the same box and stays still
-- while the banner moves. A tap there is a tap on the card's header.
local function banner_nodes(ctx: C.ViewCtx, L: any, b: any, sd: string, aw: { more: number, arrow: string }?): { any }
	local agent = b.agent
	local title = short_title(agent.title)
	local mark = Palette.mark(ctx.settings.palette, b.face.reason)
	local label = Model.reason_label(b.face)
	local word = if label ~= nil then (string.match(label, "^(.-) · ") or label) else "Needs you"
	local spark = b.fl == "spark"
	local box: { any } = {}
	if spark then
		table.insert(box, U.div("ar-ld-shine", nil, "shine"))
	end
	-- Up for a card above the open one; down for one below. With no card
	-- open the banner sits at the lane's foot, so every card is above it.
	-- An away banner points down at the row's control that opens the card.
	local up = sd == "l" or not L.open
	local arrow = U.el("span", { class = "ar-ld-arrow", key = "arrow" }, { U.icon(if aw ~= nil then aw.arrow elseif up then "arrow-up" else "arrow-down") })
	if sd == "l" and aw == nil then
		table.insert(box, arrow)
	end
	local tile = mark_of(ctx, b)
	if tile ~= nil then
		table.insert(box, tile)
	end
	table.insert(box, U.div("ar-ld-txt", {
		U.text("ar-ld-t", title, "t"),
		U.el("span", { class = "ar-ld-d is-t-" .. mark.tone, key = "d" }, {
			U.mark_icon(mark.icon, "ar-ld-g", "g"),
			U.text("ar-ld-w", word, "w"),
		}),
	}, "txt"))
	local more = if aw ~= nil then aw.more else L.count[sd]
	if more > 0 then
		table.insert(box, U.text("ar-ld-more", "+" .. tostring(more), "more"))
	end
	if sd == "r" or aw ~= nil then
		table.insert(box, arrow)
	end
	local kids: { any } = { U.div("ar-ld-box", box, "box"), time_line("time") }
	if spark then
		table.insert(kids, U.div("ar-ld-stars", {
			U.div("ar-ld-star is-1", nil, "s1"),
			U.div("ar-ld-star is-2", nil, "s2"),
			U.div("ar-ld-star is-3", nil, "s3"),
		}, "stars"))
	end
	local class = "ar-ld-ban is-" .. (if aw ~= nil then "aw" else sd) .. " is-t-" .. b.tone
		.. (if b.fl ~= nil then " ar-ld-fl-" .. b.fl else "")
		.. (if b.ban_out then " is-out" else "")
	local stamp = tostring(b.ban.at) .. "-" .. tostring(b.pane)
	local out: { any } = { U.el("div", { key = "ban-" .. sd .. stamp, class = class }, kids) }
	if b.armed then
		table.insert(out, U.el("button", {
			key = "hit-" .. sd .. stamp,
			class = "ar-ld-hit ar-armed is-" .. (if aw ~= nil then "aw" else sd),
			title = "Open " .. title,
			attrs = { ["aria-label"] = "Open " .. title },
			-- An away banner opens the card in Needs you, from any view
			-- (roster.luau `row-open`: it leaves Arena, Kit or a page).
			actions = { click = (if aw ~= nil then "row-open=" else "head=") .. tostring(b.pane) },
		}))
	end
	return out
end

-- The away banner, where the needs-you lane is out of sight: a callout over
-- the one row (lib/v_row.luau), its point at the control that opens Needs
-- you (the Mac's Agents tab, the phone's lane toggle; arrival.css). The owner
-- chose this design (A) from three on 2026-12-12 (`prototype/away-banner`).
-- Arena, Kit and a page show the away landing (`side.a`); the agents view
-- with another lane shows the oldest lane banner, which CSS shows only in a
-- window of one lane (`is-lanes`; a wide window draws the needs-you column,
-- with the lane banners in it).
function Arrival.away_node(ctx: C.ViewCtx): any?
	local L = ctx.arrival
	if L == nil or (L.surface ~= "away" and L.surface ~= "lanes") then
		return nil
	end
	local b: any, sd: string, more = nil, "a", 0
	if L.surface == "away" then
		b, more = L.side.a, L.count.a
	elseif L.surface == "lanes" then
		local l, r = L.side.l, L.side.r
		if l ~= nil and (r == nil or l.ban.at <= r.ban.at) then
			b, sd = l, "l"
		else
			b, sd = r, "r"
		end
		more = L.count.l + L.count.r + (if l ~= nil and r ~= nil then 1 else 0)
	end
	if b == nil then
		return nil
	end
	return U.div("ar-aw" .. (if L.surface == "lanes" then " is-lanes" else ""),
		banner_nodes(ctx, L, b, sd, { more = more, arrow = "arrow-down" }), "ar-aw")
end

-- The banners there are, one a side, each with its hit sphere once armed, and
-- (`ghosts`, on the next card only) the hit spheres a list change left a moment
-- where their banner was.
local function banners(ctx: C.ViewCtx, L: any, ghosts: boolean): { any }
	local kids: { any } = {}
	for _, sd in SIDES do
		local b = L.side[sd]
		if b ~= nil then
			for _, node in banner_nodes(ctx, L, b, sd) do
				table.insert(kids, node)
			end
		end
	end
	for _, g in if ghosts then L.ghosts else {} do
		table.insert(kids, U.el("button", {
			key = "ghost-" .. tostring(g.pane),
			class = "ar-ld-hit is-" .. g.side,
			actions = { click = "head=" .. tostring(g.pane) },
		}))
	end
	return kids
end

-- The arrival on a lane card, never the open card: the overlay (the new
-- card's sheen and badge, or the next card itself marked: an edge, a wash and
-- the hold's line) and the nodes for its header (on the next card: the
-- banners and their hit spheres).
function Arrival.parts(ctx: C.ViewCtx, agent: C.Agent, d: number?): (any?, { any })
	local L = ctx.arrival
	if L == nil or d == nil or d == 0 then
		return nil, {}
	end
	local kids: { any } = {}
	local item = L.items[agent.pane]
	if item ~= nil and item.own and not item.own_gone then
		local stamp = tostring(item.owned_at)
		table.insert(kids, U.div("ar-ld-own" .. (if item.own_out then " is-out" else ""), nil, "own" .. stamp))
		table.insert(kids, time_line("own-time" .. stamp))
	end
	if item ~= nil and not item.gone then
		local stamp = tostring(item.at)
		local out = if item.out then " is-out" else ""
		table.insert(kids, U.div("ar-ld-sheen", nil, "sheen" .. stamp))
		table.insert(kids, flourish(item, "head", "fl" .. stamp, out) or U.div("ar-ld-dot" .. out, nil, "dot" .. stamp))
	end
	local overlay = if #kids > 0 then U.div(if item ~= nil then "ar-ld-fx is-t-" .. item.tone else "ar-ld-fx", kids, "ar-ld-fx") else nil
	return overlay, if hosts(L, agent.pane) then banners(ctx, L, true) else {}
end

-- A lane card's arrival, placed by the card as it builds its outer node
-- (Card.finish): the overlay last among its parts `kids`, the nodes for its
-- header in its header row `head`, so they cover the header alone however
-- much of the next card shows (a lane between 641 and 1100 px wide shows its
-- text too), else among its parts (a one-line row, whose tap area is that row).
function Arrival.decorate(ctx: C.ViewCtx, agent: C.Agent, d: number?, kids: { any }, head: any?)
	if ctx.held ~= nil and ctx.held[agent.pane] ~= nil then
		return
	end
	local overlay, nodes = Arrival.parts(ctx, agent, d)
	if overlay ~= nil then
		table.insert(kids, overlay)
	end
	if #nodes > 0 then
		local into = kids
		if head ~= nil then
			head.c = head.c or {}
			into = head.c
		end
		for _, kid in nodes do
			table.insert(into, kid)
		end
	end
end

-- The new card's pip (lib/rail.luau): a class for its bar and the rings that
-- go out of it.
function Arrival.pip_fx(ctx: C.ViewCtx, pane: number): (string, { any })
	local L = ctx.arrival
	local item = if L ~= nil then L.items[pane] else nil
	if item == nil or item.gone then
		return "", {}
	end
	return " ar-ld-grow", { U.div("ar-ld-ping", nil, "ping" .. tostring(item.at)) }
end

-- v_card.luau needs_card: with no card under the open one, the banners hang
-- above its context line (a zero-height anchor), clear of the reply field.
function Arrival.open_anchor(ctx: C.ViewCtx, agent: C.Agent): any?
	local L = ctx.arrival
	if L == nil or not L.looking or not L.open or L.next ~= nil or agent.pane ~= ctx.ui.open then
		return nil
	end
	local kids = banners(ctx, L, false)
	return if #kids > 0 then U.div("ar-ld-anchor", kids, "ar-ld-anchor") else nil
end

-- v_lanes.luau: with no card open in the lane, the banners sit at its foot.
function Arrival.lane_node(ctx: C.ViewCtx, lane: C.Lane): any?
	local L = ctx.arrival
	if lane ~= "needs" or L == nil or not L.looking or L.open then
		return nil
	end
	local kids = banners(ctx, L, false)
	return if #kids > 0 then U.div("ar-ld-foot", kids, "ar-ld-foot") else nil
end

-- v_card.luau Card.head_parts: `new` at the end of the header row of the next
-- card while it is itself new.
function Arrival.head_chip(ctx: C.ViewCtx, agent: C.Agent): any?
	local L = ctx.arrival
	local item = if L ~= nil then L.items[agent.pane] else nil
	if item == nil or not item.own or item.own_gone then
		return nil
	end
	return U.el("span", {
		class = "ar-ld-new is-t-" .. item.tone .. (if item.own_out then " is-out" else ""),
		key = "ld-new" .. tostring(item.owned_at),
		text = "New",
	})
end

-- roster.luau look, with each list it reads: the list to take in (nil: none)
-- and whether to read the list again at the next look. While the needs-you
-- lane is on screen and the thumb moved within QUIET_MS, a card that would
-- come into the lane keeps its last place (its record from the list in hand;
-- a new agent stays out) and the rest of the list comes in. The copy's rev is
-- not the window's, so the roster reads the list again at each look (250 ms);
-- the card comes in at the first look on a still lane, or after HOLD_MAX_MS.
-- The copy's counts follow its agents (Contracts.lane_counts), so the tab
-- title waits too.
function Arrival.hold(roster: any, list: C.List, key: string): (C.List?, boolean)
	local s: State = roster.arrival
	local before: C.List? = roster.list
	local now = tern.now() :: number
	if before == nil or not looking_of(roster.ui) or now - s.input_at >= QUIET_MS
		or (s.held_since ~= nil and now - (s.held_since :: number) >= HOLD_MAX_MS) then
		s.held_key, s.held_since = nil, nil
		return list, false
	end
	local last: { [number]: C.Agent } = {}
	for _, agent in (before :: C.List).agents do
		last[agent.pane] = agent
	end
	local function enters(agent: C.Agent, old: C.Agent?): boolean
		return agent.lane == "needs" and (old == nil or old.lane ~= "needs")
	end
	-- A lead held back holds the needs-you cards that join it too, so none is drawn
	-- half in its crew. Only loose members of a lead with no crew before: with
	-- any other the lead and its new members come through.
	local joiners: { [number]: boolean } = {} -- by lead: whether it can hold them
	local function joins(agent: C.Agent): boolean
		local old = last[agent.pane]
		return agent.crew ~= nil and agent.crew ~= agent.pane and (old == nil or old.crew ~= agent.crew)
	end
	for _, agent in list.agents do
		local old = last[agent.pane]
		if joins(agent) and old ~= nil and old.lane == "needs" then
			local root = agent.crew :: number
			local lead = last[root]
			joiners[root] = joiners[root] ~= false and lead ~= nil and lead.crew == nil and old.crew == nil
		end
	end
	for _, agent in list.agents do
		if agent.crew == agent.pane and joiners[agent.pane] ~= nil and not enters(agent, last[agent.pane]) then
			joiners[agent.pane] = nil
		end
	end
	local agents: { C.Agent } = {}
	local held = false
	local apart: { [number]: boolean } = {} -- the new crews held back
	for _, agent in list.agents do
		local old = last[agent.pane]
		local root = if joins(agent) then agent.crew :: number else agent.pane
		local can = joiners[root]
		if can == true then apart[root] = true end
		if can == true or (can == nil and enters(agent, old)) then
			held = true
			if old ~= nil then
				table.insert(agents, old)
			end
		else
			table.insert(agents, agent)
		end
	end
	if not held then
		s.held_key, s.held_since = nil, nil
		return list, false
	end
	s.held_since = s.held_since or now
	if key == s.held_key then
		return nil, true
	end
	s.held_key = key
	local copy = table.clone(list)
	copy.agents = agents
	copy.facts = table.clone(list.facts)
	copy.facts.counts = C.lane_counts(agents)
	copy.facts.in_crews = C.in_crews(agents)
	if next(apart) ~= nil then
		local crews: { C.Crew } = {}
		for _, crew in list.crews or {} do
			if not apart[crew.root] then table.insert(crews, crew) end
		end
		copy.crews = crews
	end
	copy.rev = list.rev + 0.5
	return copy, true
end

-- roster.luau adopt: the card to open when cards come into a needs-you lane
-- that had none left to read (user, 2026-11-15: "when i close the last
-- needs you card, no card is active. then a new card arrives in the lane but
-- its not easy to select"). A close or a send hands the open card on to the
-- next card (roster.luau fold_out); with none left the lane waits open-less,
-- and its first card to come in is that next card: the queue head opens.
-- Only with no card open and the lane on screen with nothing typed or open
-- over it. A lane that still held a card (esc folded the open one) keeps
-- every card shut. Arrival.hold already kept the card out while the thumb
-- moved. `prev`: the lanes' keyboard order before this list (held closes are
-- out of it); a card folded on its way out (`leaving_at`) counts as gone.
function Arrival.first(roster: any, prev: { [string]: { number } }): number?
	local ui = roster.ui
	if ui.open ~= nil or not looking_of(ui) then
		return nil
	end
	local function live(order: { number }?): number?
		for _, pane in order or {} do
			if roster.leaving_at[pane] == nil then
				return pane
			end
		end
		return nil
	end
	if live(prev.needs) ~= nil then
		return nil
	end
	return live(roster.order.needs)
end

return Arrival
