--!nonstrict
-- Run with: luau tests/jump.test.luau
-- The jump link (lib/contracts.luau) and its route (lib/jump.luau): a window
-- that gets the link shows the agent and claims the link, a failed jump says
-- so, and other links go on to Tern.

local C = require("../lib/contracts")
local Jump = require("../lib/jump")

local failures = 0

local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
	local pane, session = C.parse_jump(C.jump_url(AGENT, SESSION))
	check("a jump link names its pane and session exactly", pane == AGENT and session == SESSION, tostring(pane) .. " " .. tostring(session))
	local bare, none = C.parse_jump(C.jump_url(AGENT, nil))
	check("a jump link without a session names only the pane", bare == AGENT and none == nil)
	check("other links are not jump links", C.parse_jump("https://example.com/?pane=3") == nil and C.parse_jump("agent-radar:jumpy?pane=3") == nil)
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

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
