--!strict
-- The project header's appearance menu. Its mark opens the menu without a field;
-- the pencil is the title editor itself, so a phone tap can open the keyboard.
-- A tap on a kind, colour, icon or file writes that one setting at once; the
-- name and the image path write on ⏎ or when the field is left. Undo puts back
-- what the menu changed since it opened, but only in fields that still hold
-- what it wrote: a newer value from another window stays, and the title row
-- names it. Nothing here blocks another page act.
-- A typed name or path that did not save (a full outbox, a refusal, a value
-- that names nothing) stays by project (lib/form_drafts.luau, owned by the
-- roster's page hooks) and fills the fields when the menu opens again.
local C = require("./contracts")
local FormDrafts = require("./form_drafts")
local LogoFiles = require("./logo_files")
local LogoImage = require("./logo_image")
local Mark = require("./project_mark")
local Spheres = require("./spheres")
local TextEdit = require("./textedit")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local A = {}
A.TITLE = "main.app.body.pg.head.title.field.editor"
A.PATH = "main.app.body.pg.head.appearance.path.editor"

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or ""
end

local function buffer(text: string): any
	return { text = text, cursor = utf8.len(text) or 0 }
end

local function saved_label(settings: C.Settings, name: string): string
	local label = if settings.display_names then settings.display_names[name] or "" else ""
	return if label == name then "" else label
end

local function saved_path(settings: C.Settings, name: string): string
	return if settings.logos then settings.logos[name] or "" else ""
end

local function saved_icon(settings: C.Settings, name: string): string
	return if settings.mark_icons then settings.mark_icons[name] or "folder" else "folder"
end

-- The project's sphere and the blob of its logo, while that sphere has one
-- that loads.
local function sphere_logo(ctx: C.ViewCtx, name: string): (string?, string?)
	local mark = if ctx.sphere_marks then ctx.sphere_marks[name] else nil
	local id = if mark and ctx.sphere_logos then ctx.sphere_logos[mark.sphere] else nil
	if mark and id then return mark.sphere, id end
	return nil, nil
end

-- The logo that Auto shows and the words for where it is from; nil for the
-- initial.
local function auto_logo(ctx: C.ViewCtx, name: string, cwd: string?): (string?, string?)
	local path = if ctx.found_logos then ctx.found_logos[name] else nil
	if path and ctx.logos then
		return ctx.logos[name], if cwd and string.sub(path, 1, #cwd + 1) == cwd .. "/" then string.sub(path, #cwd + 2) else path
	end
	local sphere, id = sphere_logo(ctx, name)
	return id, if sphere then "The logo of " .. sphere else nil
end

-- The kind the mark shows: Initial stands in while the sphere has no logo.
local function shown_kind(ctx: C.ViewCtx, name: string): string
	local kind = Mark.kind(ctx.settings, name)
	return if kind == "sphere" and sphere_logo(ctx, name) == nil then "initial" else kind
end

local function draft_key(name: string): string
	return "page:" .. name
end

-- Each patch field's settings map (Contracts.apply_appearance) and its name in
-- the note Undo leaves when another window changed it since.
local MAPS = { label = "display_names", kind = "mark_kinds", icon = "mark_icons", path = "logos", color = "colors" }
local NAMES = { label = "Name", kind = "Mark", icon = "Icon", path = "Image", color = "Colour" }

local function begin(page: C.PageUi, ctx: C.ViewCtx, hooks: any): any
	if not page.edit then
		local settings, name = ctx.settings, page.name
		local label, path, kind = saved_label(settings, name), saved_path(settings, name), Mark.kind(settings, name)
		-- Text that did not save comes back unsaved: the next ⏎ or leave sends it.
		local kept = FormDrafts.take(hooks, draft_key(name))
		page.edit = {
			-- What Undo puts back; only the fields this menu wrote, so another
			-- window's change to an untouched field stays.
			orig = { label = label, path = path, kind = kind, icon = saved_icon(settings, name), color = U.tile_color(name, settings) },
			-- Field → the value this menu last wrote there ("" removed it).
			touched = {},
			-- The name and path as this menu last saw them saved: a field the
			-- user did not type in never overwrites another window's value.
			label = label, path_seen = path,
			title = buffer(if kept ~= nil and kept.title ~= nil then kept.title else label),
			path = buffer(if kept ~= nil and kept.path ~= nil then kept.path else path),
			tab = if kept ~= nil and kept.path ~= nil then "file" else shown_kind(ctx, name),
		}
	end
	return page.edit
end

-- The blob for a mark of `kind`: the sphere's logo, an image this menu just
-- checked, else the roster's.
local function blob(ctx: C.ViewCtx, edit: any, name: string, kind: string): string?
	if kind == "sphere" then return select(2, sphere_logo(ctx, name)) end
	if kind == "auto" then return (auto_logo(ctx, name)) end
	if edit.checkedPath and edit.checkedPath == saved_path(ctx.settings, name) then return edit.blob end
	return if ctx.logos then ctx.logos[name] else nil
end

-- Writes one patch at once. An invalid value shows at its field and writes nothing.
local function write(page: C.PageUi, settings: C.Settings, hooks: any, patch: any, field: string?): boolean
	local edit = page.edit
	patch.project = page.name
	local change, why = C.appearance(settings, patch)
	if not change then
		edit.issue, edit.issue_field = why, field
		return false
	end
	edit.issue, edit.issue_field = nil, nil
	if hooks.commit("appearance", change) == false then return false end
	edit.held = nil
	for key, value in change :: any do
		if MAPS[key] then edit.touched[key] = value end
	end
	return true
end

-- The name as typed, as it saves: the folder name is no alias.
local function typed(page: C.PageUi): string
	local label = trim(page.edit.title.text)
	return if label == page.name then "" else label
end

local function commit_title(page: C.PageUi, settings: C.Settings, hooks: any)
	local edit = page.edit
	local label = typed(page)
	if label == edit.label then return end
	if write(page, settings, hooks, { label = label }, "title") then edit.label = label end
end

-- A path writes only with an image that loads, and makes the mark a File.
-- `picked`: an image's path in place of the field's text, which it replaces
-- only when that image loads.
local function commit_path(page: C.PageUi, settings: C.Settings, hooks: any, force: boolean?, picked: string?)
	local edit = page.edit
	local path = picked or trim(edit.path.text)
	if not force and path == edit.path_seen then return end
	if path == "" then
		edit.issue, edit.issue_field = "Enter the path to an image file", "path"
		return
	end
	local checked = if C.logo_path(path) then hooks.logo_image(path) else nil
	if C.logo_path(path) and not checked then
		-- Its tile goes.
		if picked and edit.search then edit.search.blobs[Spheres.norm(picked, require("./spheres_editor").home()) or ""] = false end
		edit.issue, edit.issue_field = if picked then "Cannot load " .. picked .. "." else "Cannot load this file. Use " .. LogoImage.FORMATS .. ".", "path"
		return
	end
	-- Before the write: one that a full outbox refuses goes when the field is left.
	if picked then TextEdit.set(edit.path, picked) end
	if write(page, settings, hooks, { path = path, kind = "file" }, "path") then
		edit.path_seen, edit.checkedPath, edit.blob = path, path, checked
	end
end

-- A patch that did not land (roster.luau): the open menu forgets that it saved
-- the name or path, so the next ⏎ or leave sends the typed text again; with
-- the menu closed, that name or path waits for its next opening (`hooks`,
-- the roster's page hooks, owns it).
function A.refused(page: C.PageUi?, change: C.Appearance, hooks: any?)
	local edit = if page and page.name == change.project then page.edit else nil
	if edit then
		if change.label ~= nil then edit.label = nil end
		if change.path ~= nil then edit.path_seen = nil end
		return
	end
	if hooks == nil or (change.label == nil and (change.path == nil or change.path == "")) then return end
	local key = draft_key(change.project)
	local kept = FormDrafts.take(hooks, key) or {}
	if change.label ~= nil then kept.title = change.label end
	if change.path ~= nil and change.path ~= "" then kept.path = change.path end
	FormDrafts.put(hooks, key, kept)
end

-- Commits the name and path the user typed. Every way out of the field calls
-- it (a tap elsewhere, esc, a page change), so a typed name is never lost:
-- what does not save stays as the project's draft (`begin`).
function A.flush(page: C.PageUi?, settings: C.Settings, hooks: any)
	local edit = if page then page.edit else nil
	if not edit or not page then return end
	commit_title(page, settings, hooks)
	local path = trim(edit.path.text)
	if edit.tab == "file" and path ~= edit.path_seen then commit_path(page, settings, hooks) end
	local title = if typed(page) ~= edit.label then edit.title.text else nil
	local kept_path = if edit.tab == "file" and path ~= "" and path ~= edit.path_seen then edit.path.text else nil
	FormDrafts.put(hooks, draft_key(page.name), if title ~= nil or kept_path ~= nil then { title = title, path = kept_path } else nil)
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

-- Sphere is a choice only while the project's sphere has a logo, and not while
-- Auto shows that one.
local KINDS = { { "auto", "Auto", "wand" }, { "sphere", "Sphere", "globe" }, { "initial", "Initial", "type" }, { "icon", "Icon", "grid" }, { "file", "File", "image" } }

-- The images to pick: the logos other projects use, those found in this
-- project's folder, and its own. Real files that loaded, never placeholders or sample art.
local function file_choices(ctx: C.ViewCtx, page: C.PageUi, current: string): any?
	local used: { LogoFiles.Used } = {}
	local own: LogoFiles.Used? = nil
	for _, file in Mark.files(ctx, page.name) do
		local logo = { path = file.path, blob = file.blob, label = C.project_label(ctx.settings, file.project) .. " logo" }
		if file.project == page.name then own = logo elseif #used < 6 then table.insert(used, logo) end
	end
	local home = require("./spheres_editor").home()
	local lit, search = LogoFiles.key(current, home), page.edit.search
	local choices, more = LogoFiles.choices(search, used, own, home, ctx.logo_image)
	local items = {}
	for i, image in choices do
		table.insert(items, choice("l" .. i, image.label, "ar-pg-logo", image.path == lit,
			"page-file-pick=" .. Spheres.short(image.path, home), U.node("image", { blob = LogoImage.shown(image.blob) })))
	end
	if search and search.finding or more then
		table.insert(items, U.div("ar-pg-logo", { U.wait_spinner("Looking for images in the project") }, "wait"))
	end
	if #items > 0 then return U.div("ar-pg-logos", items, "logos") end
	return if search then U.text("ar-pg-m", if search.cut then "The search for images took too long" else "No logo or icon images in this project", "logos") else nil
end

-- The view menu's look (0.235.0; user, 2026-11-25, design B of the palette
-- prototype): the kinds are its tab strip at the foot, and the box keeps one
-- height for every kind (page.css), so the tabs never move under the finger.
local function palette(page: C.PageUi, ctx: C.ViewCtx): any
	local edit, settings, name = page.edit, ctx.settings, page.name
	local kind, color = Mark.kind(settings, name), U.tile_color(name, settings)
	local kinds = {}
	local sphere, logo = sphere_logo(ctx, name)
	local found, from = auto_logo(ctx, name, page.cwd)
	for _, k in KINDS do
		if k[1] == "sphere" and (sphere == nil or kind == "auto" and found == logo) then continue end
		table.insert(kinds, choice(k[1], k[2], "ar-pg-kind", k[1] == edit.tab, "page-kind=" .. k[1],
			U.div("ar-pg-kind-in", { U.icon(k[3]), U.text("ar-btn-l", k[2], "l") }, "in")))
	end
	local rows = {}
	if edit.tab == "file" then
		local logos = file_choices(ctx, page, if kind == "file" then saved_path(settings, name) else "")
		if logos then table.insert(rows, logos) end
		table.insert(rows, U.div("ar-field ar-pg-f ar-pg-path" .. (if edit.field == "path" then " is-active" else " ar-pg-no-caret")
			.. (if edit.issue_field == "path" then " is-error" else ""), {
			editor(edit.path, edit.path.text, "/path/to/logo.png", "Image file path", 4),
		}, "path"))
	elseif edit.tab == "sphere" and sphere ~= nil or edit.tab == "auto" and found ~= nil then
		local auto = edit.tab == "auto"
		table.insert(rows, U.div("ar-pg-sphere", { U.mark(name, nil, edit.tab, nil, if auto then found else logo),
			U.text("ar-pg-m", if auto then from :: string else "The logo of " .. sphere :: string, "t") }, "sphere"))
	elseif edit.tab ~= "icon" then
		-- The mark itself in each colour, three rows of four: the room Icon's symbols take.
		local tiles = {}
		for _, n in Mark.COLOUR_ORDER do
			table.insert(tiles, choice("c" .. n, Mark.COLOUR_NAMES[n], "ar-pg-sw ar-pg-tile is-c" .. n, n == color, "page-colour=" .. n,
				U.mark(name, trim(edit.title.text), "initial")))
		end
		table.insert(rows, U.div("ar-pg-colours ar-pg-tiles", tiles, "colours"))
	else
		local swatches = {}
		for _, n in Mark.COLOUR_ORDER do
			table.insert(swatches, choice("c" .. n, Mark.COLOUR_NAMES[n], "ar-pg-sw is-c" .. n, n == color, "page-colour=" .. n, U.el("span", { class = "ar-pg-dot" })))
		end
		table.insert(rows, U.div("ar-pg-colours", { U.div("ar-pg-sws", swatches, "swatches") }, "colours"))
		local icon = saved_icon(settings, name)
		local symbols = {}
		for _, i in Mark.icons do
			table.insert(symbols, choice(i[1], i[2], "ar-pg-symbol", i[1] == icon, "page-icon=" .. i[1], Mark.glyph(U, i[1])))
		end
		table.insert(rows, U.div("ar-pg-grid", symbols, "grid"))
	end
	if edit.issue then table.insert(rows, U.text("ar-pg-error", edit.issue, "error")) end
	table.insert(rows, U.div("ar-pg-kinds", kinds, "kinds"))
	local box = U.div("ar-pg-appearance", rows, "appearance")
	box.p.actions = { click = "pop-stay" } -- a tap inside stays inside (lib/pop.luau)
	return box
end

-- What Undo would put back: a written field or a name typed but not saved.
local function undoable(page: C.PageUi): boolean
	return next(page.edit.touched) ~= nil or typed(page) ~= page.edit.label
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
		.. (if edit and edit.field ~= "title" then " ar-pg-no-caret" else "")
		.. (if edit and edit.issue_field == "title" then " is-error" else ""), field, "field")
	title.p.actions = { click = "pop-stay" } -- the editor's focus starts typing; its tap stays inside
	local controls = { title }
	if edit then
		if text ~= "" then table.insert(controls, U.ibutton("reset", "revert", "Use folder name", "page-title-reset")) end
		if undoable(page) then
			table.insert(controls, U.ibutton("undo", "undo", "Undo appearance changes", "page-undo"))
		elseif edit.held then
			table.insert(controls, U.text("ar-pg-error", edit.held, "held"))
		end
	end
	local kind = Mark.kind(ctx.settings, name)
	local tile = if edit then U.mark(name, trim(text), kind, saved_icon(ctx.settings, name), blob(ctx, edit, name, kind))
		else U.tile(name, ctx.logos, label, ctx.settings)
	local mark = U.el("button", {
		key = "mark", class = "ar-pg-mark is-c" .. U.tile_color(name, ctx.settings),
		title = if edit then "Close project appearance" else "Edit project appearance",
		attrs = { ["aria-expanded"] = tostring(edit ~= nil) },
		actions = { click = "page-appearance" },
	}, { tile, U.icon(if edit then "chev-up" else "chev") })
	local head = {
		U.ibutton("back", "arrow-left", "Back to the projects", "page-close", "ar-pg-back"), mark,
		U.div("ar-pg-title", controls, "title"), U.div("ar-pg-fill", nil, "fill"),
	}
	if not edit and cwd then table.insert(head, U.ibutton("new", "plus", "New agent in " .. label, "new-here=" .. cwd, "ar-pg-back")) end
	if edit then table.insert(head, palette(page, ctx)) end
	return U.div("ar-pg-head" .. (if edit then " is-editing" else ""), head, "head")
end

-- A choice finishes typing. Both buffers keep their selection.
local function blur(edit: any, hooks: any)
	if edit.field then
		edit.field = nil
		hooks.focus(nil)
	end
end

local function close(page: C.PageUi, ctx: C.ViewCtx, hooks: any)
	A.flush(page, ctx.settings, hooks)
	page.edit = nil
	hooks.focus(nil)
end

-- Puts back every field this menu wrote, as it was when the menu opened, and
-- drops a name typed but not saved. A field that no longer holds what this
-- menu wrote changed in another window since: it stays, and the title row
-- says so where Undo was.
local function undo(page: C.PageUi, ctx: C.ViewCtx, hooks: any)
	local settings, edit = ctx.settings, page.edit
	local orig, touched = edit.orig, edit.touched
	local patch: any = {}
	local held: { string } = {}
	for key, value in touched do
		local map = (settings :: any)[MAPS[key]]
		if (if map then map[page.name] else nil) == (if value == "" then nil else value) then
			patch[key] = orig[key]
		else
			table.insert(held, NAMES[key])
		end
	end
	-- An image another window chose since went with kind File too: the kind
	-- stays with it, or that image would no longer show.
	if touched.kind == "file" and patch.kind ~= nil and table.find(held, NAMES.path) then
		patch.kind = nil
		table.insert(held, NAMES.kind)
	end
	-- A path this menu wrote went with kind File, so both come back together
	-- unless another window changed one of them.
	if patch.kind == "file" and patch.path == nil then
		-- Only the kind was this menu's: File comes back on the path stored
		-- now, which another window may have chosen; the writer keeps it.
		patch.keep_path = true
	elseif patch.kind == "file" and patch.path == "" then
		patch.kind, patch.path = nil, nil
	end
	if next(patch) ~= nil and not write(page, settings, hooks, patch) then return end
	table.sort(held)
	edit.held = if #held > 0 then table.concat(held, ", ") .. " changed elsewhere; Undo kept " .. (if #held == 1 then "it" else "them") else nil
	edit.touched = {}
	edit.label, edit.path_seen = saved_label(settings, page.name), saved_path(settings, page.name)
	TextEdit.set(edit.title, edit.label)
	TextEdit.set(edit.path, edit.path_seen)
	edit.tab, edit.issue, edit.issue_field, edit.checkedPath, edit.blob = shown_kind(ctx, page.name), nil, nil, nil, nil
	blur(edit, hooks)
end

local function act_on(page: C.PageUi, act: string, value: string?, ctx: C.ViewCtx, hooks: any): boolean
	local edit = page.edit
	local settings = ctx.settings
	if act == "page-appearance" then
		if edit then close(page, ctx, hooks) else begin(page, ctx, hooks) end
	elseif act == "page-title" or act == "page-logo" then
		edit = begin(page, ctx, hooks)
		if act == "page-logo" then edit.tab = "file" end
		edit.field = if act == "page-title" then "title" else "path"
		hooks.focus(if edit.field == "title" then A.TITLE else A.PATH)
	elseif not edit then
		return false
	elseif act == "page-edit-close" then
		close(page, ctx, hooks)
	elseif act == "page-field-done" then
		if edit.field == "path" then commit_path(page, settings, hooks) else commit_title(page, settings, hooks) end
		if not edit.issue then blur(edit, hooks) end
	elseif act == "page-undo" then
		undo(page, ctx, hooks)
	else
		local name = page.name
		if act == "page-kind" then
			if not Mark.valid_kind(value) or value == "sphere" and sphere_logo(ctx, name) == nil then return true end
			A.flush(page, settings, hooks)
			edit.tab, edit.issue, edit.issue_field = value, nil, nil
			blur(edit, hooks)
			if shown_kind(ctx, name) == value then return true end
			if value ~= "file" then
				write(page, settings, hooks, { kind = value })
			elseif trim(edit.path.text) ~= "" then
				-- File with a remembered path: check that file and show it at once.
				commit_path(page, settings, hooks, true)
			end
		elseif act == "page-icon" then
			if edit.tab == "icon" and Mark.valid_icon(value) then
				A.flush(page, settings, hooks)
				blur(edit, hooks)
				write(page, settings, hooks, if Mark.kind(settings, name) == "icon" then { icon = value } else { icon = value, kind = "icon" })
			end
		elseif act == "page-colour" then
			local n = tonumber(value)
			if (edit.tab == "auto" or edit.tab == "initial" or edit.tab == "icon") and n and n % 1 == 0 and n >= 1 and n <= Mark.COLOURS then
				A.flush(page, settings, hooks)
				blur(edit, hooks)
				write(page, settings, hooks, { color = n })
			end
		elseif act == "page-file-pick" then
			if edit.tab == "file" and value then
				commit_title(page, settings, hooks)
				blur(edit, hooks)
				commit_path(page, settings, hooks, true, value)
			end
		elseif act == "page-title-reset" then
			TextEdit.set(edit.title, "")
			blur(edit, hooks)
			commit_title(page, settings, hooks)
		else
			return false
		end
	end
	return true
end

-- The menu's acts. True when `act` was one of them. The File tab looks for
-- images in the project's folder once per opening of the menu, and Auto looks
-- again when the menu opens: a logo added today shows at once.
function A.act(page: C.PageUi, act: string, value: string?, ctx: C.ViewCtx, hooks: any): boolean
	local before = page.edit
	local handled = act_on(page, act, value, ctx, hooks)
	local edit = page.edit
	if edit and not before then hooks.find_logo(page.name) end
	if edit and edit.tab == "file" and not edit.search and page.cwd then edit.search = hooks.look(page.cwd) end
	return handled
end

return A
