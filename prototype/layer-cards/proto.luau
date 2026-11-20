--!strict
-- PROTOTYPE (layer cards, 2026-11-20; the user: "the toggle is between the per
-- project cards and per layer cards … composable views", design in
-- dev/composable-projects-view.md). The pivot toggle and three designs of the
-- cards by layer, behind the prototype bar. Design 0 is today: no toggle, cards
-- by project only. Outside a sandbox it is today too, so the tests and a
-- stray merge see today's view. Delete this folder when a design lands.
local Bar = require("./protobar")

local P = {}

Bar.setup({
	name = "layer cards",
	kv = "proto_layer_cards",
	default = "list",
	designs = {
		{ key = "now", letter = "0", label = "today" },
		{ key = "list", letter = "A", label = "a card per layer" },
		{ key = "worst", letter = "B", label = "a card per layer, quiet ones folded" },
		{ key = "matrix", letter = "C", label = "one table, a column per layer" },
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
