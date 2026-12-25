--!nonstrict
-- Run with: luau tests/omp_card.test.luau
-- An omp screen over Simul (lib/omp_card.luau): the omp ends with its screen,
-- never with a conversation in it, and the roster is told each time so its
-- mark goes.

local C = require("../lib/contracts")
local Card = require("../lib/omp_card")
local T = require("./helpers/check")
local check = T.check

local HOME, OTHER = 0, 0 -- the two rosters of the window in hand
local ids = 20 -- pane ids never repeat, as in Tern

-- A Tern of one window: panes, the focus, the omp's surface, a clock of timers.
-- `shows[pane]`: "dialog", "prompt" (omp takes messages) or nil (no surface).
local function window(opts)
	opts = opts or {}
	HOME, OTHER, ids = ids + 1, ids + 2, ids + 2
	local w = { now = 0, timers = {}, focus = HOME, shows = {}, talk = {}, stopped = {}, told = {}, heard = {}, toasts = {},
		panes = { [HOME] = { pane = HOME, tab = 1, block = "simul.roster" }, [OTHER] = { pane = OTHER, tab = 2 } } }
	local cx = { session = {}, layout = {}, agents = {} }
	function cx.session:pane(id) return w.panes[id] end
	function cx.session:focused() return w.focus end
	function cx.session:event(id, ev)
		if ev.act ~= C.OMP_CARD_ACT then return end
		if ev.value == "shown" or ev.value == "plain" then
			w.heard[id] = (w.heard[id] or "") .. ev.value .. " "
		else
			w.told[id] = (w.told[id] or "") .. ev.value .. " "
		end
	end
	function cx.session:surface(id, o)
		local shows = w.shows[id]
		if shows == nil then return nil end
		if o.root == "layer" then return { main = { c = if shows == "dialog" then { {} } else {} } } end
		return { main = { k = "col", c = { { k = "editor", p = { sendable = shows == "prompt" } } } } }
	end
	function cx.layout:new_tab(launch, reveal)
		w.launch, w.reveal = launch, reveal
		if opts.no_tab then return nil end
		ids += 1
		w.panes[ids] = { pane = ids, tab = 100 + ids }
		table.insert(w.order, 2, 100 + ids) -- after the tab the Mac shows
		return ids
	end
	-- `stale`: HOME was opened as a `fullscreen` block, so nothing floats over it.
	function cx.layout:float(id, over)
		if w.panes[id] == nil then return false, "no pane" end
		if opts.no_float or opts.stale and over == HOME then return false, "refused" end
		table.remove(w.order, table.find(w.order, w.panes[id].tab))
		w.panes[id].floating, w.panes[id].tab = true, w.panes[over].tab
		return true
	end
	function cx.layout:focus(id) w.focus = id end
	function cx.layout:close(id)
		local info = w.panes[id]
		w.panes[id] = nil
		if info ~= nil and table.find(w.order, info.tab) then table.remove(w.order, table.find(w.order, info.tab)) end
		table.insert(w.steps, "close " .. (if id == HOME then "home" else "other"))
	end
	function cx.agents:ask(id, text)
		if opts.no_ask then error("no composer") end
		w.asked = { pane = id, text = text }
	end
	function cx.agents:stop(id)
		table.insert(w.stopped, id)
		w.panes[id] = nil
	end
	function cx.agents:transcript(id, _o)
		if opts.no_transcript then error("unreadable") end
		return if w.talk[id] then { {} } else {}
	end
	function cx:toast(_level, text) table.insert(w.toasts, text) end
	w.order = { 5, 1, 2 } -- the tabs of session 1; you may look at session 2
	w.steps = {}
	function cx.session:sessions() return { { id = 1, tabs = table.clone(w.order) }, { id = 2, tabs = { 900 } } } end
	function cx.session:tab_of(id) return w.panes[id] and w.panes[id].tab end
	function cx:new_block(block, args, how, o)
		if opts.no_block then return nil end
		ids += 1
		w.fresh, w.args, w.fresh_reveal = ids, args, o
		w.panes[ids] = { pane = ids, tab = 100 + ids, block = block }
		if not opts.blank then w.shows[ids] = "prompt" end
		if not opts.elsewhere then table.insert(w.order, 100 + ids) end
		return ids
	end
	function cx.layout:move_to_new_tab(id, session) if opts.other_host then error("another host") end
		if session == 1 then table.insert(w.order, w.panes[id].tab) end end
	function cx.layout:order_tab(tab, at)
		table.remove(w.order, table.find(w.order, tab))
		table.insert(w.order, at, tab)
		table.insert(w.steps, "order " .. at)
	end
	w.cx = cx
	w.api = { kv = { get = function() return w.out end }, log = { warn = function() end }, now = function() return w.now end,
		timer = function(ms, fn) table.insert(w.timers, { at = w.now + ms, fn = fn }) end }
	function w:run(ms)
		local till = self.now + ms
		while self.now < till do
			self.now += Card.POLL_MS
			local due = self.timers
			self.timers = {}
			for _, t in due do
				if t.at <= self.now then t.fn(cx) else table.insert(self.timers, t) end
			end
		end
	end
	function w:polls(n) self:run(n * Card.POLL_MS) end
	function w:open(home, renew)
		local pane, why = Card.open(self.api, cx, home, "/p", "extensions", renew)
		return pane, why
	end
	-- Opens a card and lets its dialog show.
	function w:shown(home)
		local pane = self:open(home)
		self:polls(2)
		self.shows[pane] = "dialog"
		self:polls(3)
		return pane
	end
	function w:listed(pane) return not Card.hides(self.api, pane) end
	return w
end

do
	local w = window()
	w.cx.hosts = { list = function() return { { kind = "local", current = false }, { kind = "remote", current = true } } end }
	local pane, why = w:open(HOME)
	check("open: no omp starts on another host", pane == nil and w.launch == nil and string.find(why, "another host", 1, true) ~= nil, why)
end

do
	local w = window()
	local pane = w:open(HOME)
	check("open: the tab never shows, omp floats over the roster with the focus",
		w.reveal.focus == false and w.panes[pane].floating == true and w.focus == pane and w.launch.cwd == "/p")
	check("open: the screen is omp's first prompt", w.asked.pane == pane and w.asked.text == "/extensions")
	check("open: the roster does not list it", not w:listed(pane) and w:listed(HOME))
	w:polls(3)
	w.shows[pane] = "prompt" -- omp is up, the command not run yet
	w:polls(3)
	w.shows[pane] = "dialog"
	w:polls(Card.SHOWN_POLLS - 1)
	check("open: the roster hears of the dialog only when every screen has it", w.heard[HOME] == nil)
	w:polls(100)
	check("open: the roster hears once that the dialog is up", w.heard[HOME] == "shown ")
	check("open: it stays while its dialog shows", w.told[HOME] == nil and w.panes[pane].floating == true)
	w.shows[pane] = "prompt"
	w:polls(1)
	w.shows[pane] = "dialog"
	w:polls(5)
	check("swap: one dialog in place of another is no close", w.told[HOME] == nil)
	w.shows[pane] = "prompt"
	w:polls(Card.CLOSED_POLLS)
	check("close: out of sight at once, the focus back", w.focus == HOME and w.told[HOME] == "ending ")
	check("close: omp gets time to save, unlisted", #w.stopped == 0 and not w:listed(pane))
	w:run(Card.SETTLE_MS + Card.POLL_MS)
	check("close: then it ends, and the roster's mark with it", w.stopped[1] == pane and w.told[HOME] == "ending settled ")
	w:run(Card.END_MS * 2)
	check("close: nothing runs on or stays remembered", #w.timers == 0 and #w.stopped == 1 and w:listed(pane))
end

do
	local w = window()
	local pane = w:shown(HOME)
	w.focus = HOME
	w:polls(50)
	check("focus: Simul's focus alone (focus follows mouse) leaves the card up", w.told[HOME] == nil and w.panes[pane].floating == true)
	Card.dismiss(w.api, w.cx, HOME)
	check("dismiss: a click on the dim closes it", w.told[HOME] == "ending ")
	w:run(Card.SETTLE_MS * 2)
	w.told[HOME] = nil
	Card.dismiss(w.api, w.cx, HOME)
	check("dismiss: with no card, the roster's mark still goes", w.stopped[1] == pane and w.told[HOME] == "gone ")
end

do
	local w = window()
	local pane = w:shown(HOME)
	w.focus = OTHER
	w.shows[pane] = "prompt"
	w:polls(Card.CLOSED_POLLS)
	check("away: its end takes no focus from the pane you are in", w.told[HOME] == "ending " and w.focus == OTHER)
end

for name, opts in { ["a conversation"] = {}, ["an unreadable transcript"] = { no_transcript = true } } do
	local w = window(opts)
	local pane = w:shown(HOME)
	w.talk[pane] = true
	w.shows[pane] = "prompt"
	w:run(Card.SETTLE_MS * 3)
	check(name .. ": the omp stays, floating and listed",
		#w.stopped == 0 and w.panes[pane].floating == true and w:listed(pane) and w.told[HOME] == "gone ")
end

do
	-- No dialog, and omp's prompt takes no message: not proof of a close.
	local w = window()
	local pane = w:shown(HOME)
	w.shows[pane] = "busy"
	w:run(Card.SETTLE_MS * 4)
	check("busy: a lost dialog is no closed one; the omp stays and is listed", #w.stopped == 0 and w:listed(pane) and w.told[HOME] == "gone ")
	w = window()
	pane = w:shown(HOME)
	w.shows[pane] = nil
	w:run(Card.SETTLE_MS * 4)
	check("unreadable: the same", #w.stopped == 0 and w:listed(pane) and w.told[HOME] == "gone ")
end

for name, change in {
	["moved to another tab"] = function(info) info.tab = 2 end,
	["docked"] = function(info) info.floating = nil end,
} do
	local w = window()
	local pane = w:shown(HOME)
	change(w.panes[pane])
	w:polls(1)
	w.shows[pane] = "prompt"
	w:run(Card.SETTLE_MS * 3)
	check(name .. ": yours now, never ended", #w.stopped == 0 and w:listed(pane) and w.told[HOME] == "gone ")
end

do
	local w = window()
	local pane = w:shown(HOME)
	Card.dismiss(w.api, w.cx, HOME)
	w.panes[pane].floating, w.panes[pane].tab = nil, 3
	w:run(Card.SETTLE_MS * 2)
	check("moved while it settles: it stays", #w.stopped == 0 and w:listed(pane))
end

do
	local w = window()
	local pane = w:open(HOME)
	w.shows[pane] = "prompt"
	w:polls(60)
	check("no dialog: the omp stays to be used", w.told[HOME] == nil and w.panes[pane].floating == true)
	Card.dismiss(w.api, w.cx, HOME)
	w:run(Card.SETTLE_MS * 2)
	check("no dialog: left alone, it is an ordinary agent", #w.stopped == 0 and w:listed(pane) and w.told[HOME] == "gone ")
end

do
	local w = window()
	local pane = w:open(HOME)
	w:polls(1)
	Card.dismiss(w.api, w.cx, HOME)
	w:run(Card.SETTLE_MS * 2)
	check("loading: a click on the dim calls it off", w.stopped[1] == pane and w.told[HOME] == "ending settled ", tostring(w.told[HOME]) .. " " .. #w.stopped)
end

do
	local w = window()
	local pane = w:shown(HOME)
	w.panes[pane] = nil
	w:polls(1)
	check("pane closed: the roster is told", #w.stopped == 0 and w.told[HOME] == "gone ")
end

do
	local w = window()
	local first = w:shown(HOME)
	local second = w:open(HOME)
	check("a second tap: the first goes, the second keeps the mark", w.told[HOME] == "settling " and w.focus == second and not w:listed(first))
	w.shows[second] = "dialog"
	local other = w:shown(OTHER)
	w:run(Card.SETTLE_MS * 2)
	check("another roster's card ends no card of this one", w.panes[second] ~= nil and w.panes[other].floating == true and #w.stopped == 1 and w.stopped[1] == first and w.told[HOME] == "settling settled ", tostring(w.told[HOME]) .. " " .. #w.stopped)
end

do
	local w = window()
	local first = w:shown(HOME)
	Card.dismiss(w.api, w.cx, HOME)
	w.told[HOME] = nil
	local second = w:open(HOME)
	w.shows[second] = "dialog"
	w:polls(4)
	check("another screen while one settles: that omp keeps its time to save", #w.stopped == 0 and w.told[HOME] == nil)
	w:run(Card.SETTLE_MS * 2)
	check("another screen while one settles: only the old omp ends", #w.stopped == 1 and w.stopped[1] == first and w.panes[second].floating == true and w.told[HOME] == "settled ", tostring(w.told[HOME]) .. " " .. #w.stopped)
end

for name, change in {
	["the roster closed"] = function(w, _pane) w.panes[HOME] = nil end,
	["you went back to it"] = function(w, pane) w.focus = pane end,
	["a prompt sent in it"] = function(w, pane) w.talk[pane] = true end,
} do
	local w = window()
	local pane = w:shown(HOME)
	Card.dismiss(w.api, w.cx, HOME)
	change(w, pane)
	w:run(Card.SETTLE_MS * 2)
	check("settling, " .. name .. ": it stays and is listed", #w.stopped == 0 and w:listed(pane))
end

do
	local w = window({ no_float = true })
	local pane = w:open(HOME)
	check("no float: omp keeps a tab, shown, listed, and Simul says why",
		pane ~= nil and w.focus == pane and w:listed(pane) and w.told[HOME] == "tab " and #w.toasts == 1)
	w:run(Card.SETTLE_MS * 2)
	check("no float: it is never ended", #w.stopped == 0)
end

do
	local w = window({ no_tab = true })
	local pane, why = w:open(HOME)
	check("no tab: fails with a reason", pane == nil and why ~= nil)
	w = window({ no_ask = true })
	pane, why = w:open(HOME)
	check("no prompt: fails and leaves no pane behind", pane == nil and string.find(why, "no composer", 1, true) ~= nil and w.panes[ids] == nil)
end

for name, opts in { ["same session"] = {}, ["you look at another session"] = { elsewhere = true } } do
	opts.stale = true
	local w = window(opts)
	w.out = { records = { { act = "omp-screen" } } }
	local pane = w:open(HOME, true)
	check("renew, " .. name .. ": nothing closes before the new roster draws", w.panes[HOME] ~= nil and w.fresh_reveal.focus == false and w.args[2] == tostring(HOME))
	w.shows[pane] = "dialog"
	w:polls(3)
	check("renew, " .. name .. ": first in its session when the old one closes (a phone lands there), the card over it",
		w.steps[1] == "order 1" and w.steps[2] == "close home" and w.order[1] == w.panes[w.fresh].tab
		and w.panes[pane].floating == true and w.panes[pane].tab == w.panes[w.fresh].tab and w.focus == pane and w.told[w.fresh] == "up " and #w.toasts == 0)
	w:run(3000)
	check("renew, " .. name .. ": then in the old one's place", w.order[2] == w.panes[w.fresh].tab and #w.order == 3 and w.order[1] == 5)
end

for name, opts in {
	["a send still waits for its answer"] = { out = { records = { { act = "omp-screen" }, { act = "send" } } } },
	["the new one draws nothing"] = { blank = true },
	["the Mac shows another host"] = { elsewhere = true, other_host = true },
	["Tern opens none"] = { no_block = true },
	["the roster did not allow it"] = { never = true },
} do
	opts.stale = true
	local w = window(opts)
	w.out = opts.out
	local pane = w:open(HOME, not opts.never)
	w:run(6000)
	check("renew, " .. name .. ": the old roster stays and says so, omp has a tab",
		w.panes[HOME] ~= nil and (w.fresh == nil or w.panes[w.fresh] == nil) and w.focus == pane and w.told[HOME] == "tab " and #w.toasts == 1)
end

do
	local w = window({ stale = true })
	local pane = w:open(HOME, true)
	Card.dismiss(w.api, w.cx, HOME)
	w:run(6000)
	check("renew, dismissed before it is up: the old roster stays alone", w.panes[HOME] ~= nil and w.panes[w.fresh] == nil and w.panes[pane] == nil and w.told[HOME] == "gone ")
	w = window({ stale = true })
	local first = w:open(HOME, true)
	local second = w:open(HOME, true)
	local fresh = w.fresh
	w.shows[second] = "dialog"
	w:polls(3)
	check("renew, a second tap: one new roster, the second omp over it",
		w.fresh == fresh and w.panes[first] == nil and w.panes[HOME] == nil and w.panes[second].floating == true and w.focus == second)
end

do
	local w = window()
	local pane = w:open(HOME)
	w:polls(Card.LOST_POLLS + 5)
	check("a slow omp: the card waits for it", w.told[HOME] == nil and not w:listed(pane))
	w.shows[pane] = "dialog"
	w:polls(Card.SHOWN_POLLS)
	check("a slow omp: its dialog comes in the same card", w.told[HOME] == nil and w.heard[HOME] == "shown ")
	w = window()
	pane = w:open(HOME)
	w:polls(Card.START_POLLS)
	check("an omp that never starts becomes an ordinary float", w.told[HOME] == "gone " and w:listed(pane))
	w = window()
	pane = w:open(HOME)
	w.shows[pane] = "prompt"
	w:polls(Card.PLAIN_POLLS * 4)
	check("no dialog: the roster hears once to show omp itself", w.heard[HOME] == "plain " and w.told[HOME] == nil)
end

do
	local w = window({ stale = true })
	local pane = w:open(HOME, true)
	w.panes[pane] = nil
	w:run(6000)
	check("renew, omp closed before the new roster is up: the old roster stays, no word of a tab",
		w.panes[HOME] ~= nil and w.panes[w.fresh] == nil and w.told[HOME] == "gone " and #w.toasts == 0, tostring(w.told[HOME]))
	w = window({ stale = true })
	pane = w:open(HOME, true)
	Card.unload(w.api, w.cx)
	w:run(6000)
	check("renew, Simul reloads: the old roster and omp's tab stay", w.panes[HOME] ~= nil and w.panes[w.fresh] == nil and w.panes[pane] ~= nil and w.told[HOME] == "tab ")
	w = window({ stale = true })
	pane = w:open(HOME, true)
	w.shows[pane] = "dialog"
	w:polls(3)
	w.cx.layout:order_tab(w.panes[w.fresh].tab, 3)
	w:run(3000)
	check("renew, you move the new tab first: it stays there", w.order[3] == w.panes[w.fresh].tab)
end

T.done()
