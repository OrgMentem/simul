--!nonstrict
-- Run with: luau tests/return_key.test.luau
-- The Return key's touch guess when Tern leaves a phone's size on the pane
-- (lib/return_key.luau, Contracts.note_size): user, 2026-12-04, "enter on mac
-- was meant to send, but it now gives me new line instead", with the roster
-- at the iPhone's 85 × 21 and only the Mac attached.
local C = require("../lib/contracts")
local ReturnKey = require("../lib/return_key")
local Reply = require("../lib/reply")
local T = require("./helpers/check")
local check = T.check

local MAC = { kind = "window", window = "" }
local CLI = { kind = "cli", window = "" }
local PHONE = { kind = "remote", window = "" }

local looks, changes, busy = 0, 0, false
local function reset()
	local clients = ReturnKey.clients
	clients.phone, clients.at, clients.asked = nil, -math.huge, -math.huge
	table.clear(clients.small)
	looks, changes, busy = 0, 0, false
	clients.look = function()
		if busy then
			return false
		end
		looks += 1
		return true
	end
	clients.changed = function()
		changes += 1
	end
end

-- What ⏎ does in a reply draft of `ui` in Auto mode.
local function enter(ui)
	local draft = { buf = { text = "hello", cursor = 5 } }
	local result = Reply.key(draft :: any, { name = "enter" }, "auto", ReturnKey.key_touch(ui))
	return if result == "send" then "send" else draft.buf.text
end

-- Which clients can be a phone.
do
	check("the Mac's window and the CLI are no phone", ReturnKey.phone_attached({ clients = { MAC, CLI } }) == false)
	check("the iOS app (tern remote) is a phone", ReturnKey.phone_attached({ clients = { MAC, CLI, PHONE } }) == true)
	check("a second Mac window is no phone", ReturnKey.phone_attached({ clients = { MAC, { kind = "window", window = "2" } } }) == false)
	check("a web client shares its window's key: it can be a phone", ReturnKey.phone_attached({ clients = { MAC, { kind = "window", window = "" } } }) == true)
	check("an answer with no client list tells nothing", ReturnKey.phone_attached({ panes = {} }) == nil and ReturnKey.phone_attached(nil) == nil)
end

-- Whose tap it is: the phone needs another way to an agent's pane (roster.luau jump_to).
do
	local function look(list: { any }?, at: number)
		local info = if list ~= nil then { clients = list } else nil
		ReturnKey.note(ReturnKey.phone_attached(info), at, ReturnKey.kinds(info))
	end
	reset()
	ReturnKey.clients.kinds = nil
	local small, wide = { return_touch = true }, {}
	check("before any look the pane's size says whose tap it is", ReturnKey.away(7, small) and not ReturnKey.away(7, wide))
	local mac, other = { kind = "window", window = "", conn = 1 }, { kind = "window", window = "2", conn = 2 }
	local phone, cli = { kind = "remote", window = "", conn = 7 }, { kind = "cli", window = "", conn = 9 }
	look({ phone, mac, other, cli }, 10)
	check("the Mac's windows are here, the phone is away", not ReturnKey.away(1, small) and not ReturnKey.away(2, wide) and ReturnKey.away(7, small) and ReturnKey.away(7, wide))
	check("a phone that just came back, with a new connection, is away", ReturnKey.away(12, small))
	check("a Mac window that just opened is not", not ReturnKey.away(12, wide))
	check("input nobody can place is the Mac's, also with a phone attached", not ReturnKey.away(nil, small))
	check("each of them but the CLI can show a card, a web client too", table.concat(ReturnKey.conns({ clients = { phone, mac, other, cli, { kind = "window", window = "", conn = 3 } } }), " ") == "7 1 2 3"
		and #ReturnKey.conns(nil) == 0 and #ReturnKey.conns({ panes = {} }) == 0)
	look(nil, 20)
	check("a failed look keeps the known windows", not ReturnKey.away(1, small) and ReturnKey.away(7, small))
	look({ mac, { kind = "window", window = "", conn = 3 }, other }, 30)
	check("a web client shares a window's key: the pane's size tells the two apart", not ReturnKey.away(1, wide) and ReturnKey.away(3, small) and not ReturnKey.away(2, small))
	ReturnKey.clients.kinds = nil

	-- Tern names no client on a key.
	local ui: any = {}
	C.note_size(ui, 45, 42, 100)
	check("a key before any tap has no client", ReturnKey.typing(ui) == nil)
	ReturnKey.tapped(ui, 7)
	C.note_size(ui, 45, 42, 200)
	check("a key at the size of the phone's tap is the phone's", ReturnKey.typing(ui) == 7)
	C.note_size(ui, 60, 50, 300)
	check("a key of another narrow pane size is not", ReturnKey.typing(ui) == nil)
	ReturnKey.tapped(ui, 1)
	check("after a tap on the Mac the keys are the Mac's", ReturnKey.typing(ui) == 1)
	C.note_size(ui, 217, 60, 400)
	check("a key at the Mac's size has no client", ReturnKey.typing(ui) == nil)
end

-- The phone leaves and Tern keeps its size on the pane.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 217, 60, 0)
	check("⏎ sends at the Mac's size", enter(ui) == "send")
	C.note_size(ui, 85, 21, 100)
	check("the phone taking the pane adds a line before any look", enter(ui) == "hello\n")
	ReturnKey.note(ReturnKey.phone_attached({ clients = { MAC, PHONE } }), 150)
	check("a look that lists the phone keeps adding a line", enter(ui) == "hello\n" and changes == 0)
	ReturnKey.note(ReturnKey.phone_attached({ clients = { MAC, CLI } }), 200)
	check("a later look with no phone: ⏎ sends", enter(ui) == "send")
	check("that look redraws the roster for the new hints", changes == 1)
	check("the phone layouts keep the pane's size", ui.return_touch == true and ui.settings_cols == 85 and ui.settings_rows == 21)
	check("the Mac's layout keeps the Mac's size", (C.desk(ui)) == 217)
	check("Return key New line still adds a line", not ReturnKey.sends("newline", ReturnKey.key_touch(ui)))

	-- The phone comes back on its side, a new size: a client using the pane now.
	C.note_size(ui, 45, 41, 300)
	check("the phone back with a new size adds a line before the next look", enter(ui) == "hello\n")
	ReturnKey.note(false, 250)
	check("a look that started before the phone came back changes nothing", enter(ui) == "hello\n")
end

-- The phone comes back with the size it left: no resize.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 85, 21, 100)
	ReturnKey.note(false, 200)
	ReturnKey.watch(1000)
	check("while no phone is found, the host's timer looks", looks == 1)
	ReturnKey.watch(2400)
	check("at most every 1.5 seconds", looks == 1)
	ReturnKey.watch(2500)
	check("and again after 1.5 seconds", looks == 2)
	C.note_input(ui, 85, 21, 3000)
	check("a key within a second of a look starts none", looks == 2)
	C.note_input(ui, 85, 21, 3500)
	check("a key a second later looks", looks == 3 and enter(ui) == "send")
	ReturnKey.note(true, 4000)
	check("the look that lists the phone adds a line again and redraws", enter(ui) == "hello\n" and changes == 2)
	ReturnKey.watch(9000)
	check("no timer look while a phone is attached", looks == 3)
	-- The phone leaves; the Mac's next keys find it gone.
	C.note_input(ui, 85, 21, 9000)
	check("keys at a phone's size look while a phone is attached", looks == 4)
	ReturnKey.note(false, 9000)
	C.note_input(ui, 85, 21, 9100)
	check("the Mac's next key after that look sends", enter(ui) == "send" and looks == 4)
	C.note_input(ui, 217, 60, 12000)
	ReturnKey.watch(20000)
	check("no look at the Mac's size", looks == 4 and ui.touch_since == nil and enter(ui) == "send")
end

-- The phone comes back with the size it left and taps before the next look.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 85, 21, 100)
	ReturnKey.note(false, 200, { [1] = "window" })
	ReturnKey.tapped(ui, 1, 1000)
	check("a tap of the Mac's window keeps ⏎ sending", enter(ui) == "send")
	ReturnKey.tapped(ui, 12, 1100)
	check("a tap from a new connection adds a line at once", enter(ui) == "hello\n")
	check("Return key Send still sends", ReturnKey.sends("send", ReturnKey.key_touch(ui)))
	ReturnKey.note(false, 1050, { [1] = "window" })
	check("a look from before the tap changes nothing", enter(ui) == "hello\n")
	ReturnKey.note(true, 1200, { [1] = "window", [12] = "remote" })
	check("the look that lists the phone keeps the line", enter(ui) == "hello\n")
	ReturnKey.note(false, 1300, { [1] = "window" })
	check("once a later look lists no phone, ⏎ sends", enter(ui) == "send")
	ReturnKey.tapped(ui, 13, 1400)
	ReturnKey.note(false, 1500, { [1] = "window", [13] = "window" })
	check("a new window of the Mac sends after the next look", enter(ui) == "send")
	C.note_size(ui, 217, 60, 1600)
	ReturnKey.tapped(ui, 14, 1700)
	check("a wide pane's new connection sends", enter(ui) == "send")
end

-- A look that ends after a newer one tells nothing new.
do
	reset()
	ReturnKey.note(true, 500)
	ReturnKey.note(false, 400)
	check("an older look's answer is dropped", ReturnKey.clients.phone == true and ReturnKey.clients.at == 500)
end

-- A look that fails (Inspect.run gives nil) leaves the size guess.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 85, 21, 100)
	ReturnKey.note(false, 200)
	check("before the failure, ⏎ sends", enter(ui) == "send")
	ReturnKey.note(nil, 300)
	check("a failed look: ⏎ adds a line again and redraws", enter(ui) == "hello\n" and ReturnKey.clients.phone == nil and changes == 2)
	ReturnKey.note(false, 250)
	check("an older answer after it is dropped", enter(ui) == "hello\n")
end

-- A look under way holds the next one back without taking its turn.
do
	reset()
	local ui: any = {}
	C.note_size(ui, 85, 21, 100)
	busy = true
	ReturnKey.watch(2000)
	ReturnKey.watch(3000)
	check("no look while one is under way", looks == 0)
	busy = false
	ReturnKey.watch(3500)
	check("the next tick after it ends looks", looks == 1)
	C.note_input(ui, 85, 21, 4600)
	check("a key a second later looks too", looks == 2)
end

-- Without a time (a caller that cannot date the size), a phone's size stays touch.
do
	reset()
	ReturnKey.note(false, 1000)
	local ui: any = {}
	C.note_size(ui, 85, 21)
	check("an undated phone's size adds a line", enter(ui) == "hello\n")
end

T.done()
