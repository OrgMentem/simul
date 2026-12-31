--!nonstrict
-- Run with: luau tests/inbox.test.luau
-- The inbox offer (lib/inbox_offer.luau, lib/inbox.luau) on a fake `tern`:
-- no work without an inbox, a scan only when the listing changes (and once
-- a minute for the expiry), the offer in the scan's order, the field that
-- gets the chip, a tap that takes the files and attaches the new paths, a
-- stale tap, and a take that finds the files gone. tools/inbox.sh itself is
-- tests/inbox.test.sh.
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
U.use(Fake.ui)
local Inbox = require("../lib/inbox")
local Offer = require("../lib/inbox_offer")
local T = require("./helpers/check")
local check = T.check

local DIR = "/tmp/fixture/inbox"
local files: { string }? = {}
local lists = 0
local runs: { { argv: { string }, cb: (any) -> () } } = {}
local env: { [string]: string } = {}

local fake = {
	now = function()
		return 0
	end,
	getenv = function(name: string)
		return env[name]
	end,
	plugin = { dir = "/plugin" },
	fs = {
		list = function(dir: string)
			lists += 1
			assert(dir == DIR, "lists only the inbox")
			if files == nil then
				error("no such folder")
			end
			return files
		end,
	},
	process = {
		run = function(argv: { string }, _opts: any, cb: (any) -> ())
			table.insert(runs, { argv = argv, cb = cb })
		end,
	},
	log = { warn = function(...) end },
}
getfenv(Inbox.dir).tern = fake
getfenv(Offer.poll).tern = fake

local function reset()
	Offer.reset()
	files, lists, runs = {}, 0, {}
	env = { SIMUL_FIXTURE = "1", SIMUL_INBOX_DIR = DIR, SIMUL_INBOX_TRASH = "/tmp/fixture/trash" }
end

local function finish(i: number, stdout: string)
	runs[i].cb({ status = 0, stdout = stdout, stderr = "" })
end

local function join(list: { string }): string
	return table.concat(list, ",")
end

-- (a) No inbox: one failed listing a second, no process, no offer.
reset()
env = { SIMUL_FIXTURE = "1" }
local ui: any = { drafts = {}, open = 7 }
Offer.poll(ui, 1000)
check("a: no SIMUL_INBOX_DIR in a fixture: no folder, no listing", Inbox.dir() == nil and lists == 0 and #runs == 0)
reset()
files = nil
Offer.poll(ui, 1000)
Offer.poll(ui, 1500)
check("a: a missing folder is listed at most once a second and runs nothing", lists == 1 and #runs == 0)

-- (b) A listing change scans once; the offer is the scan's order; an
-- unchanged listing does not scan again until a minute passed.
reset()
files = { "a.png", "b.png" }
Offer.poll(ui, 1000)
check("b: a new listing starts one scan", #runs == 1 and join(runs[1].argv) == join({ "/bin/bash", "/plugin/tools/inbox.sh", "scan", DIR, "1800", "/tmp/fixture/trash" }), join(runs[1] and runs[1].argv or {}))
finish(1, "200\ta.png\n300\tb.png\n")
check("b: the offer is newest first", join(Offer.waiting()) == DIR .. "/b.png," .. DIR .. "/a.png", join(Offer.waiting()))
check("b: the roster redraws once for the change", Offer.poll(ui, 1100) and not Offer.poll(ui, 1200))
Offer.poll(ui, 2100)
Offer.poll(ui, 30000)
check("b: the same listing does not scan again within a minute", #runs == 1)
Offer.poll(ui, 62000)
check("b: a minute on, it scans again (the expiry)", #runs == 2)
finish(2, "300\tb.png\n")
check("b: an expired file leaves the offer", join(Offer.waiting()) == DIR .. "/b.png")
check("b: the chip shows the newest", join(Offer.paths()) == DIR .. "/b.png")
env.SIMUL_FIXTURE, env.SIMUL_INBOX_TRASH = nil, nil
Offer.reset()
runs = {}
Offer.poll(ui, 1000)
check("b: outside a fixture expired files go to the Trash", runs[1].argv[6] == "trash")
env.SIMUL_FIXTURE = "1"

reset()
files = { "gone.png" }
Offer.poll(ui, 1000)
files = {}
Offer.poll(ui, 2000)
finish(1, "100\tgone.png\n")
Offer.poll(ui, 3000)
check("b: a late scan cannot restore an offer after the inbox empties", #Offer.waiting() == 0)
files = { "next.png" }
Offer.poll(ui, 4000)
finish(2, "200\tnext.png\n")
check("b: the next arrival still appears", join(Offer.waiting()) == DIR .. "/next.png")

-- (c) The field with the chip.
check("c: the open card's reply", Offer.target({ drafts = {}, open = 7 }) == "r7")
check("c: the reply being typed wins", Offer.target({ drafts = {}, open = 7, editing = 9 }) == "r9")
reset()
files = { "a.png", "b.png", "c.png" }
Offer.poll(ui, 1000)
finish(1, "1\ta.png\n2\tb.png\n3\tc.png\n")
local ctx = { ui = ui, images = { [DIR .. "/c.png"] = { blob = "b1" } } }
local chip = Offer.chip(ctx, "r7")
check("c: one chip with the count for three", chip ~= nil and Fake.text(Fake.by_key(chip, "n")) == "3")
check("c: no chip on another field", Offer.chip(ctx, "r8") == nil and Offer.chip(ctx, "f") == nil)
check("c: no chip before its thumbnail is read", Offer.chip({ ui = ui }, "r7") == nil)

-- The chip stands over send from three lines of a phone's field on.
check("c: one line, two lines and an empty field keep the chip beside send",
	not Offer.tall("") and not Offer.tall("Ship it") and not Offer.tall(string.rep("a", 80)) and not Offer.tall("one\ntwo"))
check("c: three lines, wrapped, typed or both, put it over send",
	Offer.tall(string.rep("a", 81)) and Offer.tall("one\ntwo\nthree") and Offer.tall("one\n\n") and Offer.tall(string.rep("a", 41) .. "\nb"))
check("c: lines count characters, not bytes", not Offer.tall(string.rep("é", 80)))

-- (d) A tap takes every file, oldest first, and attaches the new paths.
local function value_of(node): string?
	local found = nil
	local function walk(n)
		if type(n) ~= "table" then return end
		local v = n.p and n.p.key
		if type(v) == "string" and string.sub(v, 1, 15) == "keep-inbox-add=" then found = string.sub(v, 6) end
		for _, kid in n.c or {} do walk(kid) end
	end
	walk(node)
	return found
end
local act = value_of(chip)
check("d: the chip's act names the field and the offer", act ~= nil and string.find(act, "inbox-add=r7|", 1, true) ~= nil, tostring(act))
local attached: { string } = {}
local rendered, opened = 0, 0
local agent = { pane = 7, title = "lead: fixture" }
local hooks = {
	agent = function(pane) return if pane == 7 then agent else nil end,
	attach = function(_buf, _draft, path) table.insert(attached, path) end,
	open_field = function() opened += 1 end,
	reveal = function() end,
	render = function() rendered += 1 end,
	hold = function(_buf) return function() end end,
	notice = function(_text) end,
}
local Reply = require("../lib/reply")
local real_draft = Reply.draft
local one = { pane = 7, buf = { text = "" } } :: any
ui.drafts = { ["7"] = one }
Reply.draft = function() return one end
Offer.perform(ui, "r7|0", hooks)
check("d: a stale tap does nothing", #runs == 1 and #Offer.waiting() == 3)
local value = string.match(act or "", "^inbox%-add=(.*)$")
Offer.perform(ui, value, hooks)
local take = runs[2]
check("d: one take of all, oldest first", take ~= nil and join(take.argv) == join({ "/bin/bash", "/plugin/tools/inbox.sh", "take", DIR, "a.png", "b.png", "c.png" }), join(take and take.argv or {}))
check("d: the offer empties at the tap", #Offer.waiting() == 0)
finish(2, "/private/simul/1-a.png\ta.png\n/private/simul/1-c.png\tc.png\n")
check("d: the new paths are attached, the gone one skipped", join(attached) == "/private/simul/1-a.png,/private/simul/1-c.png", join(attached))
check("d: the reply opens and redraws", opened == 1 and rendered == 1)
-- A partial take: b.png did not move, so the next look lists and scans at
-- once (even within the second) and offers it again.
files = { "b.png" }
local before = #runs
Offer.poll(ui, 4100)
check("d: a partial take rescans at the next look", #runs == before + 1)
finish(#runs, "2\tb.png\n")
check("d: the name it did not move is offered again", join(Offer.waiting()) == DIR .. "/b.png", join(Offer.waiting()))

-- (e) A take that moves nothing (the helper fails) shows the chip again.
reset()
attached, rendered = {}, 0
files = { "x.png" }
Offer.poll(ui, 1000)
finish(1, "1\tx.png\n")
local function tap()
	local node = Offer.chip({ ui = ui, images = { [DIR .. "/x.png"] = { blob = "b" } } }, "r7")
	Offer.perform(ui, string.match(value_of(node) or "", "^inbox%-add=(.*)$"), hooks)
end
tap()
check("e: the chip hides at the tap", #Offer.waiting() == 0)
runs[2].cb({ status = 1, stdout = "", stderr = "refused" })
check("e: nothing moved attaches nothing", #attached == 0 and rendered == 1)
Offer.poll(ui, 1100)
finish(3, "1\tx.png\n")
check("e: the chip shows the image again", join(Offer.waiting()) == DIR .. "/x.png" and Offer.chip({ ui = ui, images = { [DIR .. "/x.png"] = { blob = "b" } } }, "r7") ~= nil)

-- (f) The field closed while the files moved: they go back to the inbox,
-- nothing is attached, and they are offered again.
attached = {}
local saved_agent = hooks.agent
hooks.agent = function() return nil end
tap()
finish(#runs, "/private/simul/2-x.png\tx.png\n")
local back = runs[#runs]
check("f: nothing is attached", #attached == 0)
check("f: the file goes back under its name", back ~= nil and join(back.argv) == join({ "/bin/bash", "/plugin/tools/inbox.sh", "return", DIR, "/private/simul/2-x.png", "x.png" }), join(back and back.argv or {}))
Offer.poll(ui, 1200)
finish(#runs, "1\tx.png\n")
check("f: offered again", join(Offer.waiting()) == DIR .. "/x.png")
hooks.agent = saved_agent
Reply.draft = real_draft

-- (g) The new-agent message waits for its take, and the wait ends with it.
reset()
files = { "y.png" }
local form = { kind = "new", step = 2, form = { prompt = { text = "" } } }
local new_ui = { drafts = {}, sheet = form }
Offer.poll(new_ui, 1000)
finish(1, "1\ty.png\n")
local waiting = 0
hooks.hold = function(buf)
	assert(buf == form.form.prompt, "the take counts on the message it goes to")
	waiting += 1
	return function() waiting -= 1 end
end
local node = Offer.chip({ ui = new_ui, images = { [DIR .. "/y.png"] = { blob = "b" } } }, "f")
Offer.perform(new_ui, string.match(value_of(node) or "", "^inbox%-add=(.*)$"), hooks)
check("g: the form's message counts the take", waiting == 1)
runs[2].cb({ status = 1, stdout = "", stderr = "refused" })
check("g: a failed take ends the wait", waiting == 0)

T.done()
