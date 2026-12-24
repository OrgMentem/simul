--!strict
-- The window side of a jump. The roster opens the jump link
-- (`Contracts.jump_url`), and Tern hands it to the link route of the windows
-- of the roster's pane, where `Jump.route` shows the agent. A roster that runs
-- on the Mac reaches the Mac's window, even when the tap came from the phone
-- (Tern 0.9.5). If Simul is in the phone's Plugins folder, the phone's window
-- half registers the same route. The phone switches too if Tern hands it
-- the link. The route uses only the `cx` Tern gives it.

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

-- A `tern.route.link` handler: it claims the jump links and calls `show`, and
-- the action links (`Contracts.act_url`) and calls `act` with the roster pane;
-- any other URL goes on to Tern. Without `act` (the phone, which handles no
-- outbox) an action link is claimed and dropped: the home window's action
-- loop handles that outbox. A `show` that raises toasts its message; an `act`
-- that raises is left to `act` (the loop tries again).
function Jump.route(show: (cx: any, pane: number, session: number?, agent: any?) -> (), act: ((cx: any, roster: number) -> ())?): (link: any, cx: any) -> any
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
		local ok, err = pcall(show, cx, pane, session)
		if not ok then
			cx:toast("error", "Simul cannot jump", tostring(err))
		end
		return { handled = true }
	end
end

return Jump
