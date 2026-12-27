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
-- Whether a search text names no project (roster.luau).
Kept.carrying = function(_roster: any, _text: string): boolean return false end

-- Whether the project search holds a message: more than one word, so a project
-- name with a slip in it is none. A script without spaces (Thai, Chinese,
-- Japanese, Korean: these first bytes) counts by its length.
function Kept.message(roster: any, text: any): boolean
	if type(text) ~= "string" then return false end
	local words = string.find(text, "%S%s+%S") ~= nil or (string.find(text, "[\224\227-\237]") ~= nil and (utf8.len(text) or 0) > 8)
	return words and Kept.carrying(roster, text)
end

-- `cwd` "": closed before a project was chosen. `search`: a message typed into
-- the project search. `fresh`: a folder that the start makes.
export type Entry = {
	cwd: string, fresh: any?, prompt: any, search: string?, options: any?,
	bx_folder: any?, bx_base: any?,
	bundles: { [string]: boolean }?, -- its Kit, as you chose it (lib/new_kit.luau)
	late: { id: string, text: string }?, -- a resume it went with, whose answer is still out
}

local function filled(text: any): boolean
	return type(text) == "string" and string.find(text, "%S") ~= nil
end

local function add(ui: any, entry: Entry)
	local list = ui.new_kept or {}
	ui.new_kept = list
	-- Each save would write the whole history of each message.
	entry.prompt.undo, entry.prompt.redo, entry.prompt._typing = nil, nil, nil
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
	local search = if sheet.step == 1 and sheet.naming ~= true and Kept.message(roster, sheet.filter.text) then sheet.filter.text else nil
	if text == nil and search == nil then return end
	if text == nil then prompt = { text = "", cursor = 0 } end
	-- No project yet: a new one on its name page, or a message in the search,
	-- which only the project list shows.
	local cwd = if search ~= nil or (sheet.step == 1 and sheet.naming == true) then "" else sheet.form.cwd
	-- The same buffer: an image or a paste still on its way lands in it.
	add(ui, { cwd = cwd, fresh = sheet.form.fresh, prompt = prompt, search = search, options = sheet.options,
		bx_folder = sheet.bx_folder, bx_base = sheet.bx_base, bundles = sheet.bundles, late = if cwd ~= "" then sheet.late else nil })
end

-- The resume `id` answered after its form had closed. Opened: its session has
-- the message, so the kept copy goes, unless you changed it. Refused: its
-- message (`payload`, from the record) is kept, if it is not yet.
function Kept.resumed(ui: any, id: string, opened: boolean, payload: any)
	for i, entry in ui.new_kept or {} do
		if entry.late ~= nil and entry.late.id == id then
			if opened and entry.prompt.text == entry.late.text then
				table.remove(ui.new_kept, i)
				if #ui.new_kept == 0 then ui.new_kept = nil end
			else
				entry.late = nil
			end
			return
		end
	end
	if not opened and type(payload) == "table" then Kept.failed(ui, { cwd = payload.cwd, prompt = payload.text }) end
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
	sheet.late = entry.late
	if entry.options ~= nil then sheet.options = entry.options end
	if entry.search ~= nil then TextEdit.set(sheet.filter, entry.search) end
	if entry.cwd ~= "" and entry.search == nil then
		sheet.step, sheet.field = 2, "prompt"
		sheet.form.cwd, sheet.form.fresh = entry.cwd, entry.fresh
		sheet.bx_folder, sheet.bx_base, sheet.bundles = entry.bx_folder, entry.bx_base, entry.bundles
		sheet.pick = sheet.pick or { how = "kept" }
	end
end

-- A start that failed after its form had closed: its message, from the record.
function Kept.failed(ui: any, payload: any)
	if type(payload) ~= "table" or type(payload.cwd) ~= "string" or not filled(payload.prompt) then return end
	local make = payload.make
	local fresh, bundles = nil, nil
	if type(make) == "table" then
		bundles = if type(make.choices) == "table" then make.choices else nil
		local temp = make.temp ~= nil
		-- Back restores the name field. A basename would resolve under today's root.
		fresh = { kind = if temp then "temp" else "project", cwd = payload.cwd, git = make.git == true,
			name = if temp then "temp" else payload.cwd }
	end
	local options = if type(payload.options) == "table" then payload.options else {}
	add(ui, { cwd = payload.cwd, fresh = fresh, bundles = bundles, prompt = { text = payload.prompt, cursor = 0 },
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
			local function part(from: any, name: string, kind: string)
				if type(from[name]) ~= kind then from[name] = nil end
			end
			for _, name in { "fresh", "options", "late", "bundles" } do part(entry, name, "table") end
			for _, name in { "images", "pastes" } do part(entry.prompt, name, "table") end
			part(entry, "search", "string")
			table.insert(out, entry)
		end
	end
	return if #out > 0 then out else nil
end

return Kept
