--!strict
-- One of omp's own screens (/extensions, /context, /model, /settings) as a
-- card over Simul (window half). omp starts in a tab that never shows, takes
-- the slash command as its first prompt (omp runs a sent built-in command as
-- if typed, so no model turn starts) and floats over the roster in the same
-- callback. styles/omp-card.css draws Tern's float and omp's dialog as one
-- centered card while the roster shows its `.ar-omp-card` mark.
--
-- The omp ends with its screen: when its dialog closes, or on a click on the
-- dim round the card (`dismiss`). The focus alone never ends it: with Tern's
-- "Focus follows mouse" it moves as the pointer crosses the edge. It gets
-- SETTLE_MS out of sight first: omp 19.8 writes a changed setting 100 ms later,
-- can wait 4.9 s for its lock, and Tern kills a closed pane's program after 200 ms. The deck
-- is no place for it: Tern draws a parked pane there, over Simul.
--
-- Any doubt keeps the omp: one with a conversation, one you moved away or one
-- whose surface cannot be read becomes an ordinary agent in an ordinary float.
-- Until then the roster does not list it (`hides`). One that Tern hibernates
-- has lost its dialog and its program, so it goes as a closed one does.

local C = require("./contracts")

local OmpCard = {}

OmpCard.POLL_MS = 150
-- Polls in a row that see the dialog closed before the card goes: omp can
-- swap one dialog for another between two polls.
OmpCard.CLOSED_POLLS = 2
-- Polls in a row that see neither a dialog nor omp's own prompt ready again
-- before the omp is let go: Tern no longer draws it.
OmpCard.LOST_POLLS = 40
-- Polls in a row with omp's prompt ready and no dialog yet that mean its
-- command had none to show.
OmpCard.PLAIN_POLLS = 8
-- How long a closed card's omp runs on, not drawn, before it ends.
OmpCard.SETTLE_MS = 6000
-- How long an ended omp may take to go before the roster lists it again.
OmpCard.END_MS = 10000

local LAYER = { as = "table", root = "layer", depth = 1, nodes = 8 }
local DOCK = { as = "table", root = "dock", depth = 12, nodes = 300 }

type Card = {
	pane: number,
	home: number, -- the roster under it
	seen: boolean, -- its dialog has shown
	closed: number, -- polls in a row with omp's prompt ready and no dialog
	lost: number, -- polls in a row with neither
}

local cards: { [number]: Card } = {} -- by roster pane
local settling: { [number]: Card } = {} -- closed ones whose omp still runs, by its pane
local ending: { [number]: number } = {} -- closed cards' omps, until when they stay unlisted (tern.now)

-- Whether `pane` is an omp that only shows a screen, or did: no agent of yours.
function OmpCard.hides(api: any, pane: number): boolean
	for _, card in cards do
		if card.pane == pane then return true end
	end
	local till = ending[pane]
	return till ~= nil and api.now() < till
end

-- Tells the roster what floats over it: the card is "ending" (its omp runs on,
-- not to be drawn) or "gone" (or an ordinary float); an older card's omp is
-- "settling" under a new card; none runs on ("settled").
local function mark(cx: any, home: number, state: string)
	pcall(function()
		cx.session:event(home, { ev = "action", id = "main.app", act = C.OMP_CARD_ACT, value = state })
	end)
end

local function read(cx: any, pane: number, opts: any): any?
	local ok, surface = pcall(function() return cx.session:surface(pane, opts) end)
	return if ok and type(surface) == "table" then surface.main else nil
end

local function sendable(node: any): boolean
	if type(node) ~= "table" then return false end
	if node.k == "editor" and type(node.p) == "table" and node.p.sendable == true then return true end
	for _, child in node.c or {} do
		if sendable(child) then return true end
	end
	return false
end

-- "dialog", "closed" (omp's prompt takes messages again) or "lost" (neither).
local function state(cx: any, pane: number): string
	local layer = read(cx, pane, LAYER)
	if layer ~= nil and type(layer.c) == "table" and #layer.c > 0 then return "dialog" end
	return if sendable(read(cx, pane, DOCK)) then "closed" else "lost"
end

-- A failed read counts as a conversation: ending the omp could lose one.
local function has_conversation(cx: any, pane: number): boolean
	local ok, rows = pcall(function() return cx.agents:transcript(pane, { last = 1 }) end)
	return not ok or type(rows) ~= "table" or #rows > 0
end

-- The omp stays, as an ordinary agent.
local function release(cx: any, card: Card)
	if cards[card.home] == card then
		cards[card.home] = nil
		mark(cx, card.home, "gone")
	end
end

-- Ends a closed card's omp and forgets it when it is gone. It stays when a
-- conversation started, or when you moved it, went back to it or closed the
-- roster under it meanwhile.
local function finish(api: any, cx: any, card: Card)
	settling[card.pane] = nil
	local others = false
	for _, other in settling do others = others or other.home == card.home end
	if not others then mark(cx, card.home, "settled") end
	local info, home = cx.session:pane(card.pane), cx.session:pane(card.home)
	if info == nil then
		ending[card.pane] = nil
		return
	end
	if home == nil or info.floating ~= true or info.tab ~= home.tab
		or cx.session:focused() == card.pane or has_conversation(cx, card.pane) then
		ending[card.pane] = nil
		return
	end
	local ok, err = pcall(function() cx.agents:stop(card.pane) end)
	if not ok then api.log.warn("simul: cannot end the omp of a screen", tostring(card.pane), tostring(err)) end
	api.timer(OmpCard.END_MS, function() ending[card.pane] = nil end)
end

-- Puts the card away: out of sight and off the focus now, ended SETTLE_MS
-- later. One with a conversation stays.
local function close(api: any, cx: any, card: Card)
	if has_conversation(cx, card.pane) then return release(cx, card) end
	ending[card.pane] = api.now() + OmpCard.SETTLE_MS + OmpCard.END_MS
	settling[card.pane] = card
	-- A newer card of this roster keeps its mark.
	local up = cards[card.home]
	mark(cx, card.home, if up == nil or up == card then "ending" else "settling")
	if up == card then cards[card.home] = nil end
	-- Only from the card itself: you can be in another tab by now.
	if cx.session:focused() == card.pane then pcall(function() cx.layout:focus(card.home) end) end
	local function later(ms: number)
		api.timer(ms, function(now_cx: any?)
			if now_cx == nil then return later(OmpCard.POLL_MS) end
			local ok, err = pcall(finish, api, now_cx, card)
			if not ok then
				ending[card.pane] = nil
				api.log.warn("simul: cannot end the omp of a screen", tostring(card.pane), tostring(err))
			end
		end)
	end
	later(OmpCard.SETTLE_MS)
end

-- One look at the card; true while it is still up.
local function look(api: any, cx: any, card: Card): boolean
	local info, home = cx.session:pane(card.pane), cx.session:pane(card.home)
	-- Closed, docked, parked or moved to another tab: no card over Simul now.
	if info == nil or home == nil or info.floating ~= true or info.tab ~= home.tab then
		release(cx, card)
		return false
	end
	local now = state(cx, card.pane)
	if now == "dialog" then card.seen = true end
	card.closed = if now == "closed" then card.closed + 1 else 0
	card.lost = if now == "lost" then card.lost + 1 else 0
	if card.lost >= OmpCard.LOST_POLLS then
		release(cx, card)
		return false
	end
	if card.closed < OmpCard.CLOSED_POLLS then return true end
	if card.seen then
		close(api, cx, card)
		return false
	end
	-- An omp that answered with no dialog shows as itself (omp-card.css), so
	-- you can use it: with a conversation it is an agent of yours.
	if card.closed % OmpCard.PLAIN_POLLS == 0 and has_conversation(cx, card.pane) then
		release(cx, card)
		return false
	end
	return true
end

local function watch(api: any, card: Card)
	api.timer(OmpCard.POLL_MS, function(cx: any?)
		if cards[card.home] ~= card then return end
		if cx ~= nil then
			local ok, up = pcall(look, api, cx, card)
			if not ok then api.log.warn("simul: cannot read the omp screen card", tostring(up)) end
			if ok and not up then return end
		end
		watch(api, card)
	end)
end

-- A click on the dim round the card over the roster in pane `home`. An omp
-- that shows no dialog is one you may be using: it stays, as an agent.
function OmpCard.dismiss(api: any, cx: any, home: number)
	local card = cards[home]
	if card == nil then return mark(cx, home, "gone") end
	if not card.seen and card.closed >= OmpCard.PLAIN_POLLS then return release(cx, card) end
	close(api, cx, card)
end

-- Opens omp in `cwd` on `screen` over the roster in pane `home`. When it
-- cannot float there, omp keeps a tab of its own, shown.
-- Returns its pane, or nil and why.
function OmpCard.open(api: any, cx: any, home: number, cwd: string, screen: string): (number?, string?)
	local ok, pane = pcall(function() return cx.layout:new_tab({ cwd = cwd, command = "omp" }, { focus = false }) end)
	if not ok then return nil, tostring(pane) end
	if pane == nil then return nil, "Tern did not open omp" end
	local asked, err = pcall(function() cx.agents:ask(pane, "/" .. screen) end)
	if not asked then
		pcall(function() cx.layout:close(pane) end)
		return nil, tostring(err)
	end
	local called, floats, why = pcall(function() return cx.layout:float(pane, home) end)
	cx.layout:focus(pane)
	if not called or floats ~= true then
		mark(cx, home, "gone")
		api.log.warn("simul: an omp screen opens in a tab", tostring(if called then why else floats))
		-- A roster opened before 0.461.0 was a `fullscreen` block, and Tern
		-- keeps that with the pane: nothing floats over it until it is reopened.
		pcall(function()
			cx:toast("info", "omp opened in a tab", "Close Simul’s tab and open Simul again: omp’s screens then open over it.")
		end)
		return pane, nil
	end
	local last = cards[home]
	local card: Card = { pane = pane, home = home, seen = false, closed = 0, lost = 0 }
	cards[home] = card
	-- A second tap before the first card came up: that one goes.
	if last ~= nil then close(api, cx, last) end
	watch(api, card)
	return pane, nil
end

return OmpCard
