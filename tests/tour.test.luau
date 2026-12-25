--!nonstrict
-- Run with: luau tests/tour.test.luau
-- The first-run tour places the roster for its steps (lib/tour.luau
-- `Tour.prepare`): from step 2 the first needs-you card is open, and a card
-- the tour opens is returned so the roster brings it to its lane's top
-- (user, 2026-11-28: "it jumps the scrollback position and obscures it").
-- Each layout has its own tour: after the other layout's, only the steps
-- that one did not teach.
local store: { [string]: any } = {}
local stub = { kv = {
	get = function(k: string) return store[k] end,
	set = function(k: string, v: any) store[k] = v end,
} }
local Tour = require("../lib/tour")
getfenv(Tour.restart).tern = stub
local T = require("./helpers/check")
local check = T.check
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)

local list = { crews = {}, agents = {
	{ pane = 1, lane = "needs", queue = 1 },
	{ pane = 2, lane = "needs", queue = 2 },
	{ pane = 7, lane = "working" },
} }

local function roster(lane: string, open: number?)
	return { list = list, ui = { view = "agents", lane = lane, open = open, cursor = { needs = open } } }
end

local function pane(card: any): number?
	return if card ~= nil then card.pane else nil
end

-- A working card open: step 1 shows the lanes, step 2 opens the first
-- needs-you card and returns it for the reveal, once.
local r = roster("working", 7)
Tour.restart(r.ui)
check("step 1: no card open, none to reveal", Tour.prepare(r) == nil and r.ui.open == nil and r.ui.lane == "needs")
Tour.act(r.ui, "tour-next", "desk")
check("step 2: the first needs-you card opens and comes to the top", pane(Tour.prepare(r)) == 1 and r.ui.open == 1)
check("step 2: once per step", Tour.prepare(r) == nil)
Tour.act(r.ui, "tour-next", "desk")
check("step 3: the same card stays open, no second reveal", Tour.prepare(r) == nil and r.ui.open == 1)
Tour.act(r.ui, "tour-end", "desk")
check("the end: the roster stays as the tour left it", Tour.prepare(r) == nil and r.ui.open == 1 and r.ui.lane == "needs")

-- Back to step 1 closes the card; on to step 2 opens and reveals it again.
r = roster("needs", 2)
Tour.restart(r.ui)
Tour.prepare(r)
Tour.act(r.ui, "tour-next", "desk")
check("step 2: the first needs-you card, revealed", pane(Tour.prepare(r)) == 1 and r.ui.open == 1)
Tour.act(r.ui, "tour-back", "desk")
check("back to step 1: closed, nothing to reveal", Tour.prepare(r) == nil and r.ui.open == nil)
Tour.act(r.ui, "tour-next", "desk")
check("on to step 2 again: revealed again", pane(Tour.prepare(r)) == 1)

-- A card you opened yourself on step 1 stays where you scrolled it.
r = roster("working", 7)
Tour.restart(r.ui)
Tour.prepare(r)
r.ui.open = 1
Tour.act(r.ui, "tour-next", "desk")
check("step 2 on the card you opened: kept, no reveal", Tour.prepare(r) == nil and r.ui.open == 1)

-- Nothing moves while something else holds the roster.
r = roster("working", 7)
Tour.restart(r.ui)
r.ui.editing = 7
check("a field has the keys: the roster stays", Tour.prepare(r) == nil and r.ui.open == 7 and r.ui.lane == "working")

-- The titles the tour shows on `ui`'s layout, one Next after another to its
-- end, and the dots on its first card.
local function app()
	local el = Fake.ui.el
	return el("div", { class = "ar-app" }, {
		el("div", { class = "ar-lanes" }, { el("div", { class = "ar-lane is-needs" }) }),
		el("div", { class = "ar-row" }, {
			el("div", { class = "ar-row-lt" }), el("div", { class = "ar-row-pt" }),
			el("div", { class = "ar-row-find" }), el("div", { class = "ar-row-plus" }),
		}),
	})
end
-- A tap on the drawn card's button by key (`next`, `skip`), as Tern sends
-- it: its act split at `=` into act and value.
local function tap(root, ui, key: string)
	local act, value = string.match(Fake.act(Fake.by_key(root, key)) or "", "^([^=]*)=?(.*)$")
	Tour.act(ui, act, value)
end
local function run(ui): (string, number)
	local titles, dots = {}, 0
	for _ = 1, 10 do
		local root = app()
		Tour.decorate(root, ui, nil)
		local title = Fake.by_class(root, "ar-tour-title")[1]
		if title == nil then
			break
		end
		if #titles == 0 then
			dots = #Fake.by_class(root, "ar-tour-dots")[1].c
		end
		table.insert(titles, title.p.text)
		tap(root, ui, "next")
	end
	return table.concat(titles, ", "), dots
end
local function fresh(touch: boolean)
	return { view = "agents", lane = "needs", cursor = {}, return_touch = touch }
end
local MAC = "Three lanes, Open card, Cache line, Find, New agent, Key hints"
local PHONE = "Three lanes, Open card, Cache line, Find, New agent, Arena and settings"

-- The Mac first, then the phone takes the same pane: the phone's three steps.
table.clear(store)
local ui = fresh(false)
check("Mac first: the whole Mac tour", run(ui) == MAC and store.tour_seen == 1 and store.tour_seen_touch == nil)
ui.return_touch = true
local seen, dots = run(ui)
check("then the phone: its taps and holds only", seen == "Three lanes, Open card, Arena and settings" and dots == 3, seen)
check("then the phone: seen", store.tour_seen_touch == 1)
ui.return_touch = false
check("back on the Mac: no tour", run(ui) == "")
ui = fresh(true)
check("another window's phone pane: no tour", run(ui) == "")

-- The phone first, then the Mac: every Mac step but the cache line.
table.clear(store)
ui = fresh(true)
check("phone first: the whole phone tour", run(ui) == PHONE and store.tour_seen == nil)
ui.return_touch = false
seen = run(ui)
check("then the Mac: its keys only", seen == "Three lanes, Open card, Find, New agent, Key hints", seen)

-- The phone takes the pane mid-tour: its whole tour from its first step,
-- as the Mac's was not seen.
table.clear(store)
ui = fresh(false)
local root = app()
Tour.decorate(root, ui, nil)
tap(root, ui, "next")
root = app()
Tour.decorate(root, ui, nil)
tap(root, ui, "next")
ui.return_touch = true
seen, dots = run(ui)
check("a switch mid-tour: the phone's tour from its start", seen == PHONE and dots == 6, seen)

-- Show the tour, with both seen: this layout's whole tour; the other stays ended.
store.tour_seen, store.tour_seen_touch = 1, 1
ui = fresh(true)
Tour.restart(ui)
check("Show the tour on the phone: all six steps", run(ui) == PHONE)
ui.return_touch = false
check("Show the tour on the phone leaves the Mac's ended", run(ui) == "")

-- A tap on the Mac's card that arrives after the phone took the pane: Skip
-- tour still ends the Mac's tour; Next moves neither.
table.clear(store)
ui = fresh(false)
root = app()
Tour.decorate(root, ui, nil)
ui.return_touch = true
tap(root, ui, "next")
check("a late Next from the Mac's card: the phone's tour from its start", run(ui) == PHONE and store.tour_seen == nil)
table.clear(store)
ui = fresh(false)
root = app()
Tour.decorate(root, ui, nil)
ui.return_touch = true
tap(root, ui, "skip")
seen = run(ui)
check("a late Skip tour from the Mac's card ends the Mac's tour", store.tour_seen == 1 and seen == "Three lanes, Open card, Arena and settings", seen)
ui.return_touch = false
check("a late Skip tour: no Mac tour after", run(ui) == "")

-- The steps are chosen when the first card shows: a phone roster that drew
-- Projects while another window ended the Mac's tour gets the three steps.
table.clear(store)
ui = fresh(true)
ui.view = "projects"
Tour.prepare({ list = list, ui = ui })
Tour.decorate(app(), ui, nil)
store.tour_seen = 1
ui.view = "agents"
seen = run(ui)
check("the steps follow kv when the first card shows", seen == "Three lanes, Open card, Arena and settings", seen)

-- The last Mac step points at the dock only while the dock draws hints.
local function last_step(mode: string?, learned: any): string
	table.clear(store)
	store.hints_learned = learned
	local ui2 = fresh(false)
	local steps_seen = ""
	for _ = 1, 8 do
		local root2 = app()
		Tour.decorate(root2, ui2, mode)
		local text = Fake.text(root2)
		if text ~= "" then steps_seen = text end
		if Fake.by_key(root2, "next") == nil then break end
		tap(root2, ui2, "next")
	end
	return steps_seen
end
local BASE = { ["agents|Lane (also ← →)"] = 3, ["agents|Card (also ↑ ↓)"] = 3, ["views|Keys"] = 1 }
check("hints that show: the step points at them", string.find(last_step("learn", nil), "Look below", 1, true) ~= nil)
check("hints learned: no step points at an empty line", string.find(last_step("learn", BASE), "Look below", 1, true) == nil)
check("hints always on: the step points at them", string.find(last_step("always", BASE), "Look below", 1, true) ~= nil)

-- With the dock's hints learned the last step keeps its title.
do
	table.clear(store)
	local Hints = require("../lib/hints")
	local rows = {}
	for _, key in require("../lib/keys") do table.insert(rows, key) end
	for _, name in { "j", "k", "h", "l", "enter", "escape", "n", "/", "up", "down", "left", "right" } do
		for _ = 1, Hints.LEARN do Hints.learn(stub :: any, rows, { name = name, text = name, shift = name == "/" }, "learn") end
	end
	Hints.learn(stub :: any, rows, { name = "/", text = "?", shift = true }, "learn")
	assert(Hints.quiet(nil, Hints.counts(stub :: any)), "the hints are learned")
	check("hints learned: the same titles", run(fresh(false)) == MAC, (run(fresh(false))))
end

T.done()
