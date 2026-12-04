--!strict
-- The view menu: the layers (user, 2026-11-23: "im considering moving the
-- layers toggle to the current find/filter pane (effectively becoming a
-- 'what you can see' menu). this would avoid a floating button over the
-- content on mobile"; then prototype/view-menu, design B2, 2026-11-24), and
-- find's spheres (0.316.0, lib/find_spheres.luau).
--
-- Find's pill holds two controls before its magnifier (0.316.0, the user,
-- 2026-12-02, prototype/find-focus: "current eye menu becomes a layer menu
-- when on projects/layer screens. none yet on agents screen"; "change it to
-- a layers icon - eye will be focus"):
--   layers  Projects only: Tern's layers icon opens this menu. A plain
--           button, so the tap opens it without the keyboard; with find
--           open it drops the keyboard and keeps the filter (roster.luau,
--           `layers=menu`).
--   eye     focus, wherever spheres are on (M.eye): with find open it folds
--           or unfolds the spheres over the field; closed, it opens find
--           with them. Keep-typing fields, so the keyboard comes up or
--           stays.
--
-- The spheres over find (`find_spheres`): with find open and its text empty,
-- or by the eye, the sphere rows and then the focus line (Follow Focus |
-- All | Choose, ⓘ, Edit mapping) stand right over the field, all
-- keep-typing fields; typing folds them into the eye. ⇥ in find puts the
-- keys' cursor in them (lib/focus_controls.luau).
--
-- The layers: the head holds the pivot. The rows show the layers in their
-- order (check, icon, name, then the pen while on); a row drags to a new
-- place (Tern 0.9.32 `drag`). A pen's sheet takes the menu's place in the
-- menu's own box; ‹ comes back.
--
-- No scrim (user, 2026-11-24: "i want to be able to scroll the content
-- behind the menu, without the menu closing"): the content keeps its
-- scroll; a tap on its empty room closes the menu (roster.luau gives the
-- root that tap while the menu is up) and a tap on a control there only
-- closes it (lib/pop.luau). The Mac's menu hangs from find's pill; a
-- phone's rises 6 px over the row, half the block at most, and the spheres
-- over find take the room the keyboard leaves (view-menu.css).
--
-- Acts (`layers=`): `menu` the layers button, `close`, `stay` (the menu's
-- own empty room). The project grid uses `grid-sort` to open its list and
-- `sort:<key>` to pick an order. State: `ui.layers_open`,
-- `ui.vm_sort_open`, `ui.vm_sort_n`/`vm_sort_at` (the chip’s pop),
-- `ui.vm_drag_ids` (the rows' order for a drop); the spheres over find keep
-- theirs in `ui.find_spheres`.
local U = require("./ui")
local Sort = require("./project_sort")
local FindSpheres = require("./find_spheres")

local M = {}

local function F(): any
	return require("./focus_controls")
end

local function Sheet(): any
	return require("./v_layer_sheet")
end

-- The eye: focus. With spheres on it names those in view (the Mac; a phone
-- has no room, so its eye turns the accent while some are out of view)
-- and counts the agents out of view that need you, in quiet ink: no
-- warning colour (user, 2026-12-02: "the user has opted to focus
-- (probably) so calling them so loudly is counterproductive"). Find open,
-- its chevron says what a tap does; closed, a phone draws only the count,
-- a slashed eye and the number on Find's outline (view-menu.css; round 6,
-- design B), or nothing when none hidden needs you.
function M.eye(ctx: any, open_find: boolean): any?
	local ui = ctx.ui
	if not F().ready(ctx) or ui.sheet ~= nil or ui.page ~= nil then return nil end
	local shown = open_find and (FindSpheres.shown(ui) or ui.focus_panel == true)
	local words = F().words(ctx.focus_view, ctx.focus_counts)
	local need = ctx.focus_counts.need
	local kids: { any } = { U.div("ar-fc-eye", { U.icon("eye") }, "badge") }
	if words ~= "All" then table.insert(kids, U.text("ar-fc-name", words, "name")) end
	if need > 0 then
		table.insert(kids, U.text("ar-fc-n", tostring(need), "n"))
		table.insert(kids, U.div("ar-fc-hid", { U.icon("eye-off"), U.text("", tostring(need), "n") }, "hid"))
	end
	if open_find then table.insert(kids, U.icon(if shown then "chev" else "chev-up")) end
	local title = (if shown then "Hide" else "Show") .. " the spheres in view" .. (if words ~= "All" then " (" .. words .. ")" else "")
		.. (if need > 0 then " · " .. tostring(need) .. " hidden " .. (if need == 1 then "agent needs" else "agents need") .. " you" else "")
	return U.keep_tap(U.el("button", {
		key = "scope",
		class = "ar-fc-scope ar-vm-eye is-focus" .. (if shown then " is-on" else "") .. (if words ~= "All" then " is-some" else "")
			.. (if need > 0 then " has-need" else ""),
		title = title,
		attrs = { ["aria-label"] = title, ["aria-expanded"] = tostring(shown) },
	}, kids), if open_find then "fc-ff" else "fc-ffo")
end

-- The layers' button, in Projects: Tern's layers icon, then the chevron.
-- No count of the layers that are on (user, 2026-11-24: "a count of the
-- number of seen layers in the navbar is low value and confuses the
-- user"). A phone's kept filter leaves the pill to the filter and the
-- eye (view-menu.css): the button comes back with find open or cleared.
function M.layers_button(ctx: any): any?
	local ui = ctx.ui
	if ui.view ~= "projects" then return nil end
	local open = M.up(ui)
	return U.el("button", {
		key = "layers-menu",
		class = "ar-fc-scope ar-vm-eye is-layers" .. (if open then " is-on" else ""),
		title = "What you see: layers",
		attrs = { ["aria-label"] = "What you see: layers", ["aria-expanded"] = tostring(open), ["aria-haspopup"] = "dialog" },
		actions = { click = "layers=menu" },
	}, { U.div("ar-fc-eye", { U.icon("layers") }, "badge"), U.icon(if open then "chev-up" else "chev") })
end

-- The menu's own values of `layers=`; true when it took one.
function M.act(ui: any, value: string, edit_board: boolean?): boolean
	if value == "close" or value == "menu" then
		ui.vm_sort_open, ui.focus_panel, ui.focus_cursor = nil, nil, nil
		return false
	end
	-- A tap on the menu's own empty room: nothing (the content's tap closes it).
	if value == "stay" then return true end
	if ui.view ~= "projects" or (ui.pivot == "layer" and not edit_board) or ui.page ~= nil then
		return value == "grid-sort" or value == "sort-fallback" or string.sub(value, 1, 5) == "sort:"
	end
	if value == "grid-sort" then
		ui.vm_sort_open = if ui.vm_sort_open then nil else true
		return true
	end
	if value == "sort-fallback" then
		-- The stored fact is unavailable. Turn round the default the chip shows.
		ui.vm_sort, ui.vm_sort_rev, value = nil, nil, "sort:"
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
-- on, then its grip (Tern's `grip` icon: it says the row drags). A div,
-- not a button: Tern's `drag` starts from neither a button nor a field.
-- The pen is a button, so a drag from it does nothing.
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
	table.insert(kids, U.grip())
	return U.div("ar-vm-line", kids, layer.name)
end

-- What a card stands for (Top.PIVOTS): the row's pivot toggle, here too so
-- the row's toggle can later open another page. Like the row's toggles, a
-- tap anywhere on it switches (user, 2026-11-24: "the by Sphere/Layer toggle
-- should occur wherever the user clicks on the toggle, not just the unseen
-- side").
local function pivot_seg(ctx: any): any
	local kids, act, title = require("./v_top").pivot_toggle(ctx, true, "ar-vm-pv", "vm-pivot")
	return U.el("button", U.slide({ key = "pivot", class = "ar-vm-pivot", title = title, attrs = { ["aria-label"] = title }, actions = { click = act } }), kids)
end

local function layers(ctx: any): any
	local list = require("./v_top").layer_list(ctx)
	local ids: { string } = {}
	for _, l in list do table.insert(ids, l.name) end
	local rows: { any } = {}
	for _, l in list do table.insert(rows, line(l)) end
	-- Touch and hold a row (a mouse: press), then drag it to its place;
	-- M.dragged turns the drop into a layer-view order.
	ctx.ui.vm_drag_ids = ids
	local kids: { any } = {
		U.div("ar-vm-head", { U.text("ar-vm-gl", "Group by:", "gl"), pivot_seg(ctx) }, "head"),
		U.el("div", { key = "list", class = "ar-vm-list", drag = "vm-drag" }, rows),
	}
	return U.div("ar-vm-sec is-layers", kids, "layers")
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

-- The sphere rows' scroller path, for the cursor's field focus: the Mac's
-- spheres hang from find's pill, a phone's follow the row (M.floating).
function M.spheres_path(ui: any): string
	return (if Sheet().narrow(ui) then "main.app.vm" else "main.app.row.find.vm") .. ".spheres.list.inner"
end

-- The spheres over find (lib/find_spheres.luau): the note, the sphere rows in
-- their scroller, then the focus line right over the field. All of it
-- keeps the keyboard: its controls are keep-typing fields, and a field
-- lies behind the rest (the section's, as U.keep_scroll's, and the
-- menu's for its padding). The rows and Stop following Focus act on their
-- click, so a hold or a drag on them picks nothing (lib/focus_controls.luau
-- `list_control`); their acts return before `perform` would close find.
-- The menu takes no click of its own. ⇥'s cursor keeps it up over text
-- that would fold it.
local function find_spheres(ctx: any): any?
	local ui = ctx.ui
	if ui.search_open ~= true or not F().ready(ctx) or ui.sheet ~= nil or ui.page ~= nil then return nil end
	local keys = ui.focus_panel == true
	local folding = not keys and FindSpheres.folding(ui)
	if not keys and not folding and not FindSpheres.shown(ui) then return nil end
	local top, list, note = F().body(ctx)
	-- The field first: the focus line's buttons draw over it.
	local kids: { any } = { U.tap_field("ar-keep-back", "keep-stay") }
	if note ~= nil then table.insert(kids, note) end
	table.insert(kids, list)
	table.insert(kids, top)
	return U.el("div", { key = "vm", class = "ar-vm is-keys ar-keep-active" .. (if folding then " is-folding" else ""), attrs = { role = "dialog", ["aria-label"] = "Spheres in view" } }, {
		U.tap_field("ar-keep-back", "keep-stay"),
		U.div("ar-vm-sec is-spheres ar-keep-inner", kids, "spheres"),
	})
end

-- The spheres over find, the layers' menu, or a layer's sheet in the menu's
-- place (nil when none is up).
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
	local spheres = find_spheres(ctx)
	if spheres ~= nil then return spheres end
	if ui.layers_open ~= true or ui.view ~= "projects" then return nil end
	return U.el("div", { key = "vm", class = "ar-vm", attrs = { role = "dialog", ["aria-label"] = "What you see: layers" }, actions = { click = "layers=stay" } }, { layers(ctx) })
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

-- A tap in find hides the menu (view-menu.css); it closes it too, so a
-- key typed there reaches find.
function M.close(ui: any)
	ui.layers_open, ui.layer_edit, ui.vm_sort_open = nil, nil, nil
end

return M
