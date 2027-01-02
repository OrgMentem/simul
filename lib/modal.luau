--!strict
-- Whether a modal layer that the route knows by no `ui.sheet` covers the view:
-- the folder move, the Spheres setup and the Kit updates over the new-agent
-- form, and the compaction sheet or the list of projects an agent can move
-- to (lib/session_move.luau) that the last draw showed. Then nothing behind it
-- takes a key and no hint shows (lib/route.luau `modal`).
return function(roster: any): boolean
	local Move = require("./v_move")
	if Move.owned_sheet(Move.owner(roster)) ~= nil then return true end
	local ui = roster.ui
	local setup = require("./spheres_editor").setup(ui)
	if setup ~= nil and setup.editor ~= nil and setup.editor.sheet ~= nil then return true end
	if require("./new_kit_waiting").shown(ui) then return true end
	-- Its state alone does not say that it shows: another layer can take its
	-- place, and the Focus can hide its agent (roster.luau `view`).
	return roster.compact_drawn ~= nil or roster.session_move_drawn ~= nil
end
