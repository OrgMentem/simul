--!strict
-- Run with: luau tests/send_counts.test.luau
-- lib/send_counts.luau: a send counts once under every quick-action state
-- that held for its agent, by where its text came from; a quick action also
-- counts its own sends; a failed read writes nothing.
local C = require("../lib/contracts")
local SendCounts = require("../lib/send_counts")

local T = require("./helpers/check")
local check = T.check

local function fake(): any
	local store: { [string]: any } = {}
	local writes = 0
	local api: any = { store = store }
	api.kv = {
		get = function(key: string): any return store[key] end,
		set = function(key: string, value: any)
			writes += 1
			store[key] = value
		end,
	}
	api.writes = function(): number return writes end
	return api
end

local function agent(over: { [string]: any }): C.Agent
	local a: any = { pane = 1, state = "idle", text = "", context = 0.3, lane = "needs", since = 0, title = "", project = "", cwd = "" }
	for k, v in over do
		a[k] = v
	end
	return a :: C.Agent
end

local actions = C.default_actions()
local function action(label: string): C.QuickAction
	for _, a in actions do
		if a.label == label then
			return a
		end
	end
	error("no default " .. label)
end

local NOW = os.time({ year = 2026, month = 12, day = 2, hour = 12 })
local report = agent({ reason = { kind = "done", source = "classifier" } })

-- Where the text came from, under each state that held.
local api = fake()
SendCounts.add(api, report, "guess", nil, actions, NOW)
SendCounts.add(api, report, "typed", nil, actions, NOW + 60)
local counts = SendCounts.read(api) :: SendCounts.Counts
check("a send counts once under every state that held, by where its text came from",
	counts.states.done.guess == 1 and counts.states.done.typed == 1 and counts.states.turn.guess == 1 and counts.states.turn.typed == 1
		and counts.states.asks == nil and counts.states.working == nil)
check("counting begins at the first send", counts.since == NOW)

local working = agent({ state = "working", context = 0.7 })
SendCounts.add(api, working, "typed", nil, actions, NOW)
counts = SendCounts.read(api) :: SendCounts.Counts
check("a send to a working agent counts under working and context, not under any turn",
	counts.states.working.typed == 1 and counts.states.context.typed == 1 and counts.states.turn.typed == 1)

-- A quick action counts as itself too; the actions' counts keep only the list's.
local review, ship = action("review"), action("ship")
SendCounts.add(api, report, "action", SendCounts.id(review), actions, NOW)
counts = SendCounts.read(api) :: SendCounts.Counts
check("a quick action counts under its states and as itself", counts.states.done.action == 1 and counts.actions[SendCounts.id(review)] == 1)
local without_review: { C.QuickAction } = {}
for _, a in actions do
	if a ~= review then
		table.insert(without_review, a)
	end
end
SendCounts.add(api, report, "action", SendCounts.id(ship), without_review, NOW)
counts = SendCounts.read(api) :: SendCounts.Counts
check("an action no longer in the list leaves the counts, so they stay as many as the list",
	counts.actions[SendCounts.id(review)] == nil and counts.actions[SendCounts.id(ship)] == 1)
local renamed = table.clone(ship)
renamed.label = "deploy"
check("an edit of the button text starts a new count", SendCounts.id(renamed) ~= SendCounts.id(ship))
check("two prompts of one length that one hash cannot tell apart still count apart",
	SendCounts.id({ label = "check", prompt = "Check Ab", when = {} }) ~= SendCounts.id({ label = "check", prompt = "Check BA", when = {} }))

-- What does not count, and what never empties the counts.
local before = api.writes()
SendCounts.add(api, report, "menu", nil, actions, NOW)
check("a source that is not one of the four writes nothing", api.writes() == before)
local broken: any = { kv = {
	get = function(_key: string): any error("kv is gone") end,
	set = function(_key: string, _value: any) error("must not write") end,
} }
local ok = pcall(SendCounts.add, broken, report, "typed", nil, actions, NOW)
check("a failed read writes nothing and never errors", ok)
local junk = fake()
junk.store[SendCounts.KEY] = { since = "yesterday", states = { done = { typed = -4 } } }
SendCounts.add(junk, report, "typed", nil, actions, NOW)
local fresh = SendCounts.read(junk) :: SendCounts.Counts
check("a value that is not counts starts again from this send", fresh.since == NOW and fresh.states.done.typed == 1)
local partial = fake()
partial.store[SendCounts.KEY] = { since = NOW, states = { done = { typed = 2.5, guess = 3 } }, actions = { [string.rep("x", 200)] = 1 } }
local read = SendCounts.read(partial) :: SendCounts.Counts
check("a count that is not a whole number is left out, as is an action key that is too long",
	read.states.done.typed == nil and read.states.done.guess == 3 and next(read.actions) == nil)

-- The lines Settings shows.
check("a state's line names each source with a count, zeros left out",
	SendCounts.summary({ guess = 1, action = 2, option = 0, typed = 3 }) == "1 guess · 2 actions · 3 typed",
	SendCounts.summary({ guess = 1, action = 2, option = 0, typed = 3 }))
check("a state with no sends has no line", SendCounts.summary({ option = 0 }) == nil and SendCounts.summary(nil) == nil)
check("the day counting began", SendCounts.day(NOW) == "Dec 2", SendCounts.day(NOW))

T.done()
