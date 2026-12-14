--!nonstrict
-- Run with: luau tests/inbox.test.luau
-- The inbox offer (lib/inbox_offer.luau, lib/inbox.luau) on a fake `tern`:
-- which images a field is offered and in what order, the 30-minute expiry,
-- the Trash only after a real delivery, an image taken out of the field
-- offered again, and files outside the inbox left alone. The fake runs no
-- process: it records each argv and answers `stat` from `mtimes`.
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
U.use(Fake.ui)
local Images = require("../lib/images")
local Inbox = require("../lib/inbox")
local Offer = require("../lib/inbox_offer")
local T = require("./helpers/check")
local check = T.check

local DIR = "/tmp/fixture/inbox"
local TRASH = "/tmp/fixture/trash"
local clock = 0
local files: { [string]: boolean } = {}
local mtimes: { [string]: number } = {}
local runs: { { string } } = {}
local env: { [string]: string } = {}
local has_trash = true
local warns = 0

local fake = {
	now = function()
		return clock
	end,
	getenv = function(name: string)
		return env[name]
	end,
	fs = {
		list = function(dir: string)
			assert(dir == DIR, "lists only the inbox")
			local out = {}
			for name in files do
				table.insert(out, name)
			end
			table.sort(out)
			return out
		end,
		exists = function(path: string)
			return path == "/usr/bin/trash" and has_trash
		end,
	},
	process = {
		run = function(argv: { string }, _opts: any, cb: (any) -> ())
			table.insert(runs, argv)
			if argv[1] == "/usr/bin/stat" then
				local lines = {}
				for i = 5, #argv do
					local name = string.sub(argv[i], #DIR + 2)
					if mtimes[name] ~= nil then
						table.insert(lines, mtimes[name] .. " " .. argv[i])
					end
				end
				cb({ status = 0, stdout = table.concat(lines, "\n"), stderr = "" })
			else
				cb({ status = 0, stdout = "", stderr = "" })
			end
		end,
	},
	log = {
		warn = function(...)
			warns += 1
		end,
	},
}
getfenv(Inbox.dir).tern = fake
getfenv(Offer.poll).tern = fake

-- The paths each run moved to the Trash (the fixture folder or /usr/bin/trash).
local function trashed(): { string }
	local out = {}
	for _, argv in runs do
		if argv[1] == "/bin/sh" then
			table.insert(out, argv[6])
		elseif argv[1] == "/usr/bin/trash" then
			table.insert(out, argv[2])
		end
	end
	return out
end

local function reset()
	Offer.reset()
	clock, files, mtimes, runs, warns = 0, {}, {}, {}, 0
	env = { SIMUL_FIXTURE = "1", SIMUL_INBOX_DIR = DIR, SIMUL_INBOX_TRASH = TRASH }
	has_trash = true
end

local function ui_with(drafts: { any }?): any
	return { drafts = drafts or {}, open = 7 }
end

-- A file arrives `age` seconds before `now`.
local NOW = 2000000000
local function arrive(name: string, age: number)
	files[name] = true
	mtimes[name] = NOW - age
end

-- Two looks a second apart: the first lists and reads the times, the
-- second offers what they allow.
local function look(ui: any, now_s: number?)
	clock += 1000
	Offer.poll(ui, clock, now_s or NOW)
	clock += 1000
	return Offer.poll(ui, clock, now_s or NOW)
end

local function join(list: { string }): string
	return table.concat(list, ",")
end

-- (a) Selection: images directly in the inbox, newest first; dot files
-- and other files are not offered; the open card's reply gets the chip.
reset()
arrive("old.png", 300)
arrive("new.jpg", 10)
arrive("mid.PNG", 100)
arrive(".writing.png", 1)
arrive("notes.txt", 1)
local ui = ui_with()
look(ui)
check("a: offers the images, newest first", join(Offer.waiting(ui)) == join({ DIR .. "/new.jpg", DIR .. "/mid.PNG", DIR .. "/old.png" }), join(Offer.waiting(ui)))
check("a: the chip shows the newest", join(Offer.paths(ui)) == DIR .. "/new.jpg")
check("a: the open card's reply is the target", Offer.target(ui) == "r7")
check("a: the reply being typed wins over the open card", Offer.target({ drafts = {}, open = 7, editing = 9 }) == "r9")
check("a: stat reads only the new images", #runs == 1 and runs[1][1] == "/usr/bin/stat" and #runs[1] == 7)
look(ui)
check("a: known names are not read again", #runs == 1)
local ctx = { ui = ui, images = { [DIR .. "/new.jpg"] = { blob = "b1" } } }
local chip = Offer.chip(ctx, "r7")
check("a: one chip with the count for three", chip ~= nil and string.find(chip.p.class, "has-n", 1, true) ~= nil)
check("a: no chip on another field", Offer.chip(ctx, "r8") == nil and Offer.chip(ctx, "f") == nil)
check("a: no inbox without SIMUL_INBOX_DIR in a fixture", (function()
	env.SIMUL_INBOX_DIR = nil
	local none = Inbox.dir() == nil
	env.SIMUL_INBOX_DIR = DIR
	return none
end)())

-- (b) Expiry at the 30-minute line: 1800 s old is offered; 1801 s old
-- leaves the offer and goes to the Trash, once.
reset()
arrive("edge.png", 1800)
arrive("late.png", 1801)
ui = ui_with()
look(ui)
check("b: 30 minutes old is still offered", join(Offer.waiting(ui)) == DIR .. "/edge.png", join(Offer.waiting(ui)))
look(ui)
check("b: past 30 minutes goes to the fixture trash, once", join(trashed()) == DIR .. "/late.png", join(trashed()))
look(ui, NOW + 1)
check("b: a second later the edge image expires too", #Offer.waiting(ui) == 0 and join(trashed()) == DIR .. "/late.png," .. DIR .. "/edge.png", join(trashed()))
check("b: the fixture trash folder takes the file", runs[#runs][5] == TRASH)

-- (b2) Outside a fixture the move is /usr/bin/trash; without it, nothing
-- moves and Simul says so once.
reset()
env = { SIMUL_INBOX_DIR = DIR }
arrive("a.png", 4000)
arrive("b.png", 4000)
look(ui_with())
check("b2: /usr/bin/trash moves expired files", join(trashed()) == DIR .. "/a.png," .. DIR .. "/b.png", join(trashed()))
reset()
env = { SIMUL_INBOX_DIR = DIR }
has_trash = false
arrive("a.png", 4000)
arrive("b.png", 4000)
look(ui_with())
check("b2: no trash command: nothing moves, one warning", #trashed() == 0 and warns == 1, tostring(warns))

-- (b3) An expired image that a field names stays until it is sent.
reset()
arrive("kept.png", 10)
ui = ui_with()
look(ui)
local buf: any = { text = "", cursor = 0 }
local draft: any = { id = "d1", buf = buf, flights = {} }
ui.drafts = { draft }
buf.text = Images.attach(buf, "", DIR .. "/kept.png")
look(ui, NOW + 3600)
check("b3: an attached image is not moved when it expires", #trashed() == 0)

-- (c) Attach, then take it out of the field: offered again at once.
reset()
arrive("one.png", 10)
buf = { text = "", cursor = 0 }
draft = { id = "d1", buf = buf, flights = {} }
ui = ui_with({ draft })
look(ui)
check("c: offered before the attach", #Offer.waiting(ui) == 1)
buf.text = Images.attach(buf, "", DIR .. "/one.png")
check("c: the attach takes it out of the offer", Offer.poll(ui, clock + 1, NOW) and #Offer.waiting(ui) == 0)
buf.text = ""
check("c: taken out of the field, offered again on the next tick", Offer.poll(ui, clock + 2, NOW) and #Offer.waiting(ui) == 1)

-- (d) The Trash only after a real delivery: queued, confirming, recalled
-- and failed acks move nothing; sent and done move the inbox files the
-- text names, never a file outside the inbox or in a folder inside it.
reset()
arrive("sent.png", 10)
ui = ui_with()
look(ui)
local function sending(text: string): any
	return { id = "d1", sent_text = text, buf = { text = "", images = {} }, flights = {} }
end
local text = "see @" .. DIR .. "/sent.png and @/tmp/elsewhere/x.png and @" .. DIR .. "/sub/y.png"
for _, ack in { { status = "queued" }, { status = "confirming" }, { status = "sent", detail = "recalled" }, { status = "failed" }, { status = "not_delivered" } } do
	Offer.before_ack(sending(text), ack)
end
check("d: undelivered acks move nothing", #trashed() == 0)
Offer.before_ack(sending(text), { status = "sent" })
check("d: a sent ack moves only the inbox file", join(trashed()) == DIR .. "/sent.png", join(trashed()))
check("d: a sent image is not offered again", not Offer.poll(ui, clock + 1, NOW) or #Offer.waiting(ui) == 0)
check("d: files outside the inbox are not inbox files", not Inbox.owns("/tmp/elsewhere/x.png") and not Inbox.owns(DIR .. "/sub/y.png") and not Inbox.owns(DIR .. "x.png"))
runs = {}
Offer.before_ack({ id = "d2", buf = { text = "", images = {} }, flights = { { id = "q1", text = "@" .. DIR .. "/sent.png" } } },
	{ status = "done", dispatch = { draft = "q1" } })
check("d: a queued send omp took later moves its file", join(trashed()) == DIR .. "/sent.png")
runs = {}
Offer.delivered("start with @" .. DIR .. "/sent.png")
check("d: a new agent's delivered prompt moves its file", join(trashed()) == DIR .. "/sent.png")

-- (e) A fixture without a trash folder moves nothing.
reset()
env = { SIMUL_FIXTURE = "1", SIMUL_INBOX_DIR = DIR }
Offer.delivered("@" .. DIR .. "/x.png")
check("e: a fixture without SIMUL_INBOX_TRASH moves nothing", #runs == 0)

T.done()
