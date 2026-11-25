--!strict
-- The popover tier (user, 2026-11-25, popups prototype): the view menu,
-- both sort lists, a working card's to-do or jobs card and the project
-- palette. One rule for all of them: esc closes the open one, a tap outside
-- it only closes it, opening one closes another, and a sheet or the marked
-- pop-out clears them. No scrim, so the roster behind keeps its scroll.
-- Pointer events are filtered (`outside`), not commands: a key can still
-- open a sheet. The look is one rule in view-menu.css. The ⓘ callout
-- (lib/info.luau) is a tip, not a popover, and keeps its own rule.
local Pop = {}

function Pop.open_kind(ui: any): string?
	if ui.layer_edit or ui.layers_open then return "view" end
	if ui.vm_sort_open then return "projects" end
	if ui.vm_lines_open then return "lines" end
	if ui.page and ui.page.edit then return "palette" end
	if ui.picks and next(ui.picks) then return "hud" end
	return nil
end

function Pop.close_all(ui: any)
	ui.layers_open, ui.layer_edit, ui.focus_panel, ui.focus_cursor = nil, nil, nil, nil
	ui.vm_sort_open, ui.vm_lines_open, ui.picks, ui.info = nil, nil, nil, nil
	if ui.page then ui.page.edit = nil end -- Discard the appearance draft, never save it.
end

-- Keep the state to one popover whose trigger still draws in this view
-- (a view or pivot switch, a page, a sheet or the marked pop-out leave
-- none behind that would take the next tap).
function Pop.prepare(ui: any)
	if ui.sheet or ui.ask_pop then
		if Pop.open_kind(ui) then Pop.close_all(ui) end
		return
	end
	if ui.view ~= "projects" or ui.page or ui.pivot == "layer" then ui.vm_sort_open = nil end
	if ui.view ~= "projects" or ui.page or ui.pivot ~= "layer" then ui.vm_lines_open = nil end
	if ui.layers_open or ui.layer_edit then ui.vm_sort_open, ui.vm_lines_open = nil, nil end
	if ui.page and ui.page.edit then ui.layers_open, ui.layer_edit, ui.focus_panel, ui.focus_cursor = nil, nil, nil, nil end
	if ui.picks and Pop.open_kind(ui) ~= "hud" then ui.picks = nil end
end

local function trigger(act: string?, value: any): string?
	if act == "layers" then
		if value == "menu" then return "view" end
		if value == "grid-sort" then return "projects" end
	elseif act == "fc-open" or act == "layer-edit" and value ~= "back" and value ~= "close" then return "view"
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
	if kind == "palette" and (string.find(id, ".pg.head.appearance", 1, true) or string.find(id, ".pg.head.title.", 1, true)) then return false end
	if kind == "view" and (string.match(id, "%.vm%.") or string.match(id, "%.vm$") or ui.focus_panel and id == require("./search").ROW) then return false end
	if (kind == "lines" or kind == "projects") and (string.match(id, "%.sortpop%.") or string.match(id, "%.sortpop$")) then return false end
	if kind == "hud" and string.find(id, ".pillbox.hc", 1, true) then return false end
	Pop.close_all(ui)
	return true
end

return Pop
