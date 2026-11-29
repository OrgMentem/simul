--!strict
-- The project header owns one draft. Its mark opens the palette without a field;
-- the pencil is the title editor itself, so a phone tap can open the keyboard.
local C = require("./contracts")
local Mark = require("./project_mark")
local TextEdit = require("./textedit")
local U = require("./ui")

local A = {}
A.TITLE = "main.app.body.pg.head.title.field.editor"
A.PATH = "main.app.body.pg.head.appearance.path.editor"

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or ""
end

local function buffer(text: string): any
	return { text = text, cursor = utf8.len(text) or 0 }
end

local function begin(page: C.PageUi, settings: C.Settings): any
	if not page.edit then
		local name = page.name
		-- Compare with the opening values, not the live maps: another window can
		-- change an untouched field while this draft is open.
		local label = if settings.display_names then settings.display_names[name] or "" else ""
		local base = {
			label = if label == name then "" else label,
			path = if settings.logos then settings.logos[name] or "" else "",
			kind = Mark.kind(settings, name), icon = if settings.mark_icons then settings.mark_icons[name] or "folder" else "folder",
			color = U.tile_color(name, settings),
		}
		page.edit = { base = base, title = buffer(base.label), path = buffer(base.path), kind = base.kind, icon = base.icon, color = base.color }
	end
	return page.edit
end

local function checked_blob(edit: any): string?
	return if edit.checkedPath == trim(edit.path.text) then edit.blob else nil
end

local function changes(page: C.PageUi, settings: C.Settings): C.Appearance
	local edit = page.edit
	local base = edit.base
	local patch: C.Appearance = { project = page.name }
	local label = trim(edit.title.text)
	if label == page.name then label = "" end
	local path = trim(edit.path.text)
	if label ~= base.label then patch.label = label end
	if edit.kind ~= base.kind then patch.kind = edit.kind end
	if edit.icon ~= base.icon then patch.icon = edit.icon end
	if edit.color ~= base.color then patch.color = edit.color end
	-- Choosing File activates the exact PNG in the preview, even if the
	-- remembered path changed in another window after this palette opened.
	if path ~= base.path or patch.kind == "file" then
		patch.path = path
		-- Remembering the first file must not activate it on a legacy Initial.
		if path ~= "" and edit.kind == "initial" and not (settings.mark_kinds and settings.mark_kinds[page.name]) then
			patch.kind = "initial"
		end
	end
	return patch
end

local function unchanged(change: C.Appearance): boolean
	return change.label == nil and change.path == nil and change.kind == nil and change.icon == nil and change.color == nil
end

-- Render and submit use the same storage rules. File mode also requires the
-- blob for this exact path, not one left over from an earlier preview.
local function validate(page: C.PageUi, settings: C.Settings, patch: C.Appearance): (C.Appearance?, string?, string?)
	local edit = page.edit
	local path = trim(edit.path.text)
	if edit.kind == "file" and path == "" then return nil, "Enter the path to a PNG file", "path" end
	local change, issue = C.appearance(settings, patch)
	if issue then
		if patch.label and patch.label ~= "" and not C.display_name(patch.label) then return nil, issue, "title" end
		if path ~= "" and not C.logo_path(path) then return nil, issue, "path" end
	elseif edit.kind == "file" and not checked_blob(edit) then
		return nil, "Cannot load this PNG. Check the path.", "path"
	end
	return change, issue, nil
end

local function editor(buf: any?, text: string, placeholder: string, label: string, lines: number): any
	return U.node("editor", {
		key = "editor", class = "ar-set-input", aria = label, title = label, text = text, placeholder = placeholder, maxLines = lines,
		cursor = if buf then TextEdit.cursor16(buf) else 0, anchor = if buf then TextEdit.anchor16(buf) else nil,
	})
end

local function choice(key: string, label: string, class: string, selected: boolean, act: string, child: any): any
	return U.el("button", {
		key = key, title = label, class = class .. (if selected then " is-on" else ""),
		attrs = { ["aria-label"] = label, ["aria-pressed"] = tostring(selected) }, actions = { click = act },
	}, { child })
end

local KINDS = { { "initial", "Initial", "type" }, { "icon", "Icon", "grid" }, { "file", "File", "image" } }

-- Offer files the roster has actually loaded, never placeholders or sample art.
local function file_choices(ctx: C.ViewCtx, edit: any): any?
	local blobs, paths = ctx.logos, ctx.settings.logos
	if not blobs or not paths then return nil end
	local keys: { string } = {}
	for project in blobs do
		if paths[project] and Mark.kind(ctx.settings, project) == "file" then table.insert(keys, project) end
	end
	table.sort(keys)
	local seen, items = {}, {}
	local current = trim(edit.path.text)
	for _, project in keys do
		local path = paths[project]
		if not seen[path] then
			seen[path] = true
			table.insert(items, choice("l" .. #items, C.project_label(ctx.settings, project) .. " logo", "ar-pg-logo", current == path,
				"page-file-pick=" .. project, U.node("image", { blob = blobs[project] })))
			if #items == 6 then break end
		end
	end
	return if #items > 0 then U.div("ar-pg-logos", items, "logos") else nil
end

-- The view menu's look (0.235.0; user, 2026-11-25, design B of the palette
-- prototype): the kinds are its tab strip at the foot, and the box keeps one
-- height for every kind (page.css), so the tabs never move under the finger.
local function palette(page: C.PageUi, ctx: C.ViewCtx, issue: string?): any
	local edit = page.edit
	local kinds = {}
	for _, kind in KINDS do
		table.insert(kinds, choice(kind[1], kind[2], "ar-pg-kind", kind[1] == edit.kind, "page-kind=" .. kind[1],
			U.div("ar-pg-kind-in", { U.icon(kind[3]), U.text("ar-btn-l", kind[2], "l") }, "in")))
	end
	local rows = {}
	if edit.kind == "file" then
		local logos = file_choices(ctx, edit)
		if logos then table.insert(rows, logos) end
		table.insert(rows, U.div("ar-field ar-pg-f ar-pg-path" .. (if edit.field == "path" then " is-active" else " ar-pg-no-caret"), {
			editor(edit.path, edit.path.text, "/path/to/logo.png", "PNG file path", 4),
		}, "path"))
	elseif edit.kind == "initial" then
		-- The mark itself in each colour, three rows of four: the room Icon's symbols take.
		local tiles = {}
		for _, n in Mark.COLOUR_ORDER do
			table.insert(tiles, choice("c" .. n, Mark.COLOUR_NAMES[n], "ar-pg-sw ar-pg-tile is-c" .. n, n == edit.color, "page-colour=" .. n,
				U.mark(page.name, trim(edit.title.text), "initial")))
		end
		table.insert(rows, U.div("ar-pg-colours ar-pg-tiles", tiles, "colours"))
	else
		local swatches = {}
		for _, n in Mark.COLOUR_ORDER do
			table.insert(swatches, choice("c" .. n, Mark.COLOUR_NAMES[n], "ar-pg-sw is-c" .. n, n == edit.color, "page-colour=" .. n, U.el("span", { class = "ar-pg-dot" })))
		end
		table.insert(rows, U.div("ar-pg-colours", { U.div("ar-pg-sws", swatches, "swatches") }, "colours"))
		local symbols = {}
		for _, icon in Mark.icons do
			table.insert(symbols, choice(icon[1], icon[2], "ar-pg-symbol", icon[1] == edit.icon, "page-icon=" .. icon[1], Mark.glyph(U, icon[1])))
		end
		table.insert(rows, U.div("ar-pg-grid", symbols, "grid"))
	end
	if issue then table.insert(rows, U.text("ar-pg-error", issue, "error")) end
	table.insert(rows, U.div("ar-pg-kinds", kinds, "kinds"))
	local box = U.div("ar-pg-appearance", rows, "appearance")
	box.p.actions = { click = "pop-stay" } -- a tap inside stays inside (lib/pop.luau)
	return box
end

function A.head(ctx: C.ViewCtx, page: C.PageUi, cwd: string?): any
	local name, edit = page.name, page.edit
	local saved = if ctx.settings.display_names then ctx.settings.display_names[name] else nil
	local label = C.project_label(ctx.settings, name)
	local text = if edit then edit.title.text else saved or ""
	local field = { U.text("ar-set-preview ar-pg-name", label, "preview") }
	if not edit then table.insert(field, U.icon("pen")) end
	table.insert(field, editor(if edit then edit.title else nil, text, name, "Edit project display name", 1))
	local title = U.div("ar-field ar-pref-field ar-pg-f ar-pg-title-field" .. (if edit then " is-active" else "")
		.. (if edit and edit.field ~= "title" then " ar-pg-no-caret" else ""), field, "field")
	title.p.actions = { click = "pop-stay" } -- the editor's focus starts typing; its tap stays inside
	local controls = { title }
	local issue: string? = nil
	if edit then
		local busy = edit.saving ~= nil
		if not busy then
			local _, why = validate(page, ctx.settings, changes(page, ctx.settings))
			issue = why
		end
		local save_label = if busy then "Saving project appearance" else "Save project appearance"
		table.insert(controls, U.el("button", {
			key = "save", title = issue or save_label, class = "ar-ibtn ar-pg-title-save" .. (if issue then " is-off" else ""),
			attrs = { ["aria-label"] = save_label, ["aria-busy"] = tostring(busy), ["aria-disabled"] = tostring(busy or issue ~= nil) },
			actions = if not busy and not issue then { click = "page-edit-save" } else nil,
		}, { if busy then U.wait_glyph("clock", save_label) else U.icon("check") }))
		table.insert(controls, U.ibutton("cancel", "x", if busy then "Close editor while saving" else "Cancel project changes", "page-edit-cancel"))
		if text ~= "" then table.insert(controls, U.ibutton("reset", "revert", "Use folder name", if busy then nil else "page-title-reset")) end
	end
	local tile = if edit then U.mark(name, trim(text), edit.kind, edit.icon, checked_blob(edit)) else U.tile(name, ctx.logos, label, ctx.settings)
	local mark = U.el("button", {
		key = "mark", class = "ar-pg-mark is-c" .. (if edit then edit.color else U.tile_color(name, ctx.settings)),
		title = if edit and edit.saving then "Project appearance" elseif edit then "Cancel project changes" else "Edit project appearance",
		attrs = { ["aria-expanded"] = tostring(edit ~= nil) },
		actions = if edit and edit.saving then nil else { click = "page-appearance" },
	}, { tile, U.icon(if edit then "chev-up" else "chev") })
	local head = {
		U.ibutton("back", "arrow-left", "Back to the projects", "page-close", "ar-pg-back"), mark,
		U.div("ar-pg-title", controls, "title"), U.div("ar-pg-fill", nil, "fill"),
	}
	if not edit and cwd then table.insert(head, U.ibutton("new", "plus", "New agent in " .. label, "new-here=" .. cwd, "ar-pg-back")) end
	if edit then table.insert(head, palette(page, ctx, issue)) end
	return U.div("ar-pg-head" .. (if edit then " is-editing" else "") .. (if edit and edit.saving then " is-saving" else ""), head, "head")
end

-- A choice finishes typing, not the transaction. Both buffers keep their selection.
local function blur(edit: any, hooks: any)
	if edit.field then
		edit.field = nil
		hooks.focus(nil)
	end
end

local function cancel(page: C.PageUi, hooks: any)
	page.edit = nil
	hooks.focus(nil)
end

-- A draft with nothing to save closes by itself, so leaving the page needs no
-- Cancel first. False while the draft has changes or a save is pending.
function A.drop_clean(page: C.PageUi, settings: C.Settings, hooks: any): boolean
	local edit = page.edit
	if not edit then return true end
	if edit.saving or not unchanged(changes(page, settings)) then return false end
	cancel(page, hooks)
	return true
end

function A.act(page: C.PageUi, act: string, value: string?, ctx: C.ViewCtx, hooks: any): boolean
	local edit = page.edit
	if edit and edit.saving and act ~= "page-edit-cancel" then return true end
	if act == "page-appearance" then
		if edit then cancel(page, hooks) else begin(page, ctx.settings) end
	elseif act == "page-title" or act == "page-logo" then
		edit = begin(page, ctx.settings)
		if act == "page-logo" then edit.kind = "file" end
		edit.field = if act == "page-title" then "title" else "path"
		hooks.focus(if edit.field == "title" then A.TITLE else A.PATH)
	elseif not edit then
		return false
	elseif act == "page-edit-cancel" then
		cancel(page, hooks)
	elseif act == "page-kind" then
		if value == "initial" or value == "icon" or value == "file" then edit.kind = value; blur(edit, hooks) end
	elseif act == "page-icon" then
		if edit.kind == "icon" and Mark.valid_icon(value) then edit.icon = value; blur(edit, hooks) end
	elseif act == "page-colour" then
		local n = tonumber(value)
		if edit.kind ~= "file" and n and n % 1 == 0 and n >= 1 and n <= Mark.COLOURS then edit.color = n; blur(edit, hooks) end
	elseif act == "page-file-pick" then
		local path = if value and ctx.settings.logos and Mark.kind(ctx.settings, value) == "file" then ctx.settings.logos[value] else nil
		if edit.kind == "file" and path then TextEdit.set(edit.path, path); blur(edit, hooks) end
	elseif act == "page-title-reset" then
		TextEdit.set(edit.title, "")
		blur(edit, hooks)
	elseif act == "page-edit-save" then
		local patch = changes(page, ctx.settings)
		if edit.kind == "file" then
			local path = trim(edit.path.text)
			edit.checkedPath = path
			edit.blob = if C.logo_path(path) then hooks.png(path) else nil
		end
		local change, issue, field = validate(page, ctx.settings, patch)
		if issue then
			hooks.notice(issue)
			if field then
				if field == "path" then edit.kind = "file" end
				edit.field = field
				hooks.focus(if field == "title" then A.TITLE else A.PATH)
			end
			return true
		end
		if change and unchanged(change) then
			cancel(page, hooks)
		elseif change and hooks.commit("appearance", change) ~= false then
			if edit.saving then blur(edit, hooks) else cancel(page, hooks) end
		end
	else
		return false
	end
	return true
end

return A
