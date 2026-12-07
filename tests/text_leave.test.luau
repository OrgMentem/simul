-- lib/text_leave.luau: after a tap on the open card's text left its reply
-- field, a key the keyboard still types goes back into that field, esc only
-- ends the wait, and every other key acts as before.
local TextLeave = require("../lib/text_leave")
local sample = require("./samples/model")
local T = require("./helpers/check")
local check = T.check

local function roster(over: any?): any
	over = over or {}
	return {
		list = sample.list,
		ui = { view = "agents", lane = "needs", cursor = { needs = 101 }, open = over.open or 101, editing = over.editing, search_open = over.search_open, drafts = {} },
	}
end

local letter = { name = "a", text = "a" }

local r = roster()
TextLeave.left(r, 101)
local how, back = TextLeave.key(r, letter)
check("a typed letter goes back into the field it left", how == "back" and back ~= nil and back.pane == 101)
check("the wait ends with that key", TextLeave.key(r, letter) == nil)

for _, key in { { name = "backspace" }, { name = "enter" }, { name = "paste", text = "x" } } do
	r = roster()
	TextLeave.left(r, 101)
	check("the keyboard's " .. key.name .. " goes back into the field", TextLeave.key(r, key) == "back")
end

r = roster()
TextLeave.left(r, 101)
check("esc only ends the wait: the field is left already", TextLeave.key(r, { name = "escape" }) == "esc")
check("and the next esc acts as usual", TextLeave.key(r, { name = "escape" }) == nil)

r = roster()
TextLeave.left(r, 101)
check("an arrow is no typing: it moves as before", TextLeave.key(r, { name = "down" }) == nil)
check("and it ends the wait", TextLeave.key(r, letter) == nil)

r = roster()
TextLeave.left(r, 101)
check("a chord is no typing", TextLeave.key(r, { name = "a", text = "a", meta = true }) == nil)

r = roster()
TextLeave.left(r, 101)
check("the next act takes the pane the field was left on", TextLeave.take(r) == 101)
check("which ends the wait", TextLeave.key(r, letter) == nil and TextLeave.take(r) == nil)

r = roster({ open = 102 })
TextLeave.left(r, 101)
check("a card that closed since takes no keys", TextLeave.key(r, letter) == nil)

r = roster({ search_open = true })
TextLeave.left(r, 101)
check("an open find keeps its keys", TextLeave.key(r, letter) == nil)
r = roster({ search_open = true })
TextLeave.left(r, 101)
check("and its esc", TextLeave.key(r, { name = "escape" }) == nil)

r = roster({ editing = 101 })
TextLeave.left(r, 101)
check("a field already in use needs no way back", TextLeave.key(r, letter) == nil)

check("each roster waits on its own", (function()
	local a, b = roster(), roster()
	TextLeave.left(a, 101)
	return TextLeave.key(b, letter) == nil and TextLeave.key(a, letter) == "back"
end)())

T.done()
