--!strict
-- Whether a modal layer that the route knows by no `ui.sheet` covers the view:
-- the folder move, the Spheres setup and the Kit updates over the new-agent
-- form, and the compaction sheet. Then nothing behind it takes a key and no
-- hint shows (lib/route.luau `modal`).
return function(roster: any): boolean
	local Move = require("./v_move")
	if Move.owned_sheet(Move.owner(roster)) ~= nil then return true end
	local ui = roster.ui
	local setup = require("./spheres_editor").setup(ui)
	if setup ~= nil and setup.editor ~= nil and setup.editor.sheet ~= nil then return true end
	if require("./new_kit_waiting").shown(ui) then return true end
	-- A sheet or a marked request's pop-out takes the compaction sheet's place.
	return ui.sheet == nil and ui.ask_pop == nil and require("./compact_sheet").up(ui, roster.list)
end
