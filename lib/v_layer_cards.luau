--!strict
-- The projects view by layer (dev/composable-projects-view.md): a card per
-- layer that is on, a line per folder that the layer has facts about. The
-- same fact table (lib/facts.luau) feeds the cards by project, so a layer
-- reads the same in both pivots. The rows are the project cards' folders in
-- their order (find and areas already applied), then, with the repos chip on,
-- the repositories without a card.
--
-- Designs (prototype/layer-cards; `design`):
--   list    every folder with facts, heaviest first;
--   worst   the folders with weight > 0 as lines, the rest as one quiet line;
--   matrix  one card: a row per folder, a column per layer.
--
-- Node keys: `projects` > `c<k>` (a column) > `l-<layer id>` > `head`, then
-- one line per folder keyed by its folder (`f<hex>`); the matrix is
-- `projects` > `matrix`. A tap on a line opens the project's page (a repo:
-- the git block); a tap on its facts does the cell's own act (git: the git
-- block). The lines are no j/k stops yet: they have no agent or session.
local C = require("./contracts")
local Facts = require("./facts")
local U = require("./ui")

local LayerCards = {}

-- One row of the table: a folder, the name its tile and label come from,
-- and what a tap on its line does.
export type Row = { cwd: string, name: string, act: string }

local HEIGHT = { head = 41, line = 28, gap = 14 }

local function folder_key(cwd: string): string
	return "f" .. (string.gsub(cwd, ".", function(char: string): string
		return string.format("%02x", string.byte(char))
	end))
end

local function bits(cell: Facts.Cell, bit_nodes: (Facts.Cell) -> { any }): any
	local node = U.div("ar-lbits", bit_nodes(cell), "bits")
	if cell.act ~= nil then
		node.p.actions = { click = cell.act }
		node.p.class ..= " is-go"
	end
	return node
end

local function line(row: Row, cell: Facts.Cell, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): any
	local label = C.project_label(ctx.settings, row.name)
	local kids: { any } = {}
	local tile = U.tile(row.name, ctx.logos, label, ctx.settings)
	if tile ~= nil then table.insert(kids, tile) end
	table.insert(kids, U.text("ar-pname", label, "name"))
	table.insert(kids, bits(cell, bit_nodes))
	return U.el("div", {
		class = "ar-prow ar-lline" .. (if cell.weight >= 2 then " is-heavy" else ""),
		key = folder_key(row.cwd),
		title = cell.title,
		actions = { click = row.act },
	}, kids)
end

local function head(col: Facts.Column, n: number): any
	return U.div("ar-phead is-static", {
		U.el("span", { class = "ar-ptile is-repos" }, { U.icon(col.icon) }),
		U.text("ar-pname", col.label, "name"),
		U.text("ar-pstate", tostring(n), "n"),
	}, "head")
end

-- The quiet line of design `worst`: the names of the folders whose facts
-- weigh nothing, after a count.
local function quiet_line(rows: { Row }, ctx: C.ViewCtx): any
	local names: { string } = {}
	for _, row in rows do table.insert(names, C.project_label(ctx.settings, row.name)) end
	return U.el("div", { class = "ar-prow ar-lquiet", key = "quiet", title = table.concat(names, ", ") }, {
		U.text("ar-pstate", tostring(#rows) .. " quiet", "n"),
		U.text("ar-lquiet-names", table.concat(names, " · "), "names"),
	})
end

local function card(col: Facts.Column, rows: { Row }, ctx: C.ViewCtx, design: string, bit_nodes: (Facts.Cell) -> { any }): (any?, number)
	local by: { [string]: Row } = {}
	local order: { string } = {}
	for _, row in rows do
		by[row.cwd] = row
		table.insert(order, row.cwd)
	end
	local lines = Facts.lines(col, order)
	if #lines == 0 then return nil, 0 end
	local kids: { any } = { head(col, #lines) }
	local quiet: { Row } = {}
	for _, l in lines do
		if design == "worst" and l.cell.weight == 0 then
			table.insert(quiet, by[l.cwd])
		else
			table.insert(kids, line(by[l.cwd], l.cell, ctx, bit_nodes))
		end
	end
	if #quiet > 0 then table.insert(kids, quiet_line(quiet, ctx)) end
	return U.div("ar-pbox ar-lcard", kids, "l-" .. col.id), HEIGHT.head + HEIGHT.gap + (#kids - 1) * HEIGHT.line
end

-- The matrix: one card, the layers as columns, a row per folder with facts
-- in any of them, in the card order.
local function matrix(cols: { Facts.Column }, rows: { Row }, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): any?
	local header: { any } = { U.el("span", { class = "ar-mname", key = "name" }) }
	for _, col in cols do
		table.insert(header, U.el("span", { class = "ar-mcell is-head", key = col.id, title = col.title }, { U.icon(col.icon), U.text("ar-mlabel", col.label, "l") }))
	end
	local kids: { any } = { U.div("ar-mrow is-head", header, "head") }
	for _, row in rows do
		local cells: { any } = {}
		local any = false
		for _, col in cols do
			local cell = col.cells[row.cwd]
			if cell ~= nil then
				any = true
				local node = bits(cell, bit_nodes)
				node.p.key = "bits"
				table.insert(cells, U.el("span", { class = "ar-mcell", key = col.id, title = cell.title }, { node }))
			else
				table.insert(cells, U.el("span", { class = "ar-mcell is-empty", key = col.id }))
			end
		end
		if not any then continue end
		local label = C.project_label(ctx.settings, row.name)
		local name: { any } = {}
		local tile = U.tile(row.name, ctx.logos, label, ctx.settings)
		if tile ~= nil then table.insert(name, tile) end
		table.insert(name, U.text("ar-pname", label, "n"))
		table.insert(cells, 1, U.el("span", { class = "ar-mname", key = "name" }, name))
		table.insert(kids, U.el("div", { class = "ar-prow ar-mrow", key = folder_key(row.cwd), actions = { click = row.act } }, cells))
	end
	if #kids == 1 then return nil end
	return U.div("ar-pbox ar-matrix", kids, "matrix")
end

-- The view's children (the `projects` scroller's), or nil when no layer is
-- on or no folder has facts. `columns`: Projects.COLUMNS.
function LayerCards.render(ctx: C.ViewCtx, cols: { Facts.Column }, rows: { Row }, columns: number, design: string, bit_nodes: (Facts.Cell) -> { any }): { any }?
	if #cols == 0 then return nil end
	if design == "matrix" then
		local node = matrix(cols, rows, ctx, bit_nodes)
		return if node ~= nil then { node } else nil
	end
	local stacks: { { any } } = {}
	local heights: { number } = table.create(columns, 0)
	for k = 1, columns do stacks[k] = {} end
	local n = 0
	for _, col in cols do
		local node, height = card(col, rows, ctx, design, bit_nodes)
		if node == nil then continue end
		n += 1
		local k = 1
		for j = 2, columns do
			if heights[j] < heights[k] then k = j end
		end
		node.p.class ..= " ar-ord-" .. tostring(n)
		table.insert(stacks[k], node)
		heights[k] += height
	end
	if n == 0 then return nil end
	local out: { any } = {}
	for k, cards in stacks do
		table.insert(out, U.div("ar-pcol", cards, "c" .. tostring(k)))
	end
	return out
end

return LayerCards
