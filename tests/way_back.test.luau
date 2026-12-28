--!strict
-- Run with: luau tests/way_back.test.luau
-- The way back to Simul from a pane opened on the phone (lib/way_back.luau).
local WayBack = require("../lib/way_back")
local C = require("../lib/contracts")
local T = require("./helpers/check")
local check = T.check

local PANE, SIMUL = 7017976561722, 7017976561800

local function agent(prompt: number?, window: string?): any
	return { pane = PANE, user_prompt_at = prompt, window = window }
end
local function roster(a: any): any
	return { pane = SIMUL, ui = { drafts = {} }, outbox = {}, settings = {}, list = { window = "main", agents = { a } } }
end
local PHONE, MAC = { cols = 45, rows = 41 }, { cols = 217, rows = 56 }
local function info(size: any, attached: boolean): any
	local clients: { any } = { { conn = 1, kind = "window", window = "" } }
	if attached then table.insert(clients, { conn = 7, kind = "remote", window = "" }) end
	return { clients = clients, panes = { { pane = PANE, cols = size.cols, rows = size.rows }, { pane = 5, cols = 45, rows = 41 } } }
end
-- `tern`: every command's words; `answer` is what `inspect` says. `before`
-- runs while the inspect is under way.
local function api(answer: any, before: (() -> ())?): any
	local a = { runs = {}, plugin = { dir = "/plugin" } }
	a.kv = { get = function() return "/opt/tern" end }
	a.json = { decode = function() return answer end }
	a.process = { run = function(argv, _, done)
		table.insert(a.runs, table.concat(argv, " "))
		if argv[2] == "inspect" and before ~= nil then before() end
		done({ status = 0, stdout = "", stderr = "" }, nil)
	end }
	return a
end
local function none() end
local FOCUS = "/opt/tern focus " .. tostring(SIMUL) .. " --window "

do
	local r = roster(agent(50))
	WayBack.opened(r, r.list.agents[1], 100)
	check("an earlier prompt brings nobody back", not WayBack.due(r, 101) and r.way_back ~= nil)
	r.list.agents[1].user_prompt_at = 130
	local a = api(info(PHONE, true))
	WayBack.look(a, r, 131, none)
	check("your message in the pane brings the phone back to this Simul", a.runs[2] == FOCUS, table.concat(a.runs, "; "))
	check("the return to Simul also clears its jump", #a.runs == 3 and string.find(a.runs[3], "/tools/clear-reveal.ts  " .. tostring(SIMUL), 1, true) ~= nil)
	r.list.agents[1].user_prompt_at = 140
	WayBack.look(a, r, 141, none)
	check("a second message does not", #a.runs == 3 and r.way_back == nil)
end

for name, answer in {
	["a message typed on the Mac"] = info(MAC, true),
	["a pane at a phone's size after the phone has gone"] = info(PHONE, false),
	["an inspect that fails"] = false,
} :: { [string]: any } do
	local r = roster(agent(nil))
	WayBack.opened(r, r.list.agents[1], 100)
	r.list.agents[1].user_prompt_at = 130
	local a = api(answer)
	WayBack.look(a, r, 131, none)
	check(name .. " brings nobody back, and ends it", #a.runs == 1 and r.way_back == nil)
end

do
	local r = roster(agent(nil))
	WayBack.opened(r, r.list.agents[1], 100)
	WayBack.touched(r)
	r.list.agents[1].user_prompt_at = 130
	check("a tap or key in Simul ends the way back", not WayBack.due(r, 131))

	WayBack.opened(r, r.list.agents[1], 200)
	r.list.agents[1].user_prompt_at = 230
	local a = api(info(PHONE, true), function() WayBack.opened(r, r.list.agents[1], 231) end)
	WayBack.look(a, r, 231, none)
	check("another Open pane during the look keeps the phone there", #a.runs == 1 and r.way_back ~= nil)

	WayBack.opened(r, r.list.agents[1], 300)
	r.list.agents[1].user_prompt_at = nil
	check("it runs out", not WayBack.due(r, 300 + C.TIME.way_back_s + 1) and r.way_back == nil)

	WayBack.opened(r, r.list.agents[1], 300)
	r.list.agents = {}
	check("it ends with its agent", not WayBack.due(r, 301) and r.way_back == nil)
end

do
	local r = roster(agent(nil))
	r.settings.phone_return = false
	WayBack.opened(r, r.list.agents[1], 100)
	check("the setting turns it off", r.way_back == nil)
	r.settings.phone_return = true
	WayBack.opened(r, r.list.agents[1], 100)
	r.settings.phone_return, r.list.agents[1].user_prompt_at = false, 130
	check("also after the pane opened", not WayBack.due(r, 131) and r.way_back == nil)
	r = roster(agent(nil, "2"))
	WayBack.opened(r, r.list.agents[1], 100)
	check("an agent of another window has no way back", r.way_back == nil)
end

for name, change in {
	["the pane closes"] = function(r: any) r.list.agents = {} end,
	["the prompt turns out to be from another agent"] = function(r: any) r.list.agents[1].user_prompt_at = nil end,
	["the setting turns off"] = function(r: any) r.settings.phone_return = false end,
} do
	local r = roster(agent(130))
	WayBack.opened(r, r.list.agents[1], 100)
	local a = api(info(PHONE, true), function() change(r) end)
	WayBack.look(a, r, 131, none)
	check("no return if " .. name .. " during inspect", #a.runs == 1 and r.way_back == nil)
end

-- A message Simul sends: waiting in omp's queue, or still in the outbox.
for name, set in {
	["a queued message of the card's"] = function(r: any, on: boolean) r.ui.drafts[tostring(PANE)] = { flights = if on then { { state = "queued" } } else nil } end,
	["a send on its way"] = function(r: any, on: boolean) r.outbox = if on then { { pane = PANE, act = "send" } } else {} end,
	["the new-agent form's message"] = function(r: any, on: boolean)
		if on then WayBack.started(r, PANE) else r.list.agents[1].turn_started = 121 end
	end,
} do
	local r = roster(agent(nil))
	WayBack.opened(r, r.list.agents[1], 100)
	set(r, true)
	check(name .. " holds it", not WayBack.due(r, 120))
	set(r, false)
	r.list.agents[1].user_prompt_at = 121
	check(name .. " is no message typed in the pane", not WayBack.due(r, 122) and r.way_back ~= nil)
	r.list.agents[1].user_prompt_at = 140
	check("the next one is, after " .. name, WayBack.due(r, 141))
end

-- What the card keeps or does beside its messages holds nothing back.
do
	local r = roster(agent(nil))
	r.ui.drafts[tostring(PANE)] = { flights = { { state = "failed" } } }
	r.outbox = { { pane = PANE, act = "read" }, { pane = PANE, act = "text" }, { pane = PANE, act = "dismiss" }, { pane = 5, act = "send" } }
	WayBack.started(r, PANE)
	r.list.agents[1].turn_started = 90
	WayBack.due(r, 95)
	WayBack.opened(r, r.list.agents[1], 100)
	WayBack.due(r, 119)
	r.list.agents[1].user_prompt_at = 120
	check("a failed message, a read and a form's message the agent has hold nothing back", WayBack.due(r, 120))
end

do
	local r = roster(agent(100.2))
	WayBack.opened(r, r.list.agents[1], 100)
	check("a prompt of the second before the pane opened is not yours in the pane", not WayBack.due(r, 101))
	local first = WayBack.opened(r, r.list.agents[1], 200)
	local second = WayBack.opened(r, r.list.agents[1], 201)
	WayBack.failed(r, first)
	check("a late failure of an earlier pane leaves the next one's way back", r.way_back == second and second ~= nil)
	WayBack.failed(r, second)
	check("its own failure ends it", r.way_back == nil)
end

T.done()
