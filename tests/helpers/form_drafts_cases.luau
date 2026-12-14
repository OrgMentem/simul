--!nonstrict
-- Settings fields keep what was typed when the sheet closes without a save
-- (esc, the phone's pull, which sends esc, and a tap outside), on the real
-- roster (lib/v_sheets.luau `park`, lib/form_drafts.luau; user, 2026-12-14:
-- "keep drafts on reopen, then drop Cancel"): reopening the same field shows
-- the draft, another field opens on its saved value, and Save ends the draft.
local H = require("./focus_runtime")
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
	local saved = { label = r.settings.actions[1].label, prompt = r.settings.actions[1].prompt }
	local second = r.settings.actions[2].prompt

	-- A quick action: esc while typing closes the whole sheet and saves nothing.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().prompt, "Tag v2.4.1 and push.")
	key("escape")
	check("esc while typing closes the sheet", ui.sheet == nil)
	check("esc saves nothing", r.settings.actions[1].prompt == saved.prompt)
	local kept = FormDrafts.take(ui, FormDrafts.quick_key(1, true))
	check("the draft is held in memory under its action", kept ~= nil and kept.prompt == "Tag v2.4.1 and push.")
	FormDrafts.put(ui, FormDrafts.quick_key(1, true), kept)
	replies()
	tap("qa-edit", "1")
	check("reopening the action shows the draft, caret at the end", edit().prompt.text == "Tag v2.4.1 and push."
		and edit().prompt.cursor == #"Tag v2.4.1 and push." and edit().label.text == saved.label, edit().prompt.text)

	-- A tap outside keeps it too; another action opens on its own text.
	outside()
	check("a tap outside closes the sheet", ui.sheet == nil)
	replies()
	tap("qa-edit", "2")
	check("another action opens on its saved text", edit().prompt.text == second, edit().prompt.text)
	key("escape")
	replies()
	tap("qa-edit", "1")
	check("the first action's draft outlived the tap outside and the other edit", edit().prompt.text == "Tag v2.4.1 and push.")

	-- A tap on another action's field keeps the open edit's draft.
	tap("qa-edit", "2")
	tap("qa-edit", "1")
	check("moving to another action and back keeps the draft", edit().prompt.text == "Tag v2.4.1 and push.")

	-- Save ends the draft: the next edit opens on the saved action.
	tap("sheet-change")
	check("Save keeps the text as the action", r.settings.actions[1].prompt == "Tag v2.4.1 and push." and Route.extra(ui.sheet).field == nil)
	check("Save leaves no draft behind", FormDrafts.take(ui, FormDrafts.quick_key(1, true)) == nil)
	key("escape")

	-- A draft whose place now holds another action is dropped.
	replies()
	tap("qa-edit", "2")
	TextEdit.set(edit().label, "Draft label")
	key("escape")
	r.settings.actions[2] = { label = "moved", prompt = "Moved here.", when = { "turn" }, mode = "now" }
	replies()
	tap("qa-edit", "2")
	check("a draft for a place that changed is dropped", edit().label.text == "moved" and edit().prompt.text == "Moved here.")
	key("escape")

	-- The classifier model row: the typed filter survives esc and a tap outside.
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
	TextEdit.set(model().buf, "sonnet")
	check("esc in the model row is not the field's", key("escape") and ui.sheet == nil)
	check("reopening the model row shows its filter", model().buf.text == "sonnet")
	outside()
	check("a tap outside keeps the filter", model().buf.text == "sonnet")
	key("escape")
end

return Cases
