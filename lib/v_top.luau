--!strict
-- Lane counts and labels, the projects view's layers and the other-window
-- note (key `note`; CSS in top.css). The header itself is the one row
-- (lib/v_row.luau): since 0.93.0 the Mac and the phone draw the same row,
-- on top of a wide window and at the foot of a narrow one.

local C = require("./contracts")
local U = require("./ui")

local Top = {}

Top.LANES = { "needs", "working", "idle", "fleet" } :: { C.Lane }

-- Lane names as the bar, the lane toggle and the lane headers show them.
Top.LABEL = { needs = "Needs you", working = "Working", idle = "Idle", fleet = "Fleet" } :: { [string]: string }

-- Agents per lane, from the agents themselves (the lane counts of the facts add
-- up to the same numbers); the fleet lane counts its background rows too.
function Top.counts(list: C.List?): { [string]: number }
	local out: { [string]: number } = { needs = 0, working = 0, idle = 0, fleet = 0 }
	if list ~= nil then
		for _, agent in list.agents do
			out[agent.own_lane or agent.lane] += 1
		end
		out.fleet += #(list.background or {})
	end
	return out
end

local LAYERS = {
	{ "git", "branch", "Branch, changed files, commits to push", "Git" },
	{ "rumen", "list-checks", "Open beads and their priorities", "Rumen" },
	{ "forge", "merge", "Open pull requests and issues", "Forge" },
	{ "repos", "folder", "Repositories without a project card", "Repos" },
}

export type Layer = { name: string, label: string, icon: string, title: string, on: boolean }

-- Layers add project facts only; each roster remembers its own choices. A
-- layer whose source this machine lacks (no rumen; no gh, Forgejo token or
-- rumen for forge) is not offered. A wide row shows them as chips, the
-- narrow row's view switch in its hold (lib/v_row.luau).
function Top.layer_list(ctx: C.ViewCtx): { Layer }
	local have: any = if ctx.layers ~= nil then ctx.layers.have else nil
	local out: { Layer } = {}
	for _, spec in LAYERS do
		if (spec[1] == "rumen" or spec[1] == "forge") and (have == nil or have[spec[1]] ~= true) then
			continue
		end
		table.insert(out, { name = spec[1], icon = spec[2], title = spec[3], label = spec[4], on = ctx.ui.layers ~= nil and ctx.ui.layers[spec[1]] == true })
	end
	return out
end

function Top.layers(ctx: C.ViewCtx): any
	local chips: { any } = {}
	for _, layer in Top.layer_list(ctx) do
		local node = U.el("button", {
			key = layer.name,
			class = "ar-lchip" .. (if layer.on then " is-on" else ""),
			title = layer.title,
			actions = { click = "layer=" .. layer.name },
		}, { U.icon(layer.icon), U.text("ar-lchip-t", layer.label) })
		table.insert(chips, if ctx.ui.search_open then U.keep_tap(node, "layer=" .. layer.name) else node)
	end
	return U.div("ar-layers", chips, "layers")
end

local function need_words(needs: number): string
	if needs == 1 then
		return "1 needs you"
	end
	return string.format("%d need you", needs)
end

-- The other-window note (key `note`): a line for each other window that has
-- an agent that needs you, `window 2: 1 needs you · open the roster there`
-- (from `facts.others`; each roster lists only its own window's agents, so
-- this is the one sign of them). A window with nothing that needs you has no
-- line (user, 2026-11-04: "not sure if I need to know?"), and no bar
-- follower line either: a window with an empty queue holds the bar only while
-- no window has a longer one. Nil when no window has a line.
function Top.note(ctx: C.ViewCtx): any?
	local list = ctx.list
	if list == nil then
		return nil
	end
	local lines: { any } = {}
	for _, other in ctx.focus_others or list.facts.others do
		if other.needs > 0 then
			table.insert(lines, U.text("ar-note-l", string.format("Window %s: %s · open the roster there", other.window, need_words(other.needs)), "w" .. other.window))
			if other.bar then
				table.insert(lines, U.text("ar-note-l is-bar", "The bar follows window " .. other.window, "bar" .. other.window))
			end
		end
	end
	if #lines == 0 then
		return nil
	end
	return U.div("ar-note", lines, "note")
end
return Top
