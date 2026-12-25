--!strict
-- One of omp's own screens (/extensions, /context, /model, /settings) as a
-- card over Simul (window half). omp starts in a tab that never shows, takes
-- the slash command as its first prompt (omp runs a sent built-in command as
-- if typed, so no model turn starts) and floats over the roster in the same
-- callback. styles/omp-card.css draws one centered card while the roster shows
-- its `.ar-omp-card` mark, from the tap on; the float only fills it.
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
-- The same before its first dialog: how long omp may take to start.
OmpCard.START_POLLS = 100
-- Polls in a row with omp's prompt ready and no dialog yet that mean its
-- command had none to show.
OmpCard.PLAIN_POLLS = 8
-- Polls that see the dialog before the roster hears "shown": each client has
-- drawn it by then, so a client that has none left knows that it closed.
OmpCard.SHOWN_POLLS = 7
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
	drawn: number, -- polls that saw it, up to SHOWN_POLLS
	closed: number, -- polls in a row with omp's prompt ready and no dialog
	lost: number, -- polls in a row with neither
}

local cards: { [number]: Card } = {} -- by roster pane
local settling: { [number]: Card } = {} -- closed ones whose omp still runs, by its pane
local ending: { [number]: number } = {} -- closed cards' omps, until when they stay unlisted (tern.now)

-- Old roster -> its omp, while a new roster comes up to take its place.
local renewing: { [number]: { pane: number, fresh: number } } = {}

-- Whether `pane` is an omp that only shows a screen, or did: no agent of yours.
function OmpCard.hides(api: any, pane: number): boolean
	for _, card in cards do
		if card.pane == pane then return true end
	end
	local till = ending[pane]
	return till ~= nil and api.now() < till
end

-- Tells the roster what floats over it: the card's dialog is on every screen
-- ("shown"); omp has none to show ("plain": the card draws omp itself, before
-- that it draws as one that loads); the card is "ending" (its omp runs on,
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
	if now == "dialog" and card.drawn < OmpCard.SHOWN_POLLS then
		card.seen = true
		card.drawn += 1
		if card.drawn == OmpCard.SHOWN_POLLS then mark(cx, card.home, "shown") end
	end
	card.closed = if now == "closed" then card.closed + 1 else 0
	card.lost = if now == "lost" then card.lost + 1 else 0
	if card.lost >= (if card.seen then OmpCard.LOST_POLLS else OmpCard.START_POLLS) then
		release(cx, card)
		return false
	end
	if card.closed < OmpCard.CLOSED_POLLS then return true end
	if card.seen then
		close(api, cx, card)
		return false
	end
	-- An omp that answered with no dialog shows as itself, so you can use it:
	-- with a conversation it is an agent of yours.
	if card.closed == OmpCard.PLAIN_POLLS then mark(cx, card.home, "plain") end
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
	local job = renewing[home]
	if job ~= nil then
		renewing[home] = nil
		cx.layout:close(job.pane)
	end
	local card = cards[home]
	if card == nil then return mark(cx, home, "gone") end
	if not card.seen and card.closed >= OmpCard.PLAIN_POLLS then return release(cx, card) end
	close(api, cx, card)
end

-- A tab of its own for omp, shown: nothing floats over this roster.
local function in_tab(api: any, cx: any, pane: number, home: number, why: string)
	cx.layout:focus(pane)
	mark(cx, home, "tab") -- the roster says so: a phone shows neither the tab nor the toast
	api.log.warn("simul: an omp screen opens in a tab", why)
	pcall(function()
		cx:toast("info", "omp opened in a tab", "To open omp’s screens over Simul, close Simul’s tab and open Simul again. Send or copy unsent replies first: they go with the tab.")
	end)
end

local RENEW_TRIES = 40 -- of 100 ms: how long a new roster may take to draw

local function float(api: any, cx: any, pane: number, home: number): (boolean, string?)
	local called, floats, why = pcall(function() return cx.layout:float(pane, home) end)
	if not called or floats ~= true then return false, tostring(if called then why else floats) end
	cx.layout:focus(pane)
	local last = cards[home]
	local card: Card = { pane = pane, home = home, seen = false, drawn = 0, closed = 0, lost = 0 }
	cards[home] = card
	-- A second tap before the first card came up: that one goes.
	if last ~= nil then close(api, cx, last) end
	watch(api, card)
	return true, nil
end

-- Whether the roster in `home` waits for an answer to anything but its omp
-- screen: the answer comes to that pane alone.
local function waits(api: any, home: number): boolean
	local ok, out = pcall(api.kv.get, C.out_key(home))
	if not ok then return true end
	for _, record in if type(out) == "table" and type(out.records) == "table" then out.records else {} do
		if record.act ~= "omp-screen" then return true end
	end
	return false
end

-- The session that holds `tab`, and the tab's place in it.
local function place_of(cx: any, tab: number?): (number?, number?)
	for _, info in cx.session:sessions() do
		local at = table.find(info.tabs, tab)
		if at ~= nil then return info.id, at end
	end
	return nil, nil
end

-- A roster opened before 0.461.0 is a `fullscreen` block, and Tern keeps that
-- with the pane: nothing floats over it. A new roster takes its state and its
-- tab's place, then the card floats over that one. A client that shows the old
-- tab (the phone) goes to the session's first tab when it closes, so the new
-- one is first until each client has followed.
local function renew(api: any, cx: any, pane: number, home: number, session: number?, at: number?): boolean
	local old = cx.session:pane(home)
	if old == nil or old.block ~= "simul.roster" or session == nil or at == nil then return false end
	local fresh = cx:new_block("simul.roster", { "take", tostring(home) }, "tab", { focus = false })
	if fresh == nil then return false end
	-- Tern opens it in the session that the Mac shows, which can be another
	-- one, or another host's: that one cannot come over.
	if place_of(cx, cx.session:tab_of(fresh)) ~= session then
		pcall(function() cx.layout:move_to_new_tab(fresh, session, { focus = false }) end)
	end
	if place_of(cx, cx.session:tab_of(fresh)) ~= session then
		cx.layout:close(fresh)
		return false
	end
	local job = { pane = pane, fresh = fresh }
	renewing[home] = job
	local tries = 0
	local function step(now_cx: any?)
		tries += 1
		if now_cx == nil then return api.timer(100, step) end
		if renewing[home] ~= job then return now_cx.layout:close(fresh) end -- dismissed
		local main = read(now_cx, fresh, { as = "table", root = "main", depth = 1, nodes = 4 })
		local up = main ~= nil and type(main.c) == "table" and #main.c > 0
		if not up and tries < RENEW_TRIES then return api.timer(100, step) end
		renewing[home] = nil
		local tab = now_cx.session:tab_of(fresh)
		if not up or tab == nil or waits(api, home) then
			pcall(function() now_cx.layout:close(fresh) end)
			return in_tab(api, now_cx, job.pane, home, "no new Simul took its place")
		end
		now_cx.layout:order_tab(tab, 1)
		mark(now_cx, fresh, "up")
		local ok, why = float(api, now_cx, job.pane, fresh)
		if not ok then
			now_cx.layout:close(fresh)
			if now_cx.session:pane(job.pane) == nil then return mark(now_cx, home, "gone") end -- you closed that omp
			return in_tab(api, now_cx, job.pane, home, why :: string)
		end
		now_cx.layout:close(home)
		api.timer(2000, function(last_cx: any?)
			if last_cx == nil then return end
			local now_in, now_at = place_of(last_cx, tab)
			if now_in == session and now_at == 1 then pcall(function() last_cx.layout:order_tab(tab, at) end) end
		end)
	end
	api.timer(100, step)
	return true
end

-- Opens omp in `cwd` on `screen` over the roster in pane `home`. When it
-- cannot float there, a new roster takes its place (`may_renew`), else omp
-- keeps a tab of its own, shown.
-- Returns its pane, or nil and why.
function OmpCard.open(api: any, cx: any, home: number, cwd: string, screen: string, may_renew: boolean?): (number?, string?)
	local info = cx.session:pane(home)
	local session, at = place_of(cx, if info ~= nil then info.tab else nil) -- before omp's own tab shifts it
	local away = require("./jump").away(cx)
	if away ~= nil then return nil, away end
	local ok, pane = pcall(function() return cx.layout:new_tab({ cwd = cwd, command = "omp" }, { focus = false }) end)
	if not ok then return nil, tostring(pane) end
	if pane == nil then return nil, "Tern did not open omp" end
	local asked, err = pcall(function() cx.agents:ask(pane, "/" .. screen) end)
	if not asked then
		pcall(function() cx.layout:close(pane) end)
		return nil, tostring(err)
	end
	local job = renewing[home]
	if job ~= nil then -- a second tap before the new roster is up: its omp goes over it
		cx.layout:close(job.pane)
		job.pane = pane
		return pane, nil
	end
	local ok_float, why = float(api, cx, pane, home)
	if ok_float then return pane, nil end
	local ok_new, renewed = true, false
	if may_renew then ok_new, renewed = pcall(renew, api, cx, pane, home, session, at) end
	if not renewed or not ok_new then in_tab(api, cx, pane, home, if ok_new then why :: string else tostring(renewed)) end
	return pane, nil
end

-- The window half goes: no timer is left to finish a replacement.
function OmpCard.unload(api: any, cx: any)
	for home, job in renewing do
		pcall(function() cx.layout:close(job.fresh) end)
		in_tab(api, cx, job.pane, home, "Simul reloaded")
	end
	table.clear(renewing)
end

return OmpCard
