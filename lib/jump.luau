--!strict
-- The window side of a jump. The roster opens the jump link
-- (`Contracts.jump_url`), and Tern hands it to the link route of the window
-- whose tap or key opened it, where `Jump.route` shows the agent. A tap on the
-- phone reaches the phone's window half (`Jump.on_phone`), which is there only
-- with Simul in the phone's Plugins folder. The route uses only the `cx` Tern
-- gives it.

local C = require("./contracts")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Jump = {}

-- Switches this window to session `wanted`; false when Tern takes neither
-- its id nor its name. `cx.sessions:switch` can reject a session id, but
-- takes the session's exact name, so a failed id is tried again by name when
-- that name is unique ("Default" is not: every host has one).
function Jump.switch_session(cx: any, wanted: number): boolean
	if pcall(function()
		cx.sessions:switch(wanted)
	end) then
		return true
	end
	local name: string? = nil
	local same = 0
	local listed = cx.sessions:list()
	for _, info in listed do
		if info.id == wanted then
			name = info.name
		end
	end
	for _, info in listed do
		if info.name == name then
			same += 1
		end
	end
	return name ~= nil and same == 1 and pcall(function()
		cx.sessions:switch(name)
	end)
end

-- Switches this window to the host and the session that hold `pane`; false
-- when Tern takes neither the session's id nor its name.
function Jump.switch_to(cx: any, pane: number, session: number?): boolean
	local target: number? = session
	if target == nil then
		local tab = cx.session:tab_of(pane)
		if tab then
			for _, info in cx.session:sessions() do
				if table.find(info.tabs, tab) then
					target = info.id
				end
			end
		end
	end
	for _, host in cx.hosts:list() do
		local holds = table.find(host.panes, pane) ~= nil or (target ~= nil and table.find(host.sessions, target) ~= nil)
		if holds and not host.current then
			cx.hosts:switch(host.id)
		end
	end
	local wanted = target
	if wanted == nil or wanted == cx.sessions:current().id then
		return true
	end
	return Jump.switch_session(cx, wanted)
end

-- How Tern's Lua numbers a pane (Tern 1.0.4, `lua_id` in
-- app/tern/src/plugins/ops/mod.rs). One of this machine: its connection
-- block * 2^32 + its place in the block, while that is below 2^52. Any other:
-- a mark, the host's slot (0 for this machine), 26 bits of the block and 20
-- bits of the place, all below 2^53.
local HOST_PACKED, HOST_SLOT = 2 ^ 52, 2 ^ 46
local PLACES, BLOCKS = 2 ^ 20, 2 ^ 26

local function unslotted(pane: number): number
	return math.floor(pane / 2 ^ 32) % BLOCKS * PLACES + pane % PLACES
end

-- The number windows give a block's own pane, `cx.pane` in the block, which
-- Tern does not pack there.
function Jump.window_number(pane: number): number
	return if pane < HOST_PACKED then pane else HOST_PACKED + unslotted(pane)
end

-- What a pane's number keeps on every machine: its block and its place.
local function own_bits(pane: number): number
	return if pane >= HOST_PACKED then (pane - HOST_PACKED) % HOST_SLOT else unslotted(pane)
end

-- The Mac's pane `pane` as this window numbers it, by `from`, a pane of the
-- Mac in this window's numbers. The same number when `from` is this machine's
-- own; nil for a pane the Mac has on a host of its own, whose slot here is
-- not known.
function Jump.pane_here(pane: number, from: number): number?
	if from < HOST_PACKED + HOST_SLOT then
		return pane
	elseif pane >= HOST_PACKED + HOST_SLOT then
		return nil
	end
	return from - from % HOST_SLOT + own_bits(pane)
end

-- The roster `roster` (the Mac's number) as this window numbers it: the
-- focused pane when it is that roster, else the only roster with its number.
-- Tern does not say which Mac a link came from, and you can be on another
-- Mac's tab when it arrives. Nil when no roster, or more than one, fits.
local function roster_here(cx: any, roster: number): number?
	local bits, focused = own_bits(roster), cx.session:focused()
	local found: number?, count = nil, 0
	for _, info in cx.session:panes() do
		if info.block == "simul.roster" and own_bits(info.pane) == bits then
			if info.pane == focused then
				return focused
			end
			found, count = info.pane, count + 1
		end
	end
	return if count == 1 then found else nil
end

-- Shows the agent on the phone, whose roster runs on the Mac: the link names
-- the Mac's panes. Without a roster it is no tap of yours (Hyper+A on the Mac
-- opens one that every window gets), and the phone stays where it is. Focusing
-- a pane also switches to its session, so the link's session, another number
-- of the Mac's, is not needed. A parked pane is in no tab; focusing it would
-- bring it back.
function Jump.on_phone(cx: any, pane: number, _session: number?, roster: number?)
	if roster == nil then
		return
	end
	local from = roster_here(cx, roster)
	local here = if from ~= nil then Jump.pane_here(pane, from) else nil
	if here == nil or cx.session:tab_of(here) == nil then
		error("The agent's pane is not on this phone", 0)
	end
	cx.layout:focus(here)
end

-- A `tern.route.link` handler: it claims the jump links and calls `show` (with
-- the roster the link names last), and the action links
-- (`Contracts.act_url`) and calls `act` with the roster pane; any other URL
-- goes on to Tern. Without `act` (the phone, which handles no
-- outbox) an action link is claimed and dropped: the home window's action
-- loop handles that outbox. A `show` that raises toasts its message; an `act`
-- that raises is left to `act` (the loop tries again).
function Jump.route(show: (cx: any, pane: number, session: number?, roster: number?) -> (), act: ((cx: any, roster: number) -> ())?): (link: any, cx: any) -> any
	return function(link: any, cx: any): any
		if require("./glimpse").open(link, cx) then return { handled = true } end
		local roster = C.parse_act(link.url)
		if roster ~= nil then
			if act ~= nil then
				pcall(act, cx, roster)
			end
			return { handled = true }
		end
		local pane, session, tapped = C.parse_jump(link.url)
		if pane == nil then
			return nil
		end
		local ok, err = pcall(show, cx, pane, session, tapped)
		if not ok then
			cx:toast("error", "Simul cannot jump", tostring(err))
		end
		return { handled = true }
	end
end

return Jump
