--!strict
-- Run with: luau tests/hints.test.luau
-- The dock's key hints (lib/hints.luau): which key press counts for which
-- hint, when a hint goes in each `key_hints` mode, and that the card verbs go
-- with the base keys.
local Hints = require("../lib/hints")
local Keys = require("../lib/keys")

local T = require("./helpers/check")
local check = T.check

local function fake(): any
	local store: { [string]: any } = {}
	return { kv = {
		get = function(key: string): any return store[key] end,
		set = function(key: string, value: any) store[key] = value end,
	} }
end

local function row(scope: string, label: string): any
	for _, r in Keys do
		if r.scope == scope and r.label == label then
			return r
		end
	end
	error("no KEYS row " .. scope .. "|" .. label)
end

local LANE = row("agents", "Lane (also ← →)")
local CARD = row("agents", "Card (also ↑ ↓)")
local KEYS = row("views", "Keys")
local CLOSE = row("cards", "Close the agent (a working one asks first)")
local SEND = row("editor", "Send")
local NEWLINE = row("editor", "New line")
local QUICK = row("cards", "Send a quick action")
local FIND = row("views", "Find")

-- Key matching.
check("j counts for the card hint", Hints.matches(CARD, { name = "j", text = "j" }))
check("↓ counts for it too (also ↑ ↓)", Hints.matches(CARD, { name = "down" }))
check("← counts for the lane hint", Hints.matches(LANE, { name = "left" }))
check("? (shift+/) counts for the keys hint", Hints.matches(KEYS, { name = "/", text = "?", shift = true }))
check("/ is not the keys hint", not Hints.matches(KEYS, { name = "/", text = "/" }))
check("⌃2 counts for a range cap (⌃ 1–4)", Hints.matches(QUICK, { name = "2", ctrl = true }))
check("2 without ⌃ does not", not Hints.matches(QUICK, { name = "2", text = "2" }))
check("⌃5 is outside 1–4", not Hints.matches(QUICK, { name = "5", ctrl = true }))
check("⏎ counts for Send", Hints.matches(SEND, { name = "enter" }))
check("⇧⏎ is not Send", not Hints.matches(SEND, { name = "enter", shift = true }))
check("⇧⏎ counts for New line", Hints.matches(NEWLINE, { name = "enter", shift = true }))
check("x counts for close", Hints.matches(CLOSE, { name = "x", text = "x" }))
check("X (shift) is not x", not Hints.matches(CLOSE, { name = "x", text = "X", shift = true }))

-- Learning.
local api = fake()
local rows = { LANE, CARD, KEYS, CLOSE }
check("the foot row's own keys never show", not Hints.keep(FIND, "learn", {}) and not Hints.keep(FIND, "always", {}))
for _ = 1, Hints.LEARN - 1 do
	Hints.learn(api, rows, { name = "j", text = "j" }, "learn")
end
check("two uses keep the card hint", Hints.keep(CARD, "learn", Hints.counts(api)))
Hints.learn(api, rows, { name = "k", text = "k" }, "learn")
check("the third use takes it", not Hints.keep(CARD, "learn", Hints.counts(api)))
check("the close hint stays while the base keys are not all learned", Hints.keep(CLOSE, "learn", Hints.counts(api)))
for _ = 1, Hints.LEARN do
	Hints.learn(api, rows, { name = "l", text = "l" }, "learn")
end
Hints.learn(api, rows, { name = "/", text = "?", shift = true }, "learn")
local counts = Hints.counts(api)
check("? goes after one use", not Hints.keep(KEYS, "learn", counts))
check("with the base keys learned the card verbs go", not Hints.keep(CLOSE, "learn", counts))
check("another focus keeps its own hints", Hints.keep(SEND, "learn", counts))
check("Always shows a learned hint", Hints.keep(CARD, "always", counts))
check("Off shows none", not Hints.keep(SEND, "off", {}))
local before = Hints.counts(api)[row("editor", "Send").scope .. "|Send"]
Hints.learn(api, { SEND }, { name = "enter" }, "always")
check("only Learning counts", Hints.counts(api)["editor|Send"] == before)
Hints.reset(api)
check("Start over shows every hint again", Hints.keep(CARD, "learn", Hints.counts(api)) and Hints.keep(CLOSE, "learn", Hints.counts(api)))

-- A failed read is not an empty map.
for _ = 1, Hints.LEARN do Hints.learn(api, { SEND }, { name = "enter" }, "learn") end
local get, sets = api.kv.get, 0
local set = api.kv.set
api.kv.get = function(key)
	if key == Hints.KEY then error("Too many open files") end
	return get(key)
end
api.kv.set = function(key, value) sets += 1; set(key, value) end
Hints.learn(api, { CARD }, { name = "j", text = "j" }, "learn")
api.kv.get, api.kv.set = get, set
check("a failed read learns nothing and forgets nothing", sets == 0 and not Hints.keep(SEND, "learn", Hints.counts(api)))

T.done()
