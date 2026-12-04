--!nonstrict
-- Run with: luau tests/return_key.test.luau
-- The Return key's touch guess when Tern leaves a phone's size on the pane
-- (lib/return_key.luau, Contracts.note_size): user, 2026-12-04, "enter on mac
-- was meant to send, but it now gives me new line instead", with the roster
-- at the iPhone's 85 × 21 and only the Mac attached.
local C = require("../lib/contracts")
local ReturnKey = require("../lib/return_key")
local T = require("./helpers/check")
local check = T.check

local MAC = { kind = "window", window = "" }
local CLI = { kind = "cli", window = "" }
local PHONE = { kind = "remote", window = "" }

local looks = 0
local function reset()
	local clients = ReturnKey.clients
	clients.phone, clients.at, clients.asked = nil, -math.huge, -math.huge
	looks = 0
	clients.look = function()
		looks += 1
	end
end

-- Which clients can be a phone.
do
	check("the Mac's window and the CLI are no phone", ReturnKey.phone_attached({ clients = { MAC, CLI } }) == false)
	check("the iOS app (tern remote) is a phone", ReturnKey.phone_attached({ clients = { MAC, CLI, PHONE } }) == true)
	check("a second Mac window is no phone", ReturnKey.phone_attached({ clients = { MAC, { kind = "window", window = "2" } } }) == false)
	check("a web client shares its window's key: it can be a phone", ReturnKey.phone_attached({ clients = { MAC, { kind = "window", window = "" } } }) == true)
	check("an answer with no client list tells nothing", ReturnKey.phone_attached({ panes = {} }) == nil and ReturnKey.phone_attached(nil) == nil)
end

-- The phone leaves and Tern keeps its size on the pane.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 217, 60, 0)
	C.note_size(ui, 85, 21, 100)
	check("the phone taking the pane is touch before any look", ui.return_touch == true)
	ReturnKey.note(ReturnKey.phone_attached({ clients = { MAC, PHONE } }), 150)
	C.note_size(ui, 85, 21, 160)
	check("a look that lists the phone keeps touch", ui.return_touch == true)
	ReturnKey.note(ReturnKey.phone_attached({ clients = { MAC, CLI } }), 200)
	C.note_size(ui, 85, 21, 210)
	check("a later look with no phone: the Mac's Return sends", ui.return_touch == false and ReturnKey.sends("auto", ui.return_touch))
	check("the Mac's layout keeps the Mac's size", (C.desk(ui)) == 217)
	check("the size stays the phone's for its menus and rows", ui.settings_cols == 85 and ui.settings_rows == 21)
	check("Return key New line still adds a line", not ReturnKey.sends("newline", ui.return_touch))

	-- The phone comes back on its side, a new size: a client using the pane now.
	C.note_size(ui, 45, 41, 300)
	check("the phone back with a new size is touch before the next look", ui.return_touch == true)
	ReturnKey.note(false, 250)
	C.note_size(ui, 45, 41, 310)
	check("a look that started before the phone came back changes nothing", ui.return_touch == true)
end

-- The phone comes back with the size it left: no resize, so a key or a tap
-- looks at once.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 85, 21, 100)
	ReturnKey.note(false, 200)
	C.note_input(ui, 85, 21, 2000)
	check("a tap on the stale size looks at once", looks == 1 and ui.return_touch == false)
	C.note_input(ui, 85, 21, 2500)
	check("a look at most once a second", looks == 1)
	ReturnKey.note(true, 2000)
	C.note_input(ui, 85, 21, 2600)
	check("the look that lists the phone makes it touch again", ui.return_touch == true)
	-- The phone leaves; the Mac's next keys find it gone.
	C.note_input(ui, 85, 21, 4000)
	check("keys at a phone's size look again while a phone is attached", looks == 2 and ui.return_touch == true)
	ReturnKey.note(false, 4000)
	C.note_input(ui, 85, 21, 4100)
	check("the Mac's next key after that look sends", ui.return_touch == false and looks == 2)
	C.note_input(ui, 217, 60, 6000)
	check("no look at the Mac's size", looks == 2 and ui.return_touch == false and ui.touch_since == nil)
end

-- A look that ends after a newer one tells nothing new.
do
	reset()
	ReturnKey.note(true, 500)
	ReturnKey.note(false, 400)
	check("an older look's answer is dropped", ReturnKey.clients.phone == true and ReturnKey.clients.at == 500)
end

-- Without a time (a caller that cannot date the size), a phone's size stays touch.
do
	reset()
	ReturnKey.note(false, 1000)
	local ui: any = {}
	C.note_size(ui, 85, 21)
	check("an undated phone's size stays touch", ui.return_touch == true)
end

T.done()
