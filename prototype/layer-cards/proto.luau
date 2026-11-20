--!strict
-- PROTOTYPE (layer cards, 2026-11-20; the user: "the toggle is between the per
-- project cards and per layer cards … composable views", design in
-- dev/composable-projects-view.md). Round 2: design B (the user: "B is the best
-- base. but let the layer decide what gets hidden"), with the projects toggle
-- on the view switch's side of the row ("the projects and agents toggles
-- stick to their respective sides"). Design 0 is today: no toggle, cards by
-- project only. Outside a sandbox it is today too, so the tests and a stray
-- merge see today's view. Delete this folder when the design lands.
local Bar = require("./protobar")

local P = {}

Bar.setup({
	name = "layer cards",
	kv = "proto_layer_cards_v2",
	default = "quiet",
	designs = {
		{ key = "now", letter = "0", label = "today" },
		{ key = "quiet", letter = "B", label = "cards by layer, the layer folds its quiet folders" },
	},
})

local enabled = tern ~= nil and Bar.enabled() and tern.getenv("SIMUL_FIXTURE") == "1"

function P.design(): string
	return if enabled then Bar.design() else "now"
end

-- What a projects card stands for: `project` or `layer` (`ui.pivot`).
function P.pivot(ctx: any): string
	if P.design() == "now" then return "project" end
	return if ctx.ui.pivot == "layer" then "layer" else "project"
end

-- Whether the toggle shows (every design but today).
function P.toggle(): boolean
	return P.design() ~= "now"
end

function P.event(ev: any, rerender: () -> ()): boolean
	if not enabled or ev.ev ~= "action" or type(ev.act) ~= "string" or string.sub(ev.act, 1, 4) ~= "tpb-" then
		return false
	end
	local used = Bar.act(ev.act, ev.value, rerender)
	if used then rerender() end
	return used
end

function P.key(key: any, rerender: () -> ()): boolean
	if enabled and Bar.key(key, rerender) then
		rerender()
		return true
	end
	return false
end

function P.render_bar(rerender: () -> ()): any?
	return if enabled then Bar.render(rerender) else nil
end

function P.resized(rerender: () -> ())
	if enabled then Bar.resized(rerender) end
end

return P
