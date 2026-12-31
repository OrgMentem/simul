--!strict
-- Run with: luau tests/deck_answers.test.luau
local DeckAnswers = require("../lib/deck_answers")
local json = require("./helpers/json")

local T = require("./helpers/check")
local check = T.check

-- As Tern's: only a list marked as one encodes empty as `[]`.
local empty = newproxy(true)
getmetatable(empty).__tostring = function() return "[]" end
local tern_json = { null = json.null, array = function(list: { any }): any return if #list > 0 then list else empty end }

local function deck(id: string, names: { string }): any
	local cards: { any } = {}
	for _, name in names do
		table.insert(cards, { name = name, yes = "Yes", no = "No", question = name, blocks = {} })
	end
	return { id = id, at = 1, kind = "form", title = "", fields = {}, cards = cards }
end

local ID = "0123456789abcdef"
local q = deck(ID, { "a", "b", "c" })

local function sends(name: string, state: DeckAnswers.State, a: string, b: string, c: string)
	local got = json.encode(DeckAnswers.answer(state, tern_json))
	check(name, got == string.format('{"cards":[{"name":"a",%s},{"name":"b",%s},{"name":"c",%s}],"fields":[]}', a, b, c), got)
end

local YES, NO, SKIP, OPEN = '"set":true,"to":true', '"set":true,"to":false', '"set":true,"to":null', '"to":null'

local state = DeckAnswers.new(q)
sends("no verdict yet: no card is set", state, OPEN, OPEN, OPEN)
check("nothing to undo", not DeckAnswers.undo(state))
check("a No and a Yes count", DeckAnswers.decide(state, "no") and DeckAnswers.decide(state, "yes") and #state.to == 2)
sends("in the middle the rest is not set", state, NO, YES, OPEN)
check("a skip counts", DeckAnswers.decide(state, "skip") and #state.to == 3)
sends("a skipped card is null and set", state, NO, YES, SKIP)
check("no card is left to decide", not DeckAnswers.decide(state, "yes") and #state.to == 3)

check("undo takes the last verdict", DeckAnswers.undo(state) and DeckAnswers.undo(state) and #state.to == 1 and state.to[1] == false)
check("undo takes a No too", DeckAnswers.undo(state) and #state.to == 0)
DeckAnswers.decide(state, "yes")
DeckAnswers.restart(state)
check("start over takes them all", #state.to == 0)

local function reload(current: DeckAnswers.State, into: any): DeckAnswers.State?
	return DeckAnswers.restore(json.decode(json.encode(DeckAnswers.dump(current))), into)
end
check("a deck without a verdict comes back", #assert(reload(state, q)).to == 0)
DeckAnswers.decide(state, "no")
DeckAnswers.decide(state, "skip")
local dumped = DeckAnswers.dump(state)
local back = assert(reload(state, q))
check("a reload keeps No and Skip apart", #back.to == 2 and back.to[1] == false and back.to[2] == "skip")
DeckAnswers.decide(back, "yes")
sends("and the deck goes on", back, NO, SKIP, YES)
DeckAnswers.undo(state)
check("a dump does not move with the store", #dumped.to == 2)
check("another id takes no verdicts", reload(state, deck("fedcba9876543210", { "a", "b", "c" })) == nil)
check("other cards take none", reload(state, deck(ID, { "a", "x", "c" })) == nil and reload(state, deck(ID, { "a", "b" })) == nil)
for what, saved in { ["no table"] = 1, ["no verdicts"] = { id = ID, names = { "a", "b", "c" } }, ["a wrong verdict"] = { id = ID, names = { "a", "b", "c" }, to = { "yes" } }, ["too many"] = { id = ID, names = { "a", "b", "c" }, to = { true, true, true, true } } } :: { [string]: any } do
	check("a save with " .. what .. " is refused", DeckAnswers.restore(saved, q) == nil)
end

T.done()
