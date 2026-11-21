--!strict
-- The layers button and each layer's sheet (dev/composable-projects-view.md,
-- "Layer views"; user, 2026-11-21, of the layer-views prototype: "3", and
-- of the layer-order prototype, design A after three rounds).
--
-- The chips live behind one Layers button: on the Mac the foot row's (Top.
-- layers), on a narrow or short pane a floating button over the cards, just
-- above the thumb row on the thumb's side. Either way they are one column
-- at the bottom right, over the foot row, in the layers' order, with no
-- dimming: the cards stay in sight, so each toggle shows its effect. A chip
-- is two parts: its switch
-- (a tap turns the layer on or off), then, while the layer is on, a pen.
-- Under the chips, Reorder puts ↑ and ↓ in a short grey stub out of each
-- chip's edge end (a phone: the thumb's side); the chip keeps its place
-- and its rounded end. Done takes them away. The pen opens that
-- layer's sheet in the chips' place: its card in cards by layer, then where
-- each of its facts shows on project cards and its options (lib/
-- v_layer_values.luau). On a phone the sheet docks over the thumb row.
-- ‹ goes back to the chips, × closes. While a sheet is open in cards by
-- layer, its layer's card scrolls into view (roster).
--
-- Acts: `layers=toggle|close|reorder|done` the chips;
-- `layer-edit=<id>|back|close` a sheet; `layer-view=<id>:<what>:<value>` a
-- choice or a move (LayerViews.set).
local C = require("./contracts")
local LayerViews = require("./layer_views")
local Shapes = require("./v_layer_shapes")
local Values = require("./v_layer_values")
local Top = require("./v_top")
local U = require("./ui")

local Sheet = {}

local SHAPE_WORD: { [string]: string } = { list = "List", table = "Table", bars = "Bars" }

-- Whether the pane is a phone's: the floating button and the docked sheet
-- (the row's own layers button hides there, top.css).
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
			title = o[3],
			actions = { click = o[4] },
		}, { U.text("ar-lseg-l", o[2], "l") }))
	end
	return U.div("ar-lseg", kids, key)
end

-- A layer's choices: its card row, then its facts and options.
function Sheet.rows(ui: any, col: any): { any }
	local out: { any } = {}
	local available = Shapes.available(col)
	local view = LayerViews.view(ui, col, available)
	local kids: { any } = { U.icon("columns") }
	if #available > 1 then
		local opts: { { string } } = {}
		for _, shape in available do
			local word = SHAPE_WORD[shape] or shape
			table.insert(opts, { shape, word, "A " .. string.lower(word) .. " card", "layer-view=" .. col.id .. ":shape:" .. shape })
		end
		table.insert(kids, seg("shape", opts, view.shape))
	end
	if #kids > 1 then
		table.insert(out, U.el("div", { key = "card", class = "ar-lrowe", title = "Its card in cards by layer" }, kids))
	end
	for _, row in Values.rows(ui, col) do table.insert(out, row) end
	return out
end

-- A chip: its switch, then its pen while it is on.
function Sheet.chip(layer: Top.Layer, editing: boolean): any
	local kids: { any } = {
		U.el("button", {
			key = "t",
			class = "ar-lsplit-t",
			title = (if layer.on then "Turn off " else "Turn on ") .. layer.label .. ": " .. layer.title,
			actions = { click = "layer=" .. layer.name },
		}, { U.icon(layer.icon), U.text("ar-lsplit-l", layer.label, "l"), if layer.on then nil else U.icon("plus") }),
	}
	if layer.on then
		table.insert(kids, U.el("button", {
			key = "e",
			class = "ar-lsplit-e" .. (if editing then " is-on" else ""),
			title = layer.label .. ": facts and card",
			attrs = { ["aria-label"] = layer.label .. ": facts and card" },
			actions = { click = "layer-edit=" .. layer.name },
		}, { U.icon("pen") }))
	end
	return U.div("ar-lsplit" .. (if layer.on then " is-on" else "") .. (if editing then " is-editing" else ""), kids, layer.name)
end

-- A chip in reorder mode: the chip as it is, then its ↑ and ↓ in a short
-- stub that starts under it (dimmed at either end; CSS turns the row for a
-- left thumb). Fixed controls have upper-case keys, which no layer id can
-- take (Layers.valid_id).
local function order_row(layer: Top.Layer, ids: { string }): any
	local function arrow(key: string, icon: string, word: string, step: number): any
		local to = LayerViews.moved(ids, layer.name, step)
		local title = "Move " .. layer.label .. " " .. word
		return U.el("button", {
			key = key,
			class = "ar-lorder" .. (if to == nil then " is-none" else ""),
			title = title,
			attrs = { ["aria-label"] = title },
			actions = if to ~= nil then { click = "layer-view=" .. layer.name .. ":order:" .. to } else nil,
		}, { U.icon(icon) })
	end
	return U.div("ar-lorow", { Sheet.chip(layer, false), U.div("ar-loext", { arrow("Up", "arrow-up", "up", -1), arrow("Down", "arrow-down", "down", 1) }, "Ext") }, layer.name)
end

-- The chips in the layers' order (with their arrows in reorder mode), then
-- Reorder or Done.
local function chips(ui: any, layers: { Top.Layer }): { any }
	local ids: { string } = {}
	for _, l in layers do table.insert(ids, l.name) end
	local reorder = ui.layers_reorder == true
	local out: { any } = {}
	for _, l in layers do table.insert(out, if reorder then order_row(l, ids) else Sheet.chip(l, false)) end
	table.insert(out, U.el("button", {
		key = "Reorder",
		class = "ar-lreorder" .. (if reorder then " is-done" else ""),
		title = if reorder then "Done" else "Change the layers' order",
		actions = { click = if reorder then "layers=done" else "layers=reorder" },
	}, { U.icon(if reorder then "check" else "list"), U.text("ar-lreorder-l", if reorder then "Done" else "Reorder", "l") }))
	return out
end

-- A layer's sheet: ‹ back to the chips, its icon and name, ×; its rows.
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

-- The nodes after the one row in the projects view. The Mac: while the top
-- row's button has them up, the chips (or the open sheet) in a column at the
-- bottom right (layers.css). A phone: the docked sheet, or the floating
-- button with its chips rising over it while they are up, over a clear
-- scrim that closes them.
function Sheet.floating(ctx: C.ViewCtx): { any }
	local ui = ctx.ui
	if ui.view ~= "projects" then return {} end
	local layer, col = editing(ctx)
	if not narrow(ui) then
		if ui.layers_open ~= true then return {} end
		if layer ~= nil and col ~= nil then return { U.div("ar-lside is-sheet", { Sheet.card(ui, layer, col) }, "lside") } end
		return { U.div("ar-lside", chips(ui, Top.layer_list(ctx)), "lside") }
	end
	if layer ~= nil and col ~= nil then
		return { U.div("ar-lsheet", { Sheet.card(ui, layer, col) }, "lsheet") }
	end
	local layers = Top.layer_list(ctx)
	local count = 0
	for _, l in layers do
		if l.on then count += 1 end
	end
	local open = ui.layers_open == true
	local button = U.el("button", {
		key = "button",
		class = "ar-lfab" .. (if open then " is-on" else ""),
		title = "Layers",
		attrs = { ["aria-label"] = if open then "Close layers" else "Layers, " .. tostring(count) .. " on" },
		actions = { click = "layers=toggle" },
	}, { U.icon(if open then "x" else "layers"), if open then nil else U.text("ar-lfab-n", tostring(count), "n") })
	if not open then return { U.div("ar-lfab-box", { button }, "lfab") } end
	local scrim = U.el("button", { key = "lfab-bg", class = "ar-ldial-bg", attrs = { ["aria-label"] = "Close layers" }, actions = { click = "layers=close" } })
	return { scrim, U.div("ar-lfab-box is-open", { U.div("ar-ldial", chips(ui, layers), "dial"), button }, "lfab") }
end

-- An act of the layers button or a sheet. Returns the layer whose card the
-- roster scrolls into view (a sheet that opens, a choice made in it), else
-- nil.
function Sheet.act(ui: any, act: string, value: string): string?
	if act == "layers" then
		if string.sub(value, 1, 6) == "items:" then
			require("./v_layer_shapes").expand(ui, string.sub(value, 7))
			return nil
		end
		-- Reorder and Done keep the chips up.
		if value == "reorder" or value == "done" then
			ui.layers_reorder = if value == "reorder" then true else nil
			return nil
		end
		local open = if value == "close" then false else ui.layers_open ~= true
		ui.layers_open = if open then true else nil
		ui.layer_edit, ui.layers_reorder = nil, nil
		return nil
	end
	if act == "layer-edit" then
		if value == "close" then
			ui.layers_open, ui.layer_edit, ui.layers_reorder = nil, nil, nil
		elseif value == "back" then
			ui.layer_edit = nil
			ui.layers_open = true
		elseif value ~= "" then
			ui.layer_edit = if ui.layer_edit == value then nil else value
			ui.layers_reorder = nil
			-- A phone's sheet docks in the chips' place.
			if ui.layer_edit ~= nil and narrow(ui) then ui.layers_open = nil end
		end
		return ui.layer_edit
	end
	if act == "layer-view" then
		local id, what, arg = string.match(value, "^([^:]+):(%a+):(.*)$")
		if id == nil or what == nil or arg == nil then return nil end
		if what == "head" or what == "row" then
			return if Values.toggle(ui, id, what, arg) and ui.layer_edit == id then id else nil
		end
		if LayerViews.set(ui, id, what, arg) and ui.layer_edit == id then return id end
		return nil
	end
	return nil
end

-- Esc: a sheet goes back (the Mac: to the chips; a phone: closed), then the
-- arrows go, then the chips close. True when it took the key.
function Sheet.escape(ui: any): boolean
	if ui.layer_edit ~= nil then
		ui.layer_edit = nil
		if narrow(ui) then ui.layers_open = nil end
		return true
	end
	if ui.layers_reorder then
		ui.layers_reorder = nil
		return true
	end
	if ui.layers_open then
		ui.layers_open = nil
		return true
	end
	return false
end

return Sheet
