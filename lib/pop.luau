--!strict
-- The popover tier (user, 2026-11-25, popups prototype): the view menu,
-- both sort lists, a working card's to-do or jobs card and the project
-- palette. One rule for all of them: esc closes the open one, a tap outside
-- it only closes it, opening one closes another, and a sheet or the marked
-- pop-out clears them. No scrim, so the roster behind keeps its scroll.
-- Pointer events are filtered (`outside`), not commands: a key can still
-- open a sheet. The look is one rule in view-menu.css. The ⓘ callout
-- (lib/info.luau) is a tip, not a popover, and keeps its own rule.
local require = require("./once")(function(path: string): any return (require(path)) end)
local Pop = {}

local function raw_kind(ui: any): string?
	if ui.layer_edit or ui.layers_open then return "view" end
	if ui.vm_sort_open then return "projects" end
	if ui.vm_lines_open then return "lines" end
	if ui.page and ui.page.edit then return "palette" end
	if ui.picks and next(ui.picks) then return "hud" end
	return nil
end

-- The popover that takes taps and esc; none while a sheet or the marked
-- pop-out is up (the layer above owns the input then).
function Pop.open_kind(ui: any): string?
	if ui.sheet ~= nil or ui.ask_pop ~= nil then return nil end
	return raw_kind(ui)
end

-- `keep_draft`: a sheet over a project page keeps its appearance menu open
-- (it comes back when the sheet closes); every other close shuts it. The
-- roster saves a typed name or path before (lib/page_appearance.luau `flush`).
function Pop.close_all(ui: any, keep_draft: boolean?)
	ui.layers_open, ui.layer_edit, ui.focus_panel, ui.focus_cursor = nil, nil, nil, nil
	ui.vm_sort_open, ui.vm_lines_open, ui.picks, ui.info = nil, nil, nil, nil
	if ui.page and not keep_draft then ui.page.edit = nil end
end

-- The panes whose HUD card drew in this render (lib/v_stream.luau). A
-- module table, not `ui`: a crew member renders with copies of ctx and ui
-- (lib/v_crew.luau).
local drawn: { [number]: boolean } = {}

function Pop.hud_drawn(pane: number)
	drawn[pane] = true
end

-- After a render: drop each HUD pick whose card did not draw (its turn
-- finished, its agent moved, its jobs ended), so it takes no later tap.
function Pop.prune_huds(ui: any)
	if ui.picks then
		for pane in ui.picks do
			if not drawn[pane] then ui.picks[pane] = nil end
		end
	end
	table.clear(drawn)
end

-- Keep the state to one popover whose trigger still draws in this view
-- (a view or pivot switch, a page, a sheet or the marked pop-out leave
-- none behind that would take the next tap). Under a sheet the project
-- palette's draft stays, and so does a tip the sheet opened.
function Pop.prepare(ui: any, edit_board: boolean?)
	if ui.sheet or ui.ask_pop then
		local kind = raw_kind(ui)
		if kind ~= nil and kind ~= "palette" then Pop.close_all(ui, true) end
		return
	end
	if ui.view ~= "projects" or ui.page or (ui.pivot == "layer" and not edit_board) then ui.vm_sort_open = nil end
	if ui.view ~= "projects" or ui.page or ui.pivot ~= "layer" then ui.vm_lines_open = nil end
	if ui.layers_open or ui.layer_edit then ui.vm_sort_open, ui.vm_lines_open = nil, nil end
	if ui.page and ui.page.edit then ui.layers_open, ui.layer_edit, ui.focus_panel, ui.focus_cursor = nil, nil, nil, nil end
	if ui.picks and raw_kind(ui) ~= "hud" then ui.picks = nil end
end

local function trigger(act: string?, value: any): string?
	if act == "layers" then
		if value == "menu" then return "view" end
		if value == "grid-sort" then return "projects" end
	elseif act == "layer-edit" and value ~= "back" and value ~= "close" then return "view"
	elseif act == "vm-lines" and string.match(value or "", ":open$") then return "lines"
	elseif act == "stream-pick" then return "hud"
	elseif act == "page-appearance" or act == "page-title" or act == "page-logo" then return "palette" end
	return nil
end

-- Opening a different popover replaces this one. Its own trigger keeps its
-- existing toggle behaviour. The cold popup opens through cold-pop; a cold
-- recommendation with a summary is an inline card, not a popup.
function Pop.before(ui: any, act: string, value: string?)
	local current = Pop.open_kind(ui)
	if not current then return end
	local target = trigger(act, value)
	if target and target ~= current or act == "cold-pop" or act == "view-agents" or act == "view-projects" or act == "page-open" then
		Pop.close_all(ui)
	end
end

-- Paths distinguish the same act inside a popover and on the content behind
-- it (e.g. a layer's pivot, a HUD fold, or an info button). This also covers
-- native field taps, switches and list selections, which do not send clicks.
function Pop.outside(ui: any, ev: any): boolean
	if ev.ev ~= "action" and ev.ev ~= "focus" and ev.ev ~= "select" and ev.ev ~= "change" and ev.ev ~= "activate" then return false end
	local kind = Pop.open_kind(ui)
	if not kind then return false end
	local id = ev.id or ""
	if ev.ev == "focus" and id == "main.app" then return false end
	if trigger(ev.act, ev.value) then return false end
	-- The palette's head bar (mark, title field, reset, Undo) is its own.
	if kind == "palette" and (string.find(id, ".pg.head.", 1, true) or string.sub(id, -8) == ".pg.head") then return false end
	if kind == "view" then
		if string.match(id, "%.vm%.") or string.match(id, "%.vm$") then return false end
		-- The spheres' acts are the menu's own wherever they come from (the
		-- Mac dock's hints send them too).
		local act = ev.act or ""
		if string.sub(act, 1, 3) == "fc-" or string.sub(act, 1, 6) == "focus-" then return false end
		if ev.ev == "focus" and id == require("./search").ROW then
			-- Spheres opened from find (⇥) keep find; a tap on find otherwise
			-- closes the menu and still focuses find.
			if not ui.focus_panel then Pop.close_all(ui) end
			return false
		end
	end
	if (kind == "lines" or kind == "projects") and (string.match(id, "%.sortpop%.") or string.match(id, "%.sortpop$")) then return false end
	if kind == "hud" and string.find(id, ".pillbox.hc", 1, true) then return false end
	Pop.close_all(ui)
	-- The appearance menu blocks nothing: the tap that closes it still does its job.
	return kind ~= "palette"
end

return Pop
