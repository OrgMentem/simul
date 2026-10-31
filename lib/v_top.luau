--!strict
-- The top bar, the notes under it and the phone's lane tabs (wave 2, Agents
-- view slice; CSS in top.css). Both views show them.
--
-- Node keys under `main.app`: `top`, `note`, `banner`, `tabs` > `t-<lane>`
-- (Contracts.path_tab). roster.luau places them in that order above `body`.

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

-- A chip per lane: the warning colour only for needs you above 0, a zero count muted. A
-- click selects its lane (from the projects view too); on a short screen the
-- chips are the lane tabs, so the agents view marks its lane `is-on`.
local function count_chip(ctx: C.ViewCtx, lane: C.Lane, n: number): any
	local class = "ar-count is-" .. lane
	if n == 0 then
		class ..= " is-zero"
	elseif lane == "needs" then
		class ..= " is-hot"
	end
	if ctx.ui.view == "agents" and ctx.ui.lane == lane then
		class ..= " is-on"
	end
	return U.el("button", { key = "c-" .. lane, class = class, actions = { click = "lane=" .. lane } }, {
		U.text("ar-count-n", tostring(n), "n"),
		U.text("ar-count-l", Top.LABEL[lane], "l"),
	})
end

-- The sync status: green dot and `synced 11:52`; a stale list keeps its time
-- in red; `refreshing…` before the first list; `refresh failed` in red.
local function sync_button(ctx: C.ViewCtx): any
	local list = ctx.list
	local class = "ar-sync"
	local kids: { any }
	if list ~= nil and list.facts.error ~= nil then
		class ..= " is-bad"
		kids = { U.icon("warning"), U.text("ar-sync-t", "refresh failed", "t") }
	elseif list == nil or list.facts.synced == nil then
		kids = { U.icon("refresh"), U.text("ar-sync-t", "refreshing…", "t") }
	else
		if ctx.stale then
			class ..= " is-bad"
		end
		kids = { U.el("span", { class = "ar-sync-dot", key = "d" }), U.text("ar-sync-t", "synced " .. (os.date("%H:%M", list.facts.synced) :: string), "t") }
	end
	return U.el("button", { key = "sync", class = class, title = "refresh", actions = { click = "refresh" } }, kids)
end

-- The bar (key `top`): the brand, the view tabs (1 agents · 2 projects), one
-- chip per lane with its count (the warning colour only for needs you; a zero count is
-- muted), the sync status (`synced 11:52`, `refreshing…`, `refresh failed`)
-- and the settings and keys icon buttons.
function Top.render(ctx: C.ViewCtx): any
	local views: { any } = {}
	for _, view in VIEWS do
		table.insert(views, view_tab(ctx, view.id, view.act))
	end
	local chips: { any } = {}
	if ctx.list ~= nil then
		local counts = Top.counts(ctx.list)
		for _, lane in Top.LANES do
			table.insert(chips, count_chip(ctx, lane, counts[lane]))
		end
	end
	return U.div("ar-top", {
		U.div("ar-brand", { U.icon("app-omp"), U.text("ar-brand-t", "agent radar", "t") }, "brand"),
		U.div("ar-views", views, "views"),
		U.div("ar-counts", chips, "counts"),
		U.div("ar-fill", {}, "fill"),
		-- One right-hand group: Tern's flex ignores `margin-left: auto`.
		U.div("ar-tr", {
			sync_button(ctx),
			U.ibutton("cfg", "sliders", "settings (,)", "sheet-settings", "is-cfg"),
			U.ibutton("keys", "keyboard", "keys (?)", "sheet-keys", "is-keys"),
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

-- The banner (key `banner`) over the last good lanes: `not updating` when the
-- list is stale (actions off), or the listing error with retry; nil otherwise.
function Top.banner(ctx: C.ViewCtx): any?
	local list = ctx.list
	if list == nil then
		return nil
	end
	if ctx.stale then
		return U.div("ar-banner is-stale", {
			U.icon("warning"),
			U.text("ar-banner-t", "not updating · actions are off", "t"),
		}, "banner")
	end
	local err = list.facts.error
	if err == nil then
		return nil
	end
	return U.div("ar-banner is-error", {
		U.icon("warning"),
		U.text("ar-banner-t", "refresh failed: " .. err, "t"),
		U.text("ar-banner-r", "retrying every second", "r"),
		U.button("retry", "retry", "refresh"),
	}, "banner")
end

-- The lane tabs (key `tabs`, children `t-<lane>` with their counts); CSS shows
-- them only at 640 px or less, where one lane shows at a time.
function Top.tabs(ctx: C.ViewCtx): any
	local counts = Top.counts(ctx.list)
	local tabs: { any } = {}
	for _, lane in Top.LANES do
		local n = counts[lane]
		local class = "ar-tab is-" .. lane
		if ctx.ui.lane == lane then
			class ..= " is-on"
		end
		if n == 0 then
			class ..= " is-zero"
		elseif lane == "needs" then
			class ..= " is-hot"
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
