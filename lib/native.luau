--!strict
-- Native editing in the roster block (Tern `features = { "edit" }`; docs:
-- docs.stencil.so/tern/protocol/input.md "Native editing"). Tern draws the
-- caret and the selection of the field that holds ITS focus (the frame op
-- `focus`), and sends what the user did there as `edit` events: a click or tap
-- places the caret; a drag, ⇧-arrows and ⌘A select; typing, ⌫, paste or ⌘X
-- over a selection replace it; ↑/↓ between drawn lines and ⌘←/⌘→ move the
-- caret. Typing and deleting with no selection, Enter, Tab and Esc stay keys,
-- which lib/textedit.luau and lib/reply.luau edit at the buffer's cursor.
--
-- Simul routes keys by its own state to one field (`Native.path`: the
-- sheet's field, the open search, the editing card's reply or dialog field),
-- so that field is the one that must hold Tern's focus, and an `edit` event
-- for any other field is ignored. The buffers count characters; the edit and
-- the props convert at the boundary (TextEdit.native, TextEdit.cursor16).
-- Everything a typed change runs (refilter, reveals, Reply.touched) a native
-- edit runs too.
--
-- roster.luau is at Luau's local limit: its hooks come in as `Hooks`.

local C = require("./contracts")
local Images = require("./images")
local Model = require("./model")
local Page = require("./v_page")
local Pastes = require("./pastes")
local Reply = require("./reply")
local Route = require("./route")
local Search = require("./search")
local Sheets = require("./v_sheets")
local NativeEdit = require("./native_edit")
local TextEdit = require("./textedit")
local VDrawer = require("./v_drawer")

local Native = {}

export type Hooks = {
	find_agent: (list: any, pane: number?) -> C.Agent?,
	card_path: (roster: any, agent: C.Agent) -> string,
	check_editing: (roster: any) -> (),
	refilter: (roster: any) -> (),
	reveal_reply: (roster: any, agent: C.Agent, place: boolean?) -> (),
	queue_frame: (roster: any, reveals: { string }?, focus: string?, align: string?) -> (),
	-- Puts an image's token at the cursor (`path`).
	attach: (roster: any, buf: any, draft: C.Draft?, path: string?, text: string?) -> (),
	-- Saves a long paste and gives its token (lib/pastes.luau), nil when its
	-- file cannot be written.
	paste_token: (roster: any, buf: any, text: string) -> string?,
}

-- The node id of the field that takes the text now (the sheet's, else the open
-- search's, else the editing card's reply or dialog field), or nil. The same
-- order as the restore after a reload (roster.luau `view`).
function Native.path(roster: any, hooks: Hooks): string?
	local ui = roster.ui
	if ui.sheet ~= nil then
		return Sheets.field_path(ui.sheet)
	elseif ui.page ~= nil and ui.page.edit ~= nil then
		local field = ui.page.edit.field
		return if field == "title" then Page.TITLE elseif field == "path" then Page.PATH else nil
	elseif ui.search_open then
		return Search.ROW
	elseif ui.editing ~= nil then
		local agent = hooks.find_agent(roster.list, ui.editing)
		if agent ~= nil then
			-- A field omp's drawer in the card draws has the drawer's path.
			return (VDrawer.field_base(ui, agent) or (hooks.card_path(roster, agent) .. Model.editor_suffix(ui, agent))) .. ".editor"
		end
	end
	return nil
end

-- A paste over a selection: Tern replaces the selection with the pasted
-- text, where a paste key without one is the paste (roster.luau
-- `paste_into`). A copied image file's path brings its image: the selection
-- goes, then its token comes in, with nothing between. A long text's token
-- (lib/pastes.luau) replaces the selection in the one edit, one undo step;
-- when its file cannot be written, the text itself does. Returns the edit to
-- apply and the image to attach after it.
local function prepared(roster: any, hooks: Hooks, buf: any, ev: any): (any, string?)
	if type(ev.from) ~= "number" or type(ev.to) ~= "number" or ev.from == ev.to or type(ev.text) ~= "string" then
		return ev, nil
	end
	-- A stale edit (keys still in flight) goes in as nothing: no file for it.
	local cleared = table.clone(ev)
	cleared.text, cleared.cursor = "", ev.from
	if NativeEdit.apply(buf.text, cleared, false) == nil then
		return ev, nil
	end
	local image = Images.pasted_path(ev.text)
	if image ~= nil then
		return cleared, image
	end
	local token = if Pastes.big(ev.text) then hooks.paste_token(roster, buf, ev.text) else nil
	if token == nil then
		return ev, nil
	end
	local out = table.clone(ev)
	local units = 0
	for _, code in utf8.codes(token) do
		units += if code > 0xFFFF then 2 else 1
	end
	out.text, out.cursor = token, ev.from + units
	return out, nil
end

-- Applies an `edit` event to the field that takes the text. Returns whether
-- it went in (the caller renders and saves); false for an event of another
-- field, a stale one, or no event of ours.
function Native.event(roster: any, ev: any, hooks: Hooks): boolean
	if type(ev) ~= "table" or ev.ev ~= "edit" or type(ev.id) ~= "string" then
		return false
	end
	hooks.check_editing(roster)
	if ev.id ~= Native.path(roster, hooks) then
		return false
	end
	local ui = roster.ui
	local sheet = ui.sheet
	if sheet ~= nil then
		local extra = Route.extra(sheet)
		local buf: any = nil
		local single = true
		local filtering = false
		local prompt = false
		if extra.field == "quick" then
			local edit: any = extra.edit
			buf = if edit == nil then nil elseif extra.part == "prompt" then edit.prompt else edit.label
		elseif sheet.kind == "new" and extra.form ~= nil then
			filtering = extra.step == 1
			prompt = not filtering
			buf = if filtering then extra.filter elseif extra.pending ~= nil then nil else extra.form.prompt
			single = filtering
		end
		if buf == nil then
			return false
		end
		local edit, image = ev, nil
		if prompt then
			edit, image = prepared(roster, hooks, buf, ev)
		end
		local result = (TextEdit.native :: any)(buf, edit, single)
		if result == nil then
			return false
		end
		if image ~= nil then
			-- The new-agent message has no draft to sync: attach to its buffer.
			hooks.attach(roster, buf, nil, image)
		end
		if sheet.kind == "new" then
			if filtering and result == "changed" then
				sheet.sel, extra.sel_mark = 1, nil
				extra.project_reveal = "first"
			end
			if filtering and extra.naming ~= true then return true end
			local path = Sheets.field_path(sheet)
			if path ~= nil then
				hooks.queue_frame(roster, { path, "main.app.new.body.foot.send" }, nil, "nearest")
			end
		end
		return true
	elseif ui.page ~= nil then
		-- Both project page fields take one line.
		local edit = ui.page.edit
		return edit ~= nil and edit.field ~= nil and (TextEdit.native :: any)(edit[edit.field], ev, true) ~= nil
	elseif ui.search_open then
		local result = (TextEdit.native :: any)(Search.buffer(ui), ev, true)
		if result == nil then
			return false
		end
		if result == "changed" then
			hooks.refilter(roster)
		end
		hooks.queue_frame(roster, { Search.REVEAL }, nil)
		return true
	end
	local agent = hooks.find_agent(roster.list, ui.editing)
	if agent == nil then
		return false
	end
	local draft = require("./field").of(ui, agent, os.time())
	-- A console's field takes text as typed: a pasted path stays a path, not
	-- an image mention, and a long paste stays text. So does a form's password
	-- field: no copy of it goes to a file.
	local console = Model.console_input(agent)
	local edit, image = ev, nil
	if console == nil and not draft.secret then
		edit, image = prepared(roster, hooks, draft.buf, ev)
	end
	local before, was = draft.buf.text, Reply.console(draft)
	local result = Reply.native(draft, edit)
	if result == nil then
		return false
	end
	if result == "changed" then
		Reply.bind_console(draft, console, before, was)
	end
	-- An edit of the text closes the choice after a send (lib/v_card.luau
	-- `mode_row`): the arrow comes back for the new text.
	if result == "changed" and ui.choosing == agent.pane then
		ui.choosing = nil
	end
	if image ~= nil then
		-- Through the draft the edit just changed, not `paste_into`: that goes
		-- through `Reply.draft`, whose `Reply.sync` would put omp's prediction
		-- back into the field the deletion emptied, before the image came in.
		hooks.attach(roster, draft.buf, draft, image)
	end
	-- The field grows a line at a time, and the caret may have moved.
	hooks.reveal_reply(roster, agent)
	return true
end

return Native
