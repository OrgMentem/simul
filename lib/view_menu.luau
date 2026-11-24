--!strict
-- The view menu: what you see (user, 2026-11-23: "im considering moving the
-- layers toggle to the current find/filter pane (effectively becoming a
-- 'what you can see' menu). this would avoid a floating button over the
-- content on mobile"; then prototype/view-menu, design B2, 2026-11-24).
--
-- Find's eye opens it. The eye is a plain button, so a tap opens the menu
-- without the keyboard; with find open it drops the keyboard and keeps the
-- filter (roster.luau, `layers=menu`). ⇥ in find opens it at Areas with
-- keep-typing rows instead (lib/focus_controls.luau). Layers | Areas tabs
-- sit at its foot, nearest the thumb; each tab's list scrolls under its
-- fixed head. Projects has both tabs; Agents has the areas only.
--
-- Layers: the head holds what a card stands for (the row's pivot, one
-- button) and, for cards by project, the sort (lib/project_sort.luau), a
-- chip whose list hangs from it over the dimmed layers. The rows are the
-- layers in their order (check, icon, name, then the pen while on); a row
-- drags to a new place (Tern 0.9.32 `drag`). A pen's sheet takes the menu's
-- place in the menu's own box; ‹ comes back.
--
-- No scrim (user, 2026-11-24: "i want to be able to scroll the content
-- behind the menu, without the menu closing"): the content keeps its
-- scroll; a tap on its empty room closes the menu (roster.luau gives the
-- root that tap while the menu is up) and a tap on a control there only
-- closes it (M.outside). The Mac's menu hangs from find's pill; a phone's
-- rises over the row, half the block at most.
--
-- Acts (`layers=`): `menu` the eye, `close`, `stay` (the menu's own empty
-- room), `tab:layers|areas`, `sort-menu` (the sort's list), `sort-open`
-- (the line above the cards), `sort:<key>` (a pick). State: `ui.layers_open`,
-- `ui.vm_tab`, `ui.vm_sort_open`, `ui.vm_sort_n`/`vm_sort_at` (the chip's
-- pop), `ui.vm_drag_ids` (the rows' order for a drop).
local U = require("./ui")
local Sort = require("./project_sort")

local M = {}

local function F(): any
	return require("./focus_controls")
end

local function Sheet(): any
	return require("./v_layer_sheet")
end

-- The eye in find's pill: in Projects always (the layers), in Agents when
-- areas are on. No count of the layers that are on (user, 2026-11-24: "a
-- count of the number of seen layers in the navbar is low value and
-- confuses the user"). The Mac names the areas in view; a phone has no
-- room, so its eye turns the accent while some areas are out of view. A
-- phone's kept filter (find closed) leaves the pill to the filter: the eye
-- comes back with find open.
function M.eye(ctx: any, open_find: boolean, active: boolean): any?
	local ui = ctx.ui
	local areas = F().ready(ctx)
	local projects = ui.view == "projects"
	if not areas and not projects then return nil end
	if active and not open_find and Sheet().narrow(ui) then return nil end
	local open = M.up(ui)
	local kids: { any } = { U.div("ar-fc-eye", { U.icon("eye") }, "badge") }
	local words = if areas then F().words(ctx.focus_view, ctx.focus_counts) else "All"
	if words ~= "All" then table.insert(kids, U.text("ar-fc-name", words, "name")) end
	for _, mark in F().marks(ctx) do table.insert(kids, mark) end
	table.insert(kids, U.icon(if open then "chev-up" else "chev"))
	local title = if projects then "What you see: layers" .. (if areas then " and areas" else "") else "What you see: areas"
	if words ~= "All" then title ..= " (" .. words .. ")" end
	return U.el("button", {
		key = "scope",
		class = "ar-fc-scope ar-vm-eye" .. (if open then " is-on" else "") .. (if words ~= "All" then " is-some" else "")
			.. (if areas and ctx.focus_counts.need > 0 then " has-need" else ""),
		title = title,
		attrs = { ["aria-label"] = title, ["aria-expanded"] = tostring(open), ["aria-haspopup"] = "dialog" },
		actions = { click = "layers=menu" },
	}, kids)
end

-- The menu's own values of `layers=`; true when it took one.
function M.act(ui: any, value: string): boolean
	if value == "close" or value == "menu" then
		ui.vm_sort_open, ui.focus_panel, ui.focus_cursor = nil, nil, nil
		return false
	end
	-- A tap on the menu's own empty room: nothing (the content's tap closes it).
	if value == "stay" then return true end
	if string.sub(value, 1, 4) == "tab:" then
		ui.vm_tab = string.sub(value, 5)
		ui.vm_sort_open = nil
		return true
	end
	if value == "sort-menu" then
		ui.vm_sort_open = if ui.vm_sort_open then nil else true
		return true
	end
	-- The line above the cards: the menu, its sort open.
	if value == "sort-open" then
		ui.layers_open, ui.vm_sort_open, ui.vm_tab, ui.layer_edit = true, true, "layers", nil
		return true
	end
	-- A pick closes the sort's list, and the chip it came from pops with the
	-- new order (`vm_sort_n` keys the pop, so each pick plays it again).
	if string.sub(value, 1, 5) == "sort:" then
		Sort.pick(ui, string.sub(value, 6))
		ui.vm_sort_open = nil
		ui.vm_sort_n, ui.vm_sort_at = (ui.vm_sort_n or 0) + 1, os.time()
		return true
	end
	return false
end

local function button(key: string, class: string, title: string, act: string, kids: { any }): any
	return U.el("button", { key = key, class = class, title = title, attrs = { ["aria-label"] = title }, actions = { click = act } }, kids)
end

-- A layer's row: its switch (check, icon, name), then its pen while it is
-- on. A div, not a button: Tern's `drag` starts from neither a button nor a
-- field. The pen is a button, so a drag from it does nothing.
local function line(layer: any): any
	local title = (if layer.on then "Turn off " else "Turn on ") .. layer.label .. ": " .. layer.title
	local kids: { any } = {
		U.el("div", { key = "t", class = "ar-vm-row" .. (if layer.on then " is-on" else ""), title = title, attrs = { role = "button", ["aria-label"] = title }, actions = { click = "layer=" .. layer.name } }, {
			U.div("ar-fc-check", if layer.on then { U.icon("check") } else {}, "check"),
			U.icon(layer.icon),
			U.text("ar-vm-l", layer.label, "l"),
		}),
	}
	if layer.on then
		table.insert(kids, button("e", "ar-vm-b", layer.label .. " sheet", "layer-edit=" .. layer.name, { U.icon("pen") }))
	end
	return U.div("ar-vm-line", kids, layer.name)
end

-- Sort by's list: a popover that hangs from its chip over the layers, which
-- dim behind it, so it never reads as the layers' own list (user,
-- 2026-11-24: "the sort menu looks visually similar (a ticked list), the
-- selection and reversion to layers is very subtle"). The order in use
-- carries its direction (↓ high to low, ↑ low to high) where the layers
-- carry a check; a tap on it turns it round, a tap on another takes that
-- one in its own direction. ⓘ in its head holds what the order covers.
local function sort_pop(ctx: any): any
	local cur = Sort.current(ctx)
	local dir = Sort.dir(ctx)
	local rows: { any } = {}
	for _, o in Sort.options(ctx) do
		local on = o.key == cur.key
		local label = Sort.label(o, if on then dir else Sort.default(o))
		local kids: { any } = { U.icon(o.icon), U.text("ar-vm-l", label, "l") }
		if o.layer ~= nil then table.insert(kids, U.text("ar-vm-sl", o.layer, "layer")) end
		if on then
			local direction = { U.icon(if dir == "down" then "arrow-down" else "arrow-up") }
			if o.key ~= "" then table.insert(direction, U.text("ar-vm-dw", Sort.words(o, dir), "w")) end
			table.insert(kids, U.div("ar-vm-dir", direction, "dir"))
		end
		local next_dir = if dir == "down" then "up" else "down"
		local title = if on then "Turn round: " .. (if o.key == "" then Sort.label(o, next_dir) else Sort.words(o, next_dir))
			else "Sort by " .. label .. (if o.layer ~= nil then " (" .. o.layer .. ")" else "") .. (if o.key == "" then "" else ", " .. Sort.words(o, Sort.default(o)))
		table.insert(rows, button(if o.key == "" then "today" else o.key, "ar-vm-so" .. (if on then " is-on" else ""), title, "layers=sort:" .. o.key, kids))
	end
	return U.el("div", { key = "sortpop", class = "ar-vm-sortpop", attrs = { role = "menu", ["aria-label"] = "Sort by" } }, {
		U.div("ar-vm-sorthead", {
			U.text("ar-vm-h", "Sort by", "h"),
			require("./info").mark(ctx.ui, "sort", "About the sort", {
				"Sorts the cards by project; with areas grouped, inside each area, and the areas keep your order.",
				"A project with no value goes last. Tap the order in use to turn it round.",
			}),
		}, "head"),
		U.div("ar-vm-sortlist", rows, "list"),
	})
end

-- "Sort" names the control; the value and its arrow say the order now. A
-- pick makes it pop (keyed by the pick, so each one plays it again).
local function sort_chip(ctx: any): any
	local ui = ctx.ui
	local cur = Sort.current(ctx)
	local dir = Sort.dir(ctx)
	local fresh = U.fresh(ctx.now, ui.vm_sort_at)
	local set = cur.key ~= "" or dir ~= Sort.default(cur)
	local label = Sort.label(cur, dir)
	local name = "Sort by: " .. label .. (if cur.key == "" then "" else ", " .. Sort.words(cur, dir))
	return U.el("button", {
		key = "sort" .. tostring(ui.vm_sort_n or 0),
		class = "ar-vm-order ar-vm-sort" .. (if set then " is-set" else "") .. (if ui.vm_sort_open then " is-open" else "") .. (if fresh then " is-fresh" else ""),
		title = name,
		attrs = { ["aria-label"] = name, ["aria-expanded"] = tostring(ui.vm_sort_open == true) },
		actions = { click = "layers=sort-menu" },
	}, { U.text("ar-vm-sk", "Sort", "k"), U.text("ar-vm-ol", label, "l"), U.icon(if dir == "down" then "arrow-down" else "arrow-up") })
end

-- What a card stands for (Top.PIVOTS): the row's pivot toggle, here too so
-- the row's toggle can later open another page. Like the row's toggles, a
-- tap anywhere on it switches (user, 2026-11-24: "the by Area/Layer toggle
-- should occur wherever the user clicks on the toggle, not just the unseen
-- side").
local function pivot_seg(ctx: any): any
	local kids, act, title = require("./v_top").pivot_toggle(ctx, true, "ar-vm-pv")
	return U.el("button", { key = "pivot", class = "ar-vm-pivot", title = title, attrs = { ["aria-label"] = title }, actions = { click = act } }, kids)
end

local function layers(ctx: any): any
	local list = require("./v_top").layer_list(ctx)
	local ids: { string } = {}
	for _, l in list do table.insert(ids, l.name) end
	local rows: { any } = {}
	for _, l in list do table.insert(rows, line(l)) end
	local head_kids: { any } = { pivot_seg(ctx), U.div("ar-fill", {}, "fill") }
	-- The sort orders cards by project only; its list hangs from its chip.
	local sorting = false
	if require("./v_projects").pivot(ctx) ~= "layer" then
		table.insert(head_kids, sort_chip(ctx))
		sorting = ctx.ui.vm_sort_open == true
		if sorting then table.insert(head_kids, sort_pop(ctx)) end
	end
	-- Touch and hold a row (a mouse: press), then drag it to its place;
	-- M.dragged turns the drop into a layer-view order.
	ctx.ui.vm_drag_ids = ids
	local kids: { any } = {
		U.div("ar-vm-head", head_kids, "head"),
		U.el("div", { key = "list", class = "ar-vm-list", drag = "vm-drag" }, rows),
	}
	-- While the sort's list is open, a tap past it closes it and never
	-- reaches a layer: a clear cover over the dimmed layers.
	if sorting then
		table.insert(kids, U.el("button", { key = "sortbg", class = "ar-vm-sortbg", title = "Close the sort", attrs = { ["aria-label"] = "Close the sort" }, actions = { click = "layers=sort-menu" } }))
	end
	return U.div("ar-vm-sec is-layers" .. (if sorting then " is-sorting" else ""), kids, "layers")
end

-- A drop on the layers' list (`{act = "vm-drag", item = <row path>, value =
-- <0-based index>}`) as the roster's own move: `layer-view`, `NAME:order:IDS`.
function M.dragged(ui: any, ev: any): (string?, string?)
	if ev.act ~= "vm-drag" or type(ev.value) ~= "number" or type(ev.item) ~= "string" then return nil, nil end
	local ids = ui.vm_drag_ids
	local name = string.match(ev.item, "([^%.]+)$") or ev.item
	local i = if ids ~= nil then table.find(ids, name) else nil
	if i == nil then return nil, nil end
	local out = table.clone(ids)
	table.remove(out, i)
	table.insert(out, math.clamp(ev.value + 1, 1, #out + 1), name)
	return "layer-view", name .. ":order:" .. table.concat(out, ",")
end

-- The areas: the lens row (Edit mapping at its end) and the rows. Opened by
-- ⇥ from find, its controls keep the keyboard and show the cursor.
local function areas(ctx: any): any
	local top, list = F().body(ctx, not F().open(ctx))
	return U.div("ar-vm-sec is-areas", { top, list }, "areas")
end

-- The area rows' scroller path, for the cursor's field focus: the Mac's
-- menu is in find's pill, a phone's follows the row (M.floating).
function M.areas_path(ui: any): string
	return (if Sheet().narrow(ui) then "main.app.vm" else "main.app.row.find.vm") .. ".areas.list.inner"
end

-- The menu, or a layer's sheet in its place (nil when neither is up).
function M.panel(ctx: any): any?
	local ui = ctx.ui
	local S = Sheet()
	local layer, col = nil, nil
	if ui.view == "projects" then layer, col = S.editing(ctx) end
	if layer ~= nil and col ~= nil then
		-- `ar-lsheet` on a phone: the sheet's thumb sizes (layers.css).
		-- Its own empty room takes `stay`, so a tap there never closes it.
		return U.el("div", { key = "vm", class = "ar-vm is-sheet" .. (if S.narrow(ui) then " ar-lsheet" else ""), actions = { click = "layers=stay" } }, { S.card(ui, layer, col) })
	end
	if ui.layers_open ~= true then return nil end
	local has_layers = ui.view == "projects"
	local has_areas = F().ready(ctx)
	if not has_layers and not has_areas then return nil end
	local kids: { any } = {}
	if has_layers and has_areas then
		local tab = if ui.vm_tab == "areas" then "areas" else "layers"
		table.insert(kids, if tab == "areas" then areas(ctx) else layers(ctx))
		-- No count on Layers (the eye has none either); Areas names those in view.
		table.insert(kids, U.div("ar-vm-tabs", {
			button("layers", "ar-vm-tab" .. (if tab == "layers" then " is-on" else ""), "Layers", "layers=tab:layers",
				{ U.icon("layers"), U.text("ar-vm-tl", "Layers", "l") }),
			button("areas", "ar-vm-tab" .. (if tab == "areas" then " is-on" else ""), "Areas", "layers=tab:areas",
				{ U.icon("eye"), U.text("ar-vm-tl", "Areas", "l"), U.text("ar-vm-tn", F().words(ctx.focus_view, ctx.focus_counts), "n") }),
		}, "tabs"))
	else
		table.insert(kids, if has_areas then areas(ctx) else layers(ctx))
	end
	local keys = if has_areas and F().open(ctx) then " is-keys" else ""
	return U.el("div", { key = "vm", class = "ar-vm" .. keys, attrs = { role = "dialog", ["aria-label"] = "What you see" }, actions = { click = "layers=stay" } }, kids)
end

-- The Mac's menu hangs from find's pill, over the eye (v_row.luau).
function M.inline(ctx: any): any?
	if Sheet().narrow(ctx.ui) then return nil end
	return M.panel(ctx)
end

-- A phone's menu (or a layer's sheet in its place), after the row.
function M.floating(ctx: any): { any }
	if not Sheet().narrow(ctx.ui) then return {} end
	local panel = M.panel(ctx)
	return if panel ~= nil then { panel } else {}
end

-- Whether the menu (or a layer's sheet in its place) is up.
function M.up(ui: any): boolean
	return ui.layers_open == true or ui.layer_edit ~= nil
end

-- The acts the menu's own controls send; any other act comes from behind it.
local OWN: { [string]: boolean } = { layers = true, layer = true, ["layer-edit"] = true, ["layer-view"] = true, pivot = true, info = true }

-- True when `act` came from a control behind the open menu: the roster
-- then closes the menu instead of acting, as a tap past a popover does.
-- The areas' acts (`fc-`, `focus-`) are the menu's own; a card's
-- `layers=items:` (more items) is not.
function M.outside(ui: any, act: string, value: string?): boolean
	if not M.up(ui) then return false end
	if act == "layers" and value ~= nil and string.sub(value, 1, 6) == "items:" then return true end
	if OWN[act] then return false end
	return string.sub(act, 1, 3) ~= "fc-" and string.sub(act, 1, 6) ~= "focus-"
end

-- A tap in find hides the menu (view-menu.css); it closes it too, so a
-- key typed there reaches find.
function M.close(ui: any)
	ui.layers_open, ui.layer_edit, ui.vm_sort_open = nil, nil, nil
end

return M
