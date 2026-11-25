--!nonstrict
-- Run with: luau tests/native.test.luau
-- Native editing in the roster block (lib/native.luau, TextEdit.native,
-- TextEdit.cursor16, Reply.native): Tern's `edit` events reach the field that
-- takes the text, in characters, and run what a typed change runs.
local Native = require("../lib/native")
local Images = require("../lib/images")
local Pastes = require("../lib/pastes")
local Reply = require("../lib/reply")
local Search = require("../lib/search")
local TextEdit = require("../lib/textedit")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function edit(id: string, from: number, to: number, text: string, cursor: number, len: number): any
	return { ev = "edit", id = id, from = from, to = to, text = text, cursor = cursor, len = len }
end

local function typed(b, text: string)
	for _, cp in utf8.codes(text) do
		local char = utf8.char(cp)
		TextEdit.key(b, { name = char, text = char }, true)
	end
end

-- The props count UTF-16 units; the buffer counts characters.
do
	local b = { text = "a😀b c", cursor = 2 }
	check("cursor16 after an emoji is 3", TextEdit.cursor16(b) == 3, tostring(TextEdit.cursor16(b)))
	b.cursor, b.anchor = 5, 1
	check("cursor16 at the end", TextEdit.cursor16(b) == 6)
	check("anchor16 after a", TextEdit.anchor16(b) == 1)
	b.anchor = 2
	check("anchor16 past the emoji", TextEdit.anchor16(b) == 3)
	check("no anchor stays nil", TextEdit.anchor16({ text = "x", cursor = 0 }) == nil)
	check("a cursor past the end clamps", TextEdit.cursor16({ text = "ab", cursor = 9 }) == 2)
end

-- A click places the caret; typing then goes there.
do
	local b = { text = "", cursor = 0 }
	typed(b, "hello world")
	check("typing fills the buffer", b.text == "hello world" and b.cursor == 11)
	check("a caret move is moved", TextEdit.native(b, edit("f", 8, 8, "", 8, 11)) == "moved" and b.cursor == 8 and b.text == "hello world")
	typed(b, "Z")
	check("Z lands at the clicked point", b.text == "hello woZrld" and b.cursor == 9, b.text)
	-- ⇧← ⇧← then Q: one edit replaces the two characters before the caret.
	check("an edit over a range changes the text", TextEdit.native(b, edit("f", 7, 9, "Q", 8, 12)) == "changed")
	check("the two characters are replaced", b.text == "hello wQrld" and b.cursor == 8, b.text)
	check("the change is an undo step", TextEdit.key(b, { name = "z", meta = true }, true) == "changed" and b.text == "hello woZrld", b.text)
	check("a stale edit is ignored", TextEdit.native(b, edit("f", 0, 0, "X", 1, 99)) == nil and b.text == "hello woZrld")
	b.anchor = 2
	TextEdit.native(b, edit("f", 3, 3, "", 3, 12))
	check("native editing drops our own selection", b.anchor == nil and b.cursor == 3)
end

-- Emoji: UTF-16 offsets into UTF-8 text.
do
	local b = { text = "a😀b c", cursor = 5 }
	TextEdit.native(b, edit("f", 3, 3, "", 3, 6))
	check("the caret lands after the emoji", b.cursor == 2, tostring(b.cursor))
	typed(b, "Z")
	check("Z goes after the emoji", b.text == "a😀Zb c" and b.cursor == 3, b.text)
	TextEdit.native(b, edit("f", 1, 3, "", 1, 7))
	check("a selection over the emoji is deleted whole", b.text == "aZb c" and b.cursor == 1, b.text)
end

-- One line: a replaced selection with a line break gets a space.
do
	local b = { text = "abc", cursor = 3 }
	TextEdit.native(b, edit("f", 1, 2, "x\ny", 4, 3), true)
	check("single line turns a break into a space", b.text == "ax yc" and b.cursor == 4, b.text)
end

-- The reply draft: a change is `touched`; a caret move is not.
do
	local ui = { drafts = {}, gen = "g1", counter = 1 }
	local agent = { pane = 5, state = "idle", since = 100, cwd = "/w", session = 1 }
	local draft = Reply.draft(ui, agent, 1000)
	typed(draft.buf, "hello")
	draft.state = "failed"
	check("a caret move leaves the state", Reply.native(draft, edit("f", 2, 2, "", 2, 5)) == "moved" and draft.state == "failed")
	check("a change makes a plain draft again", Reply.native(draft, edit("f", 2, 3, "XY", 4, 5)) == "changed" and draft.state == "draft" and draft.buf.text == "heXYlo", draft.buf.text)
end

-- Native.event: the field that takes the text, and only it.
local function hooks(log)
	return {
		find_agent = function(list, pane)
			for _, a in list.agents do
				if a.pane == pane then return a end
			end
			return nil
		end,
		card_path = function(_, a) return "main.lanes.needs.a" .. a.pane end,
		check_editing = function() table.insert(log, "check") end,
		refilter = function() table.insert(log, "refilter") end,
		reveal_reply = function() table.insert(log, "reveal") end,
		queue_frame = function(_, reveals, focus) table.insert(log, "frame:" .. table.concat(reveals or {}, ",") .. ":" .. tostring(focus)) end,
		-- What roster.luau does: `attach` takes the buffer and draft it is given;
		-- `paste_image` (a paste key) finds the draft again through Reply.draft, as roster.luau does.
		attach = function(r, buf, draft, path)
			table.insert(log, "paste:" .. path)
			local token = Images.attach(buf, TextEdit.before(buf), path)
			if draft ~= nil then Reply.insert(draft, token) else TextEdit.insert(buf, token) end
		end,
		paste_token = function(r, buf, text)
			table.insert(log, "paste:text:" .. #text)
			return Pastes.attach(buf, text, 0, 1, "t")
		end,
		paste_image = function(r, key)
			table.insert(log, "paste:" .. key.text)
			local agent
			for _, a in r.list.agents do
				if a.pane == r.ui.editing then agent = a end
			end
			local draft = Reply.draft(r.ui, agent, sample.now)
			Reply.insert(draft, Images.attach(draft.buf, TextEdit.before(draft.buf), key.text))
			return true
		end,
	}
end

local function roster()
	return { ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, gen = "g1", counter = 1 }, list = sample.list }
end

-- The search field.
do
	local log = {}
	local r = roster()
	r.ui.search_open = true
	TextEdit.set(Search.buffer(r.ui), "ledger")
	local h = hooks(log)
	check("the search path is the row's field", Native.path(r, h) == Search.ROW)
	check("an edit of another node is ignored", not Native.event(r, edit("main.app.other", 0, 0, "", 0, 6), h))
	check("a caret move goes in", Native.event(r, edit(Search.ROW, 3, 3, "", 3, 6), h) and Search.buffer(r.ui).cursor == 3)
	check("a caret move filters nothing", table.find(log, "refilter") == nil)
	Native.event(r, edit(Search.ROW, 3, 3, "X\nY", 6, 6), h)
	check("an edit goes in as one line", Search.buffer(r.ui).text == "ledX Yger" and Search.buffer(r.ui).cursor == 6, Search.buffer(r.ui).text)
	check("a changed text filters again", table.find(log, "refilter") ~= nil)
	check("a stale edit is ignored by the field", not Native.event(r, edit(Search.ROW, 0, 0, "Q", 1, 3), h) and Search.buffer(r.ui).text == "ledX Yger")
end

-- The reply of the editing card.
do
	local log = {}
	local r = roster()
	local agent = sample.list.agents[2] -- 101: no dialog, takes a reply
	r.ui.editing = agent.pane
	local h = hooks(log)
	local draft = Reply.draft(r.ui, agent, sample.now)
	typed(draft.buf, "hello world")
	local path = Native.path(r, h)
	check("the reply path ends at its editor", path ~= nil and string.match(path, "%.reply%.editor$") ~= nil, tostring(path))
	check("an edit of a closed card's field is ignored", not Native.event(r, edit("main.lanes.needs.a999.reply.editor", 0, 0, "", 0, 11), h))
	check("a click moves the draft's cursor", Native.event(r, edit(path, 8, 8, "", 8, 11), h) and draft.buf.cursor == 8)
	TextEdit.key(draft.buf, { name = "Z", text = "Z" }, true)
	check("typing lands at the click", draft.buf.text == "hello woZrld", draft.buf.text)
	check("the reply is kept in view", table.find(log, "reveal") ~= nil)
	-- Paste of a copied image file over a selection: the selection goes, the image comes in.
	table.clear(log)
	check("an image path over a selection is an image paste", Native.event(r, edit(path, 0, 5, "/tmp/simul/a.png", 22, 12), h) and draft.buf.text == Images.ICON .. "#1 " .. " woZrld" and table.find(log, "paste:/tmp/simul/a.png") ~= nil, table.concat(log, " | ") .. " " .. draft.buf.text)
	-- Images: a token cut by a native edit is plain text again; decor follows the text.
	local Images = require("../lib/images")
	draft.buf.text, draft.buf.cursor, draft.buf.images = "see " .. Images.ICON .. "#1 now", 0, { "/tmp/x.png" }
	local before = Images.decor(draft.buf.text)
	check("the token is decorated", before ~= nil and before[1].from == 4 and before[1].to == 7)
	Native.event(r, edit(path, 4, 5, "", 4, 11), h)
	check("an edit through the token leaves plain text", draft.buf.text == "see #1 now" and Images.decor(draft.buf.text) == nil, draft.buf.text)
end

-- omp's prediction fills an empty reply (Reply.sync). An image path pasted over the whole text
-- leaves the image alone: the deletion and the token are one step, so the prediction does not
-- come back between them.
do
	local log = {}
	local r = roster()
	local agent = table.clone(sample.list.agents[2])
	agent.prediction = "run the tests"
	r.list = { agents = { agent } }
	r.ui.editing = agent.pane
	local h = hooks(log)
	local draft = Reply.draft(r.ui, agent, sample.now)
	check("the prediction fills the empty field", draft.buf.text == "run the tests" and draft.predicted == "run the tests", draft.buf.text)
	local path = Native.path(r, h)
	local pasted = "/tmp/simul/a.png"
	check("the edit goes in", Native.event(r, edit(path, 0, 13, pasted, #pasted, 13), h))
	check("only the image is left", draft.buf.text == Images.ICON .. "#1 ", draft.buf.text)
	local again = Reply.draft(r.ui, agent, sample.now)
	check("a later sync does not bring the prediction back", again.buf.text == Images.ICON .. "#1 " and again.predicted == nil, again.buf.text)
end

-- The new-agent sheet: the filter is one line, the message many.
do
	local log = {}
	local r = roster()
	r.ui.sheet = { kind = "new", sel = 3, cancel = false, step = 1, filter = { text = "led", cursor = 3 }, form = { cwd = "", prompt = { text = "", cursor = 0 } } }
	local h = hooks(log)
	local path = "main.app.new.body.prompt.editor"
	check("the sheet's path is the new field", Native.path(r, h) == path)
	Native.event(r, edit(path, 1, 1, "", 1, 3), h)
	check("a click moves the filter's caret", r.ui.sheet.filter.cursor == 1)
	Native.event(r, edit(path, 3, 3, "x", 4, 3), h)
	check("a changed filter selects the first row", r.ui.sheet.filter.text == "ledx" and r.ui.sheet.sel == 1, tostring(r.ui.sheet.sel))
	r.ui.sheet.step = 2
	Native.event(r, edit(path, 0, 0, "a\nb", 3, 0), h)
	check("the message takes a line break", r.ui.sheet.form.prompt.text == "a\nb" and r.ui.sheet.form.prompt.cursor == 3, r.ui.sheet.form.prompt.text)
	Native.event(r, edit(path, 1, 1, "", 1, 3), h)
	typed(r.ui.sheet.form.prompt, "Z")
	check("typing in the message goes to the click", r.ui.sheet.form.prompt.text == "aZ\nb", r.ui.sheet.form.prompt.text)
end

-- The settings sheet's fields.
do
	local log = {}
	local r = roster()
	local sheet = { kind = "settings", sel = 1, cancel = false, field = "quick", part = "label", edit = { label = { text = "yes", cursor = 3 }, prompt = { text = "go ahead", cursor = 8 } } }
	r.ui.sheet = sheet
	local h = hooks(log)
	local path = Native.path(r, h)
	check("the quick reply's field is the settings row's label", path ~= nil and string.match(path, "%.r%.label%.editor$") ~= nil, tostring(path))
	Native.event(r, edit(path, 1, 1, "", 1, 3), h)
	check("a click moves the label's caret", sheet.edit.label.cursor == 1 and sheet.edit.prompt.cursor == 8)
	sheet.part = "prompt"
	check("an edit for the other part is ignored", not Native.event(r, edit(path, 0, 0, "", 0, 3), h))
	Native.event(r, edit(Native.path(r, h), 2, 2, "", 2, 8), h)
	check("the prompt part takes its own edit", sheet.edit.prompt.cursor == 2)
	sheet.field, sheet.edit = nil, nil
	check("a sheet with no field has no path", Native.path(r, h) == nil)
	check("and takes no edit", not Native.event(r, edit("main.x", 0, 0, "", 0, 0), h))
	-- A project page's logo path (lib/v_page.luau).
	r.ui.sheet = nil
	r.ui.page = { name = "raven-kit" }
	check("a page with no edit has no path", Native.path(r, h) == nil)
	r.ui.page.edit = { title = { text = "Raven", cursor = 5 }, path = { text = "/a.png", cursor = 6 }, kind = "file" }
	check("opening the mark does not focus a text field", Native.path(r, h) == nil)
	r.ui.page.edit.field = "path"
	local Page = require("../lib/v_page")
	check("the page's logo field is its path", Native.path(r, h) == Page.PATH)
	check("the logo path takes an edit", Native.event(r, edit(Page.PATH, 2, 2, "", 2, 6), h) and r.ui.page.edit.path.cursor == 2)
	check("an edit for another field is ignored", not Native.event(r, edit("main.x", 0, 0, "", 0, 6), h))
	r.ui.page.edit.field = "title"
	check("the title takes native edits at its own path", Native.path(r, h) == Page.TITLE
		and Native.event(r, edit(Page.TITLE, 0, 5, "Bird", 4, 5), h) and r.ui.page.edit.title.text == "Bird" and r.ui.page.edit.path.text == "/a.png")
	check("a stale logo edit cannot change the title", not Native.event(r, edit(Page.PATH, 0, 4, "", 0, 4), h))
	r.ui.page.edit.saving = "queued"
	check("a delayed native event cannot replace the name during Save",
		not Native.event(r, edit(Page.TITLE, 0, 4, "Lost", 4, 4), h) and r.ui.page.edit.title.text == "Bird")
	r.ui.page = nil
end

check("nothing that is not an edit goes in", not Native.event(roster(), { ev = "focus", id = "x" }, hooks({})))
check("a malformed event is ignored", not Native.event(roster(), { ev = "edit" }, hooks({})))

if failures > 0 then
	error(failures .. " check(s) failed")
end
