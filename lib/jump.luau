--!strict
-- Jumps to an agent's pane. For a tap or key in a window of this machine the
-- roster opens the jump link (`Contracts.jump_url`), and Tern hands it to that
-- window's link route, where `Jump.route` shows the agent. The route uses only
-- the `cx` Tern gives it. A tap on the phone goes by `Jump.follow`: the
-- phone's own window half may be missing or old, and no call of the Mac's
-- window moves what the phone shows.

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

-- Why a tab opened now would not be on this machine, or nil.
Jump.away = require("./move_panes").away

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

-- A pane's number as the Tern command takes it: the daemon's own. Tern's Lua
-- gives that number while it is below 2^52. From there on (a pane's connection
-- block is its high 32 bits) it packs the host's slot, 26 bits of the block
-- and 20 bits of the place in it (Tern 1.0.3, `lua_id` in
-- app/tern/src/plugins/ops/mod.rs); the daemon's number is then past what a
-- double holds, so its digits come in two parts. Nil for a pane of another
-- host, which this machine's command does not reach.
function Jump.cli_pane(pane: number): string?
	if pane < 2 ^ 52 then
		return string.format("%.0f", pane)
	elseif pane >= 2 ^ 52 + 2 ^ 46 then
		return nil
	end
	local block, place = (pane - 2 ^ 52) // 2 ^ 20, pane % 2 ^ 20
	local low = block * 967296 + place -- 2^32 = 4294 * 10^6 + 967296
	return string.format("%.0f%06.0f", block * 4294 + low // 1e6, low % 1e6)
end

local unsupported = false -- said once
-- A successful `tern focus` has already sent the jump to every client.
-- Clear just that request from future reconnects. A cleanup failure cannot
-- undo the jump and must not cancel the way back after a message.
function Jump.clear_reveal(api: any, id: string, window: string)
	local args = require("./folder_move").bun_args("--no-env-file", { api.plugin.dir .. "/tools/clear-reveal.ts", window, id })
	local started = pcall(api.process.run, args, { timeout_ms = 5000 }, function(result: any)
		if result.status ~= 0 then
			api.log.warn("simul: Tern may repeat the pane jump on reconnect")
		elseif not unsupported and string.match(result.stdout or "", "^unsupported") ~= nil then
			unsupported = true
			api.log.warn("simul: this Tern's version is new to the pane jump cleanup (tools/clear-reveal.ts); a reconnect may repeat the jump")
		end
	end)
	if not started then
		api.log.warn("simul: cannot start the pane jump cleanup")
	end
end

-- Shows `pane` of the window `window` (its key, as `tern --window` takes it)
-- on the phone: `tern focus` asks every client that shows the window's
-- sessions to follow, so the Mac's window goes there too. Runs in the block;
-- `failed` gets the reason when Tern does not do it.
function Jump.follow(api: any, pane: number, window: string, failed: (why: string) -> ())
	local ok, cli = pcall(require("./inspect").cli, api)
	if not ok or cli == nil then
		return failed("Simul cannot find the Tern command")
	end
	local id = Jump.cli_pane(pane)
	if id == nil then
		return failed("the agent is on another host")
	end
	local started, err = pcall(api.process.run, { cli, "focus", id, "--window", window }, { timeout_ms = 5000 }, function(result: any)
		if result.timed_out then
			failed("Tern did not answer")
		elseif result.status ~= 0 then
			local line = string.match(result.stderr or "", "[^\r\n]+")
			failed(if line ~= nil then (string.gsub(line, "^tern focus: ", "")) else "Tern refused")
		else
			Jump.clear_reveal(api, id, window)
		end
	end)
	if not started then
		failed("the Tern command did not start: " .. tostring(err))
	end
end

local function open_act(cx: BlockCx, pane: number, window: string?, remote: boolean)
	local url = C.act_url(pane, remote)
	if window == nil then
		cx:open(url)
	else
		cx:open(url, { window = C.window_arg(window) })
	end
end

-- Unlike a jump, a wake must reach the owner, not the client that tapped.
-- A record for another window wakes that owner too. Each window still
-- checks its own records every second if the hint does not reach it.
function Jump.wake_window(roster: { cx: BlockCx, pane: number, list: C.List? }, other: string?)
	local home = if roster.list ~= nil then roster.list.window else nil
	pcall(open_act, roster.cx, roster.pane, home, false)
	if other ~= nil and other ~= home then
		pcall(open_act, roster.cx, roster.pane, other, true)
	end
end

-- A `tern.route.link` handler: claim the jumps and action hints. The phone
-- has no `act` and drops the hint. A failed jump toasts its message; the
-- action loop tries a failed act again.
function Jump.route(show: (cx: any, pane: number, session: number?) -> (), act: ((cx: any, roster: number, remote: boolean) -> ())?): (link: any, cx: any) -> any
	return function(link: any, cx: any): any
		if require("./glimpse").open(link, cx) then return { handled = true } end
		local roster, remote = C.parse_act(link.url)
		if roster ~= nil then
			if act ~= nil then
				pcall(act, cx, roster, remote)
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
