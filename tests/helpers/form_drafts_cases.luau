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
local VQuick = require("../../lib/v_quick")
local Fake = require("./fake_ui")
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
	-- The window answers every save: a typed one waits for the one before.
	local function answered()
		for _, record in table.clone(r.outbox) do
			if record.act == "settings" then R.absorb(r, record.id, { status = "done", gen = record.gen, at = os.time() }) end
		end
	end

	-- A quick action: esc while typing closes the sheet and saves the text.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().prompt, "Tag v2.4.1 and push.")
	key("escape")
	check("esc while typing closes the sheet", ui.sheet == nil)
	check("esc saves the quick action", r.settings.actions[1].prompt == "Tag v2.4.1 and push.", r.settings.actions[1].prompt)
	check("a saved field leaves no draft", FormDrafts.take(ui, FormDrafts.quick_key(r.settings.actions[1])) == nil)
	answered()

	-- A tap outside saves too.
	replies()
	tap("qa-edit", "2")
	TextEdit.set(edit().label, "Ship it")
	outside()
	check("a tap outside closes the sheet and saves the field", ui.sheet == nil and r.settings.actions[2].label == "Ship it", r.settings.actions[2].label)
	answered()

	-- A tap on another action's field saves the open one first.
	replies()
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "Release")
	tap("qa-edit", "2")
	check("another action's field saves the open edit", r.settings.actions[1].label == "Release" and ui.sheet.sel == #Sheets.SETTINGS + 2
		and edit().label.text == "Ship it", r.settings.actions[1].label)
	key("escape")
	answered()

	-- A value that cannot be saved (a full outbox: Simul is busy). It stays
	-- as the field's draft, the notice says why, and the field opens on it
	-- with its error.
	local function fill()
		answered()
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
	answered()
	r.outbox = {}
	tap("sheet-change")
	check("⏎ saves once it can, and the error goes", r.settings.actions[1].prompt == "Held back." and Route.extra(ui.sheet).field == nil
		and Route.extra(ui.sheet).qa_error == nil)
	key("escape")
	answered()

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
	answered()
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
	answered()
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
	answered()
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
	answered()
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
	answered()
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

	-- A save the window refuses keeps the typed action: in its own editor,
	-- with the reason, never over newer typing and never in another action's.
	local stored = { C.action("Go", "go on", { "turn" }) }
	local function store(actions)
		H.values.settings = { actions = C.copy_actions(actions) }
		r.settings.actions = C.copy_actions(actions)
	end
	store(stored)
	r.outbox = {}
	replies()
	local function save(n, label)
		tap("qa-edit", tostring(n))
		TextEdit.set(edit().label, label)
		TextEdit.set(edit().prompt, label .. " now")
		tap("sheet-change")
		return r.outbox[#r.outbox]
	end
	local function refuse(record)
		R.absorb(r, record.id, { status = "failed", detail = "could not read the saved settings", gen = record.gen, at = os.time() })
		store(stored)
	end
	refuse(save(2, "Release"))
	tap("qa-edit", "1")
	check("another action's editor keeps its own text", edit().label.text == "Go", edit().label.text)
	tap("qa-edit", "2")
	check("a refused new action is back in its editor, with why", edit().label.text == "Release" and edit().prompt.text == "Release now"
		and Route.extra(ui.sheet).qa_error == "Not saved: could not read the saved settings", edit().label.text)
	TextEdit.set(edit().label, "")
	TextEdit.set(edit().prompt, "")
	tap("sheet-change")
	store(stored)
	refuse(save(1, "Went"))
	tap("qa-edit", "1")
	check("so is a refused edit of an action", edit().label.text == "Went" and edit().prompt.text == "Went now", edit().label.text)
	TextEdit.set(edit().label, "Go")
	TextEdit.set(edit().prompt, "go on")
	tap("sheet-change")

	-- Leave the second new action while the first is still on its way.
	local older = save(2, "Older")
	save(3, "Newer")
	key("escape")
	refuse(older)
	replies()
	for _, label in { "Newer", "Older" } do
		tap("qa-edit", "2")
		check("Add action recovers " .. label .. " in typing order", edit().label.text == label and edit().prompt.text == label .. " now",
			edit().label.text)
		TextEdit.set(edit().label, "")
		TextEdit.set(edit().prompt, "")
		tap("sheet-change")
	end
	check("reviewing both drafts leaves no duplicate", not FormDrafts.holds(ui) and writes() == 0)
	store(stored)

	-- The editor still open on what was sent takes the refusal itself.
	local record = save(2, "Held")
	tap("qa-edit", "2")
	refuse(record)
	check("an open editor on the refused action keeps it and says why", edit() ~= nil and edit().label.text == "Held"
		and Route.extra(ui.sheet).qa_error ~= nil and edit().was == nil, edit() and edit().label.text)
	tap("sheet-change")
	check("and its ⏎ saves it", r.settings.actions[2] ~= nil and r.settings.actions[2].label == "Held")

	answered()

	-- Two saves out at once: the second waits in its editor, so a refusal
	-- loses neither and ⏎ adds nothing twice.
	store(stored)
	r.outbox = {}
	local first = save(2, "X")
	local second = save(2 + 1, "Y")
	check("a second typed save waits for the first's answer", second == first and edit() ~= nil and edit().label.text == "Y"
		and string.find(Route.extra(ui.sheet).qa_error or "", "still being saved", 1, true) ~= nil, edit() and edit().label.text)
	refuse(first)
	tap("sheet-change")
	check("and saves once the first is refused", r.settings.actions[2] ~= nil and r.settings.actions[2].label == "Y"
		and #r.settings.actions == 2, tostring(#r.settings.actions))
	answered()
	store(stored)
	tap("qa-edit", "2")
	check("the first still waits for its editor", edit().label.text == "X", edit().label.text)
	TextEdit.set(edit().label, "")
	TextEdit.set(edit().prompt, "")
	tap("sheet-change")
	answered()

	-- A window may be late, or it may never see a record lost to a whole-file
	-- overwrite. Its list still has a heartbeat in either case.
	for _, outcome in { "lost", "expired", "applied" } do
		store(stored)
		r.outbox = {}
		local slow = save(2, "Slow")
		R.sync(r, slow.at + C.TIME.heartbeat_s + 1)
		local n = #r.outbox
		save(3, "Next")
		check("a late answer still protects the first edit", #r.outbox == n and r.settings.actions[2].label == "Slow"
			and edit().label.text == "Next", tostring(#r.outbox - n))
		TextEdit.set(edit().label, "")
		TextEdit.set(edit().prompt, "")
		tap("sheet-change")
		if outcome ~= "expired" then H.values[C.out_key(r.pane)] = nil end
		if outcome == "applied" then H.values.settings = { actions = C.copy_actions(slow.payload.value) } end
		local deadline = slow.at + C.TIME.action_expiry_s + 1
		if outcome ~= "expired" then
			local lost = slow.at + C.TIME.heartbeat_s + 2
			deadline = lost + require("../../lib/kv").GUARD_S
			for t = lost, deadline - 1 do
				r.list.at = t
				R.acks(r, t)
				R.sync(r, t)
			end
			check("the roster gives the outbox time to recover", writes() == 1)
		end
		r.list.at = deadline
		R.acks(r, deadline)
		R.sync(r, deadline)
		r.list.at = os.time()
		check("the record retires without a second write: " .. outcome, writes() == 0 and r.pending.actions == nil
			and C.same_actions(r.settings.actions, H.values.settings.actions))
		if outcome == "applied" then
			check("an applied edit with a lost receipt has no retry draft", not FormDrafts.holds(ui))
		else
			tap("qa-edit", "2")
			check("a lost save returns the text and reason", edit().label.text == "Slow" and edit().prompt.text == "Slow now"
				and Route.extra(ui.sheet).qa_error ~= nil)
			tap("sheet-change")
			check("the next save can proceed once", writes() == 1 and r.outbox[1].id ~= slow.id and #r.settings.actions == 2)
			answered()
		end
	end

	-- One look can read several final receipts after the deadline, in either
	-- order, when another roster has already removed the saved action.
	for _, first in { "actions", "appearance" } do
		store(stored)
		r.outbox = {}
		local typed = save(2, "Saved")
		R.commit_map(r, "appearance", { project = "ledger-app", label = "Refused" })
		local rejected = r.outbox[#r.outbox]
		R.commit_map(r, "appearance", { project = "ledger-app", label = "Stored" })
		local late = r.outbox[#r.outbox]
		typed.at = os.time() - C.TIME.action_expiry_s - 2
		r.pending.actions.expires = typed.at + C.TIME.action_expiry_s + 1
		r.pending_appearance[2].expires = os.time() - 1
		ui.notice = nil
		local acks = {}
		local function receive(record, status)
			acks[record.id] = { status = status, gen = record.gen, at = os.time() }
			H.values[C.ack_key(r.pane)] = { schema = C.SCHEMA, acks = copy(acks) }
			R.acks(r, os.time())
		end
		if first == "actions" then
			receive(typed, "done")
			receive(rejected, "refused")
		else
			receive(rejected, "refused")
			receive(typed, "done")
		end
		receive(late, "done")
		R.sync(r, os.time())
		local said = if ui.notice then ui.notice.text else ""
		check("late receipts settle their own saves, first " .. first, writes() == 0 and not FormDrafts.holds(ui)
			and not string.find(said, "unconfirmed", 1, true) and not string.find(said, "in time", 1, true), said)
		tap("qa-edit", tostring(#r.settings.actions + 1))
		check("Add action does not offer a save that succeeded, first " .. first, edit().label.text == ""
			and Route.extra(ui.sheet).qa_error == nil, edit().label.text)
		tap("sheet-change")
		H.values[C.ack_key(r.pane)] = nil
	end

	-- An Undo entry names a change that made it into the outbox. A refusal
	-- from either the local queue or the window leaves the list retryable.
	do
		-- The open card can ask for its text too: that record is no save.
		local function sent_save()
			for i = #r.outbox, 1, -1 do
				local record = r.outbox[i]
				if record.act == "settings" and record.payload.name == "actions" then return record end
			end
			error("no quick action save in the outbox")
		end
		store(stored)
		fill()
		tap("qa-del", "1")
		check("a full queue does not offer Undo for a refused deletion", ui.sheet.removed == nil)
		r.outbox = {}
		tap("qa-undo")
		check("no duplicate after the queue clears", writes() == 0 and #r.settings.actions == 1)
		tap("qa-del", "1")
		refuse(sent_save())
		tap("qa-undo")
		check("a window refusal retracts Undo", ui.sheet.removed == nil and writes() == 0 and #r.settings.actions == 1)

		tap("qa-edit", "1")
		TextEdit.set(edit().label, "")
		TextEdit.set(edit().prompt, "")
		tap("sheet-change")
		H.values.settings = { actions = {} }
		answered()
		fill()
		tap("qa-undo")
		check("a full queue keeps Undo for a cleared action", ui.sheet.removed ~= nil and #r.settings.actions == 0)
		r.outbox = {}
		tap("qa-undo")
		local undo = sent_save()
		R.absorb(r, undo.id, { status = "failed", detail = "try again", gen = undo.gen, at = os.time() })
		check("a window refusal restores Undo", ui.sheet.removed ~= nil and #r.settings.actions == 0)
		tap("qa-undo")
		answered()
		tap("qa-undo")
		check("retry restores the action only once", C.same_actions(r.settings.actions, stored) and writes() == 0)

		tap("qa-defaults")
		H.values.settings = { actions = C.default_actions() }
		answered()
		fill()
		tap("qa-undo")
		r.outbox = {}
		tap("qa-undo")
		check("Undo of Restore defaults survives a full queue", C.same_actions(r.settings.actions, stored) and writes() == 1)
		answered()
	end

	-- You type on in the action just sent, and its save is refused.
	store(stored)
	r.outbox = {}
	local sent = save(1, "A")
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "A more")
	refuse(sent)
	tap("sheet-change")
	check("typing on in the refused action saves onto it", r.settings.actions[1].label == "A more" and #r.settings.actions == 1,
		r.settings.actions[1].label)
	answered()

	-- Two edits of one action, both refused: the newer text stays in reach.
	store(stored)
	r.outbox = {}
	local one = save(1, "A")
	save(1, "B")
	refuse(one)
	tap("sheet-change")
	check("a second edit waits and then saves onto the action", r.settings.actions[1].label == "B" and #r.settings.actions == 1,
		r.settings.actions[1].label)
	refuse(r.outbox[#r.outbox])
	tap("qa-edit", "1")
	check("and comes back when its own save is refused", edit().label.text == "B", edit().label.text)
	TextEdit.set(edit().label, "Go")
	TextEdit.set(edit().prompt, "go on")
	tap("sheet-change")
	answered()

	-- The same, but you leave the second edit before the first is refused.
	store(stored)
	r.outbox = {}
	local left = save(1, "A")
	tap("qa-edit", "1")
	TextEdit.set(edit().label, "B")
	key("escape")
	refuse(left)
	replies()
	tap("qa-edit", "1")
	check("an edit you left on the refused action stays in reach", edit().label.text == "B", edit().label.text)
	tap("sheet-change")
	answered()
	tap("qa-edit", "1")
	check("the earlier submission follows the renamed action", edit().label.text == "A" and edit().prompt.text == "A now"
		and edit().was.label == "B", edit().label.text)
	TextEdit.set(edit().label, "B")
	tap("sheet-change")

	-- Another window changes the action's states, or removes it, while this
	-- save fails: the text waits where you can still reach it.
	for name, case in {
		["changes its states"] = { row = 1, theirs = { { label = "Go", prompt = "go on", when = { "working" }, mode = "after" } } },
		["removes it"] = { row = 2, theirs = { { label = "Other", prompt = "other", when = { "turn" }, mode = "now" } } },
	} do
		store(stored)
		r.outbox = {}
		ui.sheet = nil
		replies()
		local late = save(1, "Mine")
		H.values.settings = { actions = C.copy_actions(case.theirs) }
		R.absorb(r, late.id, { status = "failed", detail = "no", gen = late.gen, at = os.time() })
		tap("qa-edit", tostring(case.row))
		check("a refused edit is reachable when another window " .. name, edit().label.text == "Mine", edit().label.text)
		TextEdit.set(edit().label, "")
		TextEdit.set(edit().prompt, "")
		tap("sheet-change")
		answered()
	end

	-- Several unsaved versions of one action: each stays in reach, after a
	-- reload too, and looking at them saves nothing.
	do
		local original = H.values.settings
		local cx = table.clone(H.cx)
		cx.pane = 961
		local block
		local function act(name, value) R.perform(block, name, value, nil, nil) end
		local function load(actions, saved)
			H.values.settings = { actions = C.copy_actions(actions) }
			block = H.block.init(cx, {}, copy(saved))
			local now = copy(sample.list)
			now.at = os.time()
			R.adopt(block, now, os.time())
		end
		local function open(n)
			if block.ui.sheet == nil then
				act("sheet-settings")
				act("settings-page", tostring(Sheets.REPLIES))
			end
			act("qa-edit", tostring(n))
		end
		local function editor() return Route.extra(block.ui.sheet).edit end
		local function sends()
			local out = {}
			for _, record in block.outbox do
				if record.act == "settings" then table.insert(out, record) end
			end
			return out
		end
		local function submit()
			act("sheet-change")
			return assert(sends()[1], "the save was not sent")
		end
		local function fail(sent)
			R.absorb(block, sent.id, { status = "failed", detail = "try again", gen = sent.gen, at = os.time() })
		end
		local function version()
			local edit, when = editor(), {}
			for state, on in edit.when do
				if on then table.insert(when, state) end
			end
			table.sort(when)
			return edit.label.text .. "|" .. edit.mode .. "|" .. table.concat(when, ",")
		end
		-- The action that shows another version, or nil.
		local function next_draft()
			local sheet = block.ui.sheet
			for _, node in VQuick.settings_page(R.ctx(block), sheet, Route.extra(sheet), #Sheets.SETTINGS, false) do
				local button = Fake.find(node, function(x)
					local click = Fake.act(x)
					return click ~= nil and string.sub(click, 1, 9) == "qa-draft="
				end)
				if button then return string.sub(Fake.act(button), 10) end
			end
			return nil
		end

		local one = { C.action("Go", "go on", { "turn" }) }
		for _, case in {
			{ name = "mode", act = "qa-mode", value = "1:after", newest = "Wait|after|turn" },
			{ name = "states", act = "qa-when", value = "1:working", newest = "Wait|now|turn,working" },
			{ name = "mode, with its editor open", act = "qa-mode", value = "1:after", newest = "Wait|after|turn", stay = true },
		} do
			load(one, nil)
			open(1)
			check("no draft action without another draft", next_draft() == nil)
			TextEdit.set(editor().label, "Wait")
			local sent = submit()
			open(1)
			act(case.act, case.value)
			if not case.stay then H.block.key(block, { name = "escape" }, cx) end
			fail(sent)
			load(one, H.block.save(block))
			open(1)
			check("the newest draft opens first: " .. case.name, version() == case.newest, version())
			check("its editor offers the other draft: " .. case.name, next_draft() == "1")
			act("qa-draft", "1")
			check("the refused save keeps its own " .. case.name, version() == "Wait|now|turn"
				and Route.extra(block.ui.sheet).qa_error ~= nil, version())
			act("qa-draft", "1")
			check("and the newest draft is unchanged: " .. case.name, version() == case.newest and #sends() == 0
				and block.settings.actions[1].label == "Go", version())
			if case.stay then
				TextEdit.set(editor().label, "Go")
				act("qa-mode", "1:now")
				act("qa-draft", assert(next_draft()))
				check("an edit restored to the saved action does not become a third draft",
					version() == "Wait|now|turn" and next_draft() == nil and #sends() == 0, version())
			end
		end

		-- A new action too long to save does not hide an older one.
		local filled = {}
		for i = 1, 9 do table.insert(filled, C.action("Fill " .. i, string.rep("x", C.LIMIT.action_prompt), { "turn" })) end
		local long = string.rep("y", C.LIMIT.action_prompt)
		load(filled, nil)
		open(10)
		TextEdit.set(editor().label, "Short")
		local sent = submit()
		open(11)
		TextEdit.set(editor().label, "Long")
		TextEdit.set(editor().prompt, long)
		H.block.key(block, { name = "escape" }, cx)
		fail(sent)
		load(filled, H.block.save(block))
		open(10)
		check("the newest new action opens first", editor().label.text == "Long", editor().label.text)
		act("sheet-change")
		check("a new action too long to save stays open", editor() ~= nil and editor().label.text == "Long" and #sends() == 0
			and string.find(Route.extra(block.ui.sheet).qa_error or "", "too long", 1, true) ~= nil)
		act("qa-draft", assert(next_draft()))
		check("the older new action shows without a save", editor().label.text == "Short" and #sends() == 0
			and #block.settings.actions == 9, editor().label.text)
		load(filled, H.block.save(block))
		check("a reload keeps the older draft open", editor() ~= nil and editor().label.text == "Short")
		act("qa-draft", assert(next_draft()))
		check("the long text is unchanged, with its error", editor().label.text == "Long" and editor().prompt.text == long
			and string.find(Route.extra(block.ui.sheet).qa_error or "", "too long", 1, true) ~= nil and #sends() == 0)
		act("qa-draft", assert(next_draft()))
		submit()
		check("the older draft saves on its own", #block.settings.actions == 10 and block.settings.actions[10].label == "Short")
		open(11)
		check("and the long one still waits", editor().label.text == "Long" and editor().prompt.text == long and next_draft() == nil)
		H.values.settings = original
	end

	-- A full list: the new action stays in its field.
	local full = {}
	for i = 1, C.LIMIT.actions - 1 do table.insert(full, { label = "A" .. i, prompt = "p" .. i, when = { "turn" }, mode = "now" }) end
	r.settings.actions = full
	tap("qa-edit", tostring(C.LIMIT.actions))
	TextEdit.set(edit().label, "One more")
	table.insert(r.settings.actions, { label = "Theirs", prompt = "theirs", when = { "turn" }, mode = "now" })
	tap("sheet-change")
	check("a list filled meanwhile keeps the typed action open", edit() ~= nil and edit().label.text == "One more"
		and Route.extra(ui.sheet).qa_error ~= nil, edit() and edit().label.text)

	-- Each save names the list it was built on: this block's next one the list
	-- its last one sends, another block's the list it saw (window.luau refuses
	-- that once the first is stored).
	local other = H.block.init(H.cx, {}, nil)
	local listed = copy(sample.list)
	listed.at = os.time()
	R.adopt(other, listed, os.time())
	local start = C.copy_actions(r.settings.actions)
	other.settings.actions, other.outbox = C.copy_actions(start), {}
	ui.sheet, r.outbox = nil, {}
	replies()
	tap("qa-del", "1")
	tap("qa-del", "1")
	R.perform(other, "sheet-settings")
	R.perform(other, "settings-page", "2")
	R.perform(other, "qa-del", "2")
	local function saves(block)
		local out = {}
		for _, record in block.outbox do
			if record.act == "settings" then table.insert(out, record.payload) end
		end
		return out
	end
	local one, two, theirs = saves(r)[1], saves(r)[2], saves(other)[1]
	check("a save names the list it was built on", one.base == C.built_on("actions", start) and theirs.base == one.base)
	check("and the next one the list the last one sends", two.base == C.built_on("actions", one.value) and two.base ~= one.base)
end

return Cases
