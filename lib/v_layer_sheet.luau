--!strict
-- Each layer's sheet (dev/composable-projects-view.md, "Layer views";
-- user, 2026-11-21, of the layer-views prototype: "3"). The layers
-- themselves live in the view menu behind find's eye (lib/view_menu.luau):
-- a row's pen opens that layer's sheet in the menu's place, in the menu's
-- own box: its card in cards by layer, then where each of its facts shows
-- on project cards and its options (lib/v_layer_values.luau). ‹ goes back
-- to the menu, × closes. While a sheet is open in cards by layer, its
-- layer's card scrolls into view (roster).
--
-- Acts: `layers=menu|close|…` the view menu (lib/view_menu.luau),
-- `layers=items:<id>` a card's more items; `layer-edit=<id>|back|close` a
-- sheet; `layer-view=<id>:<what>:<value>` a choice or a move
-- (LayerViews.set).
local C = require("./contracts")
local LayerViews = require("./layer_views")
local Shapes = require("./v_layer_shapes")
local Values = require("./v_layer_values")
local Top = require("./v_top")
local U = require("./ui")

local Sheet = {}

local SHAPE_WORD: { [string]: string } = { list = "List", table = "Table", bars = "Bars" }

-- Whether the pane is a phone's: the menu rises over the row and the sheet
-- keeps the thumb's sizes (layers.css `ar-lsheet`).
local function narrow(ui: any): boolean
	return C.narrow(ui.settings_cols, ui.settings_rows)
end
Sheet.narrow = narrow

local function seg(key: string, opts: { { string } }, current: string): any
	local kids: { any } = {}
	for _, o in opts do
		table.insert(kids, U.el("button", {
			key = o[1],
			class = "ar-lseg-b" .. (if o[1] == current then " is-on" else ""),
			actions = { click = o[3] },
		}, { U.text("ar-lseg-l", o[2], "l") }))
	end
	return U.div("ar-lseg", kids, key)
end

-- A layer's choices: its card row, then its facts and options. The card
-- row sets the layer's card in cards by layer only, so it shows there
-- alone (user, 2026-11-27).
function Sheet.rows(ui: any, col: any): { any }
	local out: { any } = {}
	local available = Shapes.available(col)
	local view = LayerViews.view(ui, col, available)
	local kids: { any } = { U.icon("columns") }
	if #available > 1 and ui.pivot == "layer" then
		local opts: { { string } } = {}
		for _, shape in available do
			local word = SHAPE_WORD[shape] or shape
			table.insert(opts, { shape, word, "layer-view=" .. col.id .. ":shape:" .. shape })
		end
		table.insert(kids, seg("shape", opts, view.shape))
	end
	if #kids > 1 then
		table.insert(out, U.el("div", { key = "card", class = "ar-lrowe", title = "Its card in cards by layer" }, kids))
	end
	for _, row in Values.rows(ui, col) do table.insert(out, row) end
	return out
end

-- A layer's sheet: ‹ back to the menu, its icon and name, ×; its rows.
function Sheet.card(ui: any, layer: Top.Layer, col: any): any
	local kids: { any } = {
		U.div("ar-lcard-h", {
			U.el("button", { key = "back", class = "ar-lcard-b", title = "Back to the layers", attrs = { ["aria-label"] = "Back to the layers" }, actions = { click = "layer-edit=back" } }, { U.icon("arrow-left") }),
			U.icon(layer.icon),
			U.el("span", { class = "ar-lcard-n", text = layer.label, title = layer.label, key = "n" }),
			U.el("button", { key = "x", class = "ar-lcard-b", title = "Close", attrs = { ["aria-label"] = "Close" }, actions = { click = "layer-edit=close" } }, { U.icon("x") }),
		}, "head"),
	}
	local rows = Sheet.rows(ui, col)
	if #rows == 0 then table.insert(kids, U.text("ar-lcard-none", "Nothing to choose here.", "none")) end
	for _, r in rows do table.insert(kids, r) end
	return U.div("ar-ledit", kids, "edit-" .. layer.name)
end

-- The open sheet's layer and its column, while the layer is on.
local function editing(ctx: C.ViewCtx): (Top.Layer?, any?)
	local id = ctx.ui.layer_edit
	if id == nil then return nil, nil end
	for _, layer in Top.layer_list(ctx) do
		if layer.name == id and layer.on then
			return layer, require("./v_projects").column(ctx, id)
		end
	end
	return nil, nil
end
Sheet.editing = editing

-- The nodes after the one row: a phone's view menu (or a layer's sheet in
-- its place). The Mac's hangs from find's pill (lib/v_row.luau).
function Sheet.floating(ctx: C.ViewCtx): { any }
	return require("./view_menu").floating(ctx)
end

-- An act of the view menu or a sheet. Returns the layer whose card the
-- roster scrolls into view (a sheet that opens, a choice made in it), else
-- nil.
function Sheet.act(ui: any, act: string, value: string): string?
	if act == "layers" then
		if string.sub(value, 1, 6) == "items:" then
			require("./v_layer_shapes").expand(ui, string.sub(value, 7))
			return nil
		end
		-- A layer card's quiet line shows or hides its quiet folders.
		if string.sub(value, 1, 6) == "quiet:" then
			require("./v_layer_shapes").toggle(ui, value)
			return nil
		end
		-- The menu's own values: its tabs and the sort.
		if require("./view_menu").act(ui, value) then return nil end
		-- `menu` (the eye) opens or closes the menu, opening at Areas;
		-- `close` closes it.
		local open = if value == "close" then false else ui.layers_open ~= true
		ui.layers_open = if open then true else nil
		if open then ui.vm_tab = nil end
		ui.layer_edit = nil
		return nil
	end
	if act == "layer-edit" then
		if value == "close" then
			ui.layers_open, ui.layer_edit = nil, nil
		elseif value == "back" then
			ui.layer_edit = nil
			ui.layers_open = true
		elseif value ~= "" then
			ui.layer_edit = if ui.layer_edit == value then nil else value
			-- A phone's sheet takes the menu's place; ‹ brings it back.
			if ui.layer_edit ~= nil and narrow(ui) then ui.layers_open = nil end
		end
		return ui.layer_edit
	end
	if act == "layer-view" then
		local id, what, arg = string.match(value, "^([^:]+):(%a+):(.*)$")
		if id == nil or what == nil or arg == nil then return nil end
		if what == "head" or what == "row" or what == "start" then
			return if Values.toggle(ui, id, what, arg) and ui.layer_edit == id then id else nil
		end
		if LayerViews.set(ui, id, what, arg) and ui.layer_edit == id then return id end
		return nil
	end
	return nil
end

-- Esc: a sheet goes back (the Mac: to the menu; a phone: closed), then the
-- sort's list closes, then the menu. True when it took the key.
function Sheet.escape(ui: any): boolean
	if ui.layer_edit ~= nil then
		ui.layer_edit = nil
		if narrow(ui) then ui.layers_open = nil end
		return true
	end
	if ui.vm_sort_open then
		ui.vm_sort_open = nil
		return true
	end
	if ui.layers_open then
		ui.layers_open = nil
		return true
	end
	return false
end

return Sheet
