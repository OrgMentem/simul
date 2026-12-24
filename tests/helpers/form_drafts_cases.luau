--!nonstrict
-- Settings fields save when their typing ends, on the real roster
-- (lib/v_sheets.luau `leave`; dev/kit-decisions.md decision 35): ⏎, esc and
-- the phone's pull (which sends esc), a tap outside, another field. A value
-- that cannot be saved stays as the field's draft (lib/form_drafts.luau),
-- a notice says why, and the field opens again on it with its error.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local FormDrafts = require("../../lib/form_drafts")
local Route = require("../../lib/route")
local Sheets = require("../../lib/v_sheets")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok form drafts: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local r = H.block.init(H.cx, {}, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(r, list, os.time())
	local ui = r.ui
	local function tap(act, value) R.perform(r, act, value, nil, nil) end
	local function key(name) return H.block.key(r, { name = name }, H.cx) end
	local function outside() H.block.event(r, { ev = "action", act = "settings-close" }, H.cx) end
	local function replies()
		tap("sheet-settings")
		tap("settings-page", "2")
	end
	local function edit() return Route.extra(ui.sheet).edit end

	-- A quick action: esc while typing closes the sheet and saves the text.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().prompt, "Tag v2.4.1 and push.")
	key("escape")
	check("esc while typing closes the sheet", ui.sheet == nil)
	check("esc saves the quick action", r.settings.actions[1].prompt == "Tag v2.4.1 and push.", r.settings.actions[1].prompt)
	check("a saved field leaves no draft", FormDrafts.take(ui, FormDrafts.quick_key(r.settings.actions[1])) == nil)

	-- A tap outside saves too.
	replies()
	tap("qa-edit", "2")
	TextEdit.set(edit().label, "Ship it")
	outside()
	check("a tap outside closes the sheet and saves the field", ui.sheet == nil and r.settings.actions[2].label == "Ship it", r.settings.actions[2].label)

	-- A tap on another action's field saves the open one first.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "Release")
	tap("qa-edit", "2")
	check("another action's field saves the open edit", r.settings.actions[1].label == "Release" and ui.sheet.sel == #Sheets.SETTINGS + 2
		and edit().label.text == "Ship it", r.settings.actions[1].label)
	key("escape")

	-- A value that cannot be saved (a full outbox: Simul is busy). It stays
	-- as the field's draft, the notice says why, and the field opens on it
	-- with its error.
	local function fill()
		r.outbox = {}
		for i = 1, C.LIMIT.out_records do
			table.insert(r.outbox, { id = "fill." .. i, gen = ui.gen, act = "read", at = os.time() })
		end
	end
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().prompt, "Held back.")
	fill()
	key("escape")
	check("a value that cannot be saved closes the sheet and saves nothing", ui.sheet == nil and r.settings.actions[1].prompt == "Tag v2.4.1 and push.")
	local draft = FormDrafts.take(ui, FormDrafts.quick_key(r.settings.actions[1]))
	check("what was typed is kept as the field's draft", draft ~= nil and draft.prompt == "Held back." and draft.error ~= nil)
	FormDrafts.put(ui, FormDrafts.quick_key(r.settings.actions[1]), draft)
	replies()
	tap("qa-edit", "1")
	check("the field opens on what was typed, with its error", edit().prompt.text == "Held back."
		and string.find(Route.extra(ui.sheet).qa_error or "", "busy", 1, true) ~= nil, Route.extra(ui.sheet).qa_error)
	-- ⏎ while it still cannot be saved keeps the edit open, with its error.
	tap("sheet-change")
	check("⏎ on a value that cannot be saved keeps the edit open", Route.extra(ui.sheet).field == "quick" and edit().prompt.text == "Held back.")
	-- The window took the outbox.
	r.outbox = {}
	tap("sheet-change")
	check("⏎ saves once it can, and the error goes", r.settings.actions[1].prompt == "Held back." and Route.extra(ui.sheet).field == nil
		and Route.extra(ui.sheet).qa_error == nil)
	key("escape")

	-- Another window moves the quick actions while this one has the first
	-- open: an untouched edit writes nothing, and a changed one goes to its
	-- action, never onto the one that moved into its place.
	local function writes()
		local n = 0
		for _, record in r.outbox do
			if record.act == "settings" and record.payload ~= nil and record.payload.name == "actions" then n += 1 end
		end
		return n
	end
	local function swapped()
		local moved = C.copy_actions(r.settings.actions)
		moved[1], moved[2] = moved[2], moved[1]
		r.settings.actions = moved
		return moved
	end
	r.outbox = {}
	replies()
	tap("qa-edit", "1")
	local moved = swapped()
	key("escape")
	check("an untouched quick action writes nothing when the sheet closes", writes() == 0 and r.settings.actions[1].label == moved[1].label
		and r.settings.actions[2].label == moved[2].label)
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "Mine")
	moved = swapped()
	key("escape")
	check("a changed quick action follows its action to the line another window moved it to", writes() == 1
		and r.settings.actions[1].label == moved[1].label and r.settings.actions[2].label == "Mine", r.settings.actions[2].label)

	-- A save that fails keeps its text for the action, wherever it moves.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "Moved")
	fill()
	key("escape")
	r.outbox = {}
	swapped()
	replies()
	tap("qa-edit", "2")
	check("an unsaved quick action opens with its text on the line it moved to", edit().label.text == "Moved", edit().label.text)
	key("escape")

	-- Another window changes the open action: its line cannot take the edit,
	-- so the text waits as a new action.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "Typed")
	local changed = C.copy_actions(r.settings.actions)
	changed[1].prompt = "Changed elsewhere."
	r.settings.actions = changed
	r.outbox = {}
	ui.notice = nil
	key("escape")
	check("a changed line is not written over, and the notice says why", writes() == 0 and r.settings.actions[1].prompt == "Changed elsewhere."
		and ui.notice ~= nil and string.find(ui.notice.text, "another window", 1, true) ~= nil, ui.notice and ui.notice.text)
	replies()
	tap("qa-edit", tostring(#r.settings.actions + 1))
	check("its text opens in the new action's field", edit().label.text == "Typed", edit().label.text)
	TextEdit.set(edit().label, "")
	TextEdit.set(edit().prompt, "")
	key("escape")

	-- Two actions with the same texts keep their own drafts; a states-only
	-- change in another window keeps the draft on its line.
	local saved_actions = r.settings.actions
	r.settings.actions = {
		{ label = "Go", prompt = "go on", when = { "turn" }, mode = "now" },
		{ label = "Go", prompt = "go on", when = { "working" }, mode = "after" },
	}
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "First edited")
	fill()
	key("escape")
	r.outbox = {}
	replies()
	tap("qa-edit", "2")
	check("a twin action does not open with the other's draft", edit().label.text == "Go" and edit().mode == "after", edit().label.text)
	key("escape")
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "Kept")
	local restated = C.copy_actions(r.settings.actions)
	restated[1].when = { "question" }
	r.settings.actions = restated
	key("escape")
	replies()
	tap("qa-edit", "1")
	check("a states-only change elsewhere keeps the draft on its line", edit().label.text == "Kept", edit().label.text)
	TextEdit.set(edit().label, "Go")
	key("escape")
	r.outbox = {}
	r.settings.actions = saved_actions

	-- The classifier model row: what was typed saves on esc and a tap outside.
	local row
	for i, field in Sheets.SETTINGS do
		if field.name == "classify_model" then row = i end
	end
	local function model()
		replies()
		ui.sheet.sel = row
		tap("sheet-change")
		return ui.sheet.pick
	end
	-- (The rows the row draws: a role typed in full is one of them.)
	TextEdit.set(model().buf, "@task")
	ui.sheet.pick.rows = { { value = "@task", label = "@task", sub = "", section = "roles" } }
	check("esc in the model row is the sheet's", key("escape") and ui.sheet == nil)
	check("esc saves the model that was typed", r.settings.classify_model == "@task", tostring(r.settings.classify_model))
	TextEdit.set(model().buf, "@review")
	ui.sheet.pick.rows = { { value = "@review", label = "@review", sub = "", section = "roles" } }
	outside()
	check("a tap outside saves it too", r.settings.classify_model == "@review", tostring(r.settings.classify_model))
	-- Text that names no role or model: nothing saves, the notice says why,
	-- and the row opens again on it, red.
	TextEdit.set(model().buf, "x y")
	ui.sheet.pick.rows = {}
	ui.notice = nil
	key("escape")
	check("text that names no model saves nothing", r.settings.classify_model == "@review")
	check("the notice names the model row", ui.notice ~= nil and string.find(ui.notice.text, "Classifier model not saved", 1, true) ~= nil, ui.notice and ui.notice.text)
	local kept = model()
	check("the row opens again on the text, red", kept.buf.text == "x y" and kept.bad == true)
	TextEdit.set(kept.buf, "")
	key("escape")
	-- An untouched row changes nothing.
	model()
	key("escape")
	check("opening the row and leaving it changes nothing", r.settings.classify_model == "@review")
end

return Cases
