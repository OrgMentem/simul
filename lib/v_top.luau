--!strict
-- The header (key `top`) with the lane tabs inside it, and the note under it (CSS in
-- top.css). Both views show them.
--
-- Node keys under `main.app`: `top` > `views`, `tabs` > `search` >
-- `field` > `editor`, `t-<lane>` (Contracts.path_tab), and `tr`; then `note`.

local C = require("./contracts")
local Carousel = require("./carousel")
local U = require("./ui")
local Card = require("./v_card")
local Search = require("./search")
local TextEdit = require("./textedit")

local Top = {}

Top.LANES = { "needs", "working", "idle", "fleet" } :: { C.Lane }

-- Lane names as the bar, the tabs and the lane headers show them.
Top.LABEL = { needs = "needs you", working = "working", idle = "idle", fleet = "fleet" } :: { [string]: string }

-- Agents per lane, from the agents themselves (the lane counts of the facts add
-- up to the same numbers). The idle lane counts the fleet too, and its
-- background rows (0.79.0: there is no fleet lane).
function Top.counts(list: C.List?): { [string]: number }
	local out: { [string]: number } = { needs = 0, working = 0, idle = 0, fleet = 0 }
	if list ~= nil then
		for _, agent in list.agents do
			local lane = agent.own_lane or agent.lane
			out[if lane == "fleet" then "idle" else lane] += 1
		end
		out.idle += #(list.background or {})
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

-- Layers add project facts only; each roster remembers its own choices. A
-- chip whose source this machine lacks (no rumen; no gh, Forgejo token or
-- rumen for forge) is not shown.
function Top.layers(ctx: C.ViewCtx): any
	local have: any = if ctx.layers ~= nil then ctx.layers.have else nil
	local chips: { any } = {}
	for _, spec in LAYERS do
		if (spec[1] == "rumen" or spec[1] == "forge") and (have == nil or have[spec[1]] ~= true) then
			continue
		end
		local on = ctx.ui.layers ~= nil and ctx.ui.layers[spec[1]] == true
		local node = U.el("button", {
			key = spec[1],
			class = "ar-lchip" .. (if on then " is-on" else ""),
			title = spec[3],
			actions = { click = "layer=" .. spec[1] },
		}, { U.icon(spec[2]), U.text("ar-lchip-t", spec[1]) })
		table.insert(chips, if ctx.ui.search_open then U.keep_tap(node, "layer=" .. spec[1]) else node)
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

-- Search is always the first child of `tabs`. CSS hides only the lane pills
-- on wide windows and in the phone's projects view. It never moves the field
-- to another parent. The lane is marked in the agents view only.
function Top.tabs(ctx: C.ViewCtx): any
	local counts = Top.counts(ctx.visible or ctx.list)
	local open = ctx.ui.search_open == true
	local buf = Search.buffer(ctx.ui)
	local field: { any } = {
		U.node("input", { key = "editor", text = buf.text, cursor = TextEdit.cursor16(buf), placeholder = if open then "search agents and projects…" else "" }),
	}
	if open then
		table.insert(field, U.ibutton("close", "x", "clear search (esc)", "search-clear", "ar-sx"))
	end
	local tabs: { any } = {
		U.div("ar-search", {
			U.ibutton("icon", "search", "search (/)", "search-toggle", "ar-sico" .. (if Search.active(ctx.ui) then " is-on" else "")),
			U.div("ar-sfield" .. (if open then "" else " is-closed"), field, "field"),
		}, "search"),
	}
	for _, lane in Top.LANES do
		if lane == "fleet" then
			continue -- 0.79.0: the fleet is in the idle lane
		end
		local n = counts[lane]
		local class = "ar-tab is-" .. lane .. require("./snooze").lane_class(ctx, lane)
		if ctx.ui.view == "agents" and ctx.ui.lane == lane then
			class ..= " is-on"
		end
		if n == 0 then
			class ..= " is-zero"
		end
		if ctx.glide_caught == lane then
			class ..= " is-glide-caught"
		end
		local kids: { any } = { U.text("ar-tab-l", Top.LABEL[lane], "l") }
		if ctx.list ~= nil then
			-- Keyed by the count, so a count that went up is a new node that pops.
			-- The lane with the open card puts its place first, `2/6` (the
			-- carousel, lib/carousel.luau).
			local up = ctx.bumped ~= nil and ctx.bumped[lane] == true
			local at = if #(ctx.list.crews or {}) == 0 then Carousel.place(ctx, lane) else nil
			table.insert(kids, U.text("ar-tab-n" .. (if up then " is-up" else "") .. Carousel.tick(ctx, lane), (if at ~= nil then tostring(at) .. "/" else "") .. tostring(n), "n" .. (if up then tostring(n) else "")))
		end
		local node = U.el("button", {
			key = "t-" .. lane,
			class = class,
			actions = { click = "lane=" .. lane },
		}, kids)
		table.insert(tabs, if open then U.keep_tap(node, "lane=" .. lane) else node)
	end
	return U.div("ar-tabs", tabs, "tabs")
end

return Top
