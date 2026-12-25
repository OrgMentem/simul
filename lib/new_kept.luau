--!strict
-- The messages of new-agent forms that closed without a start (Esc, a click
-- outside, another sheet over the form): kept for this window in
-- `ui.new_kept`, newest last, and saved with the block as reply drafts are
-- (lib/view_state.luau). The next New agent opens on the newest, with its
-- project and options; New agent on a project opens on that project's own. A
-- message is in one place: the open form takes it out of the list.
local TextEdit = require("./textedit")

local Kept = {}

Kept.MAX = 20
-- Whether a search text is a message, as it names no project (roster.luau).
Kept.carrying = function(_roster: any, _text: string): boolean return false end

-- `cwd` "": closed before a project was chosen. `search`: a message typed into
-- the project search. `fresh`: a folder that the start makes.
export type Entry = {
	cwd: string, fresh: any?, prompt: any, search: string?, options: any?,
	bx_folder: any?, bx_base: any?,
}

local function filled(text: any): boolean
	return type(text) == "string" and string.find(text, "%S") ~= nil
end

local function add(ui: any, entry: Entry)
	local list = ui.new_kept or {}
	ui.new_kept = list
	table.insert(list, entry)
	while #list > Kept.MAX do table.remove(list, 1) end
end

-- Keeps the message of the open form, or of the form under the session explorer
-- it opened, as another sheet or none takes its place. A form whose start or resume is on its way has sent its message; a
-- draft that a layer or a page wrote, unchanged, is not yours to keep.
function Kept.keep(roster: any)
	local ui = roster.ui
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "sessions" then sheet = sheet.back end
	if sheet == nil or sheet.kind ~= "new" or sheet.form == nil or sheet.pending ~= nil then return end
	local prompt = sheet.form.prompt
	local text = if filled(prompt.text) and not (sheet.brief == true and prompt.text == sheet.opened_with) then prompt.text else nil
	local search = if sheet.step == 1 and sheet.naming ~= true and filled(sheet.filter.text) and Kept.carrying(roster, sheet.filter.text) then sheet.filter.text else nil
	if text == nil and search == nil then return end
	if text == nil then prompt = { text = "", cursor = 0 } end
	-- A new project on its name page has no folder yet.
	local cwd = if sheet.step == 1 and sheet.naming == true then "" else sheet.form.cwd
	-- The same buffer: an image or a paste still on its way lands in it.
	add(ui, { cwd = cwd, fresh = sheet.form.fresh, prompt = prompt, search = search, options = sheet.options,
		bx_folder = sheet.bx_folder, bx_base = sheet.bx_base })
end

-- Takes out the message for a form that opens: the newest, or the newest of the
-- existing folder `cwd`.
function Kept.take(ui: any, cwd: string?): Entry?
	local list = ui.new_kept
	if type(list) ~= "table" then return nil end
	for i = #list, 1, -1 do
		if cwd == nil or (list[i].cwd == cwd and list[i].fresh == nil) then
			local entry: Entry = list[i]
			table.remove(list, i)
			if #list == 0 then ui.new_kept = nil end
			return entry
		end
	end
	return nil
end

-- Puts it into the new form `sheet` (NewAgent.create): on the message when its
-- project is known, else on the project list.
function Kept.fill(sheet: any, entry: Entry)
	local prompt = entry.prompt
	prompt.cursor, prompt.anchor = utf8.len(prompt.text) or #prompt.text, nil
	sheet.form.prompt = prompt
	sheet.opened_with = prompt.text
	if entry.options ~= nil then sheet.options = entry.options end
	if entry.search ~= nil then TextEdit.set(sheet.filter, entry.search) end
	if entry.cwd ~= "" and entry.search == nil then
		sheet.step, sheet.field = 2, "prompt"
		sheet.form.cwd, sheet.form.fresh = entry.cwd, entry.fresh
		sheet.bx_folder, sheet.bx_base = entry.bx_folder, entry.bx_base
		sheet.pick = sheet.pick or { how = "kept" }
	end
end

-- A start that failed after its form had closed: its message, from the record.
function Kept.failed(ui: any, payload: any)
	if type(payload) ~= "table" or type(payload.cwd) ~= "string" or not filled(payload.prompt) then return end
	local make = payload.make
	local fresh = nil
	if type(make) == "table" then
		local temp = make.temp ~= nil
		fresh = { kind = if temp then "temp" else "project", cwd = payload.cwd, git = make.git == true,
			name = if temp then "temp" else string.match(payload.cwd, "([^/]+)/*$") or payload.cwd }
	end
	local options = if type(payload.options) == "table" then payload.options else {}
	add(ui, { cwd = payload.cwd, fresh = fresh, prompt = { text = payload.prompt, cursor = 0 },
		options = { worktree = options.worktree == true, model = options.model or "default", thinking = options.thinking or "auto" } })
end

-- The text fields it holds, for their images.
function Kept.buffers(ui: any): { any }
	local out = {}
	for _, entry in ui.new_kept or {} do table.insert(out, entry.prompt) end
	return out
end

-- The saved list without what does not read.
function Kept.read(raw: any): { Entry }?
	if type(raw) ~= "table" then return nil end
	local out: { Entry } = {}
	for _, entry in raw do
		if type(entry) == "table" and type(entry.cwd) == "string" and type(entry.prompt) == "table" and type(entry.prompt.text) == "string"
			and (filled(entry.prompt.text) or filled(entry.search)) and #out < Kept.MAX then
			table.insert(out, entry)
		end
	end
	return if #out > 0 then out else nil
end

return Kept
