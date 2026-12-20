--!strict
-- A surface block has no PaneUI.shortcut. Publish the scope on its small
-- dock, not in shared kv: the palette follows the pane in this window.
local Commands = {}
local icons: { [string]: string } = {
	["view-agents"] = "users", ["view-projects"] = "folder", ["view-kit"] = "table",
	search = "search", ["sheet-new"] = "plus", ["sheet-keys"] = "keyboard",
}
local ROLE = "simul.navigation"
local DOCK = { root = "dock", nodes = 1, depth = 0 }

local function role(ui: any): string?
	if ui.sheet or ui.page or ui.editing or ui.search_open or ui.layers_open or ui.leaving or ui.ask_keys
		or require("./pop").open_kind(ui) or require("./tour").drawn(ui) then return nil end
	if ui.view == "projects" and ui.arena_kit then
		local kit: any = require("./kit_state").get(ui)
		if not kit or not kit.active or kit.find or kit.project_focus or kit.selected or kit.display then return nil end
	end
	return ROLE
end

function Commands.decorate(roster: any, view: any)
	roster.command_role = if view.dock and not view.layer then role(roster.ui) else nil
	if view.dock then view.dock.p.role = roster.command_role end
end

local function focused(cx: any): number?
	local pane = cx.session:pane("@focused")
	if not pane or pane.block ~= "simul.roster" then return nil end
	local tree = cx.session:surface(pane.pane, DOCK)
	local root = if tree then tree.main else nil
	return if root and root.p and root.p.role == ROLE then pane.pane else nil
end

local function available(cx: any): boolean
	return focused(cx) ~= nil
end

function Commands.register(api: any)
	for _, row in require("./keys") do
		local act = row.act
		if not act or not icons[act] or (row.scope ~= "views" and row.scope ~= "agents") then continue end
		-- Default command bindings would take the plain keys in other panes.
		api.command({ id = act, title = row.label .. " (" .. row.keys[1] .. ")", icon = icons[act],
			available = available, run = function(cx: any)
				-- A keymap or a direct invocation bypasses the palette check.
				local pane = focused(cx)
				if pane then cx.session:event(pane, { ev = "action", id = "dock", act = "roster-command", value = act }) end
			end })
	end
end

-- A sheet can take over after the window opens the palette.
function Commands.action(roster: any, value: any): string?
	local ui = roster.ui
	if not roster.command_role or not icons[value] or role(ui) ~= roster.command_role then return nil end
	if ui.view == "projects" then
		if ui.arena_kit and value == "search" then return "kit-find" end
		if not ui.arena_kit and value == "sheet-new" then return "new-here" end
	end
	return value
end

return Commands
