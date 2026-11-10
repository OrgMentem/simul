--!strict
-- The header (key `top`) and the note under it (CSS in top.css). A wide
-- window shows them in both views; a narrow screen (640 px wide or less, or
-- 500 px high or less) hides them for the one row at the roster's foot
-- (lib/v_row.luau, 0.84.0).
--
-- Node keys under `main.app`: `top` > `views`, `tabs` > `search` > `field` >
-- `editor` (Search.HEAD), and `tr`; then `note`.

local C = require("./contracts")
local U = require("./ui")
local Card = require("./v_card")
local Search = require("./search")
local TextEdit = require("./textedit")

local Top = {}

Top.LANES = { "needs", "working", "idle", "fleet" } :: { C.Lane }

-- Lane names as the bar, the lane toggle and the lane headers show them.
Top.LABEL = { needs = "needs you", working = "working", idle = "idle", fleet = "fleet" } :: { [string]: string }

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

local VIEWS = {
	{ id = "agents", act = "view-agents" },
	{ id = "projects", act = "view-projects" },
}

local function view_tab(ctx: C.ViewCtx, id: string, act: string): any
	local list = ctx.list
	local kids: { any } = {}
	local cap = Card.key(act, "views")
	if cap ~= nil then
		table.insert(kids, U.keycap(cap))
	end
	table.insert(kids, U.text("ar-vtab-t", id, "t"))
	if list ~= nil then
		local n = if id == "agents" then #list.agents else list.facts.projects
		table.insert(kids, U.text("ar-vtab-n", tostring(n), "n"))
	end
	local node = U.el("button", {
		key = "v-" .. id,
		class = "ar-vtab" .. (if ctx.ui.view == id then " is-on" else ""),
		title = id,
		actions = { click = act },
	}, kids)
	return if ctx.ui.search_open then U.keep_tap(node, act) else node
end

local LAYERS = {
	{ "git", "branch", "branch, changed files, commits to push" },
	{ "rumen", "list-checks", "open beads and their priorities" },
	{ "forge", "merge", "open pull requests and issues" },
	{ "repos", "folder", "repositories without a project card" },
}

export type Layer = { name: string, icon: string, title: string, on: boolean }

-- Layers add project facts only; each roster remembers its own choices. A
-- layer whose source this machine lacks (no rumen; no gh, Forgejo token or
-- rumen for forge) is not offered. The header shows them as chips, the one
-- row's view switch in its hold (lib/v_row.luau).
function Top.layer_list(ctx: C.ViewCtx): { Layer }
	local have: any = if ctx.layers ~= nil then ctx.layers.have else nil
	local out: { Layer } = {}
	for _, spec in LAYERS do
		if (spec[1] == "rumen" or spec[1] == "forge") and (have == nil or have[spec[1]] ~= true) then
			continue
		end
		table.insert(out, { name = spec[1], icon = spec[2], title = spec[3], on = ctx.ui.layers ~= nil and ctx.ui.layers[spec[1]] == true })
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
		}, { U.icon(layer.icon), U.text("ar-lchip-t", layer.name) })
		table.insert(chips, if ctx.ui.search_open then U.keep_tap(node, "layer=" .. layer.name) else node)
	end
	return U.div("ar-layers", chips, "layers")
end

-- The keyed search stays inside tabs in every layout; CSS moves the group,
-- never its field, so a phone tap keeps its keyboard through the open.
function Top.render(ctx: C.ViewCtx): any
	local views: { any } = {}
	for _, view in VIEWS do
		table.insert(views, view_tab(ctx, view.id, view.act))
	end
	local searching = ctx.ui.search_open == true
	local children: { any } = { U.div("ar-views", views, "views") }
	if ctx.ui.view == "projects" then
		table.insert(children, Top.layers(ctx))
	end
	table.insert(children, Top.tabs(ctx))
	table.insert(children, U.div("ar-fill", {}, "fill"))
	-- One right-hand group: Tern's flex ignores `margin-left: auto`.
	table.insert(children, U.div("ar-tr", {
		U.ibutton("cfg", "sliders", "settings (,)", "sheet-settings", "is-cfg"),
	}, "tr"))
	return U.div("ar-top" .. (if searching then " is-searching" else ""), children, "top")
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
	for _, other in list.facts.others do
		if other.needs > 0 then
			table.insert(lines, U.text("ar-note-l", string.format("window %s: %s · open the roster there", other.window, need_words(other.needs)), "w" .. other.window))
			if other.bar then
				table.insert(lines, U.text("ar-note-l is-bar", "the bar follows window " .. other.window, "bar" .. other.window))
			end
		end
	end
	if #lines == 0 then
		return nil
	end
	return U.div("ar-note", lines, "note")
end

-- The search group (key `tabs`, a name kept so the field's path stays the
-- same): the icon, and the field that overlays it while closed.
function Top.tabs(ctx: C.ViewCtx): any
	local open = ctx.ui.search_open == true
	local buf = Search.buffer(ctx.ui)
	local field: { any } = {
		U.node("input", { key = "editor", text = buf.text, cursor = TextEdit.cursor16(buf), placeholder = if open then "search agents and projects…" else "" }),
	}
	if open then
		table.insert(field, U.ibutton("close", "x", "clear search (esc)", "search-clear", "ar-sx"))
	end
	return U.div("ar-tabs", {
		U.div("ar-search", {
			U.ibutton("icon", "search", "search (/)", "search-toggle", "ar-sico" .. (if Search.active(ctx.ui) then " is-on" else "")),
			U.div("ar-sfield" .. (if open then "" else " is-closed"), field, "field"),
		}, "search"),
	}, "tabs")
end

return Top
