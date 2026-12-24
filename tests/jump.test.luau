--!nonstrict
-- Run with: luau tests/jump.test.luau
-- The jump link (lib/contracts.luau) and its route (lib/jump.luau): a window
-- that gets the link shows the agent and claims the link, a failed jump says
-- so, and other links go on to Tern. The roster's action link wakes the home
-- window, which handles that roster's outbox at once.

local C = require("../lib/contracts")
local Jump = require("../lib/jump")

local T = require("./helpers/check")
local check = T.check

-- A window that records its toasts.
local function window()
	local cx = { toasts = {} }
	function cx:toast(level: string, text: string, sub: string?)
		table.insert(self.toasts, { level = level, text = text, sub = sub })
	end
	return cx
end

-- Pane ids as Tern gives them, past 32 bits.
local ROSTER = 668305501192349
local AGENT = 7017976561722
local SESSION = 688036580950017

do
	local url = C.jump_url(AGENT, SESSION)
	local pane, session = C.parse_jump(url)
	check("a jump link uses the Simul scheme", string.sub(url, 1, 11) == "simul:jump?", url)
	check("a jump link names its pane and session exactly", pane == AGENT and session == SESSION, tostring(pane) .. " " .. tostring(session))
	local bare, none, nobody = C.parse_jump(C.jump_url(AGENT, nil))
	check("a jump link without a session names only the pane", bare == AGENT and none == nil and nobody == nil)
	local _, with, roster = C.parse_jump(C.jump_url(AGENT, SESSION, ROSTER))
	local _, without, alone = C.parse_jump(C.jump_url(AGENT, nil, 2 ^ 53 - 1))
	check("a tapped jump link names its roster exactly", with == SESSION and roster == ROSTER and without == nil and alone == 2 ^ 53 - 1)
	check("other links are not jump links", C.parse_jump("https://example.com/?pane=3") == nil and C.parse_jump("simul:jumpy?pane=3") == nil)
end

do
	local shown = {}
	local route = Jump.route(function(_cx, pane, session)
		table.insert(shown, { pane = pane, session = session })
	end)
	local here = window()
	local answer = route({ url = C.jump_url(AGENT, SESSION), pane = ROSTER }, here)
	check("a window that gets the link shows the agent", #shown == 1 and shown[1].pane == AGENT and shown[1].session == SESSION)
	check("it claims the link, so Tern opens nothing else", answer ~= nil and answer.handled == true)
	check("any other link goes on to Tern", route({ url = "https://example.com", pane = ROSTER }, here) == nil and #shown == 1)
end

do
	local failing = Jump.route(function()
		error("no such pane", 0)
	end)
	local cx = window()
	local answer = failing({ url = C.jump_url(AGENT, nil), pane = ROSTER }, cx)
	check("a jump that fails says so in a toast, and the link stays claimed", answer ~= nil and answer.handled == true and #cx.toasts == 1 and cx.toasts[1].level == "error" and cx.toasts[1].sub == "no such pane", #cx.toasts > 0 and cx.toasts[1].sub or "no toast")
end

-- The phone numbers the Mac's panes by the Mac's host slot there: the packed
-- form of Tern's `lua_id`, here for slots 1 and 63.
do
	local function packed(slot: number, block: number, place: number): number
		return 2 ^ 52 + slot * 2 ^ 46 + block * 2 ^ 20 + place
	end
	local function native(block: number, place: number): number
		return block * 2 ^ 32 + place
	end
	check("a pane of the Mac gets the phone's number for it, past 32 bits too",
		Jump.pane_here(native(0x10d2, 2), packed(1, 9, 4)) == packed(1, 0x10d2, 2)
			and Jump.pane_here(native(0xfffff, 0xfffff), packed(63, 9, 4)) == packed(63, 0xfffff, 0xfffff))
	check("a pane of the Mac past block 2^20, which the Mac packs itself, does too",
		Jump.pane_here(packed(0, 0x7268d7, 5), packed(1, 9, 4)) == packed(1, 0x7268d7, 5)
			and Jump.pane_here(packed(0, 0x3ffffff, 0xfffff), packed(63, 9, 4)) == packed(63, 0x3ffffff, 0xfffff))
	check("a roster of this machine keeps the number, also when its own is packed",
		Jump.pane_here(AGENT, ROSTER) == AGENT and Jump.pane_here(AGENT, packed(0, 0x7268d7, 5)) == AGENT)
	check("a pane the Mac has on another host has no number here", Jump.pane_here(packed(1, 7, 1), packed(1, 9, 4)) == nil)

	check("a block's own pane gets the number windows give it, packed past block 2^20",
		Jump.window_number(ROSTER) == ROSTER and Jump.window_number(native(0x100002, 4)) == packed(0, 0x100002, 4))

	-- `ROSTER` and `AGENT` on the Mac in slot 1, and the panes the phone has:
	-- `open` maps a pane to its block kind, or to "parked".
	local from = Jump.pane_here(ROSTER, packed(1, 0, 0)) :: number
	local there = Jump.pane_here(AGENT, from) :: number
	local other = from + 2 ^ 46 -- the same numbers on a second Mac, in slot 2
	local other_agent = there + 2 ^ 46
	local function phone(open: { [number]: string }, focused: number?): any
		local cx = window()
		cx.focused = {}
		cx.session = {
			focused = function() return focused end,
			panes = function()
				local out = {}
				for id, block in open do
					table.insert(out, { pane = id, block = block })
				end
				return out
			end,
			tab_of = function(_, id: number) return if open[id] ~= nil and open[id] ~= "parked" then 1 else nil end,
		}
		cx.layout = { focus = function(_, id: number) table.insert(cx.focused, id) end }
		return cx
	end
	local route = Jump.route(Jump.on_phone)
	-- What a tap in the roster does on such a phone: the panes focused, and
	-- the toasts. `link.pane` is the phone's focused pane, as Tern gives it.
	local function tap(open: { [number]: string }, focused: number?): ({ number }, { any })
		local cx = phone(open, focused)
		local answer = route({ url = C.jump_url(AGENT, SESSION, ROSTER), pane = focused }, cx)
		check("the phone claims the jump link", answer ~= nil and answer.handled == true)
		return cx.focused, cx.toasts
	end
	local function refused(focused: { number }, toasts: { any }): boolean
		return #focused == 0 and #toasts == 1 and toasts[1].level == "error"
	end
	local shown, toasts = tap({ [from] = "simul.roster", [there] = "terminal" }, from)
	check("the phone focuses the agent's pane by its own number", #shown == 1 and shown[1] == there and #toasts == 0)
	check("a pane the phone does not hold says so, and focuses nothing",
		refused(tap({ [from] = "simul.roster", [AGENT] = "terminal" }, from)))
	check("a parked pane says so and stays parked", refused(tap({ [from] = "simul.roster", [there] = "parked" }, from)))

	-- Two Macs: you went to the second one's tab before the link arrived.
	local moved = packed(2, 0x55, 7)
	local both = { [from] = "simul.roster", [there] = "terminal", [moved] = "terminal", [other_agent] = "terminal" }
	shown = tap(both, moved)
	check("the jump goes to the Mac whose roster you tapped, not the one on screen", #shown == 1 and shown[1] == there)
	both[other] = "simul.roster"
	shown = tap(both, from)
	check("rosters of the same number: the focused one decides", #shown == 1 and shown[1] == there)
	check("rosters of the same number and neither focused: no guess", refused(tap(both, moved)))

	local still = phone({ [from] = "simul.roster", [there] = "terminal" }, from)
	local claimed = route({ url = C.jump_url(AGENT, SESSION), pane = from }, still)
	check("a jump nobody tapped (Hyper+A on the Mac) leaves the phone where it is, without a toast",
		claimed.handled == true and #still.focused == 0 and #still.toasts == 0)
end

do
	local url = C.act_url(ROSTER)
	local roster = C.parse_act(url)
	check("an action link uses the Simul scheme", string.sub(url, 1, 10) == "simul:act?", url)
	check("an action link names its roster pane exactly", roster == ROSTER, tostring(roster))
	check("jump links and others are not action links", C.parse_act(C.jump_url(AGENT, nil)) == nil and C.parse_act("simul:act?roster=3x") == nil and C.parse_act("simul:jump?pane=3") == nil)
	check("an action link is not a jump link", C.parse_jump(C.act_url(ROSTER)) == nil)
end

do
	local acted, shown = {}, {}
	local route = Jump.route(function(_cx, pane)
		table.insert(shown, pane)
	end, function(_cx, roster)
		table.insert(acted, roster)
	end)
	local cx = window()
	local answer = route({ url = C.act_url(ROSTER), pane = ROSTER }, cx)
	check("the home window acts on the roster's outbox at once and claims the link", answer ~= nil and answer.handled == true and #acted == 1 and acted[1] == ROSTER and #shown == 0)
	local failing = Jump.route(function() end, function()
		error("cannot read the actions", 0)
	end)
	local quiet = window()
	local claimed = failing({ url = C.act_url(ROSTER), pane = ROSTER }, quiet)
	check("an action that fails stays claimed and toasts nothing: the action loop tries again", claimed ~= nil and claimed.handled == true and #quiet.toasts == 0)
	local phone = Jump.route(function() end)
	local dropped = phone({ url = C.act_url(ROSTER), pane = ROSTER }, window())
	check("a window that handles no outbox (the phone) claims an action link and drops it, so Tern opens nothing", dropped ~= nil and dropped.handled == true)
end

do
	local path = "/work/a project/é #1%=x.luau"
	local opened = {}
	local cx = window()
	function cx:open(target, how) table.insert(opened, { target, how }) end
	local route = Jump.route(function() error("not a pane jump") end)
	local answer = route({ url = require("../lib/glimpse").url(path) }, cx)
	check("file links preserve spaces, Unicode and URL punctuation", answer.handled and opened[1][1] == path and opened[1][2] == "glimpse")
	function cx:open() error("file is missing", 0) end
	route({ url = require("../lib/glimpse").url(path) }, cx)
	check("a missing file reports the preview failure", #cx.toasts == 1 and cx.toasts[1].sub == "file is missing")
end

T.done()
