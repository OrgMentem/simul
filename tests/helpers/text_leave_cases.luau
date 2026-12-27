--!nonstrict
-- A tap on the open card's text while you reply (lib/text_leave.luau), through
-- the real roster: Tern sends the focus of the field behind the text, then its
-- holder's click.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Reply = require("../../lib/reply")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok text leave: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local roster = R.init(H.cx, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(roster, list, os.time())
	local ui = roster.ui
	local card = C.path_card("needs", 101)
	local field = { ev = "focus", id = card .. ".body.inner.keep-stay.editor" }
	local click = { ev = "action", act = "text-leave", value = "101", id = card .. ".body.inner.keep-stay" }

	local function flush()
		while roster.frame_timer ~= nil do
			H.timers[roster.frame_timer].fn()
		end
	end
	-- The last focus op sent, and whether one was sent at all.
	local function focus(): (any, boolean)
		for i = #H.frames, 1, -1 do
			for j = #H.frames[i], 1, -1 do
				local op = H.frames[i][j]
				if op[1] == "focus" then return op[2], true end
			end
		end
		return nil, false
	end
	local function replying()
		ui.view, ui.lane, ui.open, ui.cursor.needs, ui.editing = "agents", "needs", 101, 101, 101
		roster.tap = nil
		local agent = nil
		for _, candidate in roster.list.agents do
			if candidate.pane == 101 then agent = candidate end
		end
		Reply.draft(ui, agent, os.time())
		flush()
		table.clear(H.frames)
	end
	local function send(event)
		H.block.event(roster, event, H.cx)
	end

	for _, case in {
		{ "the field's focus, then the click", { field, click }, false },
		{ "the focus sent out before the click comes", { field, click }, true },
		{ "the click, then the field's focus", { click, field }, false },
		{ "the null focus sent out before the field's focus comes", { click, field }, true },
	} do
		replying()
		send(case[2][1])
		if case[3] then flush() end
		send(case[2][2])
		flush()
		local last, sent = focus()
		check(case[1] .. " ends with no focus", sent and last == H.tern.json.null and ui.editing == nil, tostring(last))
	end

	replying()
	send(field)
	send(click)
	flush()
	send({ ev = "action", act = "head", value = "101", id = card .. ".main" })
	check("a tap on the header then folds the card at once", ui.open == nil, tostring(ui.open))

	replying()
	send(field)
	send(click)
	flush()
	H.block.key(roster, { name = "d", text = "d" }, H.cx)
	flush()
	local last = focus()
	check("a letter a Mac types next goes into the field, not onto a shortcut",
		ui.editing == 101 and ui.open == 101 and ui.drafts["101"].buf.text == "d" and type(last) == "string" and string.match(last, "%.reply%.editor$") ~= nil,
		tostring(last))

	replying()
	ui.drafts["101"].buf.text, ui.drafts["101"].buf.cursor = "", 0
	send(field)
	send(click)
	flush()
	H.block.key(roster, { name = "escape" }, H.cx)
	check("esc right after the click leaves the card open", ui.open == 101 and ui.editing == nil, tostring(ui.open))
	H.block.key(roster, { name = "escape" }, H.cx)
	check("and the next esc folds it", ui.open == nil, tostring(ui.open))

	-- The focus can arrive after the list takes the whole question away.
	local Fake = require("./fake_ui")
	local TextLeave = require("../../lib/text_leave")
	local asked = copy(list)
	local agent = require("../../lib/model").by_pane(asked.agents, 101)
	agent.state = "waiting_input"
	agent.dialog = {
		question = "Where?", options = { "Here" },
		live = { step = "question", picked = {}, multi = false, other = true },
		tree = { id = "q", k = "col", p = { role = "omp.editor.ask" }, c = {
			{ id = "q/opts", k = "list", p = { role = "omp.ask.options" }, c = {
				{ id = "q/opts/option:0", k = "item", p = { role = "omp.ask.option", label = "Here" } },
				{ id = "q/opts/other", k = "item", p = { role = "omp.ask.other", label = "Other" } },
			} },
		} },
	}
	roster = R.init(H.cx, nil)
	R.adopt(roster, asked, os.time())
	ui = roster.ui
	ui.view, ui.lane, ui.open, ui.cursor.needs = "agents", "needs", 101, 101
	local main = H.block.view(roster, H.cx).main
	local tap = assert(Fake.by_class(main, "ar-dw-other")[1])
	local id = assert(Fake.event_id(main, assert(Fake.by_key(tap, "editor")), "main"))
	R.adopt(roster, copy(list), os.time())
	H.clock += TextLeave.PAUSE_MS + 1
	send({ ev = "focus", id = id })
	local n = { name = "n", text = "n" }
	H.block.key(roster, n, H.cx)
	check("a late Other tap keeps the next n off New", ui.editing == nil and ui.sheet == nil)
	H.clock += TextLeave.PAUSE_MS + 1
	H.block.key(roster, n, H.cx)
	check("after the typing pause n opens New again", ui.sheet ~= nil and ui.sheet.kind == "new")
end

return Cases
