--!strict
-- The dock (CSS in sheets.css): only the keys valid for the current focus (the
-- `when` of each lib/keys.luau row, decided by lib/route.luau), and a summary
-- of the selected agent with its cache deadline. `send` shows only while the
-- selected agent's draft has text. Settings never appears here: the top bar
-- holds it. A row with an act is a tap target (the phone shows only those); a
-- row without one is a cursor hint.

local C = require("./contracts")
local Keys = require("./keys")
local Model = require("./model")
local Route = require("./route")
local U = require("./ui")

local Dock = {}

-- The top bar already has the view tabs and the settings button.
local IN_TOP_BAR: { [string]: boolean } = { ["sheet-settings"] = true, ["view-agents"] = true, ["view-projects"] = true }

-- The KEYS rows whose `when` holds for `ctx`, for the focus under any open
-- sheet (the keys sheet marks them).
function Dock.valid(ctx: C.ViewCtx): { Keys.Key }
	return Route.rows(Route.state(ctx), true)
end

-- Minutes rounded up, as the bar shows them, so a warm cache never reads 0m.
local function left_label(seconds: number): string
	if seconds < 3600 then
		return string.format("%dm", math.min(59, math.ceil(seconds / 60)))
	end
	return string.format("%dh", math.floor(seconds / 3600))
end

-- "cold in 4m", "cold", or nil when the agent's cache has no deadline.
local function cache_text(agent: C.Agent, now: number): (string?, C.Tone?)
	local cache = agent.cache
	if cache == nil then
		return nil, nil
	end
	local _, tone = Model.clock(cache, now)
	if tone == "cold" then
		return "cold", tone
	end
	if cache.deadline == nil then
		return nil, tone
	end
	return "cold in " .. left_label(cache.deadline - now), tone
end

local function summary(ctx: C.ViewCtx, agent: C.Agent?): any
	local notice = ctx.ui.notice
	if notice ~= nil and notice.expires > ctx.now then
		return U.div("ar-dock-summary is-notice", { U.text("ar-dock-notice", notice.text) }, "summary")
	end
	if ctx.list == nil then
		return U.div("ar-dock-summary", { U.text("ar-faint", "loading agents…") }, "summary")
	end
	if agent == nil then
		return U.div("ar-dock-summary", { U.text("ar-faint", if #ctx.list.agents == 0 then "no agents run" else "no card selected") }, "summary")
	end
	local parts = { U.text("ar-dock-title", agent.title) }
	local text, tone = cache_text(agent, ctx.now)
	if text ~= nil then
		table.insert(parts, U.text("ar-faint ar-dock-sep", "·"))
		local class = "ar-dock-cache"
		-- The shared rule (amber, red in the last quarter) is for a needs-you
		-- agent only; any other lane shows the muted text.
		if agent.lane == "needs" then
			class ..= " is-needs"
			if tone == "expiring" then
				class ..= " is-expiring"
			end
		end
		if tone == "cold" then
			class ..= " is-cold"
		end
		table.insert(parts, U.text(class, text))
	end
	return U.div("ar-dock-summary", parts, "summary")
end

-- The dock keeps its hints short: "lane (also ← →)" shows as "lane".
local function short(label: string): string
	local stripped = string.gsub(label, " %b()", "")
	return stripped
end

-- The hints that stay when the row is narrow; every other hint is `is-low` and
-- CSS hides it at 1100 px or less.
local HIGH: { [string]: boolean } = {
	send = true, jump = true, reply = true, dismiss = true, unpark = true, ["leave-editor"] = true,
	["sheet-confirm"] = true, ["sheet-cancel"] = true, ["sheet-change"] = true, ["close-card"] = true,
}

-- One or two words for the phone, where the dock is one scrolling row of taps.
-- `close-card` folds the open card: "collapse", so it never reads as closing
-- the agent (the card's own red "close").
local PHONE: { [string]: string } = {
	jump = "jump", reply = "reply", send = "send", dismiss = "dismiss", unpark = "bring back",
	["sheet-interrupt"] = "interrupt", ["sheet-close"] = "close", ["sheet-restart"] = "restart",
	["sheet-new"] = "new", ["sheet-keys"] = "keys", ["close-card"] = "collapse", ["leave-editor"] = "leave",
	["sheet-confirm"] = "ok", ["sheet-cancel"] = "cancel", ["sheet-change"] = "change",
}

-- `caps` false: no key cap (the send button outside the editor: ⌘⏎ only works
-- in the editor). `save`: a quick reply is being edited, so "change it" saves it.
local function hint(row: Keys.Key, index: number, caps: boolean, save: boolean): any
	local label = short(row.label)
	local phone = if row.act ~= nil and PHONE[row.act] ~= nil then PHONE[row.act] else (string.match(label, "^%S+") or label)
	if save then
		label, phone = "save", "save"
	end
	local children: { any } = {}
	if caps then
		table.insert(children, U.keycap(row))
	end
	table.insert(children, U.text("ar-hint-t", label))
	table.insert(children, U.text("ar-hint-s", phone))
	local low = if row.act ~= nil and HIGH[row.act] then "" else " is-low"
	if row.act ~= nil then
		return U.el("button", { class = "ar-hint is-tap" .. low, key = "h" .. index, actions = { click = row.act } }, children)
	end
	return U.el("div", { class = "ar-hint is-multi" .. low, key = "h" .. index }, children)
end

-- The dock node.
function Dock.render(ctx: C.ViewCtx): any
	local state = Route.state(ctx)
	local hints: { any } = {}
	for index, row in Route.rows(state) do
		if row.act == nil or not IN_TOP_BAR[row.act] then
			local caps = not (row.act == "send" and not state.editing)
			local save = row.act == "sheet-change" and state.field == "quick"
			table.insert(hints, hint(row, index, caps, save))
		end
	end
	local bar = U.div("ar-dock", {
		summary(ctx, Route.selected(ctx)),
		U.div("ar-fill", nil, "fill"),
		U.div("ar-hints", hints, "hints"),
	}, "bar")
	return U.node("col", nil, { bar })
end

return Dock
