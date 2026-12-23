-- lib/text_leave.luau: after a click on the open card's text left its reply
-- field, what a Mac's keys type next goes back into that field, esc only ends
-- the wait, and every other key acts as before.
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
	check("a typed " .. key.name .. " goes back into the field", TextLeave.key(r, key) == "back")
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
TextLeave.stop(r)
check("an act ends the wait", TextLeave.key(r, letter) == nil)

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

-- The phone's typing layout before the Mac answers (cards.css).
local function ready(over: any?): boolean
	local at = roster(over)
	return TextLeave.root_class(at.ui, at.list) == " is-ready"
end
check("an open card that takes a reply is ready for the keyboard", ready())
check("a field in use is not: `is-replying` has the layout", not ready({ editing = 101 }))
check("an open find keeps its row above the keyboard", not ready({ search_open = true }))
check("no open card, no typing layout", not ready({ open = 999999 }))
local sheet = roster()
sheet.ui.sheet = { kind = "settings" }
check("a sheet's fields leave the roster behind it alone", TextLeave.root_class(sheet.ui, sheet.list) == "")

-- The typing layout outlasts the field on a phone, until its keyboard is down.
local function closes(over: any?, touch: boolean?): any
	local at = roster({ editing = 101 })
	at.ui.return_touch = touch ~= false
	TextLeave.closing_class(at, true, 1000)
	at.ui.editing = nil
	for k, v in over or {} do at.ui[k] = v end
	return at
end
local HOLD = TextLeave.CLOSE_MS
local at = closes()
local class, began = TextLeave.closing_class(at, true, 1100)
check("a field that let go keeps the phone's typing layout", class == " is-replying" and began)
class, began = TextLeave.closing_class(at, true, 1100 + HOLD - 1)
check("through the renders that follow, with one timer", class == " is-replying" and not began)
check("and no longer than the hold", TextLeave.closing_class(at, true, 1100 + HOLD) == "")
check("a roster that never had the field holds nothing", TextLeave.closing_class(roster(), true, 1000) == "")
check("a Mac pane needs no hold", TextLeave.closing_class(closes(nil, false), true, 1100) == "")
check("a card folded meanwhile ends it", TextLeave.closing_class(closes({ open = 102 }), true, 1100) == "")
check("find takes the row's place at once", TextLeave.closing_class(closes({ search_open = true }), true, 1100) == "")
check("so does a page or a form", TextLeave.closing_class(closes(), false, 1100) == "")
at = closes()
TextLeave.closing_class(at, true, 1100)
at.ui.editing = 101
check("typing again ends the hold: the field has the class", TextLeave.closing_class(at, true, 1150) == "")
at.ui.editing = nil
class, began = TextLeave.closing_class(at, true, 1200)
check("and the next close holds anew", class == " is-replying" and began)

-- An upright phone pins the card you type in, so its field needs no reveal.
local ReturnKey = require("../lib/return_key")
local function shows(over: any?): boolean
	over = over or {}
	ReturnKey.clients.phone, ReturnKey.clients.at = over.phone ~= false, 100
	return TextLeave.field_shows({ view = over.view or "agents", settings_cols = over.cols or 47, settings_rows = over.rows or 28,
		return_touch = true, touch_since = 50, choosing = over.choosing }, 101, over.draft, over.typed)
end
local function flights(n: number): any
	return { flights = table.create(n, {}), buf = { text = "" } }
end
check("an upright phone shows the field of the card you type in", shows() and shows({ typed = true }) and shows({ rows = 49 }))
check("a phone on its side reveals it", not shows({ cols = 85 }))
check("so does a narrow Mac pane, which no phone holds", not shows({ phone = false }))
check("and one beside an attached phone, as you type", not shows({ rows = 56, typed = true }))
check("and the projects view", not shows({ view = "projects" }))
check("a short queue leaves the field in the card", shows({ draft = flights(2) }))
check("a long queue can push it out", not shows({ draft = flights(13) }))
check("so can images", not shows({ draft = { buf = { text = "", images = { "a.png" } } } }))
check("and the send modes", not shows({ choosing = 101 }))

T.done()
