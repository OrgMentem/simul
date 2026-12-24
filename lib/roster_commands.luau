--!strict
-- A surface block has no PaneUI.shortcut. Publish the scope on its small
-- dock, not in shared kv: the palette follows the pane in this window.
local require = require("./once")(function(path: string): any return (require(path)) end)
local Commands = {}
local commands: { [string]: { icon: string, description: string } } = {
	["view-agents"] = { icon = "users", description = "Group agents by activity while Simul has focus." },
	["view-projects"] = { icon = "folder", description = "Show agents and work by project while Simul has focus." },
	["view-kit"] = { icon = "table", description = "See what new omp sessions can use while Simul has focus." },
	search = { icon = "search", description = "Search the current view while Simul has focus." },
	["sheet-new"] = { icon = "plus", description = "Write the first message for a new agent while Simul has focus." },
	["sheet-keys"] = { icon = "keyboard", description = "Show which shortcuts work now while Simul has focus." },
}
local ROLE = "simul.navigation"
local NO_FIND = "simul.navigation.no-find"
local DOCK = { root = "dock", nodes = 1, depth = 0 }

local function role(ui: any): string?
	if ui.sheet or ui.page or ui.editing or ui.search_open or ui.layers_open or ui.leaving or ui.ask_keys
		or require("./pop").open_kind(ui) or require("./tour").drawn(ui) then return nil end
	if ui.view == "projects" and ui.arena_kit then
		local kit: any = require("./kit_state").get(ui)
		if kit and (kit.find or kit.project_focus or kit.selected or kit.display) then return nil end
		-- The Spheres update screen still lets you leave Kit with 1 or 2.
		if not kit or not kit.active then return NO_FIND end
	end
	return ROLE
end

function Commands.decorate(roster: any, view: any)
	roster.command_role = if view.dock and not view.layer then role(roster.ui) else nil
	if view.dock then view.dock.p.role = roster.command_role end
end

local function allows(scope: string?, act: string): boolean
	return scope == ROLE or (scope == NO_FIND and act ~= "search")
end

local function focused(cx: any, act: string): number?
	local pane = cx.session:pane("@focused")
	if not pane or pane.block ~= "simul.roster" then return nil end
	local tree = cx.session:surface(pane.pane, DOCK)
	local root = if tree then tree.main else nil
	return if root and root.p and allows(root.p.role, act) then pane.pane else nil
end

function Commands.register(api: any)
	for _, row in require("./keys") do
		local act = row.act
		if not act or (row.scope ~= "views" and row.scope ~= "agents") then continue end
		local command = commands[act]
		if not command then continue end
		-- Default command bindings would take the plain keys in other panes.
		api.command({ id = act, title = row.label .. " (" .. row.keys[1] .. ")",
			icon = command.icon, description = command.description,
			available = function(cx: any) return focused(cx, act) ~= nil end,
			run = function(cx: any)
				-- A keymap or a direct invocation bypasses the palette check.
				local pane = focused(cx, act)
				if pane then cx.session:event(pane, { ev = "action", id = "dock", act = "roster-command", value = act }) end
			end })
	end
end

-- A sheet can take over after the window opens the palette.
function Commands.action(roster: any, value: any): string?
	local ui = roster.ui
	if not commands[value] or not allows(roster.command_role, value) or not allows(role(ui), value) then return nil end
	if ui.view == "projects" then
		if ui.arena_kit and value == "search" then return "kit-find" end
		if not ui.arena_kit and value == "sheet-new" then return "new-here" end
	end
	return value
end

return Commands
