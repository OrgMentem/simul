--!nonstrict
-- The new-agent form goes back where it opened from (lib/new_agent.luau
-- `origin`, `leaves`, `restore`): the real roster's acts, from the tap that
-- opens the form to ‹, ⌫, Esc and a start, through the form's exit and the
-- render that puts the page or layer back.
local H = require("./focus_runtime")
local Route = require("../../lib/route")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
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
	R.adopt(r, list, os.time())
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
end

return Cases
