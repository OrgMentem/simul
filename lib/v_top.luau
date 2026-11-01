--!strict
-- The header (key `top`) with the lane tabs inside it, and the note under it (CSS in
-- top.css). Both views show them.
--
-- Node keys under `main.app`: `top` > `views`, `tabs` > `t-<lane>`, `tr`
-- (Contracts.path_tab), then `note`; roster.luau places them above `body`.

local C = require("./contracts")
local U = require("./ui")
local Card = require("./v_card")

local Top = {}

Top.LANES = { "needs", "working", "idle", "fleet" } :: { C.Lane }

-- Lane names as the bar, the tabs and the lane headers show them.
Top.LABEL = { needs = "needs you", working = "working", idle = "idle", fleet = "fleet" } :: { [string]: string }

-- Agents per lane, from the agents themselves (the lane counts of the facts add
-- up to the same numbers).
function Top.counts(list: C.List?): { [string]: number }
	local out: { [string]: number } = { needs = 0, working = 0, idle = 0, fleet = 0 }
	if list ~= nil then
		for _, agent in list.agents do
			out[agent.lane] += 1
		end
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
	return U.el("button", {
		key = "v-" .. id,
		class = "ar-vtab" .. (if ctx.ui.view == id then " is-on" else ""),
		title = id,
		actions = { click = act },
	}, kids)
end

-- The bar (key `top`), the only header row: the view tabs (1 agents · 2
-- projects) and the settings icon button at the far right. The lane tabs are
-- its last child: CSS draws them as the phone's second row (640 px or less)
-- and, in a short window, in this row after the view tabs. No brand, count
-- pills, sync status or keys icon (`?` opens the keys sheet; the dock lists
-- it). A refresh that fails raises one toast from the window half.
function Top.render(ctx: C.ViewCtx): any
	local views: { any } = {}
	for _, view in VIEWS do
		table.insert(views, view_tab(ctx, view.id, view.act))
	end
	return U.div("ar-top", {
		U.div("ar-views", views, "views"),
		Top.tabs(ctx),
		U.div("ar-fill", {}, "fill"),
		-- One right-hand group: Tern's flex ignores `margin-left: auto`.
		U.div("ar-tr", {
			U.ibutton("cfg", "sliders", "settings (,)", "sheet-settings", "is-cfg"),
		}, "tr"),
	}, "top")
end

local function need_words(needs: number): string
	if needs == 0 then
		return "nothing needs you"
	elseif needs == 1 then
		return "1 needs you"
	end
	return string.format("%d need you", needs)
end

-- The other-window note (key `note`): `window 2: 1 needs you · open the
-- roster there`, from `facts.others`; nil when no other summary is fresh.
function Top.note(ctx: C.ViewCtx): any?
	local list = ctx.list
	if list == nil or #list.facts.others == 0 then
		return nil
	end
	local lines: { any } = {}
	for _, other in list.facts.others do
		table.insert(lines, U.text("ar-note-l", string.format("window %s: %s · open the roster there", other.window, need_words(other.needs)), "w" .. other.window))
		if other.bar then
			table.insert(lines, U.text("ar-note-l is-bar", "the bar follows window " .. other.window, "bar" .. other.window))
		end
	end
	return U.div("ar-note", lines, "note")
end

-- The lane tabs (key `tabs`, inside the bar; children `t-<lane>` with their
-- counts); CSS shows them only at 640 px or less, where one lane shows at a
-- time, and in a short window. The lane is marked in the agents view only.
function Top.tabs(ctx: C.ViewCtx): any
	local counts = Top.counts(ctx.list)
	local tabs: { any } = {}
	for _, lane in Top.LANES do
		local n = counts[lane]
		local class = "ar-tab is-" .. lane
		if ctx.ui.view == "agents" and ctx.ui.lane == lane then
			class ..= " is-on"
		end
		if n == 0 then
			class ..= " is-zero"
		end
		local kids: { any } = { U.text("ar-tab-l", Top.LABEL[lane], "l") }
		if ctx.list ~= nil then
			table.insert(kids, U.text("ar-tab-n", tostring(n), "n"))
		end
		table.insert(tabs, U.el("button", {
			key = "t-" .. lane,
			class = class,
			actions = { click = "lane=" .. lane },
		}, kids))
	end
	return U.div("ar-tabs", tabs, "tabs")
end

return Top
