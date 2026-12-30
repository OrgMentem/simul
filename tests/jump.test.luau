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
	local bare, none = C.parse_jump(C.jump_url(AGENT, nil))
	check("a jump link without a session names only the pane", bare == AGENT and none == nil)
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

do
	local url = C.act_url(ROSTER)
	local roster, remote = C.parse_act(url)
	check("an action link stays inside Tern", url == "tern-simul:act?roster=" .. ROSTER, url)
	check("an action link names its home roster exactly", roster == ROSTER and not remote, tostring(roster))
	local old, other = C.parse_act("simul:act?roster=3")
	check("an old block can wake its home window during a reload", old == 3 and not other)
	check("jump links and malformed hints are not action links", C.parse_act(C.jump_url(AGENT, nil)) == nil
		and C.parse_act("simul:act?roster=3x") == nil and C.parse_act(url .. "x") == nil and C.parse_act(url .. "&remote=10") == nil)
	check("an action link is not a jump link", C.parse_jump(C.act_url(ROSTER)) == nil)
end

do
	local acted, shown = {}, {}
	local route = Jump.route(function(_cx, pane)
		table.insert(shown, pane)
	end, function(_cx, roster, remote)
		table.insert(acted, { pane = roster, remote = remote })
	end)
	local cx = window()
	local answer = route({ url = C.act_url(ROSTER), pane = ROSTER }, cx)
	check("the home window acts on the roster's outbox at once and claims the link", answer ~= nil and answer.handled == true
		and #acted == 1 and acted[1].pane == ROSTER and not acted[1].remote and #shown == 0)
	local away = route({ url = C.act_url(ROSTER, true), pane = AGENT }, cx)
	check("another owner gets the remote hint for the roster, not its focused pane", away ~= nil and away.handled
		and #acted == 2 and acted[2].pane == ROSTER and acted[2].remote and #shown == 0)
	local failing = Jump.route(function() end, function()
		error("cannot read the actions", 0)
	end)
	local quiet = window()
	local claimed = failing({ url = C.act_url(ROSTER), pane = ROSTER }, quiet)
	check("an action that fails stays claimed and toasts nothing: the action loop tries again", claimed ~= nil and claimed.handled == true and #quiet.toasts == 0)
	local phone = Jump.route(function() end)
	local dropped = phone({ url = C.act_url(ROSTER), pane = ROSTER }, window())
	local other = phone({ url = C.act_url(ROSTER, true) }, window())
	check("the phone claims both hints without opening anything", dropped ~= nil and dropped.handled and other ~= nil and other.handled)
end

do
	local opened = {}
	local cx = window()
	function cx:open(url, opts) table.insert(opened, { url = url, opts = opts }) end
	local roster = { pane = ROSTER, cx = cx }
	Jump.wake_window(roster)
	roster.list = {}
	Jump.wake_window(roster)
	check("without a list or a window the wake follows Tern's default route", #opened == 2
		and opened[1].url == C.act_url(ROSTER) and opened[1].opts == nil and opened[2].opts == nil)
	roster.list.window = "main"
	Jump.wake_window(roster, "main")
	check("the main window gets one explicit empty key even when the record names it", #opened == 3 and opened[3].opts.window == "")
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

-- The phone: Tern's own `focus`, run in the block.
do
	local function api(opts: any): any
		local a = { runs = {}, plugin = { dir = "/plugin" }, warnings = {} }
		a.log = { warn = function(message) table.insert(a.warnings, message) end }
		a.kv = { get = function(key: string) return if key == "tern" then opts.cli else nil end }
		a.fs = { exists = function() return false end }
		a.getenv = function() return "/home" end
		a.process = { run = function(argv, options, done)
			if opts.no_start then error("no such file", 0) end
			table.insert(a.runs, table.concat(argv, " ") .. " " .. tostring(options.timeout_ms))
			if #a.runs == 2 and opts.cleanup_failed then error("no process", 0) end
			done(opts.result or { status = 0, stdout = "", stderr = "" })
		end }
		return a
	end
	local function follow(opts: any): (any, { string })
		local a, said = api(opts), {}
		Jump.follow(a, AGENT, opts.window or "", function(why: string) table.insert(said, why) end)
		return a, said
	end
	local CLI = "/opt/tern"
	local a, said = follow({ cli = CLI, window = "2" })
	check("the phone's jump has Tern focus the pane in its window", a.runs[1] == "/opt/tern focus " .. tostring(AGENT) .. " --window 2 5000" and #said == 0, a.runs[1])
	check("only that window and pane lose the repeated jump", #a.runs == 2 and string.find(a.runs[2], "/tools/clear-reveal.ts 2 " .. tostring(AGENT) .. " ", 1, true) ~= nil)
	a, said = follow({ cli = CLI, cleanup_failed = true })
	check("cleanup failure warns but the pane opened", #a.warnings == 1 and #said == 0)
	local old = { status = 0, stdout = "unsupported\n", stderr = "" }
	local first, second = follow({ cli = CLI, result = old }), follow({ cli = CLI, result = old })
	check("a Tern that the cleanup does not know is logged once", #first.warnings == 1 and #second.warnings == 0)
	a, said = follow({ cli = CLI, result = { status = 1, stderr = "tern focus: block 5 is in no tab\nmore" } })
	check("a refused jump leaves the layout alone", #a.runs == 1)
	check("Tern's refusal is said, in its first line", #said == 1 and said[1] == "block 5 is in no tab")
	_, said = follow({ cli = CLI, result = { status = -1, stderr = "", timed_out = true } })
	check("no answer is said", #said == 1 and said[1] == "Tern did not answer")
	_, said = follow({ cli = CLI, no_start = true })
	check("a command that cannot start is said once", #said == 1)
	a, said = follow({})
	check("without the Tern command nothing runs, and it is said", #a.runs == 0 and #said == 1)

	-- Checked against exact integers: block * 2^32 + place.
	local function packed(slot: number, block: number, place: number): number
		return 2 ^ 52 + slot * 2 ^ 46 + block * 2 ^ 20 + place
	end
	check("the command gets the daemon's own number", Jump.cli_pane(AGENT) == "7017976561722" and Jump.cli_pane(2 ^ 52 - 1) == "4503599627370495")
	check("also for a pane past connection 2^20, whose number no double holds",
		Jump.cli_pane(packed(0, 0x100000, 1)) == "4503599627370497"
			and Jump.cli_pane(packed(0, 0x7268d7, 5)) == "32203419972272133"
			and Jump.cli_pane(packed(0, 0x3ffffff, 0xfffff)) == "288230371857793023",
		tostring(Jump.cli_pane(packed(0, 0x7268d7, 5))) .. " " .. tostring(Jump.cli_pane(packed(0, 0x3ffffff, 0xfffff))))
	check("a pane of another host has none", Jump.cli_pane(packed(1, 7, 1)) == nil)
end

-- A new tab opens on the host the window shows.
do
	local function shows(hosts)
		return Jump.away({ hosts = { list = function() return hosts end } })
	end
	check("a tab opens here while the window shows this machine", shows({ { kind = "local", current = true }, { kind = "remote", current = false } }) == nil)
	check("not while it shows another host", string.find(shows({ { kind = "local", current = false }, { kind = "remote", current = true } }) or "", "another host", 1, true) ~= nil)
	check("a Tern that cannot say does not stop it", Jump.away({}) == nil and shows({}) == nil)
end

T.done()
