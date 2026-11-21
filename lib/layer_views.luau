--!strict
-- Each layer's view (dev/composable-projects-view.md, "Layer views"; user,
-- 2026-11-21, of the layer-views prototype: variant 3 of design D). A layer
-- suggests its place on project cards and its card in cards by layer
-- (Facts.Column `place` and `view`); your choices, made in a layer's sheet
-- (lib/v_layer_sheet.luau), lie over them and are saved with the view
-- (`ui.layer_views`, lib/view_state.luau). Pure: no tern, no I/O.
--
--   place  on a project card: `head` beside the name (git only), `line` a
--          widget on the line under the header, `row` a row of its own
--          (agents: their lines; history: the last-session line), `off`
--   shape  its card in cards by layer: `list`, `table` or `bars` (the
--          shapes its values allow, Shapes.available)
--   span   that card's width: 1 to 3 columns (one on a narrow screen)
local LayerViews = {}

export type Choice = { place: string?, shape: string?, span: number? }
export type View = { shape: string, span: number }

local PLACES: { [string]: boolean } = { head = true, line = true, row = true, off = true }
local SHAPES: { [string]: boolean } = { list = true, table = true, bars = true }

-- The places a layer can take: git sits beside the name, the others on the
-- header line; every layer can have a row or be hidden. Repos (`cards`)
-- has a card of its own per folder and no place to choose.
function LayerViews.places(col: any): { string }
	if col.place == "cards" then return {} end
	if col.id == "git" then return { "head", "row", "off" } end
	return { "line", "row", "off" }
end

-- The card a layer's column gets in cards by layer: its suggestion, your
-- choice over it; a shape its values do not allow falls back to a list.
function LayerViews.view(ui: any, col: any, available: { string }): View
	local shape, span = col.view.shape or "list", col.view.span or 1
	local mine: Choice? = if ui.layer_views ~= nil then ui.layer_views[col.id] else nil
	if mine ~= nil then
		shape = mine.shape or shape
		span = mine.span or span
	end
	if not table.find(available, shape) then shape = "list" end
	return { shape = shape, span = math.clamp(span, 1, 3) }
end

-- Where a layer shows on a project card: your choice, else the layer's
-- suggestion (`view.place`), else a row (git: beside the name).
function LayerViews.place(ui: any, col: any): string
	if col.place == "cards" then return "cards" end
	local mine: Choice? = if ui.layer_views ~= nil then ui.layer_views[col.id] else nil
	local place = if mine ~= nil then mine.place else nil
	if place ~= nil and table.find(LayerViews.places(col), place) then return place end
	place = col.view.place
	if place ~= nil and table.find(LayerViews.places(col), place) then return place end
	return if col.place == "head" then "head" else "row"
end

-- A choice from a sheet: `what` is place, shape or span. Returns whether
-- it was a valid one (and so stored).
function LayerViews.set(ui: any, id: string, what: string, arg: string): boolean
	local value: any = nil
	if what == "place" and PLACES[arg] then
		value = arg
	elseif what == "shape" and SHAPES[arg] then
		value = arg
	elseif what == "span" then
		local n = tonumber(arg)
		if n ~= nil and n == math.floor(n) and n >= 1 and n <= 3 then value = n end
	end
	if value == nil then return false end
	ui.layer_views = ui.layer_views or {}
	local mine: Choice = ui.layer_views[id] or {}
	if what == "place" then mine.place = value elseif what == "shape" then mine.shape = value else mine.span = value end
	ui.layer_views[id] = mine
	return true
end

-- A saved value as it came back (lib/view_state.luau): a table of known
-- fields by layer id, anything else dropped.
function LayerViews.read(v: any): { [string]: Choice }?
	if type(v) ~= "table" then return nil end
	local out: { [string]: Choice } = {}
	for id, c in v do
		if type(id) ~= "string" or type(c) ~= "table" then continue end
		local mine: Choice = {}
		if type(c.place) == "string" and PLACES[c.place] then mine.place = c.place end
		if type(c.shape) == "string" and SHAPES[c.shape] then mine.shape = c.shape end
		if type(c.span) == "number" and c.span >= 1 and c.span <= 3 then mine.span = math.floor(c.span) end
		if next(mine :: any) ~= nil then out[id] = mine end
	end
	return if next(out) ~= nil then out else nil
end

return LayerViews
