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
	local low = if pane >= HOST_PACKED
		then pane - HOST_PACKED
		else math.floor(pane / 2 ^ 32) % BLOCKS * PLACES + pane % PLACES
	return from - from % HOST_SLOT + low
end

-- Shows the agent on the phone, whose roster (`from`) runs on the Mac: the
-- link names the Mac's pane. Focusing a pane also switches to its session, so
-- the link's session, another number of the Mac's, is not needed.
function Jump.on_phone(cx: any, pane: number, _session: number?, from: number?)
	local here = Jump.pane_here(pane, from or cx.session:focused() or 0)
	if here == nil or cx.session:pane(here) == nil then
		error("The agent's pane is not on this phone", 0)
	end
	cx.layout:focus(here)
end

-- A `tern.route.link` handler: it claims the jump links and calls `show` (with
-- the pane the link came from last), and the action links
-- (`Contracts.act_url`) and calls `act` with the roster pane; any other URL
-- goes on to Tern. Without `act` (the phone, which handles no
-- outbox) an action link is claimed and dropped: the home window's action
-- loop handles that outbox. A `show` that raises toasts its message; an `act`
-- that raises is left to `act` (the loop tries again).
function Jump.route(show: (cx: any, pane: number, session: number?, from: number?) -> (), act: ((cx: any, roster: number) -> ())?): (link: any, cx: any) -> any
	return function(link: any, cx: any): any
		if require("./glimpse").open(link, cx) then return { handled = true } end
		local roster = C.parse_act(link.url)
		if roster ~= nil then
			if act ~= nil then
				pcall(act, cx, roster)
			end
			return { handled = true }
		end
		local pane, session = C.parse_jump(link.url)
		if pane == nil then
			return nil
		end
		local ok, err = pcall(show, cx, pane, session, link.pane)
		if not ok then
			cx:toast("error", "Simul cannot jump", tostring(err))
		end
		return { handled = true }
	end
end

return Jump
