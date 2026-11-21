--!strict
-- The layers button and each layer's sheet (dev/composable-projects-view.md,
-- "Layer views"; user, 2026-11-21, of the layer-views prototype: "3").
--
-- The chips live behind one Layers button: on the Mac the top row's (Top.
-- layers), whose chips hang under it in a popover; on a narrow or short pane
-- a floating button over the cards, just above the thumb row on the thumb's
-- side, whose chips rise over it. A chip is two parts: its switch (a tap
-- turns the layer on or off), then, while the layer is on, a pen. The pen
-- opens that layer's sheet: its place on project cards and its card in
-- cards by layer, as segmented rows each led by the icon of the pivot it
-- changes (lib/layer_views.luau). On a phone the chips drop and the sheet
-- docks over the thumb row with no scrim, so the cards answer each tap (a
-- phone draws one column, so it has no width row); on the Mac the popover
-- turns into the sheet. ‹ goes back to the chips, × closes. While a sheet
-- is open in cards by layer, its layer's card scrolls into view (roster).
--
-- Acts: `layers=toggle|close` the chips; `layer-edit=<id>|back|close` a
-- sheet; `layer-view=<id>:<place|shape|span>:<value>` a choice.
local C = require("./contracts")
local LayerViews = require("./layer_views")
local Shapes = require("./v_layer_shapes")
local Top = require("./v_top")
local U = require("./ui")

local Sheet = {}

local SHAPE_WORD: { [string]: string } = { list = "List", table = "Table", bars = "Bars" }
local PLACE_WORD: { [string]: { string } } = {
	head = { "Name", "Beside the project name" },
	line = { "Header", "A widget on the header line" },
	row = { "Row", "Its own row" },
	off = { "Off", "Hidden on project cards" },
}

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

-- A layer's choices as segmented rows; empty when it has none here.
function Sheet.rows(ui: any, col: any, phone: boolean): { any }
	local out: { any } = {}
	local places = LayerViews.places(col)
	if #places > 0 then
		local opts: { { string } } = {}
		for _, p in places do
			local word = PLACE_WORD[p]
			local label = if p == "row" and col.row_label ~= nil then col.row_label else word[1]
			table.insert(opts, { p, label, word[2], "layer-view=" .. col.id .. ":place:" .. p })
		end
		table.insert(out, U.el("div", { key = "place", class = "ar-lrowe", title = "On project cards" }, {
			U.icon("folder"), seg("seg", opts, LayerViews.place(ui, col)),
		}))
	end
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
	if not phone then
		local opts: { { string } } = {}
		for span = 1, 3 do
			table.insert(opts, { tostring(span), tostring(span) .. "×", if span == 1 then "1 column wide" else tostring(span) .. " columns wide", "layer-view=" .. col.id .. ":span:" .. tostring(span) })
		end
		table.insert(kids, seg("span", opts, tostring(view.span)))
	end
	if #kids > 1 then
		table.insert(out, U.el("div", { key = "card", class = "ar-lrowe", title = "Its card in cards by layer" }, kids))
	end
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
			title = layer.label .. ": place and card",
			attrs = { ["aria-label"] = layer.label .. ": place and card" },
			actions = { click = "layer-edit=" .. layer.name },
		}, { U.icon("pen") }))
	end
	return U.div("ar-lsplit" .. (if layer.on then " is-on" else "") .. (if editing then " is-editing" else ""), kids, layer.name)
end

-- A layer's sheet: ‹ back to the chips, its icon and name, ×; its rows.
function Sheet.card(ui: any, layer: Top.Layer, col: any, phone: boolean): any
	local kids: { any } = {
		U.div("ar-lcard-h", {
			U.el("button", { key = "back", class = "ar-lcard-b", title = "Back to the layers", attrs = { ["aria-label"] = "Back to the layers" }, actions = { click = "layer-edit=back" } }, { U.icon("arrow-left") }),
			U.icon(layer.icon),
			U.text("ar-lcard-n", layer.label, "n"),
			U.el("button", { key = "x", class = "ar-lcard-b", title = "Close", attrs = { ["aria-label"] = "Close" }, actions = { click = "layer-edit=close" } }, { U.icon("x") }),
		}, "head"),
	}
	local rows = Sheet.rows(ui, col, phone)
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

-- The phone's nodes after the one row: the docked sheet, or the floating
-- button (with its chips while they are up). None on the Mac or outside the
-- projects view.
function Sheet.floating(ctx: C.ViewCtx): { any }
	local ui = ctx.ui
	if ui.view ~= "projects" or not narrow(ui) then return {} end
	local layer, col = editing(ctx)
	if layer ~= nil and col ~= nil then
		return { U.div("ar-lsheet", { Sheet.card(ui, layer, col, true) }, "lsheet") }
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
	local chips: { any } = {}
	for _, l in layers do table.insert(chips, Sheet.chip(l, false)) end
	local scrim = U.el("button", { key = "lfab-bg", class = "ar-ldial-bg", attrs = { ["aria-label"] = "Close layers" }, actions = { click = "layers=close" } })
	return { scrim, U.div("ar-lfab-box is-open", { U.div("ar-ldial", chips, "dial"), button }, "lfab") }
end

-- The Mac's popover under the layers button, for the roster's layer slot,
-- or nil while it is closed.
function Sheet.popover(ctx: C.ViewCtx): any?
	local ui = ctx.ui
	if ui.layers_open ~= true or ui.view ~= "projects" or narrow(ui) then return nil end
	local layer, col = editing(ctx)
	local body: { any } = {}
	if layer ~= nil and col ~= nil then
		table.insert(body, Sheet.card(ui, layer, col, false))
	else
		local chips: { any } = {}
		for _, l in Top.layer_list(ctx) do table.insert(chips, Sheet.chip(l, false)) end
		table.insert(body, U.div("ar-lp-chips", chips, "chips"))
	end
	local props: any = { key = "lpop", role = "ar.layers", size = "sm", anchor = { node = "main.app.row.layers.Layers", side = "below" } }
	local backdrop = U.el("button", { key = "backdrop", class = "ar-lp-bg", attrs = { ["aria-label"] = "Close" }, actions = { click = "layers=close" } })
	return U.node("col", nil, { U.div("ar-lp-layer", { backdrop, U.node("overlay", props, { U.div("ar-lp", body, "body") }) }, "scrim") })
end

-- An act of the layers button or a sheet. Returns the layer whose card the
-- roster scrolls into view (a sheet that opens, a choice made in it), else
-- nil.
function Sheet.act(ui: any, act: string, value: string): string?
	if act == "layers" then
		local open = if value == "close" then false else ui.layers_open ~= true
		ui.layers_open = if open then true else nil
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
			-- A phone's sheet docks in the chips' place.
			if ui.layer_edit ~= nil and narrow(ui) then ui.layers_open = nil end
		end
		return ui.layer_edit
	end
	if act == "layer-view" then
		local id, what, arg = string.match(value, "^([^:]+):(%a+):(.*)$")
		if id == nil or what == nil or arg == nil then return nil end
		if LayerViews.set(ui, id, what, arg) and ui.layer_edit == id then return id end
		return nil
	end
	return nil
end

-- Esc: a sheet goes back (the Mac: to the chips; a phone: closed), then the
-- chips close. True when it took the key.
function Sheet.escape(ui: any): boolean
	if ui.layer_edit ~= nil then
		ui.layer_edit = nil
		if narrow(ui) then ui.layers_open = nil end
		return true
	end
	if ui.layers_open then
		ui.layers_open = nil
		return true
	end
	return false
end

return Sheet
