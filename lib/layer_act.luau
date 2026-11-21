--!strict
-- One act for every layer action (0.198.0; dev/composable-projects-view.md
-- rows 16 and 24): `layer-act=<layer>|<folder>|<item key>|<n>`, the n-th
-- action of a layer card's header (empty folder), of a folder's line (empty
-- key) or of one of its items (lib/v_layer_shapes.luau Shapes.act_of). The
-- roster finds the action again in the fact table, so a node carries no
-- prompt or path. Three kinds: `draft` fills a new agent's prompt in its
-- folder and never sends; `open` opens a file; `refresh` runs the layer's
-- source now, for the folder or for every folder of the card.
local LayerAct = {}

-- What the roster hands in (roster.luau is at Luau's local limit):
-- columns() the fact table's columns now (Projects.columns; a hook, as
-- lib/v_projects.luau requires lib/layer_sources.luau, which requires the
-- sources) · open_new(cwd, prompt) opens the new-agent sheet with the prompt
-- · open_file(path) asks the window to open a file.
export type Hooks = {
	columns: () -> { any },
	open_new: (cwd: string, prompt: string?) -> (),
	open_file: (path: string) -> (),
}

-- The action `value` names, its column and its folder (nil: the header's).
function LayerAct.find(columns: { any }, value: string): (any?, any?, string?)
	local layer, cwd, item, n = string.match(value, "^([^|]*)|([^|]*)|([^|]*)|(%d+)$")
	if layer == nil then
		return nil, nil, nil
	end
	for _, col in columns do
		if col.id ~= layer then
			continue
		end
		local list: { any }? = nil
		if cwd == "" then
			list = col.actions
		else
			local cell = col.cells[cwd]
			if cell ~= nil and item == "" then
				list = cell.actions
			elseif cell ~= nil then
				for _, it in cell.items or {} do
					if it.key == item then list = it.actions end
				end
			end
		end
		local a = if list ~= nil then list[tonumber(n) or 0] else nil
		return a, col, if cwd ~= "" then cwd else nil
	end
	return nil, nil, nil
end

-- Runs the action `value` names. False when the act was not a layer action;
-- an action that is gone (the facts changed under the tap) does nothing.
function LayerAct.run(act: string, value: any, hooks: Hooks): boolean
	if act ~= "layer-act" then
		return false
	end
	if type(value) ~= "string" then
		return true
	end
	local a, col, cwd = LayerAct.find(hooks.columns(), value)
	if a == nil or col == nil then
		return true
	end
	if a.kind == "draft" then
		local at = a.cwd or cwd
		if at ~= nil then hooks.open_new(at, a.prompt) end
	elseif a.kind == "open" and a.path ~= nil then
		hooks.open_file(a.path)
	elseif a.kind == "refresh" then
		local run: ((cwds: { string }) -> ())? = col.refresh
		if run == nil then
			return true
		end
		local folders: { string } = {}
		if a.cwd ~= nil or cwd ~= nil then
			table.insert(folders, (a.cwd or cwd) :: string)
		else
			for folder in col.cells do table.insert(folders, folder) end
			table.sort(folders)
		end
		run(folders)
	end
	return true
end

return LayerAct
