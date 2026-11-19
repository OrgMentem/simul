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
local Reply = require("./reply")
local Route = require("./route")
local Search = require("./search")
local Sheets = require("./v_sheets")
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
	attach_image: (roster: any, buf: any, draft: C.Draft?, path: string) -> (),
}

-- The node id of the field that takes the text now (the sheet's, else the open
-- search's, else the editing card's reply or dialog field), or nil. The same
-- order as the restore after a reload (roster.luau `view`).
function Native.path(roster: any, hooks: Hooks): string?
	local ui = roster.ui
	if ui.sheet ~= nil then
		return Sheets.field_path(ui.sheet)
	elseif ui.page ~= nil and ui.page.edit ~= nil then
		if ui.page.edit.saving then return nil end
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

-- A paste of a copied image file over a selection: Tern replaces the
-- selection with the path, where a paste key without one is the image's
-- (roster.luau `paste_image`). The selection goes and the image comes in,
-- in one step: nothing runs between the deletion and the token.
local function pasted_image(ev: any): boolean
	return type(ev.from) == "number" and type(ev.to) == "number" and ev.from ~= ev.to
		and type(ev.text) == "string" and Images.pasted_path(ev.text) ~= nil
end

local function without_text(ev: any): any
	local out = table.clone(ev)
	out.text, out.cursor = "", ev.from
	return out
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
			buf = if filtering then extra.filter else extra.form.prompt
			single = filtering
		end
		if buf == nil then
			return false
		end
		local image = prompt and pasted_image(ev)
		local result = (TextEdit.native :: any)(buf, if image then without_text(ev) else ev, single)
		if result == nil then
			return false
		end
		if image then
			-- The new-agent message has no draft to sync: attach to its buffer.
			hooks.attach_image(roster, buf, nil, Images.pasted_path(ev.text) :: string)
		end
		if sheet.kind == "new" then
			if filtering and result == "changed" then
				sheet.sel = 1
				if extra.naming ~= true then
					hooks.queue_frame(roster, { "main.app.new.body.cols.rail.row1" }, nil)
				end
			end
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
	local draft = Reply.draft(ui, agent, os.time())
	local image = pasted_image(ev)
	local result = Reply.native(draft, if image then without_text(ev) else ev)
	if result == nil then
		return false
	end
	if image then
		-- Through the draft the edit just changed, not `paste_image`: that goes
		-- through `Reply.draft`, whose `Reply.sync` would put omp's prediction
		-- back into the field the deletion emptied, before the image came in.
		hooks.attach_image(roster, draft.buf, draft, Images.pasted_path(ev.text) :: string)
	end
	-- The field grows a line at a time, and the caret may have moved.
	hooks.reveal_reply(roster, agent)
	return true
end

return Native
