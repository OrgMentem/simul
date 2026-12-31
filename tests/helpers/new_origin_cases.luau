--!nonstrict
-- The new-agent form goes back where it opened from (lib/new_agent.luau
-- `origin`, `leaves`, `restore`): the real roster's acts, from the tap that
-- opens the form to ‹, ⌫, Esc and a start, through the form's exit and the
-- render that puts the page or layer back.
local H = require("./focus_runtime")
local Route = require("../../lib/route")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Sheets = require("../../lib/v_sheets")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok new origin: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local r = R.init(H.cx, nil)
	local list = copy(sample.list)
	list.at = os.time()
	local ui = r.ui
	local function tap(act, value) R.perform(r, act, value, nil, nil) end
	-- The form's exit ends (the timers it set run) and the window renders.
	local mark = 0
	local function settle()
		local due = {}
		for i = mark + 1, #H.timers do table.insert(due, H.timers[i]) end
		mark = #H.timers
		for _, t in due do t.fn() end
		R.render(r, R.ctx(r))
	end
	local function open_on_page()
		settle()
		ui.view, ui.sheet = "projects", nil
		local page = { name = "papyrus" }
		ui.page = page
		tap("new-here", "/work/papyrus")
		return page
	end

	-- The list scrolls locally: no event cancels a late reveal. After each
	-- draw a wheel or swipe can already have moved away from the cursor.
	do
		local fake = require("./fake_ui")
		local function placements(since)
			local rows = {}
			for i = since + 1, #H.frames do
				for _, op in H.frames[i] do
					if op[1] == "reveal" then
						local row = string.match(op[2], "^main%.app%.new%.body%.cols%d+%.rail%.row(%d+)$")
						if row then
							table.insert(rows, row)
						elseif #rows > 0 or string.match(op[2], "^main%.app%.new%.") then
							table.insert(rows, op[2])
						end
					end
				end
			end
			return table.concat(rows, ",")
		end
		local function stays_put(when)
			local drawn = #H.frames
			settle() -- the animation or resize ends
			H.block.view(r, r.cx)
			settle() -- any frame it queued goes out
			check("scrolling during " .. when .. " keeps your place", placements(drawn) == "")
		end

		local function first_selected()
			local tree = H.block.view(r, H.cx).main
			local grid = fake.by_class(tree, "ar-naf-grid")[1]
			return fake.has_class(grid.c[1], "is-cursor")
		end
		local function scroll_path()
			local tree = H.block.view(r, H.cx).main
			return fake.event_id(tree, fake.by_class(tree, "ar-naf-grid")[1], "main")
		end
		local before = #H.frames
		tap("sheet-new")
		H.block.view(r, H.cx)
		check("opening before the projects arrive sends no scroll command", placements(before) == "")
		R.adopt(r, list, os.time())
		check("the first projects arrive with the first selected and no scroll command", first_selected() and placements(before) == "")
		stays_put("loading")
		tap("sheet-cancel")
		settle()

		before = #H.frames
		tap("sheet-new")
		check("the list opens on the first project without a scroll command", first_selected() and placements(before) == "")
		stays_put("opening")
		local previous = scroll_path()
		tap("sheet-cancel")
		check("the exit keeps the list where you left it", scroll_path() == previous)
		tap("sheet-new")
		local reopened = scroll_path()
		check("a quick reopen starts a fresh list without a scroll command",
			reopened ~= previous and first_selected() and placements(before) == "")
		stays_put("a quick reopen")
		check("the old exit does not reset the new list", scroll_path() == reopened)
		-- A roster refresh queued a reveal before the user pressed Down.
		local card = list.agents[1]
		R.frame(r, { require("../../lib/contracts").path_card(card.lane, card.pane) }, nil)
		local arrow = #H.frames
		H.block.key(r, { name = "down" }, H.cx)
		H.block.view(r, H.cx)
		check("an arrow brings the next project into view with the key",
			placements(arrow) == "2" and H.frames[arrow + 1][1][2] == reopened .. ".row2")
		-- Shorten the window before any timers from the key have run.
		before = #H.frames
		local short = table.clone(H.cx)
		short.rows = 22
		H.block.resize(r, short.cols, short.rows, short)
		H.block.view(r, short)
		check("a shorter window keeps the keyboard choice in sight", placements(before) == "2")
		stays_put("a resize after an arrow")
		check("the hidden roster does not replace either reveal", placements(arrow) == "2,2")

		local phone = table.clone(H.cx)
		phone.cols, phone.rows = 45, 48
		before = #H.frames
		H.block.resize(r, phone.cols, phone.rows, phone)
		H.block.view(r, phone)
		check("a reflow to portrait keeps the keyboard choice in sight", placements(before) == "2")
		stays_put("a turn to portrait")
		before = #H.frames
		H.block.resize(r, short.cols, short.rows, short)
		H.block.view(r, short)
		check("a reflow to landscape also shows the keyboard choice", placements(before) == "2")
		stays_put("a turn to landscape")
		-- The project would sort first now: the open list moves no card.
		local sheet = ui.sheet
		local picked = sheet.sel_mark.cwd
		local function order()
			local cwds = {}
			for _, p in require("../../lib/new_agent").rows(R.ctx(r), sheet.filter.text) do table.insert(cwds, p.cwd) end
			return table.concat(cwds, " ")
		end
		local shown = order()
		sheet.first = picked
		before = #H.frames
		H.block.resize(r, phone.cols, phone.rows, phone)
		H.block.view(r, phone)
		check("a new rank moves no card of the open list", order() == shown and placements(before) == "2" and sheet.sel_mark.cwd == picked)
		sheet.first = nil
		H.block.resize(r, short.cols, short.rows, short)
		H.block.view(r, short)
		-- A search ends the hold. Its end shows the first card of the new
		-- order, not the project that was first before.
		H.block.key(r, { name = "up" }, short)
		H.block.view(r, short)
		H.block.key(r, { name = "z", text = "z" }, short)
		H.block.key(r, { name = "z", text = "z" }, short)
		H.block.view(r, short)
		sheet.first = picked
		before = #H.frames
		H.block.key(r, { name = "escape" }, short)
		H.block.view(r, short)
		check("clearing a search shows the first card", ui.sheet == sheet and placements(before) == "1"
			and sheet.sel == 1 and sheet.sel_mark.cwd == picked and order() ~= shown)
		stays_put("clearing a search")
		sheet.first = nil
		before = #H.frames
		H.block.key(r, { name = "p", text = "p" }, short)
		H.block.view(r, short)
		check("filtering shows the first match with the results", placements(before) == "1")
		stays_put("filtering")
		before = #H.frames
		H.block.event(r, { ev = "edit", id = Sheets.field_path(ui.sheet), from = 0, to = 1, text = "", cursor = 0, len = 1 }, short)
		H.block.view(r, short)
		check("a native edit shows the first match with the results", placements(before) == "1")
		stays_put("a native edit")
		before = #H.frames
		H.block.resize(r, phone.cols, phone.rows, phone)
		H.block.view(r, phone)
		H.block.resize(r, short.cols, short.rows, short)
		H.block.view(r, short)
		check("switching clients does not take a scrolled list back to the first project", placements(before) == "")
		stays_put("a handoff")

		-- The message has a field reveal waiting when Back replaces it
		-- with the search. Tern keeps only the last reveal before layout.
		tap("new-pick", "/work/papyrus")
		H.block.view(r, short)
		H.block.resize(r, H.cx.cols, H.cx.rows, H.cx)
		H.block.view(r, H.cx)
		before = #H.frames
		H.block.event(r, { ev = "action", act = "new-back", id = "main.app.new.body.prompt.back" }, H.cx)
		H.block.view(r, H.cx)
		settle()
		check("Back shows the picked project, not the old message field",
			ui.sheet.step == 1 and placements(before) == tostring(ui.sheet.sel), placements(before))
		stays_put("Back")
		tap("sheet-cancel")
		settle()
	end

	-- A project page's start: ‹ leaves the form and the page is back once
	-- the form has slid away.
	local page = open_on_page()
	check("the form opens at step 2 over the page", ui.sheet ~= nil and ui.sheet.kind == "new" and Route.extra(ui.sheet).step == 2 and ui.page == nil)
	tap("new-back")
	check("back leaves the form, which slides away over no page", ui.sheet == nil and ui.leaving ~= nil and ui.page == nil)
	settle()
	check("the page it opened from is back after the exit", ui.leaving == nil and ui.page == page)

	-- ⌫ on an empty message does what ‹ does.
	page = open_on_page()
	local sheet = ui.sheet
	TextEdit.set(Route.extra(sheet).form.prompt, "")
	tap("new-backspace")
	settle()
	check("a fresh backspace on an empty message leaves too", ui.sheet == nil and ui.page == page)

	-- A message you typed goes with ‹ to the project list, as before.
	open_on_page()
	sheet = ui.sheet
	TextEdit.set(Route.extra(sheet).form.prompt, "fix the build")
	tap("new-back")
	check("back with a typed message shows the project list and keeps it", ui.sheet == sheet and Route.extra(sheet).step == 1 and Route.extra(sheet).form.prompt.text == "fix the build")
	tap("new-pick", "/work/papyrus")
	TextEdit.set(Route.extra(sheet).form.prompt, "")
	tap("new-back")
	check("from a project list it reached, back keeps to that list", ui.sheet == sheet and Route.extra(sheet).step == 1)
	tap("sheet-cancel")
	settle()

	-- A sheet opened during the exit keeps the screen: no page behind it.
	open_on_page()
	tap("new-back")
	tap("sheet-keys")
	settle()
	check("a sheet opened during the exit brings no page back", ui.sheet ~= nil and ui.sheet.kind == "keys" and ui.page == nil)
	ui.sheet = nil
	open_on_page()
	tap("new-back")
	tap("sheet-keys")
	tap("sheet-cancel")
	settle()
	check("a sheet opened and closed during the exit brings no page back either", ui.sheet == nil and ui.page == nil)

	-- The view menu's layer sheet comes back.
	ui.page, ui.layer_edit = nil, "health"
	tap("new-here", "/work/papyrus")
	check("the layer sheet closes under the form", ui.layer_edit == nil and ui.sheet ~= nil)
	tap("sheet-cancel")
	settle()
	check("Esc puts the layer sheet back", ui.sheet == nil and ui.layer_edit == "health")
	ui.layer_edit = nil

	-- A start puts back no page: the new agent's card drops in on the
	-- projects view.
	open_on_page()
	sheet = ui.sheet
	TextEdit.set(Route.extra(sheet).form.prompt, "fix the build")
	tap("sheet-do")
	local id = Route.extra(sheet).pending
	check("the start is on its way", id ~= nil)
	R.absorb(r, id, { status = "done", detail = "77", gen = "window", at = os.time() })
	settle()
	check("a start closes the form to the projects view, not the page", ui.sheet == nil and ui.page == nil)

	-- The launcher's form (step 1 first): ‹ is still its project list, and
	-- Esc still puts back what it closed.
	ui.page = { name = "papyrus" }
	page = ui.page
	tap("sheet-new")
	sheet = ui.sheet
	tap("new-pick", "/work/papyrus")
	check("the launcher's form reaches step 2", Route.extra(sheet).step == 2)
	tap("new-back")
	check("its back is the project list", ui.sheet == sheet and Route.extra(sheet).step == 1)
	tap("sheet-cancel")
	settle()
	check("its Esc puts the page back", ui.sheet == nil and ui.page == page)

	-- `n` in the projects view: with the cursor line out of sight it opens
	-- the project list, that line's project first; once the line shows, the
	-- form opens at that project's message.
	ui.page, ui.sheet, ui.leaving, ui.view = nil, nil, nil, "projects"
	ui.cursor_file, ui.cursor_keys = "layer:health:/work/papyrus", nil
	tap("new-here")
	sheet = ui.sheet
	check("n on a hidden line opens the project list", sheet ~= nil and sheet.kind == "new" and Route.extra(sheet).step == 1 and Route.extra(sheet).first == "/work/papyrus")
	tap("sheet-cancel")
	settle()
	ui.cursor_file, ui.cursor_keys = "layer:health:/work/papyrus", true
	tap("new-here")
	sheet = ui.sheet
	check("n on a shown line opens the message in its project", sheet ~= nil and Route.extra(sheet).step == 2 and Route.extra(sheet).form.cwd == "/work/papyrus")
	tap("sheet-cancel")
	settle()

	-- A line in a checkout that is not the project's primary folder: the
	-- list still leads with that project, at its primary folder.
	local moved = copy(sample.list)
	moved.at = os.time()
	for _, agent in moved.agents do
		if agent.pane == 110 then agent.cwd = "/work/papyrus-wt" end
	end
	R.adopt(r, moved, os.time())
	r.settings.primary = { papyrus = "/work/papyrus-wt" }
	ui.cursor_file, ui.cursor_keys = "layer:health:/work/papyrus", nil
	tap("new-here")
	sheet = ui.sheet
	check("n on a hidden line in another checkout leads with its project", sheet ~= nil and Route.extra(sheet).step == 1 and Route.extra(sheet).first == "/work/papyrus-wt")
	tap("sheet-cancel")
	settle()
	r.settings.primary = nil

	-- `N older ›` on the form's past sessions: the session explorer over the
	-- form, on the first session the form does not list; esc comes back to
	-- the form as it was; a resume there, or on one of the form's lines,
	-- takes the typed message with it and closes the form.
	local fresh_list = copy(sample.list)
	fresh_list.at = os.time()
	R.adopt(r, fresh_list, os.time())
	local Past = require("../../lib/past")
	local now = os.time()
	local sessions = {}
	for i = 1, 5 do
		table.insert(sessions, { file = "/s/-work-papyrus/s" .. i .. ".jsonl", title = if i == 2 then "zebra notes" else "session " .. i, at = now - i * 60 })
	end
	Past.set({ ["/work/papyrus"] = sessions })
	local function resumes()
		local out = {}
		for _, record in r.outbox do
			if record.act == "resume" then table.insert(out, record) end
		end
		return out
	end
	-- A Find query that matches one of the folder's sessions narrows neither
	-- the form's lines nor the explorer they open.
	local Search = require("../../lib/search")
	TextEdit.set(Search.buffer(ui), "zebra")
	R.refilter(r)
	ui.page, ui.sheet, ui.leaving, ui.view = nil, nil, nil, "projects"
	tap("new-here", "/work/papyrus")
	sheet = ui.sheet
	TextEdit.set(Route.extra(sheet).form.prompt, "  and now the tests  ")
	local Fake = require("./fake_ui")
	check("the form offers the older sessions", string.find(Fake.text(R.render(r, R.ctx(r))), "2 older", 1, true) ~= nil)
	tap("new-older", "3")
	local explorer = ui.sheet
	check("older opens the explorer over the form, on the fourth session of the whole history", explorer ~= nil and explorer.kind == "sessions" and Route.extra(explorer).back == sheet
		and #require("../../lib/v_sessions").list(R.ctx(r), explorer) == 5 and explorer.sel == 4)
	tap("sheet-cancel")
	check("esc in the explorer is back on the form with the message", ui.sheet == sheet and ui.leaving == nil and Route.extra(sheet).form.prompt.text == "  and now the tests  ")
	TextEdit.set(Search.buffer(ui), "")
	R.refilter(r)
	tap("new-older", "3")
	tap("sheet-move", nil)
	tap("sheet-change")
	local sent = resumes()
	check("a resume there takes the trimmed message to that session", #sent == 1 and sent[1].payload.file == sessions[5].file and sent[1].payload.text == "and now the tests", H.tern.json.encode(sent))
	check("the form stays until the window answers", ui.sheet == sheet and Route.extra(sheet).pending == sent[1].id)
	tap("new-resume", sessions[1].file)
	check("and sends no second resume", #resumes() == 1)
	R.absorb(r, sent[1].id, { status = "done", detail = "77", gen = "window", at = os.time() })
	check("then closes too", ui.sheet == nil and ui.leaving == sheet)
	settle()
	check("the form's origin does not come back", ui.sheet == nil and ui.page == nil)

	tap("new-here", "/work/papyrus")
	sheet = ui.sheet
	TextEdit.set(Route.extra(sheet).form.prompt, "look at the flaky test")
	tap("new-resume", sessions[2].file)
	sent = resumes()
	check("a line of the form takes the message too", #sent == 1 and sent[1].payload.file == sessions[2].file and sent[1].payload.text == "look at the flaky test", H.tern.json.encode(sent))
	sheet = ui.sheet
	R.absorb(r, sent[1].id, { status = "refused", detail = "it waited too long", gen = "window", at = os.time() })
	check("a refused resume leaves the message in the form, with why", ui.sheet == sheet and Route.extra(sheet).pending == nil
		and Route.extra(sheet).error == "it waited too long" and Route.extra(sheet).form.prompt.text == "look at the flaky test")
	tap("sheet-cancel")
	settle()
	tap("new-here", "/work/papyrus")
	TextEdit.set(Route.extra(ui.sheet).form.prompt, "   ")
	tap("new-resume", sessions[3].file)
	sent = resumes()
	check("a blank message sends no text", #sent == 1 and sent[1].payload.text == nil)
	settle()

	-- A resume the roster cannot ask for (a stale list) keeps the form and
	-- its message.
	tap("new-here", "/work/papyrus")
	sheet = ui.sheet
	TextEdit.set(Route.extra(sheet).form.prompt, "keep this")
	tap("new-resume", "/sessions/claimed-since-the-render.jsonl")
	check("a line whose session left the list resumes nothing", #resumes() == 1 and ui.sheet == sheet and Route.extra(sheet).form.prompt.text == "keep this")
	local at = r.list.at
	r.list.at = os.time() - 3600
	tap("new-resume", sessions[1].file)
	check("a refused resume keeps the form and its message", #resumes() == 1 and ui.sheet == sheet and ui.leaving == nil and Route.extra(sheet).form.prompt.text == "keep this")
	tap("new-older", "0")
	tap("sheet-change")
	check("a refused resume in the explorer goes back to the form", #resumes() == 1 and ui.sheet == sheet and Route.extra(sheet).form.prompt.text == "keep this")
	r.list.at = at
	tap("sheet-cancel")
	settle()
	Past.set({})

	-- A start that fails with no form for it (Esc, ×, a reload) gives the
	-- message back: the clipboard, and the toast says so.
	local copied, said = nil, nil
	local copy_was, toast_was = (H.cx :: any).copy, H.cx.toast
	;(H.cx :: any).copy = function(_self, text) copied = text end
	H.cx.toast = function(_self, _level, _title, body) said = body end
	local function start_then_leave(message)
		ui.sheet, ui.leaving, ui.page = nil, nil, nil
		tap("new-here", "/work/papyrus")
		local form = ui.sheet
		TextEdit.set(Route.extra(form).form.prompt, message)
		tap("sheet-do")
		local started = Route.extra(form).pending
		tap("sheet-cancel")
		settle()
		copied, said = nil, nil
		return started
	end
	local failed = { status = "failed", detail = "no folder", gen = "window", at = os.time() }
	R.absorb(r, start_then_leave("a long first message"), failed)
	check("a start that fails after Esc puts the message on the clipboard", copied == "a long first message" and said == "no folder. Your message is on the clipboard.", tostring(copied) .. " / " .. tostring(said))

	local kept = start_then_leave("kept over a reload")
	R.flush(r)
	table.clear(r.outbox)
	local stored = nil
	for _, value in H.values do
		if type(value) == "table" and type(value.records) == "table" then stored = value end
	end
	check("the start's record is stored", stored ~= nil and #stored.records > 0)
	R.adopt_outbox(r)
	R.absorb(r, kept, failed)
	check("a start that fails after a reload gives the message back", copied == "kept over a reload", tostring(copied))

	-- A message too long for the outbox waits in a file (lib/spill.luau).
	local long = string.rep("a line of a long prompt ", 600) .. "end"
	R.absorb(r, start_then_leave(long), failed)
	check("a long first message comes back too", copied == long, tostring(copied and #copied))

	-- A run's prompt and terminal show on the Mac: only a phone needs the words.
	local function ran(op: string, touch: boolean): string?
		local id = "run-" .. op .. tostring(touch)
		r.ui.notice, r.ui.return_touch = nil, touch
		table.insert(r.outbox, { id = id, gen = r.ui.gen, act = "run", at = os.time(), payload = { op = op, cwd = "/work" } })
		R.absorb(r, id, { status = "done", gen = "window", at = os.time() })
		return if r.ui.notice ~= nil then r.ui.notice.text else nil
	end
	check("a phone hears where a run's prompt and terminal are", ran("add", true) == "Type the command on the Mac" and ran("log", true) == "Opened on the Mac")
	check("the Mac and a stop say nothing", ran("add", false) == nil and ran("stop", true) == nil)
	r.ui.notice, r.ui.return_touch = nil, nil

	local raise = (H.cx :: any).copy
	;(H.cx :: any).copy = function() error("no clipboard") end
	R.absorb(r, start_then_leave("nowhere to go"), failed)
	check("a toast does not claim a copy that raised", said == "no folder", tostring(said))
	;(H.cx :: any).copy = raise

	-- No answer at all after a reload: the agent may have opened.
	local title = nil
	H.cx.toast = function(_self, _level, head, body) title, said = head, body end
	local silent = start_then_leave("did it open")
	for _, record in r.outbox do
		if record.id == silent then record.gen, record.at = "before", os.time() - 3600 end
	end
	R.flush(r)
	R.acks(r, os.time())
	check("a lost answer is worded as unknown", title == "Simul does not know if the new agent opened" and copied == "did it open"
		and said == "Simul reloaded before the answer came. Look for the agent before you try again. Your message is on the clipboard.", tostring(title) .. " / " .. tostring(said))

	-- A reload with the form open: it waits on the same start again.
	local ViewState = require("../../lib/view_state")
	ui.sheet, ui.leaving, ui.page = nil, nil, nil
	table.clear(r.outbox)
	tap("new-here", "/work/papyrus")
	TextEdit.set(Route.extra(ui.sheet).form.prompt, "in the form")
	tap("sheet-do")
	local waiting = Route.extra(ui.sheet).pending
	R.flush(r)
	local saved = ViewState.dump(ui, nil, nil, nil)
	table.clear(r.outbox)
	ui.sheet = nil
	ViewState.restore(saved, ui, nil)
	R.adopt_outbox(r)
	tap("sheet-do")
	check("the restored form cannot send twice", Route.extra(ui.sheet).pending == waiting and #r.outbox == 1, tostring(#r.outbox))
	copied = nil
	R.absorb(r, waiting, failed)
	check("its failure shows in the form and leaves the clipboard alone", Route.extra(ui.sheet).pending == nil and Route.extra(ui.sheet).error == "no folder" and copied == nil, tostring(copied))
	-- A reload before the window answers a resume keeps its record and the
	-- form's wait for it.
	ui.sheet, ui.leaving, ui.page = nil, nil, nil
	table.clear(r.outbox)
	Past.set({ ["/work/papyrus"] = sessions })
	tap("new-here", "/work/papyrus")
	TextEdit.set(Route.extra(ui.sheet).form.prompt, "with the session")
	tap("new-resume", sessions[4].file)
	local resumed = Route.extra(ui.sheet).pending
	R.flush(r)
	saved = ViewState.dump(ui, nil, nil, nil)
	table.clear(r.outbox)
	ui.sheet = nil
	ViewState.restore(saved, ui, nil)
	R.adopt_outbox(r)
	check("a reload keeps a resume and its message", resumed ~= nil and Route.extra(ui.sheet).pending == resumed
		and #r.outbox == 1 and r.outbox[1].payload.text == "with the session", tostring(#r.outbox))

	-- No answer, and the form was left: the message goes to the clipboard.
	ui.sheet = nil
	copied = nil
	r.outbox[1].gen, r.outbox[1].at = "before", os.time() - 3600
	R.flush(r)
	R.acks(r, os.time())
	check("a lost resume gives the message back", copied == "with the session"
		and title == "Simul does not know if the session resumed", tostring(copied) .. " / " .. tostring(title))

	-- A long message waits in a file, and is kept and given back the same.
	table.clear(r.outbox)
	ui.resumes = {}
	Past.release(sessions[5].file)
	tap("new-here", "/work/papyrus")
	TextEdit.set(Route.extra(ui.sheet).form.prompt, long)
	tap("new-resume", sessions[5].file)
	resumed = Route.extra(ui.sheet).pending
	R.flush(r)
	check("the long message is in a file", r.outbox[1].payload.spill ~= nil and r.outbox[1].payload.text == nil)
	saved = ViewState.dump(ui, nil, nil, nil)
	table.clear(r.outbox)
	ui.sheet = nil
	ViewState.restore(saved, ui, nil)
	R.adopt_outbox(r)
	check("a reload keeps a long resume", Route.extra(ui.sheet).pending == resumed and #r.outbox == 1)
	ui.sheet = nil
	copied = nil
	r.outbox[1].gen, r.outbox[1].at = "before", os.time() - 3600
	R.flush(r)
	R.acks(r, os.time())
	check("a lost long resume gives the message back", copied == long, tostring(copied and #copied))

	-- No window answers: the form takes your typing again, and a late
	-- answer closes it only as you left it.
	local function time_out(file, message)
		ui.sheet, ui.leaving, ui.page = nil, nil, nil
		table.clear(r.outbox)
		ui.resumes = {}
		Past.release(file)
		tap("new-here", "/work/papyrus")
		local form = ui.sheet
		TextEdit.set(Route.extra(form).form.prompt, message)
		tap("new-resume", file)
		local id = Route.extra(form).pending
		R.resumes(r, os.time() + 3600)
		return form, id
	end
	local done = { status = "done", detail = "77", gen = "window", at = os.time() }
	local form, late = time_out(sessions[1].file, "no window")
	check("a resume with no answer unlocks the form", late ~= nil and Route.extra(form).pending == nil
		and Route.extra(form).error == "The session did not resume" and Route.extra(form).form.prompt.text == "no window")
	local Fake = require("./fake_ui")
	local function shown() return Fake.text(R.render(r, R.ctx(r))) end
	local said = shown()
	check("a resume's error does not speak of a new agent", string.find(said, "The session did not resume", 1, true) ~= nil
		and string.find(said, "Could not open the new agent", 1, true) == nil)
	R.absorb(r, late, done)
	check("a late answer closes the form you left as it was", ui.sheet == nil)
	settle()
	form, late = time_out(sessions[2].file, "first words")
	TextEdit.set(Route.extra(form).form.prompt, "other words")
	R.absorb(r, late, done)
	check("a late answer keeps the form you changed", ui.sheet == form and Route.extra(form).form.prompt.text == "other words"
		and Route.extra(form).error == "The session opened with your earlier message")
	check("and sends nothing again", #r.outbox == 0)
	tap("sheet-do")
	R.absorb(r, Route.extra(form).pending, { status = "failed", detail = "no folder", gen = "window", at = os.time() })
	check("a start's error still names the new agent", string.find(shown(), "Could not open the new agent: no folder", 1, true) ~= nil)

	-- The session explorer over the unlocked form hides neither answer.
	form, late = time_out(sessions[3].file, "same words")
	tap("new-older", "0")
	check("the explorer is over the form", ui.sheet ~= form and Route.extra(ui.sheet).back == form)
	R.absorb(r, late, done)
	check("a late answer under the explorer closes both", ui.sheet == nil and ui.leaving == form)
	settle()

	-- An old refusal is silent while a second send is out.
	form, late = time_out(sessions[4].file, "again")
	tap("new-resume", sessions[5].file)
	local second = Route.extra(form).pending
	R.absorb(r, late, { status = "refused", detail = "it waited too long", gen = "window", at = os.time() })
	check("a late refusal says nothing over a second send", second ~= nil and Route.extra(form).pending == second
		and Route.extra(form).error == nil, tostring(Route.extra(form).error))

	-- A lost message file: still say that the outcome is not known.
	ui.sheet, ui.leaving, ui.page, ui.resumes = nil, nil, nil, {}
	table.clear(r.outbox)
	Past.release(sessions[1].file)
	tap("new-here", "/work/papyrus")
	TextEdit.set(Route.extra(ui.sheet).form.prompt, long)
	tap("new-resume", sessions[1].file)
	ui.sheet = nil
	r.outbox[1].payload.spill.bytes += 1
	r.outbox[1].gen, r.outbox[1].at = "before", os.time() - 3600
	title, copied = nil, nil
	R.flush(r)
	R.acks(r, os.time())
	check("a lost message with no file still shows the toast", title == "Simul does not know if the session resumed"
		and copied == nil, tostring(title))
	-- The form takes no text while its start runs: it closes with what it sent.
	ui.sheet, ui.leaving, ui.page = nil, nil, nil
	table.clear(r.outbox)
	tap("new-here", "/work/papyrus")
	local open = Route.extra(ui.sheet)
	local function letters(text)
		for c in string.gmatch(text, ".") do H.block.key(r, { name = c, text = c }, H.cx) end
	end
	letters("fix it")
	tap("sheet-do")
	check("the start is on its way", open.pending ~= nil and r.outbox[#r.outbox].payload.prompt == "fix it")
	letters(" and test")
	H.block.key(r, { name = "paste", text = string.rep("a long line\n", 60) }, H.cx)
	H.block.event(r, { ev = "edit", id = Sheets.field_path(ui.sheet), from = 0, to = 0, len = 6, text = "x", cursor = 1 }, H.cx)
	check("the form takes no more text", open.form.prompt.text == "fix it", open.form.prompt.text)
	R.absorb(r, open.pending, { status = "refused", detail = "no such directory", gen = "window", at = os.time() })
	letters(" now")
	check("and takes it again after a refusal", open.pending == nil and open.form.prompt.text == "fix it now", open.form.prompt.text)

	ui.sheet = nil
	Past.set({})

	;(H.cx :: any).copy, H.cx.toast = copy_was, toast_was

	-- A form closed without a start keeps its message, project and options
	-- (lib/new_kept.luau); the next one has them again.
	ui.sheet, ui.leaving, ui.page, ui.new_kept, ui.view = nil, nil, nil, nil, "projects"
	table.clear(r.outbox)
	local function form() return Route.extra(ui.sheet) end
	local function type_in(cwd, text)
		tap("sheet-new", cwd)
		TextEdit.set(form().form.prompt, text)
	end
	type_in("/work/papyrus", "a long first message")
	form().options.worktree = true
	tap("sheet-cancel") -- Esc and a click outside
	settle()
	check("Esc keeps the message", ui.sheet == nil and #ui.new_kept == 1)
	local buf = ui.new_kept[1].prompt
	TextEdit.insert(buf, "x")
	TextEdit.key(buf, { name = "backspace" }, false)
	check("typing makes a history", buf.undo ~= nil)
	tap("sheet-new")
	tap("sheet-cancel")
	settle()
	tap("sheet-new")
	TextEdit.key(form().form.prompt, { name = "s", text = "s" }, false)
	check("what you type after it came back is a step of its own", form().form.prompt.undo ~= nil and #form().form.prompt.undo == 1)
	TextEdit.key(form().form.prompt, { name = "backspace" }, false)
	tap("sheet-cancel")
	settle()
	check("a kept message has no history", ui.new_kept[1].prompt.undo == nil and ui.new_kept[1].prompt.redo == nil and ui.new_kept[1].prompt.text == "a long first message")
	tap("sheet-new", "/work/other")
	check("New agent on another project opens empty", form().form.cwd == "/work/other" and form().form.prompt.text == "")
	tap("sheet-cancel")
	settle()
	check("an empty form keeps nothing and drops nothing", #ui.new_kept == 1)
	-- A reload in between.
	local again: any = { drafts = {}, cursor = {}, lane = "needs", view = "projects" }
	ViewState.restore(copy(ViewState.dump(ui, nil, nil, nil)), again, nil)
	check("a reload keeps it", again.new_kept ~= nil and again.new_kept[1].prompt.text == "a long first message" and again.new_kept[1].cwd == "/work/papyrus")
	ui.new_kept = again.new_kept
	tap("sheet-new")
	check("the next New agent has the message, the project and the options", form().step == 2 and form().form.cwd == "/work/papyrus"
		and form().form.prompt.text == "a long first message" and form().options.worktree == true and ui.new_kept == nil)
	tap("new-back")
	check("its back is the project list, with the message", ui.sheet ~= nil and form().step == 1 and form().form.prompt.text == "a long first message")
	tap("sheet-cancel")
	settle()
	tap("sheet-new", "/work/papyrus")
	check("New agent on its project has it too", form().form.prompt.text == "a long first message")
	tap("sheet-keys")
	check("another sheet over the form keeps it", ui.sheet.kind == "keys" and #ui.new_kept == 1)
	ui.sheet = nil
	tap("sheet-new")
	tap("new-clear")
	check("the × empties the field and the form stays", form().step == 2 and form().form.prompt.text == "")
	tap("sheet-cancel")
	settle()
	check("a cleared message does not come back", ui.new_kept == nil)

	-- A start clears it, also when the form closes before the answer.
	type_in("/work/papyrus", "start me")
	tap("sheet-do")
	local started = form().pending
	tap("new-clear")
	check("the × waits while the start runs", form().form.prompt.text == "start me")
	tap("sheet-cancel")
	settle()
	check("a form whose start is on its way keeps nothing", ui.new_kept == nil)
	local save, saves = (H.cx :: any).save, 0
	;(H.cx :: any).save = function(...) saves += 1; return save(...) end
	R.absorb(r, started, { status = "failed", gen = "window", at = os.time(), detail = "no folder" })
	check("its message is saved before the record goes", saves > 0)
	;(H.cx :: any).save = save
	check("the start failed after the form closed: its message is kept", #ui.new_kept == 1 and ui.new_kept[1].prompt.text == "start me")
	tap("sheet-new")
	check("and opens on its project", form().step == 2 and form().form.cwd == "/work/papyrus" and form().form.prompt.text == "start me")
	table.clear(r.outbox)
	tap("sheet-do")
	R.absorb(r, form().pending, { status = "failed", gen = "window", at = os.time(), detail = "no" })
	check("a failed start in the open form keeps its message there", form().form.prompt.text == "start me" and form().error == "no" and ui.new_kept == nil)
	tap("sheet-do")
	R.absorb(r, form().pending, { status = "done", gen = "window", at = os.time(), detail = "78" })
	settle()
	check("a start leaves nothing behind", ui.sheet == nil and ui.new_kept == nil)

	-- A failed start has the resolved folder, not the name you typed.
	-- Supply a readable policy: the harness cannot resolve a missing file's link.
	local Store = require("../../lib/spheres_file")
	local registry = assert(Store.paths(H.tern.getenv, H.tern.fs)).spheres_file
	local previous = H.files[registry]
	H.files[registry] = [[{"version":2,"spheres":[{"name":"work","projects_folder":"/work"}]}]]
	Store.forget()
	local external = "/tmp/elsewhere/Client Site"
	tap("sheet-new")
	tap("new-project")
	TextEdit.set(form().filter, external)
	tap("new-next")
	check("an absolute new project path overrides the sphere folder", form().step == 2 and form().form.cwd == external)
	TextEdit.set(form().form.prompt, "write the tests")
	tap("sheet-do")
	local project = assert(form().pending)
	tap("sheet-cancel")
	settle()
	R.absorb(r, project, failed)
	ViewState.restore(copy(ViewState.dump(ui, nil, nil, nil)), again, nil)
	ui.new_kept = again.new_kept
	tap("sheet-new")
	tap("new-back")
	tap("new-next")
	tap("sheet-do")
	local retry = r.outbox[#r.outbox]
	check("Back and Next keep a recovered new project outside the default root", retry ~= nil and retry.id == form().pending
		and retry.act == "start" and retry.payload.make ~= nil and retry.payload.make.temp == nil
		and retry.payload.cwd == external and retry.payload.prompt == "write the tests")
	R.absorb(r, retry.id, { status = "done", gen = "window", at = os.time(), detail = "79" })
	settle()
	H.files[registry] = previous
	Store.forget()

	-- Typed into the project search before a project was chosen.
	tap("sheet-new")
	TextEdit.set(form().filter, "please tidy the docs index")
	tap("sheet-cancel")
	settle()
	tap("sheet-new")
	check("a message typed into the search comes back in the search", form().step == 1 and form().filter.text == "please tidy the docs index")
	TextEdit.set(form().filter, "papyrus")
	tap("sheet-cancel")
	settle()
	check("a project search is no message", ui.new_kept == nil)

	-- The search after ‹ holds a message: no project's own form hides it.
	type_in("/work/papyrus", "")
	tap("sheet-cancel")
	settle()
	tap("sheet-new")
	tap("new-pick", "/work/papyrus")
	tap("new-back")
	TextEdit.set(form().filter, "please tidy the docs index")
	tap("new-filter-clear", "esc")
	settle()
	check("esc on a message in the search closes the form and keeps it", ui.sheet == nil and #ui.new_kept == 1)
	tap("sheet-new", "/work/papyrus")
	check("a project's own form does not take a message that names no project", form().form.prompt.text == "" and #ui.new_kept == 1)
	tap("sheet-cancel")
	settle()
	tap("sheet-new")
	check("the project list shows it again", form().step == 1 and form().filter.text == "please tidy the docs index")
	TextEdit.set(form().filter, "papyruz")
	tap("new-filter-clear", "esc")
	check("esc clears a mistyped project name as before", ui.sheet ~= nil and form().filter.text == "")

	TextEdit.set(form().filter, "Überprüfungs’")
	tap("new-filter-clear", "esc")
	check("one with an accent too", ui.sheet ~= nil and form().filter.text == "")
	TextEdit.set(form().filter, "修复项目列表的同步错误")
	tap("new-filter-clear", "esc")
	settle()
	check("a message in a script without spaces is kept", ui.sheet == nil and #ui.new_kept == 1)
	ui.new_kept = nil
	tap("sheet-new")

	-- ‹ from a temp start: its folder does not come back as a project.
	tap("new-temp")
	TextEdit.set(form().form.prompt, "try an idea")
	tap("new-back")
	tap("sheet-cancel")
	settle()
	tap("sheet-new")
	check("a message whose new folder you left opens on the project list", form().step == 1 and form().form.cwd == "" and form().form.prompt.text == "try an idea")
	tap("new-clear")
	tap("sheet-cancel")
	settle()
	-- And one you did not leave keeps its folder to make.
	ui.new_kept = nil
	tap("sheet-new")
	tap("new-temp")
	TextEdit.set(form().form.prompt, "try an idea")
	tap("sheet-cancel")
	settle()
	tap("sheet-new")
	check("a temp start comes back as one", form().step == 2 and form().form.fresh ~= nil and form().form.fresh.kind == "temp")
	tap("new-clear")
	tap("sheet-cancel")
	settle()
	ui.new_kept = nil

	-- A resume that took the message, answered after the form closed.
	local function resume(text)
		table.clear(r.outbox)
		Past.set({ ["/work/papyrus"] = sessions })
		ui.resumes = {}
		type_in("/work/papyrus", text)
		tap("new-resume", require("../../lib/new_agent").project(R.ctx(r), "/work/papyrus").past[1].file)
		return assert(form().pending, "the resume did not start")
	end
	local gone = resume("for the session")
	tap("sheet-cancel")
	settle()
	check("a resume on its way keeps nothing", ui.new_kept == nil)
	R.absorb(r, gone, { status = "failed", gen = "window", at = os.time(), detail = "no folder" })
	check("a refused resume keeps its message", ui.new_kept ~= nil and ui.new_kept[1].prompt.text == "for the session")
	ui.new_kept = nil
	local slow = resume("a slow one")
	R.resumes(r, os.time() + 3600)
	tap("new-back")
	tap("new-pick", "/work/papyrus")
	tap("sheet-cancel")
	settle()
	check("a resume that took too long leaves the message yours", #ui.new_kept == 1)
	R.absorb(r, slow, { status = "done", gen = "window", at = os.time(), detail = "79" })
	check("its session has the message in the end: the kept copy goes", ui.new_kept == nil)

	for _, closed in { false, true } do
		slow = resume("same message, new folder")
		R.resumes(r, os.time() + 3600)
		tap("new-back")
		tap("new-pick", "/work/ledger-app")
		if closed then
			tap("sheet-cancel")
			settle()
		end
		R.absorb(r, slow, done)
		if closed then tap("sheet-new") end
		check("a late success keeps the new target in the " .. (if closed then "kept draft" else "open form"),
			ui.sheet ~= nil and form().step == 2 and form().form.cwd == "/work/ledger-app"
				and form().form.prompt.text == "same message, new folder")
		tap("new-clear")
		tap("sheet-cancel")
		settle()
	end

	-- The form had its message back when the wait ran out: a late refusal adds no copy.
	slow = resume("sent another way")
	-- Real storage does not share the in-memory record that the timeout changes.
	local key = require("../../lib/contracts").out_key(r.pane)
	H.values[key] = copy(H.values[key])
	local wait = ui.resumes[next(ui.resumes)]
	wait.at -= 3600
	R.resumes(r, os.time())
	check("the form takes its message back", form().pending == nil and form().late ~= nil)
	tap("new-clear")
	tap("sheet-cancel")
	settle()
	R.absorb(r, slow, { status = "refused", gen = "window", at = os.time(), detail = "it waited too long" })
	check("a late refusal does not bring back what you cleared", ui.new_kept == nil)

	slow = resume("cleared before reload")
	H.values[key] = copy(H.values[key])
	R.resumes(r, os.time() + 3600)
	tap("new-clear")
	local restored = R.init(H.cx, copy(H.block.save(r)))
	R.adopt_outbox(restored)
	check("a reload keeps the empty form and its unanswered resume", restored.ui.sheet.form.prompt.text == ""
		and #restored.outbox == 1 and restored.outbox[1].id == slow)
	R.perform(restored, "sheet-cancel", nil, nil, nil)
	R.absorb(restored, slow, { status = "refused", gen = "window", at = os.time(), detail = "it waited too long" })
	check("a late refusal after a reload does not restore the cleared draft", restored.ui.sheet == nil and restored.ui.new_kept == nil)

	-- The app put back the outbox from before the timeout. Reload before
	-- the host repairs it, after the empty form has gone too.
	tap("sheet-cancel")
	settle()
	slow = resume("already returned")
	local older = copy(H.values[key])
	R.resumes(r, os.time() + 3600)
	tap("new-clear")
	tap("sheet-cancel")
	settle()
	H.values[key] = older
	H.clock += 1
	restored = R.init(H.cx, copy(H.block.save(r)))
	R.adopt_outbox(restored)
	local was_copy, recovered = H.cx.copy, nil
	H.cx.copy = function(_, text) recovered = text end
	R.acks(restored, older.records[1].at + 3600)
	H.cx.copy = was_copy
	check("an older outbox cannot restore a cleared message to New agent or the clipboard",
		#restored.outbox == 0 and restored.ui.new_kept == nil and recovered == nil)

	-- A reload while the window still puts the message in: the wait goes on
	-- from the send, and its end gives the form back.
	ui.new_kept = nil
	slow = resume("still on its way")
	local sent_at = r.outbox[1].at
	local Contracts = require("../../lib/contracts")
	local ack_key = Contracts.ack_key(r.pane)
	local acks_were = H.values[ack_key]
	H.values[key] = copy(H.values[key])
	H.values[ack_key] = { schema = Contracts.SCHEMA, window = "main", gen = "window",
		acks = { [slow] = { status = "confirming", detail = "resume:79", gen = "window", at = sent_at } } }
	restored = R.init(H.cx, copy(H.block.save(r)))
	R.adopt_outbox(restored)
	R.acks(restored, sent_at + 1)
	R.resumes(restored, sent_at + 1)
	check("a reloaded form waits for its confirming resume", restored.ui.sheet.pending == slow)
	R.acks(restored, sent_at + Contracts.TIME.resume_wait_s + 1)
	R.resumes(restored, sent_at + Contracts.TIME.resume_wait_s + 1)
	check("a confirming resume that takes too long gives the reloaded form back", restored.ui.sheet.pending == nil
		and restored.ui.sheet.form.prompt.text == "still on its way")
	check("and asks for no second tab", #restored.outbox == 1 and restored.outbox[1].id == slow)
	H.values[ack_key] = acks_were

	-- A saved list with wrong types.
	local Kept = require("../../lib/new_kept")
	local read = Kept.read({ { cwd = "/a", prompt = { text = "x", images = 5 }, search = 5, fresh = true, options = "y" }, { cwd = "/b" }, 7 })
	check("a saved list keeps only what reads", #read == 1 and read[1].prompt.images == nil and read[1].search == nil and read[1].fresh == nil and read[1].options == nil)
end

return Cases
